// main.cpp: HDC accelerator driver for the KV260 (runs on the Arm).
//
// Step 1: smoke test. No model data yet, so the classification result is
// meaningless; this only checks that
//   1. the bitstream loads and the user_app registers respond, and
//   2. one sample runs to completion in exactly 10,384 cycles.
//
// Register map: docs/interface.md, "Software memory map (user_app)".

#include "Board.h"
#include "Timer.h"

#include <cstdint>
#include <exception>
#include <iostream>
#include <vector>

// user_app register map (word addresses)
constexpr std::size_t FEATURE_BASE = 0x00000;  // + f, f = 0..616
constexpr std::size_t GO           = 0x3FFFD;  // write 1: one-cycle go pulse
constexpr std::size_t CYCLE_COUNT  = 0x3FFFE;  // cycles from go to done
constexpr std::size_t STATUS       = 0x3FFFF;  // bit 0 done, bit 1 busy

constexpr std::size_t FEATURES = 617;
constexpr std::uint32_t EXPECTED_CYCLES = 10384;

int main() {
  try {
    Board board;  // programs the FPGA with the bitstream, maps the registers

    // 1. registers respond
    std::uint32_t status = board.readWord(STATUS);
    std::cout << "STATUS after programming: 0x" << std::hex << status << std::dec << "\n";

    // 2. one sample with every level = 0 (memories are empty, so only timing matters)
    std::vector<std::uint32_t> levels(FEATURES, 0);
    board.write(levels.data(), FEATURE_BASE, FEATURES);  // all 617 features in one call

    Timer timer;
    timer.start();
    board.writeWord(GO, 1);                              // start the sample
    while ((board.readWord(STATUS) & 0x1) == 0) {        // wait for done (bit 0)
    }
    timer.stop();

    std::uint32_t cycles = board.readWord(CYCLE_COUNT);
    std::cout << "CYCLE_COUNT: " << cycles << " (expected " << EXPECTED_CYCLES << ")\n";
    std::cout << "Time (GO to done, incl. polling): " << timer.elapsedTime() * 1e6 << " us\n";

    if (cycles != EXPECTED_CYCLES) {
      std::cout << "SMOKE TEST FAIL\n";
      return 1;
    }
    std::cout << "SMOKE TEST PASS\n";
    return 0;
  } catch (const std::exception &e) {
    std::cerr << "Error: " << e.what() << "\n";
    return 1;
  }
}
