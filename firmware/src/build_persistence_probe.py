"""Add persistent storage and a separately updatable Weather app to a verified RAM build."""

import argparse
import gzip
import hashlib
from pathlib import Path
from zipfile import ZIP_DEFLATED, ZipFile

from build_reader_probe import add_file
from build_stock_display_probe import cpio_entry, probe_entries
from source_files import source as read_source


WEATHER_FILES = {
    "fetch-wral.lua": "fetch_wral.lua",
    "wral-api.lua": "wral_api.lua",
    "wral-location.lua": "wral_location.lua",
    "wral-weather-ui.lua": "wral_weather_ui.lua",
}


def write_app_package(output, app, sources):
    directory = f"KindleCustom/{app}"
    manifest = "".join(f"{hashlib.sha256(data).hexdigest()}  {name}\n" for name, data in sources.items())
    with ZipFile(output, "w", compression=ZIP_DEFLATED) as package:
        for name, data in sources.items():
            package.writestr(f"{directory}/{name}", data)
        package.writestr(f"{directory}/SHA256SUMS", manifest)


def write_weather_package(output, sources):
    write_app_package(output, "Weather", sources)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base", type=Path, required=True)
    parser.add_argument("--base-sha256", required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--weather-package", type=Path, help="Also produce a Weather update ZIP for the USB library.")
    args = parser.parse_args()
    entries = {name: (mode, data) for name, mode, data in probe_entries(
        args.base.read_bytes(), expected_sha256=args.base_sha256,
    )}
    if not {"probe/stage-panel-waveform", "probe/reader-data/settings.reader.lua", "probe/wifi.conf"} <= entries.keys():
        parser.error("Expected the tested reader and factory waveform image")
    if b"psk=" in entries["probe/wifi.conf"][1]:
        parser.error("Start with an image without a saved Wi-Fi profile")

    for destination, source, permissions in (
        ("init", "stock_reader_init.sh", 0o755),
        ("probe/display-init", "stock_display_init.sh", 0o755),
        ("probe/direct-weather", "stock_direct_wral.sh", 0o755),
        ("probe/kindle-https.lua", "kindle_https.lua", 0o644),
        ("probe/persistent-storage", "stock_persistent_storage.sh", 0o755),
        ("probe/wifi-reader-init", "stock_wifi_init.sh", 0o755),
        ("probe/wifi-control.lua", "kindle_wifi.lua", 0o644),
        ("probe/reader-data/patches/2-weather.lua", "reader_weather_patch.lua", 0o644),
    ):
        add_file(entries, destination, read_source(source), permissions)

    settings = "probe/reader-data/settings.reader.lua"
    mode, data = entries[settings]
    if data.count(b'    home_dir = "/books",') != 1:
        parser.error("Expected the sample library setting in the base image")
    entries[settings] = mode, data.replace(
        b'    home_dir = "/books",',
        b'    home_dir = os.getenv("KINDLE_BOOK_DIR") or "/books",\n    document_metadata_folder = "dir",',
    )

    sources = {name: read_source(filename) for name, filename in WEATHER_FILES.items()}
    for name, data in sources.items():
        add_file(entries, f"probe/{name}", data)
    if args.weather_package:
        # Older firmware only accepts these four files. Embed the HTTPS helper in the API module.
        https = read_source("kindle_https.lua")
        api = sources["wral-api.lua"]
        legacy_api = b"local https = (function()\n" + https + b"end)()\nreturn (function(...)\n" + api + b"end)(https)\n"
        write_weather_package(args.weather_package, {**sources, "wral-api.lua": legacy_api})

    entries["TRAILER!!!"] = 0, b""
    with args.output.open("wb") as output, gzip.GzipFile(fileobj=output, mode="wb", mtime=0) as archive:
        for index, (name, (mode, data)) in enumerate(entries.items(), 1):
            archive.write(cpio_entry(name, index, mode, data))
    with args.output.open("rb") as output:
        digest = hashlib.file_digest(output, "sha256").hexdigest()
    print(f"{args.output.name} ({args.output.stat().st_size:,} bytes, SHA-256 {digest})")


if __name__ == "__main__":
    main()
