#!/usr/bin/env bash
# Split the saved output of a voicehd_job run back into separate files.
#
# Usage (headnode):
#   ./scripts/split_output.sh run_output.txt [out_dir]
# out_dir defaults to sw/results/d8192.
#
# Lines between "===FILE name===" and "===END name===" go to out_dir/name.
# Everything else (job status, accuracy, timing) goes to out_dir/run.log.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
IN="${1:?usage: split_output.sh run_output.txt [out_dir]}"
OUTDIR="${2:-$ROOT/sw/results/d8192}"
mkdir -p "$OUTDIR"
: > "$OUTDIR/run.log"

awk -v dir="$OUTDIR" '
  { sub(/\r$/, "") }                                  # tolerate CRLF
  /^===FILE .*===$/ { name = substr($0, 9, length($0) - 11)
                      out = dir "/" name; printf "" > out; next }
  /^===END .*===$/  { close(out); out = ""; next }
  out != ""         { print > out; next }
                    { print >> (dir "/run.log") }
' "$IN"

echo "Wrote to $OUTDIR:"
for f in im.txt cim.txt am.txt golden_dump.txt run.log; do
  if [[ -f "$OUTDIR/$f" ]]; then
    printf "  %-16s %6s lines\n" "$f" "$(wc -l < "$OUTDIR/$f")"
  else
    printf "  %-16s MISSING\n" "$f"
  fi
done
echo "Expected: im.txt 617, cim.txt 10, am.txt 26, golden_dump.txt 1559"
echo
grep -E "Accuracy:|Inference time:|launcher: voicehd exited|===EXIT|MISSING" "$OUTDIR/run.log" || true
