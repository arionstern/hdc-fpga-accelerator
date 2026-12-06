# HDC Accelerator Interface Spec

Interface and timing contract for the RTL in `rtl/`. The testbenches in `tb/`
check the design against this document. Source: Lathan's design notes
(2026-11-27) and the RTL itself.

## Parameters (`rtl/hdc_pkg.sv`)

| Name         | Value | Meaning                                         |
|--------------|-------|-------------------------------------------------|
| `D`          | 8192  | hypervector bits                                |
| `W`          | 512   | bits per chunk                                  |
| `CHUNKS`     | 16    | chunks per hypervector (`D / W`)                |
| `CLASSES`    | 26    | classes (letters A to Z)                        |
| `FEATURES`   | 617   | ISOLET features per sample                      |
| `LEVELS`     | 10    | quantization levels (0 to 9)                    |
| `MAJORITY`   | 309   | bundled bit is 1 when at least 309 of 617 votes |
| `POP_W`      | 10    | chunk distance width (0 to 512)                 |
| `DISTANCE_W` | 14    | full distance width (0 to 8192)                 |
| `CLASS_W`    | 5     | class index width                               |

## Top level: `hdc_top`

| Port           | Dir | Width | Meaning                                            |
|----------------|-----|-------|----------------------------------------------------|
| `clk`, `rst`   | in  | 1     | clock, synchronous active-high reset               |
| `go`           | in  | 1     | start one sample (**one-cycle pulse**)             |
| `load_en`      | in  | 1     | write `load_data` into the memory picked by `load_sel` |
| `load_sel`     | in  | 2     | which memory to write (see load port table below)             |
| `load_addr`    | in  | 14    | write address                                      |
| `load_data`    | in  | 512   | write data                                         |
| `busy`         | out | 1     | a sample is in progress                            |
| `done`         | out | 1     | result ready; held until the next `go`             |
| `class_out`    | out | 5     | predicted class; held until the next `go`          |
| `distance_out` | out | 14    | Hamming distance of the winning class              |
| `cycle_count`  | out | 32    | cycles from `go` to `done` for the last sample     |

### Load port (`load_sel`)

| `load_sel` | Memory                              | Depth          | Address           | Data                 |
|------------|-------------------------------------|----------------|-------------------|----------------------|
| 0          | feature buffer (level indices)      | 617            | `f`               | `load_data[3:0]` = level of feature `f` |
| 1          | Item Memory (`im.txt`)              | 617 × 16       | `{f, c}` = `f*16 + c` | chunk `c` of feature ID vector `f` |
| 2          | Continuous Item Memory (`cim.txt`)  | 10 × 16        | `{q, c}` = `q*16 + c` | chunk `c` of level vector `q` |
| 3          | Associative Memory (`am.txt`)       | 26 × 16        | `{k, c}` = `k*16 + c` | chunk `c` of class vector `k` |

All memories have a **1-cycle read latency** and are not cleared by reset.

### Chunk and bit mapping

- Read each line of a model file with `$readmemh` into `logic [8191:0] v`.
- Chunk `c` is `v[c*512 +: 512]`, written to address `{index, c}`.
- `$readmemh` puts the first hex character at the MSB, so **chunk 0 is the
  last 128 hex characters** of a line and chunk 15 is the first 128.
- `load_data[0]` is `v[c*512]`. With the dump's bit order (dimension `d` at
  bit `8191 - d`), bit 0 of chunk 0 is dimension 8191.
- Every operation is bitwise, so the mapping only has to be the same for all
  three memories. Any consistent mapping gives the same predicted class.

## Usage protocol

1. Assert `rst`, then release it.
2. Load the three model memories **once**: Item (`load_sel` 1), Continuous
   Item (2), Associative (3).
3. For each sample:
   1. Write the 617 level indices into the feature buffer (`load_sel` 0).
   2. Pulse `go` for one cycle.
   3. Wait for `done`.
   4. Read `class_out` and `distance_out`.

**Rules**

- `go` is a one-cycle pulse. A sample starts on `go` in IDLE or DONE, so
  holding `go` high restarts a new sample right after DONE.
- **Never load any memory while `busy` is 1.** The controller re-reads all
  617 features on each of the 16 chunk passes, so writing during a sample
  corrupts it. Load only before the first `go` or while in DONE.

## Software memory map (`user_app`)

`user_app` connects the lab's memory-map bus to `hdc_top`. All addresses are
**18-bit word addresses** (no byte offsets), and data is 32 bits.

| Address              | Name        | Access | Meaning |
|----------------------|-------------|--------|---------|
| `0x00000` + f        | FEATURE[f]  | W      | level index of feature f (f = 0..616) in bits [3:0]; written straight into the feature buffer |
| `0x00400` + w        | PACKED[w]   | W      | levels of features 8w..8w+7 (w = 0..77), 4 bits each, lowest nibble first: `level[8w+i]` in bits `[4*i +: 4]`. Unpacked into the feature buffer at one level per cycle (8 cycles). Word 77 carries only feature 616 |
| `0x01000` + j        | STAGE[j]    | W      | 32-bit lane j (j = 0..15) of the 512-bit staging word: bits `[32*j +: 32]` |
| `0x02000`            | LOAD_SEL    | W      | memory to load: 1 = Item (ID), 2 = Continuous Item (level), 3 = Associative (class) |
| `0x02001`            | LOAD_ADDR   | W      | starting word address `{index, c}` for the next commit |
| `0x02002`            | LOAD_COMMIT | W      | write the staging word to `LOAD_SEL` memory at `LOAD_ADDR`, then `LOAD_ADDR += 1` |
| `0x3FFFD`            | GO          | W      | write 1 to bit 0: one-cycle `go` pulse |
| `0x3FFFE`            | CYCLE_COUNT | R      | cycles from `go` to `done` for the last sample (10,384) |
| `0x3FFFF`            | STATUS      | R      | see below |

**STATUS bits**

| Bits    | Field    | Meaning |
|---------|----------|---------|
| 0       | done     | sample finished (masked to 0 while a GO is pending or in the cycle right after GO) |
| 1       | busy     | sample in progress |
| 2       | overrun  | sticky: a PACKED write arrived before the previous word finished unpacking (should always be 0; cleared only by reset) |
| 12:8    | class    | predicted class, 0..25 |
| 29:16   | distance | Hamming distance of the winning class |

**Read latency:** 1 cycle (registered on `rd_en`, matching the lab's `memory_map`).

**Packed writes and GO:** PACKED words must be at least 8 cycles apart (one
level is unpacked per cycle). On the KV260 each AXI4-Lite write takes about
10 cycles, so back-to-back writes from software are safe; a simulation
testbench must leave the gap. A GO written while a word is still unpacking is
held and issued as soon as unpacking finishes, so software can write GO right
after the last PACKED word.

### Driver sequence

```
once, for each memory (ID = 1, level = 2, class = 3):
    write LOAD_SEL  = memory number
    write LOAD_ADDR = 0
    for each vector index i, for each chunk c = 0..15:
        for j = 0..15: write STAGE[j] = bits [c*512 + 32*j +: 32] of vector i
        write LOAD_COMMIT
    (LOAD_ADDR auto-increments, so chunks land at {i, c} in order)

per sample (packed, 78 writes):
    for w = 0..77:
        word = 0
        for i = 0..7: if 8w+i < 617: word |= level[8w+i] << (4*i)
        write PACKED[w] = word
    write GO = 1
    read STATUS until bit 0 = 1
    check STATUS bit 2 (overrun) = 0
    class = STATUS[12:8], distance = STATUS[29:16]
    (optional) read CYCLE_COUNT

per sample (unpacked, 617 writes; still supported):
    for f = 0..616: write FEATURE[f] = level index
    write GO = 1
    ...same as above
```

Loading all three model memories takes 177,622 writes (once per run). Each
sample takes 78 packed writes (or 617 unpacked), one GO write, and the STATUS
polls. Simulated through these ports with packed and unpacked samples
alternating, all 1,559 samples match the C++ model at 10,384 cycles each,
with overrun = 0.

## Processing order (`hdc_control`)

For each chunk `c` = 0 to 15:

1. **CLEAR** (1 cycle): reset the bundler counters.
2. **ENCODE** (617 cycles): one feature per cycle; bundler adds
   `Item[f] XOR ContinuousItem[level f]` for that chunk.
3. **DRAIN** (2 cycles): let the last feature through the read pipeline.
4. **CAPTURE** (1 cycle): store the finished query chunk in the hold register.
5. **CLASSIFY** (26 cycles): compare the query chunk with chunk `c` of each
   class `k` = 0 to 25 through `hamming_unit`.

`last` is set on chunk 15, class 25. Then **WAIT_RESULT** until
`distance_argmin` reports, then **DONE**.

## Timing requirements

| Item                         | Requirement                                              |
|------------------------------|----------------------------------------------------------|
| memory read                  | 1 cycle                                                  |
| `hamming_unit`               | `valid_out` exactly 3 cycles after `valid_in`            |
| `distance_argmin`            | `result_valid` visible **27** cycles after the edge that takes in `last`; held until the next `clear` |
| full sample                  | `cycle_count` = **10,384** from `go` to `done`, every sample |

**How latency is counted:** an input is taken on clock edge N; the latency is
the number of edges until the result is first visible on the output. So
`hamming_unit` is 3 (`valid_in |-> ##3 valid_out`) and `distance_argmin` is
27 (`(valid_in && last) |-> ##27 $rose(result_valid)`).

**Note on 26 vs 27:** the design notes describe `distance_argmin` as 26 cycles,
which counts the 26 search steps (one per class). The registered result
appears one edge after the last step, so measured the same way as
`hamming_unit` it is 27. Checked in simulation: 27 holds on all 2,025
testbench samples, 26 fails on every one. This is a counting convention, not a
design change, and nothing depends on the exact value: `hdc_control` waits
for `result_valid`.

## Block interfaces

### `hamming_unit`

One 512-bit chunk comparison per cycle, pipelined.

- In: `valid_in`, `sample_chunk[511:0]`, `class_chunk[511:0]`,
  `class_index_in[4:0]`, `last_in`
- Out: `valid_out`, `distance[9:0]` = `$countones(sample_chunk ^ class_chunk)`,
  `class_index_out`, `last_out` (the input tags, delayed to line up with
  `distance`)

### `distance_argmin`

Accumulates chunk distances per class, then picks the smallest total.

- In: `clear` (zero all totals, go to ACCUMULATE), `valid_in`,
  `distance_in[9:0]`, `class_index[4:0]`, `last`
- Out: `class_out[4:0]`, `distance_out[13:0]`, `result_valid`
- Search scans classes 0 to 25 with a strict less-than, so **a tie goes to
  the lowest class index** (same as the C++ model).
- `clear` in the same cycle as `valid_in` wins; that input is dropped.

### `bundler`

512 counters, one per bit of a chunk.

- In: `clear` (preload counters to 203), `valid_in`, `id_chunk[511:0]`,
  `level_chunk[511:0]`
- Out: `sample_chunk[511:0]`: bit `i` is the counter's MSB, which is 1 once
  `id_chunk[i] XOR level_chunk[i]` has been 1 for at least 309 inputs
  (203 + 309 = 512).

### `vector_memory`

Simple RAM: synchronous write when `w_en`, registered read (1-cycle latency).
Parameters `DEPTH`, `WIDTH`, `ADDR_W`, `RAM_STYLE`.

## Checks the testbenches enforce

- `hamming_unit`: distance, tags, ordering, `last_out` only with `valid_out`,
  latency of 3 by assertion (`tb/tb_hamming_unit.sv`, `tb/tb_uvm_hamming.sv`).
- `distance_argmin`: totals, minimum, tie to lowest class, `clear`, latency
  of 27 by assertion (`tb/tb_distance_argmin.sv`).
- `bundler`: majority threshold (308 vs 309 votes), `clear`, encoded chunks
  against the C++ query vector (`tb/tb_bundler.sv`).
- `hdc_top`: class and distance match the golden dump for all 1,559 samples
  with `cycle_count` = 10,384; protocol assertions (`go` is a one-cycle pulse,
  no load while `busy`, stable outputs while `done`) (`tb/tb_hdc_top.sv`).
- `user_app`: the full software path through the mmap ports (model load via
  STAGE/LOAD_SEL/LOAD_ADDR/COMMIT, then GO and STATUS polling) for all 1,559
  samples, alternating PACKED (78 writes 8 cycles apart, GO on the cycle
  after the last word, so it is deferred) and FEATURE (617 writes); checks
  class, distance, `CYCLE_COUNT` = 10,384, overrun = 0, that `done` reads 0
  right after GO (no stale result), and by assertion that nothing is
  written while `busy`; a final directed check writes two PACKED words 2
  cycles apart and expects the sticky overrun bit (`tb/tb_user_app.sv`).
