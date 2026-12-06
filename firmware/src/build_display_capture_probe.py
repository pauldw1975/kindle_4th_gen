"""Add read-only USB slots for framebuffer captures to a verified reader image."""

import argparse
import gzip
import hashlib
from pathlib import Path
import struct

from build_reader_probe import add_file
from build_stock_display_probe import REPORT_CLUSTERS, REPORT_FIRST_CLUSTER, cpio_entry, probe_entries


SCREENSHOTS = ("WXNATIVE", "WXLUA", "KONATIVE", "KOLUA")
SECTOR = 512
SLOT_SIZE = 192 * 1024


def reserve_captures(image):
    disk = bytearray(image)
    geometry = struct.unpack_from("<HBHBHHBH", disk, 11)
    if geometry != (SECTOR, 1, 1, 2, 64, 2048, 0xF8, 6):
        raise ValueError("Expected the verified 1 MiB probe FAT12 geometry")
    root = 13 * SECTOR
    if disk[root + 64:root + 75] != b"DISPLAY TXT" or disk[root + 96] != 0:
        raise ValueError("Expected the probe and report directory records")
    clusters = SLOT_SIZE // SECTOR
    first = REPORT_FIRST_CLUSTER + REPORT_CLUSTERS
    offsets = {}
    for index, name in enumerate(SCREENSHOTS):
        for fat in (SECTOR, 7 * SECTOR):
            for cluster in range(first, first + clusters):
                position = fat + cluster * 3 // 2
                shift = 4 if cluster % 2 else 0
                current = struct.unpack_from("<H", disk, position)[0]
                if current & (0xFFF << shift):
                    raise ValueError("A capture would overlap an existing file")
                successor = 0xFFF if cluster == first + clusters - 1 else cluster + 1
                struct.pack_into("<H", disk, position, current | (successor << shift))
        record = root + (3 + index) * 32
        disk[record:record + 12] = (name.ljust(8) + "PNG").encode("ascii") + b"\x01"
        struct.pack_into("<HI", disk, record + 26, first, SLOT_SIZE)
        offsets[name] = (17 + first - 2) * SECTOR
        first += clusters
    if max(offsets.values()) + SLOT_SIZE > len(disk):
        raise ValueError("Captures exceed the USB probe image")
    return disk, offsets


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base", type=Path, required=True)
    parser.add_argument("--base-sha256", required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    entries = {name: (mode, data) for name, mode, data in probe_entries(
        args.base.read_bytes(), expected_sha256=args.base_sha256,
    )}
    mode, original = entries["probe/signal.fat"]
    disk, offsets = reserve_captures(original)
    entries["probe/signal.fat"] = mode, bytes(disk)
    mapping = "".join(f'    {name} = {offset},\n' for name, offset in offsets.items())
    add_file(entries, "probe/display-capture-layout.lua",
             f"return {{\n    capacity = {SLOT_SIZE},\n{mapping}}}\n".encode("ascii"))
    patch = Path(__file__).with_name("stock_display_capture.lua").read_bytes()
    add_file(entries, "probe/reader-data/patches/2-display-capture.lua", patch)
    entries["TRAILER!!!"] = 0, b""
    with args.output.open("wb") as output, gzip.GzipFile(fileobj=output, mode="wb", mtime=0) as archive:
        for index, (name, (mode, data)) in enumerate(entries.items(), 1):
            archive.write(cpio_entry(name, index, mode, data))
    with args.output.open("rb") as output:
        digest = hashlib.file_digest(output, "sha256").hexdigest()
    print(f"{args.output.name} ({args.output.stat().st_size:,} bytes, SHA-256 {digest})")


if __name__ == "__main__":
    main()
