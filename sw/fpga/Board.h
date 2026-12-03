#ifndef BOARD_H
#define BOARD_H

#include <cstddef>
#include <cstdint>
#include <stdexcept>

// One word matches one 32-bit FPGA register.
using boardWord_t = std::uint32_t;

// ------------ Software <-> KV260 PL (FPGA) AXI Memory map specs -------------
// This the required AXI memory map specification for software to properly
// map addresses to the AXI aperture defined when configuring the PL (FPGA)
// project and generated bitstream.

// Application addresses are 32-bit word-aligned. The KV260's Linux image is
// defined to allow a 1 MiB byte aperture, starting at address 0xA000_0000.
// Addresses outside of this range may cause crashes due to AXI bus errors.
inline constexpr std::uintptr_t AXI_MMAP_ADDR = 0xA0000000ULL;
inline constexpr std::size_t MAP_SIZE_BYTES = 0x00100000U;
inline constexpr std::size_t MEM_INT_ADDR_SPACE = MAP_SIZE_BYTES / sizeof(boardWord_t);
inline constexpr unsigned MMAP_ADDR_WIDTH = 18;
inline constexpr unsigned MMAP_DATA_WIDTH = 32;
// ----------------------------------------------------------------------------

class BoardError : public std::runtime_error {
public:
  using std::runtime_error::runtime_error;
};

class TimeoutException : public std::runtime_error {
public:
  TimeoutException();
  TimeoutException(std::size_t addr, double timeout_seconds, const char *register_name = nullptr);
};

class Board final {
public:
  static constexpr std::size_t WORD_BYTES = sizeof(boardWord_t);
  static constexpr std::size_t NUM_WORDS = MEM_INT_ADDR_SPACE;

  // Programs the firmware (bitstream) named by KV260_FIRMWARE_NAME and opens
  // kv260-mmio. PL0 and PL1 are fixed platform clocks and are not
  // application-configurable.
  Board();
  // Release our mapping when the object goes out of scope. The FPGA stays programmed.
  ~Board() noexcept;

  // Keep one owner for the mapping; copying it would make cleanup unsafe.
  Board(const Board &) = delete;
  Board &operator=(const Board &) = delete;
  Board(Board &&) = delete;
  Board &operator=(Board &&) = delete;

  // Read and write contiguous 32-bit words. `addr` is a word index, not a byte
  // offset. Errors throw `BoardError`.
  void write(const boardWord_t *data, std::size_t addr, std::size_t words);
  void read(boardWord_t *data, std::size_t addr, std::size_t words);

  // Use these when you only need to transfer one register.
  void writeWord(std::size_t addr, boardWord_t value);
  [[nodiscard]] boardWord_t readWord(std::size_t addr);

  // Poll a status register, sleeping 100 us between checks. Throw if time runs out.
  void waitUntilNotZero(std::size_t addr, double timeout_seconds, const char *register_name = nullptr);

private:
  void *mapping_;
  // Volatile keeps register reads and writes from being optimized away.
  volatile boardWord_t *words_;

  static void programFpga();
  void initializeMemoryMap();
  static void validateRange(std::size_t addr, std::size_t words);
};

#endif
