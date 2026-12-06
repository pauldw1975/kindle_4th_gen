"""Build a RAM-only Kindle Touch reader and weather test with two sample books."""

import argparse
import gzip
import hashlib
from io import BytesIO
from pathlib import Path, PurePosixPath
import stat
from zipfile import ZIP_DEFLATED, ZIP_STORED, ZipFile

from build_stock_display_probe import cpio_entry, probe_entries
from build_wifi_probe import factory_entries
from source_files import source


RELEASE_SHA256 = "1fa9cc2784ffa42eaa309445d4e81661f825614c9c32349554fed6e4c8757a1d"
FACTORY_FILES = {
    "lib/modules/2.6.31-rt11-lab126/kernel/drivers/input/touchscreen/zforce.ko",
    "lib/libgcc_s.so.1", "lib/libm.so.6", "lib/libm-2.12.1.so",
    "lib/libpthread.so.0", "lib/libpthread-2.12.1.so", "lib/librt.so.1", "lib/librt-2.12.1.so",
    "usr/lib/liblipc.so", "usr/lib/libdbus-1.so.3", "usr/lib/libdbus-1.so.3.4.0",
    "usr/lib/libgthread-2.0.so.0", "usr/lib/libgthread-2.0.so.0.2918.0",
    "usr/lib/libglib-2.0.so.0", "usr/lib/libglib-2.0.so.0.2918.0",
}
READER_DIRS = {"common", "data", "ffi", "fonts", "frontend", "jit", "libs", "plugins", "resources"}
READER_FILES = {"COPYING", "datastorage.lua", "defaults.lua", "fbink", "git-rev", "koreader.sh", "luajit", "reader.lua", "setupkoenv.lua"}


def add_file(entries, name, data, permissions=0o644, kind=stat.S_IFREG):
    for directory in reversed(PurePosixPath(name).parents):
        if directory != PurePosixPath("."):
            entries.setdefault(str(directory), (stat.S_IFDIR | 0o755, b""))
    entries[name] = kind | permissions, data


def add_koreader(entries, release, expected_sha256=RELEASE_SHA256):
    with release.open("rb") as binary:
        digest = hashlib.file_digest(binary, "sha256").hexdigest()
    if digest != expected_sha256:
        raise ValueError("The KOReader release does not match the verified Kindle build")
    with ZipFile(release) as bundle:
        for item in bundle.infolist():
            parts = PurePosixPath(item.filename).parts
            if len(parts) < 2 or parts[0] != "koreader" or item.is_dir() or ".." in parts:
                continue
            if len(parts) == 2:
                if parts[1] not in READER_FILES:
                    continue
            elif parts[1] not in READER_DIRS or parts[-1] == "NotoSansCJKsc-Regular.otf":
                continue
            mode = item.external_attr >> 16
            data = bundle.read(item)
            if item.filename == "koreader/frontend/device/kindle/device.lua":
                # The RAM boot provides evdev devices without LIPC services.
                fake_events = b'    self.input:open("fake_events")\n'
                if data.count(fake_events) != 1:
                    raise ValueError("The Kindle backend's synthetic input setup has changed")
                data = data.replace(fake_events, b"")
            if stat.S_ISLNK(mode):
                add_file(entries, item.filename, data, 0o777, stat.S_IFLNK)
            else:
                add_file(entries, item.filename, data, 0o755 if mode & 0o111 else 0o644)


def sample_epub():
    stream = BytesIO()
    with ZipFile(stream, "w", ZIP_DEFLATED) as epub:
        epub.writestr("mimetype", "application/epub+zip", compress_type=ZIP_STORED)
        epub.writestr("META-INF/container.xml", """<?xml version="1.0"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles><rootfile full-path="book.opf" media-type="application/oebps-package+xml"/></rootfiles>
</container>""")
        epub.writestr("book.opf", """<?xml version="1.0"?>
<package xmlns="http://www.idpf.org/2007/opf" unique-identifier="book-id" version="2.0">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:identifier id="book-id">urn:kindle-touch:epub-test</dc:identifier>
    <dc:title>EPUB Demo</dc:title><dc:language>en</dc:language>
  </metadata>
  <manifest><item id="p1" href="p1.xhtml" media-type="application/xhtml+xml"/>
    <item id="p2" href="p2.xhtml" media-type="application/xhtml+xml"/>
    <item id="toc" href="toc.ncx" media-type="application/x-dtbncx+xml"/></manifest>
  <spine toc="toc"><itemref idref="p1"/><itemref idref="p2"/></spine>
</package>""")
        epub.writestr("toc.ncx", """<?xml version="1.0"?>
<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">
  <head><meta name="dtb:uid" content="urn:kindle-touch:epub-test"/></head>
  <docTitle><text>EPUB Demo</text></docTitle>
  <navMap>
    <navPoint id="p1" playOrder="1"><navLabel><text>Page 1</text></navLabel><content src="p1.xhtml"/></navPoint>
    <navPoint id="p2" playOrder="2"><navLabel><text>Page 2</text></navLabel><content src="p2.xhtml"/></navPoint>
  </navMap>
</ncx>""")
        for number in (1, 2):
            epub.writestr(f"p{number}.xhtml", f"""<?xml version="1.0"?>
<html xmlns="http://www.w3.org/1999/xhtml"><head><title>EPUB Page {number}</title></head>
  <body><h1>EPUB Page {number}</h1>
    <p>This short book checks the Kindle Touch reader. Press Home to see the forecast,
       then press Home again to return here.</p></body>
</html>""")
    return stream.getvalue()


def sample_pdf():
    from reportlab.pdfgen.canvas import Canvas

    stream = BytesIO()
    pdf = Canvas(stream, pagesize=(450, 600), invariant=1, pageCompression=1)
    pdf.setTitle("PDF Demo")
    for number in (1, 2):
        pdf.setFont("Helvetica-Bold", 30)
        pdf.drawString(35, 530, f"PDF Page {number}")
        pdf.setFont("Helvetica", 18)
        pdf.drawString(35, 475, "Press Home to check the forecast.")
        pdf.drawString(35, 445, "Press Home again to return here.")
        pdf.showPage()
    pdf.save()
    return stream.getvalue()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base", type=Path, required=True)
    parser.add_argument("--base-sha256", required=True)
    parser.add_argument("--reference", type=Path, required=True)
    parser.add_argument("--koreader", type=Path, required=True)
    parser.add_argument("--weather", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()

    entries = {name: (mode, data) for name, mode, data in probe_entries(
        args.base.read_bytes(), expected_sha256=args.base_sha256,
    )}
    if not {"init", "probe/display-init", "probe/wifi.conf", "sbin/hotplug"} <= entries.keys():
        parser.error("The base archive must provide the working Wi-Fi boot with its firmware helper.")

    entries.update(factory_entries(args.reference, FACTORY_FILES))
    module = "lib/modules/2.6.31-rt11-lab126/kernel/drivers/input/touchscreen/zforce.ko"
    entries["lib/modules/zforce.ko"] = entries.pop(module)
    entries["probe/wifi-reader-init"] = entries["init"]
    add_file(entries, "init", source("stock_reader_init.sh"), 0o755)
    add_file(entries, "bin/sh", b"/probe/bin/busybox", 0o777, stat.S_IFLNK)
    for directory in ("tmp", "var", "var/tmp", "mnt", "mnt/us", "probe/applets"):
        entries.setdefault(directory, (stat.S_IFDIR | 0o755, b""))

    add_koreader(entries, args.koreader)
    patch = source("reader_weather_patch.lua")
    add_file(entries, "probe/reader-data/patches/2-weather.lua", patch)
    add_file(entries, "probe/reader-data/settings.reader.lua", b'return { home_dir = "/books", language = "en" }\n')
    add_file(entries, "probe/weather.png", args.weather.read_bytes())
    add_file(entries, "books/EPUB Demo.epub", sample_epub())
    add_file(entries, "books/PDF Demo.pdf", sample_pdf())
    entries["TRAILER!!!"] = 0, b""

    with args.output.open("wb") as output, gzip.GzipFile(fileobj=output, mode="wb", mtime=0) as archive:
        for index, (name, (mode, data)) in enumerate(entries.items(), 1):
            archive.write(cpio_entry(name, index, mode, data))
    with args.output.open("rb") as output:
        digest = hashlib.file_digest(output, "sha256").hexdigest()
    print(f"{args.output.name} ({args.output.stat().st_size:,} bytes, SHA-256 {digest})")


if __name__ == "__main__":
    main()
