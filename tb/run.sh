#!/usr/bin/env bash
# Run a testbench in Cadence Xcelium, with functional and code coverage.
#
# Usage (on a machine with xrun, from anywhere in the repo):
#   ./tb/run.sh hamming_unit          # runs tb/tb_hamming_unit.sv
#   ./tb/run.sh distance_argmin
#   ./tb/run.sh hdc_top               # full system against the golden dump
#   ./tb/run.sh hdc_top -gui          # extra options are passed to xrun
#
# - Compiles every file in rtl/ (hdc_pkg.sv first, because the others
#   import it). Unused modules are harmless, so one command fits every tb.
# - Runs from the repo root, because tb_hdc_top opens sw/results/... by a
#   path relative to it. Xcelium's output goes to tb/work/<name>/.
# - +define+COVERAGE turns on the covergroups and cover properties.
# - -coverage all adds code coverage (lines, branches, FSM states, toggles).
#   View it with:  imc -load tb/work/<name>/cov_work/scope/<name>
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
NAME="${1:?usage: tb/run.sh <block name> [extra xrun options]}"
shift

cd "$ROOT"
OUT="tb/work/$NAME"
mkdir -p "$OUT"

# hdc_pkg.sv first, then the rest of rtl/
RTL=(rtl/hdc_pkg.sv)
for f in rtl/*.sv; do
  [[ "$f" == rtl/hdc_pkg.sv ]] || RTL+=("$f")
done

xrun -sv -timescale 1ns/1ps -access +rwc \
  -xmlibdirname "$OUT/xcelium.d" \
  -l "$OUT/xrun.log" \
  +define+COVERAGE \
  -coverage all -covoverwrite \
  -covworkdir "$OUT/cov_work" -covtest "$NAME" \
  "${RTL[@]}" \
  "tb/tb_$NAME.sv" \
  -top "tb_$NAME" \
  "$@"
