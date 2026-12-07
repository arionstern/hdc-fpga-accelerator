# HDC Accelerator on the Kria KV260

FPGA accelerator for binary hyperdimensional computing (HDC) classification
on the ISOLET spoken-letter dataset, running on the AMD Kria KV260.

- **Board:** Kria KV260: Zynq UltraScale+ XCK26, quad-core Arm Cortex-A53,
  64-bit Linux
- **Algorithm:** VoiceHD: binary ID-level encoding, Hamming-distance inference
- **Dataset:** ISOLET (617 features, 26 classes; 6,238 train / 1,559 test)
- **Scope:** inference on the FPGA; training in C++ on the Arm
- **Languages and tools:** SystemVerilog, Questa and Xcelium (verification),
  Vivado 2025.2.1 (synthesis, implementation, bitstream)

## Report and slides

- **Final report:** [docs/report/HDC_FPGA_Report.pdf](docs/report/HDC_FPGA_Report.pdf) (IEEE format, LaTeX source in `docs/report/`)
- **Presentation slides:** [docs/slides/HDC_FPGA_Slides.pdf](docs/slides/HDC_FPGA_Slides.pdf)

## Layout

| Folder         | Contents                                                     |
|----------------|--------------------------------------------------------------|
| `rtl/`         | SystemVerilog design                                         |
| `tb/`          | Testbenches, SVA assertions, coverage                        |
| `sw/hdc/`      | [Zeldax64/hdc](https://github.com/Zeldax64/hdc) (git submodule, unmodified) |
| `sw/patches/`  | Our changes to hdc (Arm port, timing, golden-model dump)     |
| `sw/launcher/` | Launcher that runs voicehd + dataset on a cluster board      |
| `sw/results/`  | Baseline logs, model files, and golden dumps from the board  |
| `scripts/`     | ISOLET fetch, job packing, output splitting, Vivado block-design scripts |
| `ip_repo/hdc_1_0/` | Vivado IP: Lab 4 AXI4-Lite bridge and VHDL wrapper around `rtl/user_app.sv` (sources referenced from `rtl/`) |
| `sw/fpga/`     | FPGA driver (`main.cpp`), lab `Board`/`Timer` classes, bitstream `hdc.bin` |
| `docs/reports/`| Vivado post-route timing, utilization, and power reports     |
| `docs/`        | Design doc, interface spec, verification plan                |
| `docs/report/` | Final report: PDF, LaTeX source, figures                     |
| `docs/slides/` | Presentation slides (PDF)                                    |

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

## FPGA build (Vivado 2025.2.1)

The prebuilt bitstream is `sw/fpga/hdc.bin`. To rebuild it:

1. Create a project for the **Kria KV260 Vision AI Starter Kit** board.
   In Settings: target language VHDL, simulator language Mixed,
   Bitstream → `-bin_file` on, IP → Repository → add `ip_repo/`.
2. Create block design `design_1`: add the Zynq UltraScale+ MPSoC, run block
   automation (board preset), and in PS-PL configuration keep only
   **AXI HPM0 FPD** enabled. PL0 stays at 100 MHz. Or source `scripts/design_1_bd.tcl` to recreate the block design.
3. Add the **HDC Accelerator** IP and run connection automation
   (HPM0 FPD through SmartConnect, all clocks on `pl_clk0`).
4. Address Editor: base `0xA000_0000`, range **1M**.
5. Run `scripts/check_bd.tcl` (Tools → Run Tcl Script) and fix any FAIL.
6. Create the HDL wrapper (Vivado-managed), then Generate Bitstream.
   The result is `<project>.runs/impl_1/design_1_wrapper.bin`.

The IP references the SystemVerilog in `rtl/` directly. After changing RTL,
open the IP with *Edit in IP Packager*, re-package, upgrade it in the block
design, and regenerate the bitstream.

## Running on the board

On the headnode:

```bash
cd sw/fpga && make && cd ../..
python3 scripts/make_fpga_job.py sw/fpga/hdc_fpga sw/fpga/hdc_fpga_job
kv-submit -s sw/fpga/hdc_fpga_job -b sw/fpga/hdc.bin > run.log
```

The driver loads the model once, runs every test sample, compares each class
and distance with the golden dump, and prints accuracy and timing. The
register map is in `docs/interface.md`.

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
| Per sample, total, packed levels (78 writes + GO + done) | 112.5 µs | **137×** |
| Per sample, hardware only (GO → done)        | 104.4 µs (10,384 cycles) | **147×**  |
| Model load (once)                            | 21.4 ms            |                 |

Measured on the board by `sw/fpga/main.cpp` (logs:
`sw/results/fpga_d8192/run.log`, and `sw/results/fpga_d8192_packed/run.log`
for the packed bitstream, which runs both paths in one job). The total time is
the end-to-end cost per classification; the difference from hardware-only is
the Arm writing the levels: about 62 µs for 617 one-level writes, about 8 µs
for 78 packed writes (8 levels per word). Simulation (`tb/tb_hdc_top.sv`)
also matches the C++ on all 1,559 samples at 10,384 cycles each.

Post-route (`docs/reports/`): 6,074 LUTs (5.2%), 8,378 FFs (3.6%), 15 BRAM,
24 URAM (37.5%), 0 DSP; WNS +4.095 ns at 100 MHz; Vivado estimate 0.10 W for
the accelerator.

## Status

- [x] C++ reference model (milestone 1)
- [x] Arm baseline timing on the KV260 (milestone 2)
- [x] Architecture proposal (milestone 3)
- [x] Accelerator + Arm integration (milestone 4)
- [x] Report (milestone 5)
- [x] Presentation slides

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
- **Course infrastructure:** EEL 4720/5721 (University of Florida): the
  Lab 4 AXI4-Lite memory-map bridge in `ip_repo/hdc_1_0/hdl/`, the
  `Board`/`Timer` classes in `sw/fpga/`, `scripts/check_bd.tcl`, and the
  KV260 cluster.
