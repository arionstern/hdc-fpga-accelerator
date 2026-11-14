# Verification Plan

## Paragraph for the proposal

The patched C++ VoiceHD model (Zeldax64/hdc) serves as the golden reference.
A single run at D = 8192 and L = 10 on the KV260 saves the model as three hex files:
`im.txt` (617 feature ID vectors), `cim.txt` (10 level vectors), and
`am.txt` (26 class vectors). The same run writes a golden dump: for each of
the 1,559 ISOLET test samples, the 617 quantized level indices, the encoded
query vector, the predicted class, and the winning Hamming distance. The
SystemVerilog testbench loads the three model files into the accelerator's
memories with `$readmemh`, so the hardware and the C++ model use identical
vectors. It then drives each sample's level indices into the DUT and checks
the predicted class and the Hamming distance against the dump. Because
quantization happens in software and both sides share the same model, the
hardware must match the reference bit for bit: the pass criterion is 100%
agreement on all 1,559 samples, not similar accuracy. When the encoded query
is also compared, a mismatch shows whether a bug is in the encoder or in the
Hamming/argmin back end. The same files drive the Xcelium unit testbenches
and the on-board test on the KV260. If later design-space exploration
introduces intentional approximations, those configurations will be compared
on accuracy instead, against a new reference generated for the same
parameters.

## Reference files

All four come from one run on the KV260 cluster, in `sw/results/d8192/`
(`d8192_r3/` for the 3-retraining run). They were produced with
`scripts/make_job.sh`, `kv-submit ... -- -d 8192 --dump-query`, and
`scripts/split_output.sh`; see the README.

| File              | Format                                                        |
|-------------------|---------------------------------------------------------------|
| `im.txt`          | 617 lines, 2,048 hex characters each (8,192 bits)             |
| `cim.txt`         | 10 lines, same format                                         |
| `am.txt`          | 26 lines, same format                                         |
| `golden_dump.txt` | 1,559 lines: `<sample> <label> <pred> <hamming> <level_0> ... <level_616> <query_hex>` |

**Bit order:** each line is 256 32-bit words printed in order, with the most
significant bit of each word as the lowest dimension. A line read with
`$readmemh` into `logic [8191:0]` therefore puts dimension `d` at bit
`[8191 - d]`.

## Behavior the RTL must match exactly

- **Bind:** `bound_f = IM[f] XOR CIM[level_f]` for f = 0..616.
- **Bundle:** query bit = 1 when at least 309 of the 617 bound vectors have
  a 1 there (count > 617 / 2). No ties are possible, since 617 is odd.
- **Search:** Hamming distance to each of the 26 class vectors. The smallest
  wins, and **a tie goes to the lowest class index** (the C++ uses a strict
  `<` while scanning classes 0 to 25).
- **Model files:** the RTL and testbench must load `im.txt` and `cim.txt`,
  not regenerate them. The C++ fills random vectors with unseeded `rand()`,
  which on Linux leaves the top bit of every 32-bit word at 0 (true for all
  of `im.txt`). Level vectors 1–9 in `cim.txt` are made by flipping bit
  ranges of level 0, so those words can have the top bit set. Either way,
  they are not standard random vectors.

## Checks

1. **Per sample:** predicted class == `pred` and Hamming distance ==
   `hamming` from the dump.
2. **Encoder (debug):** encoded query == `query_hex`, compared chunk by chunk
   so a mismatch points to the failing chunk.
3. **End of run:** 1,559 of 1,559 samples match, and the accuracy the
   testbench computes from `label` equals the accuracy in `run.log`.
4. **Directed tests:** forced ties between classes (lowest index must win),
   all features at level 0, all at level 9, and back-to-back samples with
   no idle cycles.
5. **Assertions (SVA):** valid/ready handshake rules, no new sample accepted
   while busy, and exactly one result per sample.
