#include "Board.h"
#include "Timer.h"

#include <atomic>
#include <cerrno>
#include <cmath>
#include <cstdlib>
#include <fcntl.h>
#include <filesystem>
#include <limits>
#include <sched.h>
#include <sstream>
#include <string>
#include <sys/mman.h>
#include <system_error>
#include <unistd.h>
#include <vector>

// These helpers are only used in this file.
namespace {

constexpr const char *kUioName = "kv260-mmio";
constexpr const char *kFirmwareEnvironment = "KV260_FIRMWARE_NAME";

// Close the file automatically, even if an exception interrupts the work.
class FileDescriptor {
public:
  explicit FileDescriptor(int fd = -1) noexcept : fd_(fd) {}
  ~FileDescriptor() {
    if (fd_ >= 0) {
      ::close(fd_);
    }
  }

  FileDescriptor(const FileDescriptor &) = delete;
  FileDescriptor &operator=(const FileDescriptor &) = delete;

  [[nodiscard]] int get() const noexcept { return fd_; }

private:
  int fd_;
};

[[noreturn]] void throwSystemError(const std::string &operation, const std::filesystem::path &path) {
  // Save the Linux error before building the message.
  const int error = errno;
  throw std::system_error(error, std::generic_category(), operation + " " + path.string());
}

std::filesystem::path environmentPath(const char *variable, const char *fallback) {
  const char *value = std::getenv(variable);
  return (value != nullptr && value[0] != '\0') ? std::filesystem::path(value)
                                                : std::filesystem::path(fallback);
}

std::string trim(std::string value) {
  const auto first = value.find_first_not_of(" \t\r\n");
  if (first == std::string::npos) {
    return {};
  }
  const auto last = value.find_last_not_of(" \t\r\n");
  return value.substr(first, last - first + 1);
}

std::string readText(const std::filesystem::path &path) {
  FileDescriptor fd(::open(path.c_str(), O_RDONLY | O_CLOEXEC));
  if (fd.get() < 0) {
    throwSystemError("open", path);
  }

  std::string result;
  char buffer[256];
  while (true) {
    const ssize_t count = ::read(fd.get(), buffer, sizeof(buffer));
    if (count > 0) {
      result.append(buffer, static_cast<std::size_t>(count));
      continue;
    }
    if (count == 0) {
      break;
    }
    if (errno != EINTR) {
      throwSystemError("read", path);
    }
  }
  return trim(result);
}

void writeText(const std::filesystem::path &path, const std::string &value) {
  FileDescriptor fd(::open(path.c_str(), O_WRONLY | O_CLOEXEC));
  if (fd.get() < 0) {
    throwSystemError("open", path);
  }

  ssize_t count;
  do {
    count = ::write(fd.get(), value.data(), value.size());
  } while (count < 0 && errno == EINTR);

  if (count < 0) {
    throwSystemError("write", path);
  }
  if (static_cast<std::size_t>(count) != value.size()) {
    std::ostringstream message;
    message << "short write to " << path << ": wrote " << count << " of " << value.size() << " bytes";
    throw BoardError(message.str());
  }
}

std::uint64_t parseUnsigned(const std::filesystem::path &path) {
  const std::string value = readText(path);
  std::size_t consumed = 0;
  try {
    const std::uint64_t parsed = std::stoull(value, &consumed, 0);
    if (consumed != value.size()) {
      throw BoardError("invalid numeric value in " + path.string() + ": " + value);
    }
    return parsed;
  } catch (const std::invalid_argument &) {
    throw BoardError("invalid numeric value in " + path.string() + ": " + value);
  } catch (const std::out_of_range &) {
    throw BoardError("numeric value out of range in " + path.string() + ": " + value);
  }
}

std::string validateFirmwareName() {
  const char *environment_name = std::getenv(kFirmwareEnvironment);
  if (environment_name == nullptr || environment_name[0] == '\0') {
    throw BoardError(std::string("missing FPGA firmware name; set ") + kFirmwareEnvironment);
  }

  const std::string name(environment_name);
  if (name.find_first_of("\r\n") != std::string::npos) {
    throw BoardError("firmware name contains a newline");
  }

  // Linux expects a name relative to its firmware search directory.
  const std::filesystem::path firmware_path(name);
  if (firmware_path.is_absolute() || firmware_path.empty()) {
    throw BoardError("firmware name must be relative to the Linux firmware search path");
  }
  for (const auto &component : firmware_path) {
    if (component.empty() || component == "." || component == "..") {
      throw BoardError("firmware name contains an unsafe path component: " + name);
    }
  }

  return name;
}

struct UioDevice {
  std::filesystem::path device_path;
  std::filesystem::path sysfs_path;
};

UioDevice findUioDevice() {
  const auto sysfs_root = environmentPath("KV260_UIO_SYSFS_ROOT", "/sys/class/uio");
  const auto device_root = environmentPath("KV260_DEV_ROOT", "/dev");

  std::vector<UioDevice> matches;
  std::error_code error;
  std::filesystem::directory_iterator entries(sysfs_root, error);
  if (error) {
    throw BoardError("cannot enumerate " + sysfs_root.string() + ": " + error.message());
  }

  // Find the device by name; its uio number can change.
  for (const auto &entry : entries) {
    const std::string id = entry.path().filename().string();
    if (id.size() <= 3 || id.compare(0, 3, "uio") != 0) {
      continue;
    }

    bool numeric_suffix = true;
    for (std::size_t i = 3; i < id.size(); ++i) {
      if (id[i] < '0' || id[i] > '9') {
        numeric_suffix = false;
        break;
      }
    }
    if (!numeric_suffix) {
      continue;
    }

    try {
      if (readText(entry.path() / "name") == kUioName) {
        matches.push_back({device_root / id, entry.path()});
      }
    } catch (const std::system_error &) {
      // A disappearing or inaccessible unrelated UIO entry is not a match.
    }
  }

  if (matches.empty()) {
    throw BoardError(std::string("UIO device named '") + kUioName + "' was not found under " +
                     sysfs_root.string());
  }
  if (matches.size() != 1) {
    throw BoardError(std::string("multiple UIO devices are named '") + kUioName + "'");
  }

  // Check that Linux exposes the address range this library expects.
  const auto map_root = matches.front().sysfs_path / "maps" / "map0";
  const std::uint64_t map_address = parseUnsigned(map_root / "addr");
  const std::uint64_t map_size = parseUnsigned(map_root / "size");
  if (map_address != AXI_MMAP_ADDR) {
    std::ostringstream message;
    message << "unexpected " << kUioName << " physical address 0x" << std::hex << map_address
            << "; expected 0x" << AXI_MMAP_ADDR;
    throw BoardError(message.str());
  }
  if (map_size != MAP_SIZE_BYTES) {
    std::ostringstream message;
    message << "unexpected " << kUioName << " map size 0x" << std::hex << map_size << "; expected 0x"
            << MAP_SIZE_BYTES;
    throw BoardError(message.str());
  }

  return matches.front();
}

// Keep memory accesses ordered around each register transfer.
void mmioFence() noexcept { std::atomic_thread_fence(std::memory_order_seq_cst); }

} // namespace

TimeoutException::TimeoutException() : std::runtime_error("timed out waiting for a nonzero FPGA register") {}

TimeoutException::TimeoutException(std::size_t addr, double timeout_seconds, const char *register_name)
    : std::runtime_error([&] {
        std::ostringstream message;
        message << "timed out after " << timeout_seconds << " s waiting for "
                << (register_name != nullptr ? register_name : "FPGA register") << " at word " << addr
                << " (byte offset 0x" << std::hex << addr * Board::WORD_BYTES << ") to become nonzero";
        return message.str();
      }()) {}

Board::Board() : mapping_(MAP_FAILED), words_(nullptr) {
  // Load the hardware before allowing register access.
  programFpga();
  initializeMemoryMap();
}

Board::~Board() noexcept {
  if (mapping_ != MAP_FAILED) {
    ::munmap(mapping_, MAP_SIZE_BYTES);
  }
}

void Board::programFpga() {
  const std::string name = validateFirmwareName();
  const auto manager_root = environmentPath("KV260_FPGA_MANAGER_SYSFS_ROOT", "/sys/class/fpga_manager/fpga0");

  // flags=0 selects a normal full-bitstream load. Writing firmware is
  // synchronous: a successful full write means programming completed.
  writeText(manager_root / "flags", "0");
  writeText(manager_root / "firmware", name);

  const std::string state = readText(manager_root / "state");
  if (state != "operating") {
    throw BoardError("FPGA Manager did not enter operating state; state=" + state);
  }
}

void Board::initializeMemoryMap() {
  const UioDevice uio = findUioDevice();
  FileDescriptor fd(::open(uio.device_path.c_str(), O_RDWR | O_SYNC | O_CLOEXEC));
  if (fd.get() < 0) {
    throwSystemError("open", uio.device_path);
  }

  // Map the device registers into this process so we can access them through a pointer.
  // The mapping stays valid after the file descriptor closes.
  mapping_ = ::mmap(nullptr, MAP_SIZE_BYTES, PROT_READ | PROT_WRITE, MAP_SHARED, fd.get(), 0);
  if (mapping_ == MAP_FAILED) {
    throwSystemError("mmap", uio.device_path);
  }
  words_ = static_cast<volatile boardWord_t *>(mapping_);
}

void Board::validateRange(std::size_t addr, std::size_t words) {
  // Subtract instead of adding so a huge count cannot wrap around.
  if (addr > NUM_WORDS || words > NUM_WORDS - addr) {
    std::ostringstream message;
    message << "MMIO word range [" << addr << ", ";
    if (words > std::numeric_limits<std::size_t>::max() - addr) {
      message << "overflow";
    } else {
      message << (addr + words);
    }
    message << ") exceeds the " << NUM_WORDS << "-word UIO aperture";
    throw BoardError(message.str());
  }
}

void Board::write(const boardWord_t *data, std::size_t addr, std::size_t words) {
  validateRange(addr, words);
  if (words != 0 && data == nullptr) {
    throw BoardError("cannot write MMIO words from a null pointer");
  }

  mmioFence();
  for (std::size_t i = 0; i < words; ++i) {
    // Each store sends one 32-bit word to the peripheral.
    words_[addr + i] = data[i];
  }
  mmioFence();
}

void Board::read(boardWord_t *data, std::size_t addr, std::size_t words) {
  validateRange(addr, words);
  if (words != 0 && data == nullptr) {
    throw BoardError("cannot read MMIO words into a null pointer");
  }

  mmioFence();
  for (std::size_t i = 0; i < words; ++i) {
    // Each load reads one 32-bit word from the peripheral.
    data[i] = words_[addr + i];
  }
  mmioFence();
}

void Board::writeWord(std::size_t addr, boardWord_t value) { write(&value, addr, 1); }

boardWord_t Board::readWord(std::size_t addr) {
  boardWord_t value = 0;
  read(&value, addr, 1);
  return value;
}

void Board::waitUntilNotZero(std::size_t addr, double timeout_seconds, const char *register_name) {
  if (!std::isfinite(timeout_seconds) || timeout_seconds < 0.0) {
    throw BoardError("timeout must be finite and nonnegative");
  }

  Timer timer;
  timer.start();
  // Check right away so an already-ready result needs no sleep.
  while (true) {
    if (readWord(addr) != 0) {
      return;
    }
    if (timer.elapsedTime() >= timeout_seconds) {
      throw TimeoutException(addr, timeout_seconds, register_name);
    }
    // Give the CPU a break. Linux may wake us later than the requested time.
    ::sched_yield();
  }
}
