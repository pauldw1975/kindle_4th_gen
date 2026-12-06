"""Create a Kindle Touch weather display test archive and its preview PNG."""

import argparse
import gzip
from pathlib import Path
import stat
import struct


def draw_forecast(
    destination=None,
    *,
    subtitle="Sample forecast",
    temperature="52°",
    conditions="Partly cloudy",
    high_low="High 56°   Low 42°",
    days=(
        ("Today", "56°", "42°", "10%"),
        ("Tomorrow", "58°", "44°", "25%"),
        ("Wednesday", "51°", "39°", "60%"),
    ),
    footer="Kindle Touch display test",
):
    from PIL import Image, ImageDraw, ImageFont

    image = Image.new("L", (600, 800), 255)
    canvas = ImageDraw.Draw(image)

    def label(x, y, text, size, bold=False, anchor="lt", max_width=None):
        family = "arialbd.ttf" if bold else "arial.ttf"
        font = ImageFont.truetype(family, size)
        if max_width is not None and font.getlength(text) > max_width:
            font = ImageFont.truetype(family, int(size * max_width / font.getlength(text)))
        canvas.text((x, y), text, font=font, fill=0, anchor=anchor)

    label(38, 41, "Weather", 48, bold=True)
    label(38, 105, subtitle, 24, max_width=524)
    canvas.line((38, 148, 562, 148), fill=0, width=3)
    label(32, 190, temperature, 143, bold=True, max_width=245)
    label(293, 225, conditions, 33, bold=True, max_width=269)
    label(293, 277, high_low, 24, max_width=269)

    canvas.line((38, 376, 562, 376), fill=0, width=3)
    for heading, x in (("Day", 38), ("High", 356), ("Low", 453), ("Rain", 562)):
        label(x, 400, heading, 23, bold=True, anchor="lt" if x == 38 else "rt")
    for index, (day, high, low, rain) in enumerate(days):
        top = 461 + index * 68
        canvas.line((38, top - 14, 562, top - 14), fill=0)
        label(38, top, day, 27)
        for value, x in ((high, 356), (low, 453), (rain, 562)):
            label(x, top, value, 27, anchor="rt")

    label(38, 740, footer, 22, max_width=524)
    if destination is not None:
        image.save(destination)
    return image


def static_arm_binary(path):
    data = path.read_bytes()
    if data[:6] != b"\x7fELF\x01\x01" or struct.unpack_from("<H", data, 18)[0] != 40:
        raise ValueError(f"{path} is not a 32-bit little-endian ARM ELF executable")
    program_offset = struct.unpack_from("<I", data, 28)[0]
    header_size, header_count = struct.unpack_from("<HH", data, 42)
    for n in range(header_count):
        if struct.unpack_from("<I", data, program_offset + n * header_size)[0] == 3:
            raise ValueError(f"{path} requires a dynamic loader")
    return data


def cpio_entry(name, number, mode, data=b"", device=(0, 0)):
    encoded_name = name.encode("ascii") + b"\0"
    values = (number, mode, 0, 0, 1, 0, len(data), 0, 0, *device, len(encoded_name), 0)
    header = ("070701" + "".join(f"{value:08x}" for value in values)).encode("ascii")
    padded_header = header + encoded_name
    return padded_header + b"\0" * (-len(padded_header) % 4) + data + b"\0" * (-len(data) % 4)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--busybox", type=Path, required=True)
    parser.add_argument("--fbink", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()

    busybox = static_arm_binary(args.busybox)
    fbink = static_arm_binary(args.fbink)
    init = Path(__file__).with_name("forecast-init.sh").read_text(encoding="utf-8").encode("utf-8")
    args.output.mkdir(parents=True, exist_ok=True)
    preview = args.output / "sample-forecast.png"
    draw_forecast(preview)
    entries = [
        (name, stat.S_IFDIR | 0o755, b"", (0, 0))
        for name in ("bin", "dev", "proc", "sys", "run", "stock", "forecast", "forecast/bin")
    ]
    entries.extend([
        ("dev/console", stat.S_IFCHR | 0o600, b"", (5, 1)),
        ("forecast/bin/busybox", stat.S_IFREG | 0o755, busybox, (0, 0)),
        ("bin/forecast-fbink", stat.S_IFREG | 0o755, fbink, (0, 0)),
        ("forecast-init", stat.S_IFREG | 0o755, init, (0, 0)),
        ("forecast/sample.png", stat.S_IFREG | 0o644, preview.read_bytes(), (0, 0)),
        ("TRAILER!!!", 0, b"", (0, 0)),
    ])
    archive = b"".join(cpio_entry(name, index, mode, data, device)
                       for index, (name, mode, data, device) in enumerate(entries, 1))
    output = args.output / "forecast.cpio.gz"
    output.write_bytes(gzip.compress(archive, mtime=0))
    print(f"{output} ({output.stat().st_size:,} bytes)")


if __name__ == "__main__":
    main()
