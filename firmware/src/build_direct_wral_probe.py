"""Prepare the KOReader RAM image for direct HTTPS weather from WRAL."""

import argparse
from source_files import source as read_source
import csv
from datetime import datetime, timezone
import gzip
import hashlib
import io
from pathlib import Path
import re
import unicodedata
from zipfile import ZipFile

from build_reader_probe import add_file
from build_stock_display_probe import cpio_entry, probe_entries
from build_wifi_probe import factory_entries


DNS_FILES = {
    "lib/libnss_dns.so.2", "lib/libnss_dns-2.12.1.so",
    "lib/libnss_files.so.2", "lib/libnss_files-2.12.1.so",
    "lib/libresolv.so.2", "lib/libresolv-2.12.1.so",
}
WIFI_CONTROL_FILES = {"usr/bin/wpa_cli"}

PLACE_SUFFIX = re.compile(
    r" (?:city and borough|city|town|CDP|borough|village|municipality|corporation|comunidad|zona urbana)$"
)

KEYBOARD = "koreader/frontend/ui/widget/virtualkeyboard.lua"


def patch_reader_file(entries, filename, substitutions):
    mode, data = entries[filename]
    source = data.decode("utf-8")
    for original, replacement in substitutions:
        if source.count(original) != 1:
            raise ValueError(f"The reader archive does not contain the expected code in {filename}")
        source = source.replace(original, replacement)
    entries[filename] = mode, source.encode("utf-8")


def customize_keyboard(entries):
    patch_reader_file(entries, KEYBOARD, (
        (
            'local label_font_size = G_reader_settings:readSetting("keyboard_key_font_size", DEFAULT_LABEL_SIZE)',
            'local label_font_size = self.keyboard.key_font_size\n'
            '        or G_reader_settings:readSetting("keyboard_key_font_size", DEFAULT_LABEL_SIZE)',
        ),
        (
            'self.bold = G_reader_settings:isTrue("keyboard_key_bold")',
            'self.bold = self.keyboard.bold_key_labels or G_reader_settings:isTrue("keyboard_key_bold")',
        ),
        (
            'self.face = Font:getFace("infont", label_font_size)',
            'self.face = Font:getFace(self.keyboard.key_font_face or "infont", label_font_size)',
        ),
        (
            'if self.alt_label then\n        local OverlapGroup',
            'if self.alt_label and not self.keyboard.hide_alternate_labels then\n        local OverlapGroup',
        ),
        (
            'background = G_reader_settings:nilOrTrue("keyboard_key_border") and Blitbuffer.COLOR_LIGHT_GRAY or Blitbuffer.COLOR_WHITE,\n'
            '        radius = 0,\n        padding = self.padding,',
            'background = self.key_separator_color or (G_reader_settings:nilOrTrue("keyboard_key_border")\n'
            '            and Blitbuffer.COLOR_LIGHT_GRAY or Blitbuffer.COLOR_WHITE),\n'
            '        radius = 0,\n        padding = self.padding,',
        ),
        (
            'logger.dbg("add char", key)\n    self.inputbox:addChars(key)',
            'if self.inputbox.text_type ~= "password" then logger.dbg("add char", key) end\n'
            '    self.inputbox:addChars(key)',
        ),
    ))


def customize_menu_fonts(entries):
    bold_roles = (
        "cfont", "ffont", "smallffont", "infofont", "smallinfofont", "x_smallinfofont", "xx_smallinfofont",
    )
    sizes = {
        "ffont": (20, 22),
        "smallffont": (15, 18),
        "smallinfofont": (22, 24),
        "x_smallinfofont": (20, 22),
        "xx_smallinfofont": (18, 20),
    }
    patch_reader_file(entries, "koreader/frontend/ui/font.lua", (
        *((f'        {role} = "NotoSans-Regular.ttf",', f'        {role} = "NotoSans-Bold.ttf",')
          for role in bold_roles),
        *((f"        {role} = {previous},", f"        {role} = {size},")
          for role, (previous, size) in sizes.items()),
    ))
    patch_reader_file(entries, "koreader/frontend/ui/widget/configdialog.lua", (
        ("local default_name_font_size = 20", "local default_name_font_size = 22"),
        ("local default_item_font_size = 16", "local default_item_font_size = 18"),
    ))


def city_index(gazetteer):
    with ZipFile(gazetteer) as archive:
        entry, = (name for name in archive.namelist() if name.endswith(".txt"))
        with archive.open(entry) as source:
            rows = csv.DictReader(io.TextIOWrapper(source, encoding="utf-8-sig"), delimiter="|")
            places = set()
            for row in rows:
                official = row["NAME"]
                name = PLACE_SUFFIX.sub("", official)
                state = row["USPS"]
                lat, lon = row["INTPTLAT"].strip(), row["INTPTLONG"].strip()
                if not (-90 <= float(lat) <= 90 and -180 <= float(lon) <= 180):
                    raise ValueError(f"Invalid Gazetteer coordinates for {official}")
                for label in {official, name}:
                    folded = unicodedata.normalize("NFKC", label.casefold())
                    key = " ".join(folded.translate(str.maketrans("", "", ".'")).split())
                    unaccented = "".join(char for char in unicodedata.normalize("NFKD", key)
                                         if not unicodedata.combining(char))
                    for candidate in {key, unaccented}:
                        places.add((candidate, state, name, lat, lon))
    if not {"Dunn", "New York", "Springfield", "Boston"} <= {place[2] for place in places}:
        raise ValueError("Expected the national Census Places Gazetteer")
    return "".join("\t".join(place) + "\n" for place in sorted(places)).encode("utf-8")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base", type=Path, required=True)
    parser.add_argument("--base-sha256", required=True)
    parser.add_argument("--reference", type=Path, required=True)
    parser.add_argument("--profile", type=Path, help="Saved WPA2 profile. Omit to join Wi-Fi on the Kindle.")
    parser.add_argument("--stock-panel-waveform", action="store_true",
                        help="Test the Kindle's cached panel waveform using a read-only copy in RAM.")
    parser.add_argument("--ca", type=Path, required=True)
    parser.add_argument("--gazetteer", type=Path, required=True, help="National Census Places Gazetteer ZIP")
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()

    profile = b"ctrl_interface=/probe/wpa_ctrl\nap_scan=2\n"
    if args.profile is not None:
        profile = args.profile.read_bytes()
        if not re.search(rb"(?m)^\s*ssid=(?:[0-9a-f]{2}){1,32}$", profile) or not re.search(rb"(?m)^\s*psk=[0-9a-f]{64}$", profile):
            parser.error("The local Wi-Fi prompt must supply an encoded WPA2 profile")
    ca = args.ca.read_bytes()
    if b"-----BEGIN CERTIFICATE-----" not in ca:
        parser.error("Expected a PEM trust bundle")

    entries = {name: (mode, data) for name, mode, data in probe_entries(
        args.base.read_bytes(), expected_sha256=args.base_sha256,
    )}
    if not {"koreader/reader.lua", "books/EPUB Demo.epub", "books/PDF Demo.pdf", "probe/wifi-reader-init"} <= entries.keys():
        parser.error("The base archive must contain the Kindle reader test")

    customize_keyboard(entries)
    customize_menu_fonts(entries)
    entries.update(factory_entries(args.reference, DNS_FILES | WIFI_CONTROL_FILES))
    for destination, source, permissions in (
        ("init", "stock_reader_init.sh", 0o755),
        ("probe/direct-weather", "stock_direct_wral.sh", 0o755),
        ("probe/wifi-reader-init", "stock_wifi_init.sh", 0o755),
        ("probe/wifi-dhcp", "stock_direct_dhcp.sh", 0o755),
        ("probe/fetch-wral.lua", "fetch_wral.lua", 0o644),
        ("probe/kindle-https.lua", "kindle_https.lua", 0o644),
        ("probe/wral-api.lua", "wral_api.lua", 0o644),
        ("probe/wral-location.lua", "wral_location.lua", 0o644),
        ("probe/wral-weather-ui.lua", "wral_weather_ui.lua", 0o644),
        ("probe/home-menu.lua", "kindle_home_menu.lua", 0o644),
        ("probe/home-weather.svg", "home-weather.svg", 0o644),
        ("probe/home-sleep.svg", "home-sleep.svg", 0o644),
        ("probe/menu-input.lua", "kindle_menu_input.lua", 0o644),
        ("probe/wifi-control.lua", "kindle_wifi.lua", 0o644),
        ("probe/wifi-menu.lua", "kindle_wifi_menu.lua", 0o644),
        ("probe/reader-data/patches/2-ui-refresh.lua", "stock_ui_refresh.lua", 0o644),
        ("probe/reader-data/patches/2-weather.lua", "reader_weather_patch.lua", 0o644),
        ("probe/reader-data/settings.reader.lua", "stock_reader_settings_template.lua", 0o644),
    ):
        data = read_source(source)
        add_file(entries, destination, data, permissions)

    if args.stock_panel_waveform:
        for destination, source in (
            ("probe/display-init", "stock_display_init.sh"),
            ("probe/stage-panel-waveform", "stock_panel_waveform.sh"),
        ):
            data = read_source(source)
            add_file(entries, destination, data, 0o755)

    add_file(entries, "probe/wifi.conf", profile, 0o600)
    add_file(entries, "probe/wral-cities.tsv", city_index(args.gazetteer))
    add_file(entries, "probe/wral-cacert.pem", ca)
    add_file(entries, "etc/nsswitch.conf", b"hosts: files dns\n")
    add_file(entries, "etc/hosts", b"127.0.0.1 localhost\n")
    add_file(entries, "probe/clock-seed", datetime.now(timezone.utc).strftime("%Y-%m-%d %H:%M:%S\n").encode("ascii"))
    entries.pop("probe/weather-url", None)
    entries.pop("probe/weather.png", None)
    entries["TRAILER!!!"] = 0, b""

    with args.output.open("wb") as output, gzip.GzipFile(fileobj=output, mode="wb", mtime=0) as archive:
        for index, (name, (mode, data)) in enumerate(entries.items(), 1):
            archive.write(cpio_entry(name, index, mode, data))
    with args.output.open("rb") as output:
        digest = hashlib.file_digest(output, "sha256").hexdigest()
    print(f"{args.output.name} ({args.output.stat().st_size:,} bytes, SHA-256 {digest})")


if __name__ == "__main__":
    main()
