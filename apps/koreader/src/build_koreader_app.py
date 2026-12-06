"""Package KOReader for the D01200 and optionally migrate the firmware loader."""

import argparse
import gzip
from pathlib import Path
import stat
from tempfile import TemporaryDirectory

from build_main_partition_tools import sha256_value
from build_persistence_probe import write_app_package
from build_reader_probe import RELEASE_SHA256, add_koreader
from build_stock_display_probe import probe_entries
from build_system_image import add_file, build_ext3, digest, ext3_guest_files, source, write_archive


def build_package(reader, vm, package):
    script = "build-koreader-image"
    files = ext3_guest_files(vm, script, "make_koreader_ext3.sh")
    files["stage"] = stat.S_IFDIR | 0o755, b""
    checksums = []
    for name, (mode, data) in reader.items():
        if not name.startswith("koreader/"):
            continue
        name = name.removeprefix("koreader/")
        files[f"stage/{name}"] = mode, data
        if stat.S_ISREG(mode):
            checksums.append(f"{digest(data)}  {name}\n")
    add_file(files, "stage/.kindle-custom-koreader-v1", b"Kindle Touch D01200 KOReader package\n")
    add_file(files, "reader-files.sha256", "".join(checksums).encode("utf-8"))
    with TemporaryDirectory(dir=package.parent) as work:
        image = Path(work) / "koreader.ext3"
        build_ext3(vm, image, files, script, "KOReader ext3 image passed guest checks")
        write_app_package(package, "KOReader", {"koreader.ext3": image.read_bytes()})
    print(f"{package.name} SHA-256 {digest(package.read_bytes())}")


def migrate(entries, output):
    required = {"probe/persistent-storage", "probe/sleep-power.lua", "probe/reader-data/patches/2-weather.lua",
                "koreader/luajit", "koreader/reader.lua"}
    if not required <= entries.keys():
        raise ValueError("Use a verified reader archive with independent Sleep")
    for destination, filename, mode in (
        ("init", "stock_reader_init.sh", 0o755),
        ("probe/reader-package", "stock_koreader_package.sh", 0o755),
        ("probe/storage-breakdown.lua", "kindle_storage_breakdown.lua", 0o644),
    ):
        add_file(entries, destination, source(filename), mode)
    with output.open("wb") as target, gzip.GzipFile(fileobj=target, mode="wb", mtime=0) as archive:
        write_archive(entries, archive)
    print(f"{output.name} SHA-256 {digest(output.read_bytes())}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--package", type=Path, required=True)
    parser.add_argument("--vm", type=Path, required=True, help="Alpine and QEMU build environment")
    parser.add_argument("--base", type=Path, help="Reuse KOReader from a verified Kindle reader archive")
    parser.add_argument("--base-sha256", type=sha256_value)
    parser.add_argument("--koreader", type=Path, help="Build the app from an upstream Kindle ZIP")
    parser.add_argument("--koreader-sha256", type=sha256_value, default=RELEASE_SHA256)
    parser.add_argument("--output", type=Path, help="Also write a migrated firmware RAM archive")
    args = parser.parse_args()
    if bool(args.base) != bool(args.base_sha256) or (args.output and not args.base):
        parser.error("Provide --base and --base-sha256 together to read or migrate the firmware")
    if not (args.base or args.koreader):
        parser.error("Provide either a verified firmware --base or a --koreader Kindle ZIP")

    entries = {}
    if args.base:
        entries = {name: (mode, data) for name, mode, data in probe_entries(
            args.base.read_bytes(), expected_sha256=args.base_sha256,
        )}
    reader = entries
    if args.koreader:
        reader = {}
        add_koreader(reader, args.koreader, expected_sha256=args.koreader_sha256)
    if not {"koreader/luajit", "koreader/reader.lua", "koreader/git-rev"} <= reader.keys():
        parser.error("The selected source does not contain a complete KOReader program")
    build_package(reader, args.vm, args.package)
    if args.output:
        migrate(entries, args.output)


if __name__ == "__main__":
    main()
