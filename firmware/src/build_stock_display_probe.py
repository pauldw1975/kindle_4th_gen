"""Add a display test and a USB-readable report to the verified stock probe."""

import argparse
import gzip
import hashlib
from pathlib import Path
import stat
import struct

from build_initramfs import cpio_entry, static_arm_binary


PROBE_SHA256 = "fb6eaf3cb5a6b848ebf46e11ad61ddc390a5d1a3da8ebab4666173f90b3352d2"
SECTOR_SIZE = 512
REPORT_FIRST_CLUSTER = 3
REPORT_CLUSTERS = 8


def probe_entries(compressed, *, expected_sha256=PROBE_SHA256):
    if hashlib.sha256(compressed).hexdigest() != expected_sha256:
        raise ValueError("The base RAM archive does not match its expected SHA-256")

    archive = gzip.decompress(compressed)
    offset = 0
    while True:
        header = archive[offset:offset + 110]
        mode = int(header[14:22], 16)
        size = int(header[54:62], 16)
        name_size = int(header[94:102], 16)
        name = archive[offset + 110:offset + 109 + name_size].decode("ascii")
        if name == "TRAILER!!!":
            return
        start = (offset + 110 + name_size + 3) & ~3
        yield name, mode, archive[start:start + size]
        offset = (start + size + 3) & ~3


def reserve_report(disk):
    # The validated probe uses two six-sector FAT12 copies, a four-sector
    # root directory, and one sector per cluster. The marker occupies cluster 2.
    disk = bytearray(disk)
    for fat_offset in (SECTOR_SIZE, 7 * SECTOR_SIZE):
        for i in range(REPORT_CLUSTERS):
            cluster = REPORT_FIRST_CLUSTER + i
            successor = 0xFFF if i == REPORT_CLUSTERS - 1 else cluster + 1
            position = fat_offset + cluster * 3 // 2
            shift = 4 if cluster % 2 else 0
            previous = struct.unpack_from("<H", disk, position)[0]
            updated = (previous & ~(0xFFF << shift)) | (successor << shift)
            struct.pack_into("<H", disk, position, updated)

    record = 13 * SECTOR_SIZE + 64
    disk[record:record + 12] = b"DISPLAY TXT\x20"
    struct.pack_into("<HI", disk, record + 26, REPORT_FIRST_CLUSTER, REPORT_CLUSTERS * SECTOR_SIZE)
    start = 18 * SECTOR_SIZE
    message = b"The display test has not reported a result.\n"
    disk[start:start + REPORT_CLUSTERS * SECTOR_SIZE] = message.ljust(REPORT_CLUSTERS * SECTOR_SIZE)
    return bytes(disk)


def main():
    from PIL import Image

    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--probe", type=Path, required=True)
    parser.add_argument("--renderer", type=Path, required=True)
    parser.add_argument("--sample", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()

    entries = {name: (mode, data) for name, mode, data in probe_entries(args.probe.read_bytes())}
    entries["init"] = (
        stat.S_IFREG | 0o755,
        Path(__file__).with_name("stock_display_init.sh").read_text(encoding="utf-8").encode("utf-8"),
    )
    mode, disk = entries["probe/signal.fat"]
    entries["probe/signal.fat"] = mode, reserve_report(disk)
    entries["probe/bin/draw-forecast"] = stat.S_IFREG | 0o755, static_arm_binary(args.renderer)
    with Image.open(args.sample) as sample:
        if sample.size != (600, 800):
            raise ValueError("The stock display test expects a 600 × 800 forecast image")
        entries["probe/sample.gray"] = stat.S_IFREG | 0o644, sample.convert("L").tobytes()
    entries["TRAILER!!!"] = 0, b""
    archive = b"".join(
        cpio_entry(name, number, mode, data)
        for number, (name, (mode, data)) in enumerate(entries.items(), 1)
    )
    output = gzip.compress(archive, mtime=0)
    args.output.write_bytes(output)
    print(f"{args.output} ({len(output):,} bytes, SHA-256 {hashlib.sha256(output).hexdigest()})")


if __name__ == "__main__":
    main()
