// main.cpp: HDC accelerator driver for the KV260 (runs on the Arm).
//
// Piece 1: read the data blob that scripts/make_fpga_job.py appended to this
// program (model + golden dump), print a summary, then run the smoke test
// (one sample, check CYCLE_COUNT = 10,384).
//
// Register map: docs/interface.md, "Software memory map (user_app)".
// Blob layout: the docstring at the top of scripts/make_fpga_job.py.

#include "Board.h"
#include "Timer.h"

#include <cstdint>
#include <cstring>
#include <exception>
#include <fstream>
#include <iostream>
#include <stdexcept>
#include <vector>

// user_app register map (word addresses)
constexpr std::size_t FEATURE_BASE = 0x00000;  // + f, f = 0..616
constexpr std::size_t GO           = 0x3FFFD;  // write 1: one-cycle go pulse
constexpr std::size_t CYCLE_COUNT  = 0x3FFFE;  // cycles from go to done
constexpr std::size_t STATUS       = 0x3FFFF;  // bit 0 done, bit 1 busy

// sizes (must match rtl/hdc_pkg.sv and the blob header)
constexpr std::size_t FEATURES = 617;
constexpr std::size_t LEVELS   = 10;
constexpr std::size_t CLASSES  = 26;
constexpr std::size_t CHUNKS   = 16;  // 512-bit chunks per 8192-bit vector
constexpr std::size_t LANES    = 16;  // 32-bit words per 512-bit chunk
constexpr std::uint32_t EXPECTED_CYCLES = 10384;

// one line of the golden dump
struct Sample {
  std::uint32_t label;    // true letter
  std::uint32_t pred;     // C++ predicted class   (expected class_out)
  std::uint32_t hamming;  // C++ winning distance  (expected distance_out)
  std::uint8_t levels[FEATURES];
};

// everything the driver needs, read from the blob
struct HdcData {
  // model vectors as 32-bit lanes, in order [vector][chunk][lane]:
  // exactly the words to write to STAGE[0..15] for each chunk
  std::vector<std::uint32_t> item;   // Item Memory            (617 vectors)
  std::vector<std::uint32_t> level;  // Continuous Item Memory (10 vectors)
  std::vector<std::uint32_t> cls;    // Associative Memory     (26 vectors)
  std::vector<Sample> samples;       // 1,559 test samples
};

// Read the blob appended to this program's own file (/proc/self/exe).
// The last 16 bytes are: u64 blob length, then "HDCBLOB1".
HdcData loadData() {
  std::ifstream f("/proc/self/exe", std::ios::binary);
  if (!f) throw std::runtime_error("cannot open /proc/self/exe");

  // 1. trailer: find where the blob starts
  std::uint64_t blob_len = 0;
  char magic[8];
  f.seekg(-16, std::ios::end);
  f.read(reinterpret_cast<char *>(&blob_len), sizeof blob_len);
  f.read(magic, sizeof magic);
  if (!f || std::memcmp(magic, "HDCBLOB1", 8) != 0)
    throw std::runtime_error("no data blob: run hdc_fpga_job (built by scripts/make_fpga_job.py)");

  // 2. read the whole blob into memory
  std::vector<char> blob(blob_len);
  f.seekg(-16 - static_cast<std::streamoff>(blob_len), std::ios::end);
  f.read(blob.data(), static_cast<std::streamsize>(blob_len));
  if (!f) throw std::runtime_error("blob is truncated");

  // 3. header: "HDCDATA1", then 8 x u32
  std::uint32_t hdr[8];
  if (std::memcmp(blob.data(), "HDCDATA1", 8) != 0) throw std::runtime_error("bad blob header");
  std::memcpy(hdr, blob.data() + 8, sizeof hdr);
  const std::uint32_t n_samples = hdr[0];
  if (hdr[1] != FEATURES || hdr[2] != CHUNKS || hdr[3] != LANES || hdr[4] != FEATURES ||
      hdr[5] != LEVELS || hdr[6] != CLASSES)
    throw std::runtime_error("blob sizes do not match the driver's constants");
  std::size_t off = 8 + sizeof hdr;

  // 4. model: copy each memory's lanes out of the blob
  auto takeVectors = [&](std::size_t vectors) {
    std::vector<std::uint32_t> words(vectors * CHUNKS * LANES);
    std::memcpy(words.data(), blob.data() + off, words.size() * sizeof(std::uint32_t));
    off += words.size() * sizeof(std::uint32_t);
    return words;
  };
  HdcData d;
  d.item  = takeVectors(FEATURES);
  d.level = takeVectors(LEVELS);
  d.cls   = takeVectors(CLASSES);

  // 5. samples: 3 x u32, then 617 level bytes, then 3 pad bytes (632 bytes each)
  constexpr std::size_t SAMPLE_BYTES = 3 * sizeof(std::uint32_t) + FEATURES + 3;
  if (off + n_samples * SAMPLE_BYTES != blob_len) throw std::runtime_error("blob size mismatch");
  d.samples.resize(n_samples);
  for (Sample &s : d.samples) {
    std::memcpy(&s.label,   blob.data() + off + 0, 4);
    std::memcpy(&s.pred,    blob.data() + off + 4, 4);
    std::memcpy(&s.hamming, blob.data() + off + 8, 4);
    std::memcpy(s.levels,   blob.data() + off + 12, FEATURES);
    off += SAMPLE_BYTES;
  }
  return d;
}

int main() {
  try {
    // piece 1: the data
    HdcData data = loadData();
    const Sample &s0 = data.samples.front();
    std::cout << "Data: " << data.samples.size() << " samples, "
              << data.item.size() + data.level.size() + data.cls.size() << " model words\n";
    std::cout << "Sample 0: label " << s0.label << ", expected class " << s0.pred
              << ", expected distance " << s0.hamming << ", first levels " << int(s0.levels[0])
              << " " << int(s0.levels[1]) << " " << int(s0.levels[2]) << "\n";
    std::cout << "Item[0] top lane: 0x" << std::hex
              << data.item[(0 * CHUNKS + 15) * LANES + 15] << std::dec
              << " (should be the first 8 hex chars of im.txt line 1)\n";

    // smoke test: registers respond, one sample takes exactly 10,384 cycles
    Board board;  // programs the FPGA with the bitstream, maps the registers
    std::cout << "STATUS after programming: 0x" << std::hex << board.readWord(STATUS) << std::dec
              << "\n";

    std::vector<std::uint32_t> zeros(FEATURES, 0);
    board.write(zeros.data(), FEATURE_BASE, FEATURES);
    Timer timer;
    timer.start();
    board.writeWord(GO, 1);
    while ((board.readWord(STATUS) & 0x1) == 0) {
    }
    timer.stop();

    std::uint32_t cycles = board.readWord(CYCLE_COUNT);
    std::cout << "CYCLE_COUNT: " << cycles << " (expected " << EXPECTED_CYCLES << ")\n";
    std::cout << "Time (GO to done, incl. polling): " << timer.elapsedTime() * 1e6 << " us\n";
    std::cout << (cycles == EXPECTED_CYCLES ? "SMOKE TEST PASS\n" : "SMOKE TEST FAIL\n");
    return cycles == EXPECTED_CYCLES ? 0 : 1;
  } catch (const std::exception &e) {
    std::cerr << "Error: " << e.what() << "\n";
    return 1;
  }
}
