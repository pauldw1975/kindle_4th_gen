"""Build an independent Kindle Weather package and optionally migrate a system base."""

import argparse
import gzip
from pathlib import Path
import stat

from build_persistence_probe import WEATHER_FILES, write_weather_package
from build_stock_display_probe import probe_entries
from build_system_image import add_file, digest, source, write_archive


APP_DIR = "probe/weather-app"


def read_asset(entries, name):
    bundled = f"{APP_DIR}/{name}"
    return entries[bundled if bundled in entries else f"probe/{name}"][1]


def migrate(entries, package_files):
    # Keep all hardware files and validated app components from the current system base.
    for destination, filename, mode in (
        ("init", "stock_reader_init.sh", 0o755),
        ("probe/network-clock", "stock_network_clock.sh", 0o755),
        ("probe/persistent-storage", "stock_persistent_storage.sh", 0o755),
        ("probe/wifi-reader-init", "stock_wifi_init.sh", 0o755),
        ("probe/wifi-control.lua", "kindle_wifi.lua", 0o644),
        ("probe/clock-ui.lua", "kindle_clock.lua", 0o644),
        ("probe/clock-zone.lua", "kindle_clock_zone.lua", 0o644),
        ("probe/home-menu.lua", "kindle_home_menu.lua", 0o644),
        ("probe/reader-data/patches/2-weather.lua", "reader_weather_patch.lua", 0o644),
    ):
        add_file(entries, destination, source(filename), mode)

    if "probe/network-cacert.pem" not in entries:
        add_file(entries, "probe/network-cacert.pem", read_asset(entries, "wral-cacert.pem"))

    entries.pop("probe/direct-weather", None)
    for name, data in package_files.items():
        entries.pop(f"probe/{name}", None)
        add_file(entries, f"{APP_DIR}/{name}", data)
    add_file(entries, "probe/kindle-https.lua", source("kindle_https.lua"))
    # Weather ZIPs from before the migration refer to these two absolute paths.
    for name in ("wral-cacert.pem", "wral-cities.tsv"):
        add_file(entries, f"probe/{name}", f"weather-app/{name}".encode(), 0o777, stat.S_IFLNK)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base", type=Path, help="Verified recent reader archive for the initial migration")
    parser.add_argument("--base-sha256")
    parser.add_argument("--package", type=Path, required=True, help="Output Weather ZIP for the USB library")
    parser.add_argument("--output", type=Path, help="Also write a migrated reader archive for the system image builder")
    parser.add_argument("--ca", type=Path, help="Replace the Weather TLS trust bundle with this PEM file")
    parser.add_argument("--cities", type=Path, help="Replace the Weather city index with this TSV file")
    args = parser.parse_args()

    if bool(args.base) != bool(args.base_sha256):
        parser.error("Provide --base and --base-sha256 together")
    if not args.base and (args.output or not (args.ca and args.cities)):
        parser.error("Firmware migration needs a verified --base. App-only builds can use --ca and --cities instead")
    entries = {}
    if args.base:
        entries = {name: (mode, data) for name, mode, data in probe_entries(
            args.base.read_bytes(), expected_sha256=args.base_sha256,
        )}
    cities = args.cities.read_bytes() if args.cities else read_asset(entries, "wral-cities.tsv")
    ca = args.ca.read_bytes() if args.ca else read_asset(entries, "wral-cacert.pem")
    if not cities or b"-----BEGIN CERTIFICATE-----" not in ca:
        parser.error("Expected a nonempty city index and a PEM trust bundle")

    package_files = {name: source(filename) for name, filename in WEATHER_FILES.items()}
    package_files.update({
        "weather-worker.sh": source("weather_worker.sh"),
        "kindle-https.lua": source("kindle_https.lua"),
        "wral-cacert.pem": ca,
        "wral-cities.tsv": cities,
        "home-weather.svg": source("home-weather.svg"),
    })
    if args.output:
        required = {
            "probe/persistent-storage", "probe/clock-zone.lua", "probe/system-status.lua",
            "probe/sleep-ui.lua", "probe/wifi-control.lua",
        }
        if not required <= entries.keys():
            parser.error("Use a verified system base with the current Home apps")
        migrate(entries, package_files)
        with args.output.open("wb") as output, gzip.GzipFile(fileobj=output, mode="wb", mtime=0) as archive:
            write_archive(entries, archive)
        print(f"{args.output.name} SHA-256 {digest(args.output.read_bytes())}")

    write_weather_package(args.package, package_files)
    print(f"{args.package.name} SHA-256 {digest(args.package.read_bytes())}")


if __name__ == "__main__":
    main()
