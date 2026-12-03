#!/usr/bin/env python3
"""Pack the model files and golden dump into one binary blob and append it
to the FPGA driver, so kv-submit can send everything as one executable.

kv-submit only sends the program and the bitstream to the board, so the
driver (sw/fpga/main.cpp) reads its data from the end of its own file
(/proc/self/exe), the same trick as sw/launcher/launcher.c.

Usage (on the headnode, after `make` in sw/fpga):
    python3 scripts/make_fpga_job.py sw/fpga/hdc_fpga sw/fpga/hdc_fpga_job
    kv-submit -s sw/fpga/hdc_fpga_job -b sw/fpga/hdc.bin

Blob layout (all integers little-endian uint32 unless noted):

    header   "HDCDATA1" (8 bytes), then 8 x u32:
             n_samples, features (617), chunks (16), lanes (16 words per chunk),
             n_item (617), n_level (10), n_class (26), reserved (0)
    model    for each memory in order Item, Continuous Item, Associative:
               for each vector i, for each chunk c = 0..15:
                 16 x u32 lanes, lane j = bits [c*512 + 32*j +: 32] of vector i
             (exactly what the driver writes to STAGE[0..15] before LOAD_COMMIT)
    samples  for each dump line: label, pred, hamming (3 x u32),
             then 617 level bytes (u8), then 3 zero bytes (pad to 4)

    trailer  u64 blob length, then "HDCBLOB1" (8 bytes): the last 16 bytes
             of the job file, so the driver can find the blob's start.

Bit order matches $readmemh and docs/interface.md: the first hex character of
a line is the top of the 8192-bit vector, chunk c is v[c*512 +: 512].
"""
import os
import struct
import sys

D, W, LANE = 8192, 512, 32
CHUNKS, LANES = D // W, W // LANE          # 16, 16
FEATURES, LEVELS, CLASSES = 617, 10, 26
MAGIC_HEADER, MAGIC_TRAILER = b"HDCDATA1", b"HDCBLOB1"


def read_vectors(path, count):
    """Read `count` hex lines of D bits each as Python integers."""
    with open(path) as f:
        lines = [ln.strip() for ln in f if ln.strip()]
    if len(lines) != count:
        sys.exit(f"error: {path}: expected {count} lines, found {len(lines)}")
    for n, ln in enumerate(lines):
        if len(ln) != D // 4:
            sys.exit(f"error: {path} line {n + 1}: expected {D // 4} hex chars, found {len(ln)}")
    return [int(ln, 16) for ln in lines]


def pack_vectors(vectors):
    """Chunk-by-chunk, lane-by-lane u32 words for STAGE writes."""
    mask = (1 << LANE) - 1
    out = bytearray()
    for v in vectors:
        for c in range(CHUNKS):
            for j in range(LANES):
                out += struct.pack("<I", (v >> (c * W + j * LANE)) & mask)
    return out


def pack_samples(dump_path):
    out, n = bytearray(), 0
    with open(dump_path) as f:
        for line_no, line in enumerate(f, 1):
            fields = line.split()
            if not fields:
                continue
            # sample label pred hamming level_0..level_616 [query_hex]
            if len(fields) < 4 + FEATURES:
                sys.exit(f"error: {dump_path} line {line_no}: too few fields")
            label, pred, hamming = (int(x) for x in fields[1:4])
            levels = [int(x) for x in fields[4:4 + FEATURES]]
            if any(not 0 <= q < LEVELS for q in levels):
                sys.exit(f"error: {dump_path} line {line_no}: level out of range")
            out += struct.pack("<3I", label, pred, hamming)
            out += bytes(levels) + b"\0" * 3          # 617 + 3 = 620 bytes
            n += 1
    return out, n


def main():
    if len(sys.argv) != 3:
        sys.exit("usage: make_fpga_job.py <driver executable> <output job file>")
    driver, job = sys.argv[1], sys.argv[2]
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    res = os.path.join(root, "sw", "results", "d8192")

    item = read_vectors(os.path.join(res, "im.txt"), FEATURES)
    level = read_vectors(os.path.join(res, "cim.txt"), LEVELS)
    cls = read_vectors(os.path.join(res, "am.txt"), CLASSES)
    samples, n_samples = pack_samples(os.path.join(res, "golden_dump.txt"))

    blob = bytearray(MAGIC_HEADER)
    blob += struct.pack("<8I", n_samples, FEATURES, CHUNKS, LANES,
                        FEATURES, LEVELS, CLASSES, 0)
    blob += pack_vectors(item) + pack_vectors(level) + pack_vectors(cls)
    blob += samples

    with open(driver, "rb") as f:
        exe = f.read()
    if exe[:4] != b"\x7fELF":
        sys.exit(f"error: {driver} is not an ELF executable")
    with open(job, "wb") as f:
        f.write(exe)
        f.write(blob)
        f.write(struct.pack("<Q", len(blob)))
        f.write(MAGIC_TRAILER)
    os.chmod(job, 0o755)

    print(f"{job}: driver {len(exe)} B + data {len(blob)} B "
          f"({n_samples} samples, {FEATURES + LEVELS + CLASSES} model vectors)")


if __name__ == "__main__":
    main()
