"""Build the standalone Clock ZIP and optionally migrate the current Kindle system base."""

import argparse
import gzip
from pathlib import Path

from build_persistence_probe import write_app_package
from build_stock_display_probe import probe_entries
from build_system_image import add_file, digest, source, write_archive


CLOCK_FILES = {
    "clock-ui.lua": "kindle_clock.lua",
    "clock-faces.lua": "kindle_clock_faces.lua",
    "home-clock.svg": "home-clock.svg",
}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--package", type=Path, required=True, help="Output Clock ZIP for the USB library")
    parser.add_argument("--base", type=Path, help="Verified reader archive with standalone Weather")
    parser.add_argument("--base-sha256")
    parser.add_argument("--output", type=Path, help="Also write a migrated reader archive for the system image builder")
    args = parser.parse_args()
    if any((args.output, args.base, args.base_sha256)) and not all((args.output, args.base, args.base_sha256)):
        parser.error("Firmware migration needs --base, --base-sha256, and --output together")

    files = {name: source(filename) for name, filename in CLOCK_FILES.items()}
    if args.output:
        entries = {name: (mode, data) for name, mode, data in probe_entries(
            args.base.read_bytes(), expected_sha256=args.base_sha256,
        )}
        required = {"probe/weather-app/weather-worker.sh", "probe/network-clock", "probe/clock-zone.lua",
                    "probe/clock-zones", "probe/system-status.lua", "etc/localtime"}
        if not required <= entries.keys():
            parser.error("Use a verified base with standalone Weather and the shared system clock")
        for destination, filename, mode in (
            ("init", "stock_reader_init.sh", 0o755),
            ("probe/persistent-storage", "stock_persistent_storage.sh", 0o755),
            ("probe/clock-zone.lua", "kindle_clock_zone.lua", 0o644),
            ("probe/home-menu.lua", "kindle_home_menu.lua", 0o644),
            ("probe/reader-data/patches/2-weather.lua", "reader_weather_patch.lua", 0o644),
        ):
            add_file(entries, destination, source(filename), mode)
        for name, data in files.items():
            add_file(entries, f"probe/{name}", data)

        with args.output.open("wb") as output, gzip.GzipFile(fileobj=output, mode="wb", mtime=0) as archive:
            write_archive(entries, archive)
        print(f"{args.output.name} SHA-256 {digest(args.output.read_bytes())}")

    write_app_package(args.package, "Clock", files)
    print(f"{args.package.name} SHA-256 {digest(args.package.read_bytes())}")


if __name__ == "__main__":
    main()
