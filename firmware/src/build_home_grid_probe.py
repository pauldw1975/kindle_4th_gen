"""Add the Home launcher, Clock, and System Status to a verified Kindle Touch reader archive."""

import argparse
import gzip
from pathlib import Path
import stat

from build_clock_zones import add_clock_zones
from build_reader_probe import add_file
from build_stock_display_probe import probe_entries
from build_system_image import digest, source, write_archive


FILES = {
    "probe/home-menu.lua": "kindle_home_menu.lua",
    "probe/home-weather.svg": "home-weather.svg",
    "probe/home-sleep.svg": "home-sleep.svg",
    "probe/home-clock.svg": "home-clock.svg",
    "probe/home-system-status.svg": "home-system-status.svg",
    "probe/clock-ui.lua": "kindle_clock.lua",
    "probe/clock-faces.lua": "kindle_clock_faces.lua",
    "probe/clock-zone.lua": "kindle_clock_zone.lua",
    "probe/sleep-ui.lua": "kindle_sleep.lua",
    "probe/system-status.lua": "kindle_system_status.lua",
    "probe/storage-breakdown.lua": "kindle_storage_breakdown.lua",
    "probe/wifi-control.lua": "kindle_wifi.lua",
    "probe/wifi-menu.lua": "kindle_wifi_menu.lua",
    "probe/wral-api.lua": "wral_api.lua",
    "probe/reader-data/patches/2-weather.lua": "reader_weather_patch.lua",
}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base", type=Path, required=True)
    parser.add_argument("--base-sha256", required=True)
    parser.add_argument("--tzdata", type=Path, required=True, help="The verified tzdata 2026.6 wheel from PyPI.")
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()

    entries = {
        name: (mode, data)
        for name, mode, data in probe_entries(args.base.read_bytes(), expected_sha256=args.base_sha256)
    }
    required = {
        "probe/home-menu.lua", "probe/wifi-menu.lua", "probe/sleep-ui.lua", "probe/splash.png",
        "probe/reader-data/patches/2-weather.lua", "koreader/reader.lua",
    }
    if not required <= entries.keys():
        parser.error("The base must contain the verified KOReader, WRAL, Wi-Fi, and Sleep release.")

    for destination, name in FILES.items():
        add_file(entries, destination, source(name))
    add_clock_zones(entries, args.tzdata)
    add_file(entries, "etc/localtime", b"/probe/reader-data/clock-localtime", 0o777, stat.S_IFLNK)
    for destination, name in {
        "init": "stock_reader_init.sh",
        "probe/clock-rtc": "stock_clock_rtc.sh",
        "probe/direct-weather": "stock_direct_wral.sh",
        "probe/wifi-dhcp": "stock_direct_dhcp.sh",
    }.items():
        add_file(entries, destination, source(name), 0o755)

    with args.output.open("wb") as handle, gzip.GzipFile(fileobj=handle, mode="wb", mtime=0) as archive:
        write_archive(entries, archive)
    print(f"{args.output.name} (SHA-256 {digest(args.output.read_bytes())})")


if __name__ == "__main__":
    main()
