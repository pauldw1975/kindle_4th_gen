"""Add a startup splash and Home → Sleep to the verified D01200 reader archive."""

import argparse
from source_files import source as read_source
import gzip
import hashlib
from pathlib import Path
import subprocess

from build_reader_probe import add_file
from build_stock_display_probe import cpio_entry, probe_entries


WIDTH, HEIGHT = 600, 800


def splash_files(source):
    dimensions = f"{WIDTH}x{HEIGHT}"
    # Retain the supplied artwork's proportions and composite its transparency on white.
    layout = (
        "[1:v]format=rgba,scale=520:720:force_original_aspect_ratio=decrease[art];"
        f"[0:v][art]overlay=(W-w)/2:(H-h)/2:shortest=1,format=gray"
    )
    pixels = subprocess.check_output([
        "ffmpeg", "-v", "error", "-nostdin", "-f", "lavfi", "-i", f"color=white:s={dimensions}",
        "-i", str(source), "-filter_complex", layout, "-frames:v", "1",
        "-c:v", "rawvideo", "-threads:v", "1", "-f", "rawvideo", "pipe:1",
    ])
    if len(pixels) != WIDTH * HEIGHT:
        raise ValueError("The backend needs exactly one full grayscale frame")
    image = subprocess.check_output([
        "ffmpeg", "-v", "error", "-f", "rawvideo", "-pixel_format", "gray", "-video_size", dimensions,
        "-i", "pipe:0", "-frames:v", "1", "-c:v", "png", "-f", "image2pipe", "pipe:1",
    ], input=pixels)
    return pixels, image


def sleep_scene_png(background, artwork, opacity):
    canvas = (
        f"scale={WIDTH}:{HEIGHT}:force_original_aspect_ratio=increase,"
        f"crop={WIDTH}:{HEIGHT},setsar=1"
    )
    command = ["ffmpeg", "-v", "error", "-nostdin", "-i", str(background)]
    if opacity:
        # Match the mockup's 67%-tall artwork, positioned 17% down the screen.
        composed = (
            f"[0:v]{canvas}[background];"
            "[1:v]format=rgba,scale=351:536:force_original_aspect_ratio=decrease,"
            f"format=rgba,colorchannelmixer=aa={opacity / 100}[tardis];"
            "[background][tardis]overlay=(W-w)/2:136:shortest=1,format=gray"
        )
        command += ["-i", str(artwork), "-filter_complex", composed]
    else:
        command += ["-vf", f"{canvas},format=gray"]
    return subprocess.check_output(command + [
        "-frames:v", "1", "-c:v", "png", "-threads:v", "1", "-f", "image2pipe", "pipe:1",
    ])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base", type=Path, required=True)
    parser.add_argument("--base-sha256", required=True)
    parser.add_argument("--splash", type=Path, required=True)
    parser.add_argument("--background", type=Path, help="Build the Sleep animation on a verified release with Sleep already installed.")
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--test", action="store_true", help="Include the timed wake fallback and wake report")
    args = parser.parse_args()

    entries = {
        name: (mode, data) for name, mode, data in probe_entries(
            args.base.read_bytes(), expected_sha256=args.base_sha256,
        )
    }
    if not {"probe/sample.gray", "probe/persistent-storage", "probe/home-menu.lua",
            "probe/reader-data/patches/2-weather.lua"} <= entries.keys():
        parser.error("Expected the verified persistent KOReader and WRAL archive")

    if args.background:
        if not {"probe/sleep-ui.lua", "probe/splash.png"} <= entries.keys():
            parser.error("The background option needs a verified release that already has Sleep.")
        for opacity in (0, 25, 50, 75, 100):
            image = sleep_scene_png(args.background, args.splash, opacity)
            add_file(entries, f"probe/sleep-scene-{opacity}.png", image)
    else:
        pixels, image = splash_files(args.splash)
        add_file(entries, "probe/sample.gray", pixels)
        add_file(entries, "probe/splash.png", image)
        for destination, source, permissions in (
            ("probe/display-init", "stock_display_init.sh", 0o755),
            ("probe/home-menu.lua", "kindle_home_menu.lua", 0o644),
            ("probe/home-weather.svg", "home-weather.svg", 0o644),
            ("probe/home-sleep.svg", "home-sleep.svg", 0o644),
            ("probe/wifi-menu.lua", "kindle_wifi_menu.lua", 0o644),
            ("probe/reader-data/patches/2-weather.lua", "reader_weather_patch.lua", 0o644),
        ):
            add_file(entries, destination, read_source(source), permissions)
    add_file(entries, "probe/sleep-ui.lua", read_source("kindle_sleep.lua"))
    add_file(entries, "probe/sleep-power.lua", read_source("kindle_sleep_power.lua"))
    if args.test:
        add_file(entries, "probe/sleep-test", b"1\n")
    entries["TRAILER!!!"] = 0, b""
    with args.output.open("wb") as out, gzip.GzipFile(fileobj=out, mode="wb", mtime=0) as compressed:
        for index, (name, (mode, data)) in enumerate(entries.items(), 1):
            compressed.write(cpio_entry(name, index, mode, data))
    print(f"{args.output} ({args.output.stat().st_size:,} bytes, SHA-256 "
          f"{hashlib.sha256(args.output.read_bytes()).hexdigest()})")


if __name__ == "__main__":
    main()
