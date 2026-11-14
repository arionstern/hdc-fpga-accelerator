#!/usr/bin/env bash
# Build voicehd_job: one AArch64 executable for kv-submit that carries
# voicehd and the ISOLET dataset (see sw/launcher/launcher.c).
#
# Run on the headnode, from anywhere in the repo, after building voicehd:
#   ./scripts/make_job.sh            # writes ./voicehd_job at the repo root
#   ./scripts/make_job.sh my_job     # or a different output name
#
# Needs: $CC from the AMD SDK (already set on the headnode) and python3.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${1:-$ROOT/voicehd_job}"
VOICEHD="$ROOT/sw/hdc/build/voicehd"
DATA="$ROOT/sw/hdc/dataset/voicehd"
BUILD="$ROOT/sw/launcher/build"

[[ -x "$VOICEHD" ]] || { echo "error: $VOICEHD not found; build voicehd first" >&2; exit 1; }
[[ -n "${CC:-}" ]]  || { echo "error: \$CC is not set (AMD SDK environment)" >&2; exit 1; }
for f in train_data train_labels test_data test_labels; do
  [[ -f "$DATA/$f.txt" ]] || { echo "error: missing $DATA/$f.txt" >&2; exit 1; }
done

echo "== Compiling launcher"
mkdir -p "$BUILD"
# $CC is unquoted on purpose: it holds the compiler plus the SDK's flags.
$CC -O2 -Wall -o "$BUILD/launcher" "$ROOT/sw/launcher/launcher.c"

echo "== Bundling voicehd + dataset"
python3 - "$BUILD/launcher" "$OUT" "$VOICEHD" \
  "$DATA/train_data.txt" "$DATA/train_labels.txt" \
  "$DATA/test_data.txt"  "$DATA/test_labels.txt" <<'EOF'
import os, shutil, struct, sys

launcher, out, *files = sys.argv[1:]
with open(out, "wb") as o:
    with open(launcher, "rb") as f:
        shutil.copyfileobj(f, o)
    start = o.tell()
    for path in files:
        name = os.path.basename(path).encode()
        mode = os.stat(path).st_mode & 0o777
        if name == b"voicehd":
            mode = 0o755                     # must stay executable on the board
        size = os.path.getsize(path)
        o.write(struct.pack("<I", len(name)) + name)
        o.write(struct.pack("<IQ", mode, size))
        with open(path, "rb") as f:
            shutil.copyfileobj(f, o)
        print(f"  {name.decode()}: {size} bytes")
    o.write(struct.pack("<I", 0))           # end of entries
    payload_len = o.tell() - start
    o.write(struct.pack("<Q", payload_len))  # trailer: payload size
    o.write(b"HDCJOB01")                     # trailer: magic
EOF
chmod +x "$OUT"

echo "== Done: $OUT ($(du -h "$OUT" | cut -f1))"
echo "Submit with, e.g.:"
echo "  kv-submit -s $OUT -b <any .bin> -- -d 8192 --dump-query > run_output.txt"
