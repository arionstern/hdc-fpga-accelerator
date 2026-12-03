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
| `sw/patches/`  | Our changes to hdc (Arm port, timing, golden-model dump)     |
| `sw/launcher/` | Launcher that runs voicehd + dataset on a cluster board      |
| `sw/results/`  | Baseline logs, model files, and golden dumps from the board  |
| `scripts/`     | Job packing, output splitting, and later regression/synthesis scripts |
| `docs/`        | Proposal, verification plan, diagrams, report                |

`sw/hdc` is kept as an upstream submodule and never edited directly. Everything
we change lives in `sw/patches/`, so it's clear what is ours and what is theirs.

## Software baseline

The baseline runs on the course KV260 cluster. You build on the headnode
(`ece-b312-recon2.ad.ufl.edu`) with the AMD SDK cross-compiler, and
`kv-submit` runs the program on a free board. Only the executable and a
bitstream reach the board, and only stdout comes back. So
`scripts/make_job.sh` bundles voicehd and the dataset into one executable
(`voicehd_job`), and `scripts/split_output.sh` turns the printed output back
into files.

On the headnode:

```bash
# hdc's argparse submodule uses an SSH URL; use HTTPS instead
git config --global url."https://github.com/".insteadOf git@github.com:
git clone --recursive https://github.com/arionstern/hdc-fpga-accelerator.git
cd hdc-fpga-accelerator

# Apply our patches and build voicehd for Arm (Release)
git -C sw/hdc apply ../patches/hdc-arm-port.patch ../patches/voicehd-timing-dump.patch
cmake -B sw/hdc/build -S sw/hdc -DCMAKE_BUILD_TYPE=Release
cmake --build sw/hdc/build --target voicehd -j8

# Bundle, run on a board, split the results
./scripts/make_job.sh
kv-submit -s ./voicehd_job -b <any .bin> -- -d 8192 --dump-query > run_output.txt
./scripts/split_output.sh run_output.txt sw/results/d8192
```

For 3 retraining passes, add `-r 3` after `-d 8192` and split into
`sw/results/d8192_r3`. Any bitstream works for `-b`; the baseline doesn't use
the FPGA.

The results folder contains:

| File              | Contents                                                       |
|-------------------|----------------------------------------------------------------|
| `im.txt`          | Item (feature ID) memory: 617 vectors, hex                     |
| `cim.txt`         | Continuous item (level) memory: 10 vectors, hex                |
| `am.txt`          | Associative (class) memory: 26 vectors, hex                    |
| `golden_dump.txt` | Per test sample: label, prediction, winning Hamming distance, 617 level indices, encoded query |
| `run.log`         | Console output, including accuracy and average inference time  |

Each vector is written as 32-bit words in hex, 8 characters per word. Within
a word, the most significant bit is the lowest dimension.

### Our patches

`hdc-arm-port.patch`: hdc's `libbin` assumes an x86 CPU (AVX2/BMI flags,
x86 intrinsics, an Intel-syntax objdump step). The patch enables those only
when the compiler supports them, so Arm uses hdc's portable C++ paths.
Results are unchanged.

`voicehd-timing-dump.patch`:

- `std::chrono` timing around the encode + search of each test sample in
  `predict()`. Reports the average time per sample over all 1,559 test samples.
  Dump writes are outside the timed region.
- `--dump <file>`: writes one line per test sample:
  `<sample> <label> <pred> <hamming> <level_0> ... <level_616>`
- `--dump-query`: also appends the encoded query vector (hex) to each line.

## Results

### Arm baseline (C++, Cortex-A53)

| Config            | Test accuracy | Avg inference time |
|-------------------|---------------|--------------------|
| D=8192, L=10      | 87.17%        | 15.4 ms/sample     |
| D=8192, L=10, r=3 | 88.45%        | 15.4 ms/sample     |

Inference time covers encode + Hamming search only, averaged over all 1,559
test samples. With `-r 3`, hdc's retraining loop never applies the last round
of corrections, so it effectively retrains twice.

### FPGA accelerator (KV260, D=8192, L=10)

| Measure                                      | Result             | Speedup vs. Arm |
|----------------------------------------------|--------------------|-----------------|
| Agreement with the C++ model                 | 1,559 / 1,559 (class and distance) | |
| Test accuracy                                | 87.17%             |                 |
| Per sample, total (617 level writes + GO + done) | 166.6 µs       | **92×**         |
| Per sample, hardware only (GO → done)        | 104.4 µs (10,384 cycles) | **147×**  |
| Model load (once)                            | 21.4 ms            |                 |

Measured on the board by `sw/fpga/main.cpp` (log:
`sw/results/fpga_d8192/run.log`). The total time is the end-to-end cost per
classification; the difference from hardware-only (about 62 µs) is the Arm
writing the 617 levels one register at a time. Simulation (`tb/tb_hdc_top.sv`)
also matches the C++ on all 1,559 samples at 10,384 cycles each.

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
