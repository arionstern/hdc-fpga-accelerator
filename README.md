# HDC Accelerator on Zynq-7020

FPGA accelerator for binary hyperdimensional computing (HDC) classification
on the ISOLET dataset, integrated with the Zedboard's ARM Cortex-A9.

- **Algorithm:** binary ID-level encoding, Hamming-distance inference
- **Dataset:** ISOLET (617 features, 26 classes)
- **Scope:** inference on the FPGA; quantization and training in C on the ARM
- **Languages and tools:** SystemVerilog, Xcelium (unit verification with DPI-C),
  Vivado (integration and synthesis)

## Layout

| Folder     | Contents                                         |
|------------|--------------------------------------------------|
| `rtl/`     | SystemVerilog design                             |
| `tb/`      | Testbenches, SVA assertions, coverage            |
| `c_ref/`   | C reference model (golden model + ARM baseline)  |
| `sw/`      | ARM driver and benchmark code                    |
| `scripts/` | Dataset fetch, regression, synthesis sweeps      |
| `docs/`    | Proposal, diagrams, report                       |
| `data/`    | Downloaded datasets (not committed)              |

## Getting the dataset

```bash
./scripts/fetch_isolet.sh
```

This downloads ISOLET from the UCI Machine Learning Repository into
`data/isolet/`:

- `isolet_train.csv`: 6238 samples (isolet1+2+3+4)
- `isolet_test.csv`: 1559 samples (isolet5)

Each row has 617 comma-separated features in [-1, 1], followed by the
class label 1–26 (written like `1.`).

## Status

- [ ] C reference model (milestone 1)
- [ ] ARM baseline timing (milestone 2)
- [ ] Architecture proposal (milestone 3)
- [ ] Accelerator + ARM integration (milestone 4)
- [ ] Report (milestone 5)
