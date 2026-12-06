// main.cpp: HDC accelerator driver for the KV260 (runs on the Arm).
//
// Reads the data blob that scripts/make_fpga_job.py appended to this
// program (model + golden dump), loads the model, then runs all 1,559 samples
// twice: unpacked (617 FEATURE writes) and packed (78 PACKED writes), checking
// class, distance, CYCLE_COUNT = 10,384 and STATUS overrun = 0 for each.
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
constexpr std::size_t PACKED_BASE  = 0x00400;  // + w, w = 0..77: 8 levels per word, lowest nibble first
constexpr std::size_t STAGE_BASE  = 0x01000;  // + j, j = 0..15: 32-bit lanes of the 512-bit staging word
constexpr std::size_t LOAD_SEL     = 0x02000;  // 1 = Item, 2 = Continuous Item, 3 = Associative
constexpr std::size_t LOAD_ADDR    = 0x02001;  // start address {index, chunk}
constexpr std::size_t LOAD_COMMIT  = 0x02002;  // write staging word, then LOAD_ADDR += 1
constexpr std::size_t GO           = 0x3FFFD;  // write 1: one-cycle go pulse
constexpr std::size_t CYCLE_COUNT  = 0x3FFFE;  // cycles from go to done
constexpr std::size_t STATUS       = 0x3FFFF;  // bit 0 done, bit 1 busy, bit 2 overrun (sticky)

// sizes (must match rtl/hdc_pkg.sv and the blob header)
constexpr std::size_t FEATURES = 617;
constexpr std::size_t LEVELS   = 10;
constexpr std::size_t CLASSES  = 26;
constexpr std::size_t CHUNKS   = 16;  // 512-bit chunks per 8192-bit vector
constexpr std::size_t LANES    = 16;  // 32-bit words per 512-bit chunk
constexpr std::size_t PACKED_WORDS = (FEATURES + 7) / 8;  // 78 (word 77 holds only feature 616)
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

// Piece 2: load one model memory. LOAD_ADDR auto-increments after each commit,
// so writing chunks in [vector][chunk] order puts chunk c of vector i at {i, c}.
void loadMemory(Board &board, std::uint32_t sel, const std::vector<std::uint32_t> &lanes) {
  board.writeWord(LOAD_SEL, sel);
  board.writeWord(LOAD_ADDR, 0);
  for (std::size_t k = 0; k < lanes.size(); k += LANES) {
    board.write(&lanes[k], STAGE_BASE, LANES);  // 16 lanes = one 512-bit chunk
    board.writeWord(LOAD_COMMIT, 1);
  }
}

// Pack one sample's 617 levels, 8 per word: level[8w+i] in bits [4*i +: 4] of word w.
void packLevels(const Sample &s, std::vector<std::uint32_t> &words) {
  words.assign(PACKED_WORDS, 0);
  for (std::size_t f = 0; f < FEATURES; f++)
    words[f / 8] |= static_cast<std::uint32_t>(s.levels[f] & 0xF) << (4 * (f % 8));
}

// Piece 3: run every sample, check against the C++, and time it.
// packed = true:  78 PACKED writes per sample, GO right after (held in hardware until unpacked)
// packed = false: 617 FEATURE writes per sample (the original path)
// Returns true if every sample matched and overrun never set.
bool runSamples(Board &board, const HdcData &data, bool packed) {
  std::size_t matches = 0, correct = 0, shown = 0, overruns = 0;
  double total_s = 0, compute_s = 0;  // per-sample: levels + GO + poll, and GO + poll only
  std::vector<std::uint32_t> lv;
  for (std::size_t i = 0; i < data.samples.size(); i++) {
    const Sample &s = data.samples[i];
    if (packed) packLevels(s, lv);                       // 78 words
    else        lv.assign(s.levels, s.levels + FEATURES);  // 617 words (bytes -> 32-bit)

    Timer total, compute;
    total.start();
    board.write(lv.data(), packed ? PACKED_BASE : FEATURE_BASE, lv.size());
    compute.start();
    board.writeWord(GO, 1);
    std::uint32_t status;
    while (((status = board.readWord(STATUS)) & 0x1) == 0) {
    }
    compute.stop();
    total.stop();
    total_s += total.elapsedTime();
    compute_s += compute.elapsedTime();

    std::uint32_t cls = (status >> 8) & 0x1F;      // STATUS[12:8]
    std::uint32_t dist = (status >> 16) & 0x3FFF;  // STATUS[29:16]
    std::uint32_t cycles = board.readWord(CYCLE_COUNT);
    if (status & 0x4) overruns++;                  // STATUS[2]: sticky, so count samples that saw it
    if (cls == s.pred && dist == s.hamming && cycles == EXPECTED_CYCLES) {
      matches++;
    } else if (shown++ < 10) {  // print the first few mismatches only
      std::cout << "Sample " << i << ": got class " << cls << " distance " << dist
                << " cycles " << cycles << ", expected class " << s.pred << " distance "
                << s.hamming << "\n";
    }
    if (cls == s.label) correct++;
  }

  const double n = static_cast<double>(data.samples.size());
  const double arm_ms = 15.4;  // C++ baseline on the Cortex-A53 (sw/results/d8192)
  std::cout << "\n== " << (packed ? "Packed levels (78 writes + GO)" : "Unpacked levels (617 writes + GO)")
            << " ==\n";
  std::cout << "Matches C++: " << matches << " of " << data.samples.size() << "\n";
  std::cout << "Accuracy: " << 100.0 * correct / n << " %\n";
  std::cout << "Avg per sample, levels + GO + poll: " << total_s / n * 1e6 << " us (speedup "
            << arm_ms / (total_s / n * 1e3) << "x)\n";
  std::cout << "Avg per sample, GO + poll only:      " << compute_s / n * 1e6 << " us (speedup "
            << arm_ms / (compute_s / n * 1e3) << "x)\n";
  std::cout << "Samples with STATUS overrun set: " << overruns << "\n";
  return matches == data.samples.size() && overruns == 0;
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

    // piece 2: load the model (once)
    Timer load_timer;
    load_timer.start();
    loadMemory(board, 1, data.item);
    loadMemory(board, 2, data.level);
    loadMemory(board, 3, data.cls);
    load_timer.stop();
    std::cout << "Model loaded in " << load_timer.elapsedTime() * 1e3 << " ms\n";

    // piece 3: run all samples both ways on the same bitstream (unpacked first, then packed)
    const bool unpacked_ok = runSamples(board, data, false);
    const bool packed_ok   = runSamples(board, data, true);
    const bool ok = unpacked_ok && packed_ok;
    std::cout << "\n" << (ok ? "BOARD TEST PASS\n" : "BOARD TEST FAIL\n");
    return ok ? 0 : 1;
  } catch (const std::exception &e) {
    std::cerr << "Error: " << e.what() << "\n";
    return 1;
  }
}
