"""Build an independent Sleep ZIP and optionally migrate a verified Kindle reader archive."""

import argparse
import gzip
from pathlib import Path
import struct
from zipfile import BadZipFile, ZipFile

from build_persistence_probe import write_app_package
from build_sleep_probe import HEIGHT, WIDTH, sleep_scene_png, splash_files
from build_stock_display_probe import probe_entries
from build_system_image import add_file, digest, source, write_archive


OPACITIES = (0, 25, 50, 75, 100)
FRAMES = tuple(f"sleep-scene-{opacity}.png" for opacity in OPACITIES)
IMAGES = ("splash.png", *FRAMES)
PNG_HEADER = b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR" + struct.pack(">II", WIDTH, HEIGHT)


def migrate(entries, files, output):
    for destination, filename, mode in (
        ("init", "stock_reader_init.sh", 0o755),
        ("probe/persistent-storage", "stock_persistent_storage.sh", 0o755),
        ("probe/home-menu.lua", "kindle_home_menu.lua", 0o644),
        ("probe/reader-data/patches/2-weather.lua", "reader_weather_patch.lua", 0o644),
        ("probe/sleep-power.lua", "kindle_sleep_power.lua", 0o644),
        ("probe/storage-breakdown.lua", "kindle_storage_breakdown.lua", 0o644),
    ):
        add_file(entries, destination, source(filename), mode)
    for name, data in files.items():
        add_file(entries, f"probe/{name}", data)
    with output.open("wb") as target, gzip.GzipFile(fileobj=target, mode="wb", mtime=0) as archive:
        write_archive(entries, archive)
    print(f"{output.name} SHA-256 {digest(output.read_bytes())}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--package", type=Path, required=True)
    assets = parser.add_mutually_exclusive_group()
    assets.add_argument("--assets-from", type=Path, help="Reuse the artwork in an existing Sleep ZIP")
    assets.add_argument("--artwork", type=Path, help="Generate Sleep frames from new artwork")
    parser.add_argument("--background", type=Path, help="Background image for --artwork")
    parser.add_argument("--base", type=Path, help="Verified reader archive with independent Wi-Fi")
    parser.add_argument("--base-sha256")
    parser.add_argument("--output", type=Path, help="Also write a migrated reader archive")
    args = parser.parse_args()
    migration = (args.output, args.base, args.base_sha256)
    if any(migration) and not all(migration):
        parser.error("Firmware migration needs --base, --base-sha256, and --output together")
    if bool(args.artwork) != bool(args.background):
        parser.error("--artwork and --background must be supplied together")
    if not any((args.artwork, args.assets_from, args.base)):
        parser.error("Supply --assets-from, --artwork with --background, or a verified firmware base")

    entries = {}
    if args.base:
        entries = {name: (mode, data) for name, mode, data in probe_entries(
            args.base.read_bytes(), expected_sha256=args.base_sha256,
        )}
        required = {"probe/sleep-ui.lua", "probe/wifi-app.lua", "probe/wifi-reader-init",
                    "probe/persistent-storage", *(f"probe/{name}" for name in IMAGES)}
        if not required <= entries.keys():
            parser.error("Use a verified base with the Sleep animation and independent Wi-Fi")

    if args.artwork:
        _, splash = splash_files(args.artwork)
        images = {"splash.png": splash}
        for name, opacity in zip(FRAMES, OPACITIES):
            images[name] = sleep_scene_png(args.background, args.artwork, opacity)
    elif args.assets_from:
        try:
            with ZipFile(args.assets_from) as package:
                images = {name: package.read(f"KindleCustom/Sleep/{name}") for name in IMAGES}
        except (BadZipFile, OSError, KeyError, ValueError) as exc:
            parser.error(f"Could not read the Sleep artwork from the ZIP: {exc}")
    else:
        images = {name: entries[f"probe/{name}"][1] for name in IMAGES}
    for name, data in images.items():
        if not data.startswith(PNG_HEADER):
            parser.error(f"{name} must be a {WIDTH} × {HEIGHT} PNG")

    files = {"sleep-ui.lua": source("kindle_sleep.lua"), "home-sleep.svg": source("home-sleep.svg"), **images}
    if args.output:
        migrate(entries, files, args.output)
    write_app_package(args.package, "Sleep", files)
    print(f"{args.package.name} SHA-256 {digest(args.package.read_bytes())}")


if __name__ == "__main__":
    main()
