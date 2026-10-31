#!/usr/bin/env bash
# Download the ISOLET dataset from the UCI Machine Learning Repository
# into data/isolet/ as isolet_train.csv and isolet_test.csv.
#
# Usage: ./scripts/fetch_isolet.sh
# Needs: curl (or wget), gzip, and unzip (or python3) for extraction.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/data/isolet"
ZIP_URL="https://archive.ics.uci.edu/static/public/54/isolet.zip"
# Older per-file location, used if the zip download fails.
LEGACY_URL="https://archive.ics.uci.edu/ml/machine-learning-databases/isolet"

TRAIN_Z="isolet1+2+3+4.data.Z"
TEST_Z="isolet5.data.Z"

download() {  # download <url> <dest>
  if command -v curl >/dev/null 2>&1; then
    curl -fL --retry 3 -o "$2" "$1"
  elif command -v wget >/dev/null 2>&1; then
    wget -O "$2" "$1"
  else
    echo "error: need curl or wget" >&2; exit 1
  fi
}

extract_zip() {  # extract_zip <zip> <dir>
  if command -v unzip >/dev/null 2>&1; then
    unzip -o -q "$1" -d "$2"
  elif command -v python3 >/dev/null 2>&1; then
    python3 -c 'import sys,zipfile; zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2])' "$1" "$2"
  elif command -v python >/dev/null 2>&1; then
    python -c 'import sys,zipfile; zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2])' "$1" "$2"
  else
    echo "error: need unzip or python to extract $1" >&2; exit 1
  fi
}

mkdir -p "$OUT"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

if [[ -f "$OUT/isolet_train.csv" && -f "$OUT/isolet_test.csv" ]]; then
  echo "ISOLET already present in $OUT (delete it to re-download)."
  exit 0
fi

echo "Downloading ISOLET..."
if download "$ZIP_URL" "$TMP/isolet.zip"; then
  extract_zip "$TMP/isolet.zip" "$TMP"
else
  echo "Zip download failed, trying legacy URLs..."
  download "$LEGACY_URL/$TRAIN_Z" "$TMP/$TRAIN_Z"
  download "$LEGACY_URL/$TEST_Z"  "$TMP/$TEST_Z"
fi

# Find the .Z files wherever the zip put them, then decompress (gzip reads .Z).
train_z="$(find "$TMP" -name "$TRAIN_Z" | head -1)"
test_z="$(find "$TMP" -name "$TEST_Z" | head -1)"
if [[ -z "$train_z" || -z "$test_z" ]]; then
  echo "error: could not find $TRAIN_Z / $TEST_Z in the download" >&2
  find "$TMP" -type f >&2
  exit 1
fi
gzip -dc "$train_z" > "$OUT/isolet_train.csv"
gzip -dc "$test_z"  > "$OUT/isolet_test.csv"

# Sanity check: expected row counts and 618 columns (617 features + label).
check() {  # check <file> <expected_rows>
  local rows cols
  rows="$(grep -c . "$1")"
  cols="$(head -1 "$1" | awk -F, '{print NF}')"
  echo "  $(basename "$1"): $rows rows, $cols columns"
  if [[ "$rows" != "$2" || "$cols" != "618" ]]; then
    echo "warning: expected $2 rows and 618 columns" >&2
  fi
}
echo "Saved to $OUT:"
check "$OUT/isolet_train.csv" 6238
check "$OUT/isolet_test.csv"  1559
