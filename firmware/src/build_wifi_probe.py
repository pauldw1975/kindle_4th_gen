"""Add the Wi-Fi fetch loop to a verified Kindle display archive."""

import argparse
import gzip
import hashlib
from ipaddress import IPv4Address
import json
from pathlib import Path, PurePosixPath
import re
import stat
import subprocess
import sys

from build_stock_display_probe import cpio_entry, probe_entries


def wifi_config(settings):
    ssid = settings["ssid"]
    passphrase = settings["passphrase"]
    if not re.fullmatch(r"[A-Za-z0-9-]{1,32}", ssid) or not re.fullmatch(r"[0-9a-f]{32}", passphrase):
        raise ValueError("Expected a generated test hotspot configuration")
    key = hashlib.pbkdf2_hmac("sha1", passphrase.encode(), ssid.encode(), 4096, 32).hex()
    return (
        "ctrl_interface=/probe/wpa_ctrl\n"
        "ap_scan=2\n"
        "network={\n"
        f'    ssid="{ssid}"\n'
        f"    psk={key}\n"
        "    proto=RSN\n"
        "    key_mgmt=WPA-PSK\n"
        "    pairwise=CCMP\n"
        "    group=CCMP\n"
        "}\n"
    ).encode("ascii")


def factory_entries(rootfs, files, prefixes=()):
    reader = ["7z.exe", "l", "-ba", "-slt", "-sccUTF-8", "-tExt", str(rootfs)]
    listing = subprocess.check_output(reader, text=True, encoding="utf-8")
    entries = {}
    for block in listing.split("\n\n"):
        fields = dict(line.split(" = ", 1) for line in block.splitlines() if " = " in line)
        path = fields.get("Path", "").replace("\\", "/")
        if path not in files and not path.startswith(prefixes):
            continue
        if fields.get("Folder") == "+":
            continue
        for directory in reversed(PurePosixPath(path).parents):
            if directory != PurePosixPath("."):
                entries.setdefault(str(directory), (stat.S_IFDIR | 0o755, b""))
        mode_text = fields["Mode"]
        if mode_text.startswith("l"):
            target = fields["Symbolic Link"]
            if not target:
                raise ValueError(f"Missing symbolic link target for {path}")
            entries[path] = stat.S_IFLNK | 0o777, target.encode("ascii")
        else:
            data = subprocess.check_output(["7z.exe", "x", "-so", "-tExt", str(rootfs), path])
            if len(data) != int(fields["Size"]):
                raise ValueError(f"Invalid length for {path} in the factory filesystem")
            mode = 0o755 if "x" in mode_text else 0o644
            entries[path] = stat.S_IFREG | mode, data
    missing = files - entries.keys()
    if missing or any(not any(path.startswith(prefix) for path in entries) for prefix in prefixes):
        raise ValueError(f"The factory filesystem is missing expected paths {sorted(missing)}")
    return entries


def stock_wifi_entries(rootfs):
    return factory_entries(rootfs, {
        "lib/modules/2.6.31-rt11-lab126/kernel/drivers/net/wireless/ar6003/ar6003.ko",
        "usr/bin/wpa_supplicant",
        "lib/ld-2.12.1.so", "lib/ld-linux.so.3", "lib/libc-2.12.1.so", "lib/libc.so.6",
        "lib/libdl-2.12.1.so", "lib/libdl.so.2", "usr/lib/libcrypto.so.1.0.0", "usr/lib/libssl.so.1.0.0",
    }, ("opt/ar6k/target/AR6003/",))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base", type=Path, required=True)
    parser.add_argument("--base-sha256", required=True)
    parser.add_argument("--host", type=IPv4Address, required=True)
    parser.add_argument("--reference", type=Path, required=True, help="Factory 5.3.7.3 root filesystem image")
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    if not args.host.is_private:
        parser.error("The weather endpoint must be on the private test network.")

    entries = {name: (mode, data) for name, mode, data in probe_entries(
        args.base.read_bytes(), expected_sha256=args.base_sha256,
    )}
    if not {"init", "probe/bin/draw-forecast", "probe/sample.gray", "probe/signal.fat"} <= entries.keys():
        parser.error("The base archive must contain the verified display probe.")

    def script(name):
        return stat.S_IFREG | 0o755, Path(__file__).with_name(name).read_text(encoding="utf-8").encode("utf-8")

    entries["probe/display-init"] = entries["init"]
    entries["init"] = script("stock_wifi_init.sh")
    entries["probe/wifi-dhcp"] = script("stock_wifi_dhcp.sh")
    entries["sbin"] = stat.S_IFDIR | 0o755, b""
    entries["sbin/hotplug"] = script("stock_wifi_firmware.sh")
    entries["probe/wifi.conf"] = stat.S_IFREG | 0o600, wifi_config(json.load(sys.stdin))
    entries["probe/weather-url"] = stat.S_IFREG | 0o644, f"http://{args.host}:8765\n".encode("ascii")
    entries.update(stock_wifi_entries(args.reference))
    entries["TRAILER!!!"] = 0, b""
    archive = b"".join(
        cpio_entry(name, index, mode, data)
        for index, (name, (mode, data)) in enumerate(entries.items(), 1)
    )
    output = gzip.compress(archive, mtime=0)
    args.output.write_bytes(output)
    print(f"{args.output.name} ({len(output):,} bytes, SHA-256 {hashlib.sha256(output).hexdigest()})")


if __name__ == "__main__":
    main()
