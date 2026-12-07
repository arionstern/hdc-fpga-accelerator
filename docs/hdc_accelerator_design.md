# HDC Inference Accelerator on the Kria KV260: Architecture and Interface (v1)

> This is the architecture proposal (milestone 3). Final measured results are in the README and docs/report/HDC_FPGA_Report.pdf.

Lathan Price and Arion Stern · Updated December 6, 2026

## Goal

We will accelerate inference for a binary hyperdimensional computing (HDC) classifier on ISOLET spoken-letter recognition (617 features, 26 classes) in the Kria KV260's programmable logic, measured against the open-source C++ VoiceHD implementation (Zeldax64/hdc) running on one Cortex-A53 core. Training stays in software, and all vectors stay binary.

## Algorithm

Every hypervector is D = 8192 bits. The hardware uses the same parameters and vectors as the software, so its predictions can be checked bit for bit. For each sample:

1. **Quantize** each feature to one of L = 10 levels (on the ARM).

2. **Bind:** XOR feature f's ID vector with the level vector for its value. The 617 IDs are independent random vectors; the levels form a correlated table (each level flips the next D/(L-1) bits), so nearby values share most bits. Both come from the software's saved model.

3. **Bundle:** a per-bit majority over the 617 bound vectors results in one query vector.

4. **Classify:** Hamming distance to each of 26 binary class vectors; the smallest distance is the prediction.

**Parameters and sweeps.** D and L are command-line settings of the software; we use the same values in hardware. Each will also be swept to measure its effect on accuracy, speed and resources.

| Parameter           | Default | Why this default                                                                                            | Sweep             |
|---------------------|---------|-------------------------------------------------------------------------------------------------------------|-------------------|
| D, hypervector bits | 8192    | A power of two that splits evenly into W-bit chunks; about 87% test accuracy, within about 1% of D = 10,000 | 2048-8192         |
| L, levels           | 10      | The software's default and VoiceHD's best reported setting; fits a 4-bit index                              | 4-32, in software |
| W, bits per cycle   | 512     | 8192/512=16 passes per sample; best starting tradeoff of BRAM usage and number of cycles                        | 128-2048          |

## Architecture

The ARM loads the ID, level and class vectors from the software's saved model once, then writes 617 four-bit level indices per sample; the FPGA returns one class index.

![Accelerator block diagram: ARM, memory map, and the FPGA pipeline](img/block_diagram.png)

Memories sit on the left, the compute pipeline is on the right. The highlighted ID memory holds the software's 617 ID vectors (5.1 Mb) in UltraRAM; a rotating-seed generator could replace it in a later version.

## Pipeline

The datapath handles W = 512 bits of the hypervector per cycle and one feature per cycle, so a sample takes 16 passes of 617 cycles. Version 1 processes one sample at a time with its stages run in sequence; later versions pipeline and unroll it.

- **ID memory:** the 617 ID vectors from the software, stored in UltraRAM and read 512 bits (chunk c of ID\[f\]) per cycle.

- **Level lookup and bind:** the feature's level index addresses the level BRAM; a 512-bit XOR binds it with the ID chunk.

- **Bundler:** 512 counters of 10 bits. Counters are preloaded with 203, so after 617 features, bit 9 of each counter is the majority result, with no comparators.

- **Hamming unit:** one 512-bit XOR and pipelined popcount tree, time-shared across the 26 classes (26 cycles per chunk). In v1 it runs after each pass; from v2 it overlaps the next 617-cycle pass, so one shared unit costs no throughput.

- **Accumulators and argmin:** 26 distance accumulators of 14 bits; a sequential argmin after the last chunk returns the class.

![Encode and classify pipelines with the v1 schedule](img/pipelines.png)

In the encode pipeline, the FSM issues one (f, c) pair per cycle. The feature buffer returns q_f, chunk c of ID\[f\] and of LEVEL\[q_f\] are read in parallel from UltraRAM and BRAM, a 512-bit XOR binds them, and 512 counters add the result; registers between stages let a new feature enter every cycle. After feature 616, bit 9 of each counter is latched into a 512-bit hold register, the counters are reset to 203, and the next pass begins. In the classify pipeline, one class enters per cycle: chunk c of CLASS\[k\] is XORed with the hold register, a 3-stage popcount tree counts the mismatches, and the count is added to dist\[k\]. After chunk 15, a sequential argmin writes the class and its distance to the RESULT registers. The accelerator runs at the KV260 lab design's 100 MHz PL clock. A v1 sample takes 10,384 cycles from start to done (about 104 microseconds), measured in simulation; overlapping the Hamming work with the next pass (v2) would bring this to about 9,900 cycles (99 microseconds).

## Memories

| Memory               | Contents                              | Size         | Implementation                 |
|----------------------|---------------------------------------|--------------|--------------------------------|
| Feature buffer       | 617 level indices, written per sample | 617 x 4 bits | distributed RAM                |
| Level memory         | 10 level vectors                      | 80 Kb        | 8 BRAM36, 512 bits wide        |
| Class memory         | 26 trained class vectors              | 208 Kb       | 8 BRAM36, 512 bits wide        |
| ID memory            | 617 ID vectors from the software      | 5.1 Mb       | about 24 of 64 UltraRAM blocks |
| ID generator (later) | rotating seed instead of stored IDs   | 8 Kb seed    | shift register                 |

Estimated total: about 16 of 144 BRAM36 blocks and 24 of 64 UltraRAM blocks, roughly 10k flip-flops, and 10k LUTs.

## Implementation stages and evaluation

We build in stages: v1 processes one sample at a time; v2 overlaps the Hamming unit with encoding; v3 unrolls the datapath (wider W, several features per cycle); v4 (optional) keeps several samples in flight. At each stage, and across W (128 to 2048) and D (2048 to 8192), we report speedup against the C++ baseline, resource use and accuracy. Measured software results and the expected speedup are summarized below; unrolling in v3 (wider W or several features per cycle) is the main lever to raise the speedup. End-to-end speedup, including the 78 register writes per sample, will be measured on the board.

## Software results

We ran the C++ VoiceHD implementation (Zeldax64/hdc, patched to build for ARM) on the KV260 cluster: one Cortex-A53 core, Release build, D = 8192 and L = 10. Times cover encoding and Hamming search only, averaged over all 1,559 ISOLET test samples.

| Configuration                     | Test accuracy                      | Time per sample                     | Notes                                             |
|-----------------------------------|------------------------------------|-------------------------------------|---------------------------------------------------|
| C++ baseline, no retraining       | 87.17%                             | 15.4 ms                             | the configuration the hardware implements         |
| C++ baseline, 3 retraining passes | 88.45%                             | 15.4 ms                             | only the class vectors change; no hardware impact |
| Accelerator v1 (simulated)        | 87.17% (matches all 1,559 samples) | 0.104 ms (10,384 cycles at 100 MHz) | about 147x compute speedup                        |

The same run saved the model files (`im.txt`, `cim.txt`, `am.txt`) and a golden dump of every test sample's level indices, encoded query, prediction and Hamming distance, which the verification below uses. Retraining improves accuracy at no hardware cost; the gain is smaller than the roughly 90% reported elsewhere because the library's retraining loop does not apply its final round of corrections.

## Verification

The patched C++ VoiceHD model is the golden reference. A single run at D = 8192 and L = 10 on the KV260 saves the ID, level and class vectors (`im.txt`, `cim.txt`, `am.txt`) and a dump that records, for each of the 1,559 test samples, the 617 quantized level indices, the encoded query vector, the predicted class and the winning Hamming distance. The SystemVerilog testbench in Cadence Xcelium loads the three model files into the accelerator's memories with `$readmemh`, drives each sample's level indices, and checks the predicted class and distance against the dump; comparing the encoded query as well shows whether a mismatch comes from the encoder or from the Hamming and argmin stages. Because both sides share the same model and inputs, the pass criterion is 100% bit-exact agreement on all 1,559 samples. Configurations that intentionally approximate the algorithm will instead be compared on accuracy, against a reference generated for the same parameters.

The module testbenches pass (the Hamming unit on 1,569 checks and the argmin on more than 2,000), and a first simulation of the complete v1 design in Verilator matched the C++ prediction and Hamming distance on all 1,559 test samples. Each 8,192-bit vector is read from the model files with `$readmemh` into a `logic [8191:0]` vector `v`, and chunk c (bits `v[c*512 +: 512]`) is stored at memory address `index*16 + c`; since every operation is bitwise, the same slicing is used for all three memories.

## Hardware Interface (v1)

The top-level module, `hdc_top`, exposes one load port for all four memories and a simple start/done handshake. The model memories are loaded once; each sample then writes its 617 level indices and pulses go for one cycle. Memories may only be loaded while busy is low.

| Port                    | Width  | Description                                                   |
|-------------------------|--------|---------------------------------------------------------------|
| `go` | 1      | one-cycle pulse starts a sample (from idle or done)           |
| `load_en` | 1      | write one word into the memory chosen by load_sel             |
| `load_sel` | 2      | 0 = feature buffer, 1 = ID, 2 = level, 3 = class              |
| `load_addr` | 14     | feature index f, or `index*16 + chunk` for the vector memories |
| `load_data` | 512    | one 512-bit chunk (feature buffer uses the low 4 bits)        |
| `busy`, `done` | 1 each | busy while running; done holds until the next go              |
| `class_out`, `distance_out` | 5, 14  | prediction and its Hamming distance, valid while done         |
| `cycle_count` | 32     | cycles from go to done (10,384 per sample)                    |

Fixed latencies: memory reads take 1 cycle, the Hamming unit 3 cycles, and the argmin raises its result 27 cycles after the last distance arrives (26 search steps plus the registered result; see `interface.md`).

## References

- Imani et al., VoiceHD (ICRC 2017)
- C++ VoiceHD implementation: [github.com/Zeldax64/hdc](https://github.com/Zeldax64/hdc)
- ISOLET dataset (UCI), as packaged in Imani's HD-IDHV repository
- Schmuck, Benini and Rahimi, Hardware Optimizations of Dense Binary HDC (ACM JETC 2019)
- Salamat et al., F5-HD (FPGA 2019)
