#!/usr/bin/env bash
# Run a unit testbench in Cadence Xcelium.
#
# Usage (from the repo root, on a machine with xrun):
#   ./tb/run.sh hamming_unit          # runs tb/tb_hamming_unit.sv
#   ./tb/run.sh hamming_unit -gui     # same, with the waveform GUI
#
# hdc_pkg.sv is compiled first because the RTL and testbenches import it.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
NAME="${1:?usage: tb/run.sh <block name> [extra xrun options]}"
shift

mkdir -p "$ROOT/tb/work"
cd "$ROOT/tb/work"

xrun -sv -timescale 1ns/1ps -access +rwc \
  "$ROOT/rtl/hdc_pkg.sv" \
  "$ROOT/rtl/$NAME.sv" \
  "$ROOT/tb/tb_$NAME.sv" \
  -top "tb_$NAME" \
  "$@"
