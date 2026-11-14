# HDC Accelerator on the Kria KV260

FPGA accelerator for binary hyperdimensional computing (HDC) classification
on the ISOLET spoken-letter dataset, running on the AMD Kria KV260.

- **Board:** Kria KV260: Zynq UltraScale+ XCK26, quad-core Arm Cortex-A53,
  64-bit Linux
- **Algorithm:** VoiceHD: binary ID-level encoding, Hamming-distance inference
- **Dataset:** ISOLET (617 features, 26 classes; 6,238 train / 1,559 test)
- **Scope:** inference on the FPGA; training in C++ on the Arm
- **Languages and tools:** SystemVerilog, Xcelium (unit verification),
  Vivado (integration and synthesis)

## Layout

| Folder         | Contents                                                     |
|----------------|--------------------------------------------------------------|
| `rtl/`         | SystemVerilog design                                         |
| `tb/`          | Testbenches, SVA assertions, coverage                        |
| `sw/hdc/`      | [Zeldax64/hdc](https://github.com/Zeldax64/hdc) (git submodule, unmodified) |
| `sw/patches/`  | Our changes to hdc (timing, golden-model dump)               |
| `sw/results/`  | Baseline logs, model files, and golden dumps from the board  |
| `scripts/`     | Setup, baseline, regression, and synthesis scripts           |
| `docs/`        | Proposal, verification plan, diagrams, report                |

`sw/hdc` is kept as an upstream submodule and never edited directly. Everything
we change lives in `sw/patches/`, so it's clear what is ours and what is theirs.

## Software baseline

On the KV260 (or any Linux machine with g++ 9+ and CMake 3.11+):

```bash
git clone --recursive https://github.com/arionstern/hdc-fpga-accelerator.git
cd hdc-fpga-accelerator
./scripts/setup_sw.sh        # fetch hdc, apply our patch, Release build
./scripts/run_baseline.sh    # D=8192, L=10, no retraining
./scripts/run_baseline.sh -r 3   # optional: 3 retraining passes
```

If `--recursive` fails on hdc's argparse submodule (it uses an SSH URL),
just run `setup_sw.sh`: it rewrites that URL to HTTPS for its own git command.

`run_baseline.sh` writes to `sw/results/d8192/` (or `d8192_r3/`):

| File              | Contents                                                       |
|-------------------|----------------------------------------------------------------|
| `im.txt`          | Item (feature ID) memory: 617 vectors, hex                     |
| `cim.txt`         | Continuous item (level) memory: 10 vectors, hex                |
| `am.txt`          | Associative (class) memory: 26 vectors, hex                    |
| `golden_dump.txt` | Per test sample: label, prediction, winning Hamming distance, 617 level indices, encoded query |
| `run.log`         | Console output, including accuracy and average inference time  |

Each vector is written as 32-bit words in hex, 8 characters per word. Within
a word, the most significant bit is the lowest dimension.

### Our patch (`sw/patches/voicehd-timing-dump.patch`)

- `std::chrono` timing around the encode + search of each test sample in
  `predict()`. Reports the average time per sample over all 1,559 test samples.
  Dump writes are outside the timed region.
- `--dump <file>`: writes one line per test sample:
  `<sample> <label> <pred> <hamming> <level_0> ... <level_616>`
- `--dump-query`: also appends the encoded query vector (hex) to each line.

## Results

| Config            | Test accuracy | Avg inference time (Cortex-A53) |
|-------------------|---------------|---------------------------------|
| D=8192, L=10      | TBD (~87%)    | TBD                             |
| D=8192, L=10, r=3 | TBD (~90%)    | TBD                             |

## Status

- [ ] C++ reference model (milestone 1)
- [ ] Arm baseline timing on the KV260 (milestone 2)
- [ ] Architecture proposal (milestone 3)
- [ ] Accelerator + Arm integration (milestone 4)
- [ ] Report (milestone 5)

## Credits

- **Software model:** [Zeldax64/hdc](https://github.com/Zeldax64/hdc), a
  collection of HDC models in C++. It has no license, so it is included as an
  unmodified submodule and our changes are kept as a separate patch.
- **Algorithm:** M. Imani, D. Kong, A. Rahimi, and T. Rosing, "VoiceHD:
  Hyperdimensional Computing for Efficient Speech Recognition," *IEEE
  International Conference on Rebooting Computing (ICRC)*, 2017.
- **Dataset:** ISOLET, R. Cole and M. Fanty, UCI Machine Learning Repository,
  1991 (https://doi.org/10.24432/C51G69). The copy used here is the plain-text
  version in Zeldax64/hdc, converted from
  [moimani/HD-IDHV](https://github.com/moimani/HD-IDHV).
  `scripts/fetch_isolet.sh` downloads the original UCI files if needed.
