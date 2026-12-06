"""Build the System Status ZIP and optionally migrate a verified reader archive."""

import argparse
import gzip
from pathlib import Path

from build_persistence_probe import write_app_package
from build_stock_display_probe import probe_entries
from build_system_image import add_file, digest, source, write_archive


SYSTEM_STATUS_FILES = {
    "system-status.lua": "kindle_system_status.lua",
    "storage-breakdown.lua": "kindle_storage_breakdown.lua",
    "home-system-status.svg": "home-system-status.svg",
}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--package", type=Path, required=True, help="Output System Status ZIP for the USB library")
    parser.add_argument("--base", type=Path, help="Verified reader archive with independent Clock and Weather")
    parser.add_argument("--base-sha256")
    parser.add_argument("--output", type=Path, help="Also write a migrated reader archive for the system image builder")
    args = parser.parse_args()
    if any((args.output, args.base, args.base_sha256)) and not all((args.output, args.base, args.base_sha256)):
        parser.error("Firmware migration needs --base, --base-sha256, and --output together")

    files = {name: source(filename) for name, filename in SYSTEM_STATUS_FILES.items()}
    if args.output:
        entries = {name: (mode, data) for name, mode, data in probe_entries(
            args.base.read_bytes(), expected_sha256=args.base_sha256,
        )}
        required = {"probe/weather-app/weather-worker.sh", "probe/clock-ui.lua", "probe/clock-zone.lua",
                    "probe/network-clock", "probe/system-status.lua", "probe/persistent-storage"}
        if not required <= entries.keys() or b"stage_clock_update()" not in entries["probe/persistent-storage"][1]:
            parser.error("Use a verified base with independently updatable Clock and Weather")
        for destination, filename, mode in (
            ("init", "stock_reader_init.sh", 0o755),
            ("probe/persistent-storage", "stock_persistent_storage.sh", 0o755),
            ("probe/home-menu.lua", "kindle_home_menu.lua", 0o644),
            ("probe/reader-data/patches/2-weather.lua", "reader_weather_patch.lua", 0o644),
        ):
            add_file(entries, destination, source(filename), mode)
        for name, data in files.items():
            add_file(entries, f"probe/{name}", data)

        with args.output.open("wb") as output, gzip.GzipFile(fileobj=output, mode="wb", mtime=0) as archive:
            write_archive(entries, archive)
        print(f"{args.output.name} SHA-256 {digest(args.output.read_bytes())}")

    write_app_package(args.package, "SystemStatus", files)
    print(f"{args.package.name} SHA-256 {digest(args.package.read_bytes())}")


if __name__ == "__main__":
    main()
