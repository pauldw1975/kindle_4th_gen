"""Build or verify the firmware and app packages from the project root."""

import argparse
import gzip
from hashlib import file_digest
import os
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
from zipfile import ZipFile


ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "firmware/src"))

from build_stock_display_probe import probe_entries
from build_system_image import add_file, digest, source, write_archive
from source_files import SOURCE_DIRS


BUILD = ROOT / "build"
INPUTS = ROOT / "inputs"
RELEASE = ROOT / "releases/2026-12-06"
VM = INPUTS / "vm"
SEED = INPUTS / "stock-reader-koreader-app.cpio.gz"
SEED_SHA256 = "f91348b30a14cb55b99483c2b465cefae11c38fe4279cbf7c3a4e45e8fb69ef1"
KERNEL = INPUTS / "kindle-d01200-stock-kernel.uImage"
APPS = {
    "koreader": ("KOReader", "build_koreader_app.py"),
    "weather": ("Weather", "build_weather_app.py"),
    "clock": ("Clock", "build_clock_app.py"),
    "sleep": ("Sleep", "build_sleep_app.py"),
    "system-status": ("SystemStatus", "build_system_status_app.py"),
    "wifi": ("WiFi", "build_wifi_app.py"),
}
FIRMWARE_SOURCES = {
    "init": "stock_reader_init.sh",
    "probe/init": "stock_usb_probe_init.sh",
    "probe/display-init": "stock_display_init.sh",
    "probe/stage-panel-waveform": "stock_panel_waveform.sh",
    "probe/wifi-dhcp": "stock_direct_dhcp.sh",
    "probe/wifi-reader-init": "stock_wifi_init.sh",
    "probe/persistent-storage": "stock_persistent_storage.sh",
    "probe/network-clock": "stock_network_clock.sh",
    "probe/clock-rtc": "stock_clock_rtc.sh",
    "probe/clock-zone.lua": "kindle_clock_zone.lua",
    "probe/home-menu.lua": "kindle_home_menu.lua",
    "probe/menu-input.lua": "kindle_menu_input.lua",
    "probe/wifi-control.lua": "kindle_wifi.lua",
    "probe/wifi-menu.lua": "kindle_wifi_menu.lua",
    "probe/sleep-power.lua": "kindle_sleep_power.lua",
    "probe/reader-package": "stock_koreader_package.sh",
    "probe/kindle-https.lua": "kindle_https.lua",
    "probe/reader-data/patches/2-weather.lua": "reader_weather_patch.lua",
    "probe/reader-data/patches/2-ui-refresh.lua": "stock_ui_refresh.lua",
    "probe/reader-data/settings.reader.lua": "stock_reader_settings.lua",
}


def run(script, *args):
    env = {**os.environ, "PYTHONPATH": os.pathsep.join(map(str, SOURCE_DIRS))}
    subprocess.run([sys.executable, "-B", str(script), *map(str, args)],
                   cwd=ROOT, env=env, check=True)


def vm_inputs():
    for file in (VM / "alpine.iso", VM / "boot/vmlinuz-virt", VM / "boot/initramfs-virt",
                 VM / "qemu/qemu-system-x86_64.exe"):
        if not file.is_file():
            raise ValueError(f"Missing {file.relative_to(ROOT)}. See firmware/README.md.")


def package_name(app):
    return f"kindle-{app}.zip"


def package_files(path, directory):
    with ZipFile(path) as archive:
        files = {name.removeprefix(directory): archive.read(name) for name in archive.namelist()}
    manifest = files.pop("SHA256SUMS").decode("ascii").splitlines()
    expected = dict(line.split("  ", 1)[::-1] for line in manifest)
    if {name: digest(data) for name, data in files.items()} != expected:
        raise ValueError(f"Package manifest does not match {path}")
    return files


def app_files(path, app):
    folder, _ = APPS[app]
    return package_files(path, f"KindleCustom/{folder}/")


def build_app(app, *, artwork=None, koreader_zip=None, koreader_sha256=None):
    _, builder = APPS[app]
    script = ROOT / "apps" / app / "src" / builder
    with TemporaryDirectory(dir=BUILD) as temporary:
        package = Path(temporary) / package_name(app)
        args = ["--package", package]
        if app == "weather":
            assets = script.parent
            args.extend(("--ca", assets / "wral-cacert.pem", "--cities", assets / "wral-cities.tsv"))
        elif app == "sleep":
            if artwork:
                args.extend(("--artwork", artwork, "--background", script.parent / "sleep-london.webp"))
            else:
                args.extend(("--assets-from", RELEASE / package.name))
        elif app == "koreader":
            vm_inputs()
            args.extend(("--vm", VM))
            if koreader_zip:
                args.extend(("--koreader", koreader_zip, "--koreader-sha256", koreader_sha256))
            else:
                args.extend(("--base", SEED, "--base-sha256", SEED_SHA256))
        run(script, *args)
        app_files(package, app)
        package.replace(BUILD / package.name)


def assemble_base(output):
    entries = {name: (mode, data) for name, mode, data in
               probe_entries(SEED.read_bytes(), expected_sha256=SEED_SHA256)}
    for destination, name in FIRMWARE_SOURCES.items():
        mode, _ = entries[destination]
        entries[destination] = mode, source(name)

    for app in ("weather", "clock", "sleep", "system-status", "wifi"):
        folder = "probe/weather-app" if app == "weather" else "probe"
        for filename, data in app_files(BUILD / package_name(app), app).items():
            destination = f"{folder}/{filename}"
            mode, _ = entries[destination]
            entries[destination] = mode, data
    entries["probe/network-cacert.pem"] = entries["probe/weather-app/wral-cacert.pem"]

    with gzip.GzipFile(filename="", fileobj=output, mode="wb", mtime=0) as archive:
        write_archive(entries, archive)


def sha256(path):
    with path.open("rb") as handle:
        return file_digest(handle, "sha256").hexdigest()


def firmware_zip(image, output):
    from zipfile import ZIP_DEFLATED

    with ZipFile(output, "w", compression=ZIP_DEFLATED) as package:
        package.write(image, "KindleCustom/system.ext3")
        package.writestr("SHA256SUMS", f"{sha256(image)}  KindleCustom/system.ext3\n")


def build_firmware():
    vm_inputs()
    with TemporaryDirectory(dir=BUILD) as temporary:
        work = Path(temporary)
        base = work / "stock-reader.cpio.gz"
        system = work / "system.ext3"
        preview = work / "stock-system-preview.cpio.gz"
        backup = work / "stock-main-partition-backup.cpio.gz"
        with base.open("wb") as output:
            assemble_base(output)
        run(ROOT / "firmware/src/build_system_image.py", "--base", base, "--base-sha256", sha256(base),
            "--kernel", KERNEL, "--vm", VM, "--image", system, "--preview", preview,
            "--backup-probe", backup)
        package = work / "kindle-firmware.zip"
        firmware_zip(system, package)
        for artifact in (base, system, preview, backup, package):
            artifact.replace(BUILD / artifact.name)


def verify_releases():
    expected_names = {package_name(app) for app in APPS} | {"kindle-firmware.zip"}
    manifest = (RELEASE / "SHA256SUMS").read_text(encoding="ascii").splitlines()
    hashes = dict(line.split("  ", 1)[::-1] for line in manifest)
    if hashes.keys() != expected_names:
        raise ValueError("Release manifest must list the firmware and all six apps")
    for name, expected in hashes.items():
        if sha256(RELEASE / name) != expected:
            raise ValueError(f"Release checksum does not match {name}")
    for app in APPS:
        app_files(RELEASE / package_name(app), app)
    firmware = package_files(RELEASE / "kindle-firmware.zip", "")
    expected_image = "c0a0e6229576e27fc7779495268a9137165e994b7c616b132224d8a2f853e398"
    if firmware.keys() != {"KindleCustom/system.ext3"} or digest(firmware["KindleCustom/system.ext3"]) != expected_image:
        raise ValueError("Expected the December 6 device-verified firmware image")
    print("Verified firmware and all six app packages")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("target", choices=(*APPS, "firmware", "verify-releases"))
    parser.add_argument("--artwork", type=Path, help="Regenerate Sleep artwork with FFmpeg")
    parser.add_argument("--koreader-zip", type=Path, help="Package a different Kindle build of KOReader")
    parser.add_argument("--koreader-sha256", help="SHA-256 of --koreader-zip")
    args = parser.parse_args()
    if args.artwork and args.target != "sleep":
        parser.error("--artwork requires the sleep target")
    if (args.koreader_zip or args.koreader_sha256) and (
        args.target != "koreader" or not (args.koreader_zip and args.koreader_sha256)
    ):
        parser.error("Pass both KOReader options with the koreader target")

    try:
        if args.target == "verify-releases":
            verify_releases()
            return
        BUILD.mkdir(exist_ok=True)
        if args.target == "firmware":
            build_firmware()
        else:
            build_app(args.target, artwork=args.artwork, koreader_zip=args.koreader_zip,
                      koreader_sha256=args.koreader_sha256)
    except (OSError, ValueError, KeyError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"{error}\n")


if __name__ == "__main__":
    main()
