# Firmware and Home

The D01200 boots the Amazon 5.3.7.3 kernel (`Linux-2.6.31-rt11-lab126`) and starts the custom 64 MiB ext3 system from p1. The root starts hardware support, Wi-Fi, time sync, and the Home launcher. Device settings and saved Wi-Fi profiles live on p3 under `/var/local/kindle-custom`. Books and independently updatable app folders live on the p4 library.

The firmware stages the matching e-ink waveform, mounts the library, checks each app package's manifest, and starts either the external package or its bundled fallback. KOReader has an additional startup check and fallback after mounting its ext3 image. Home, input handling, and firmware-side app services are shared among the bundled and external apps.

## Build inputs

`make firmware` rebuilds the five lightweight app packages used by the firmware, applies their payloads and editable firmware and shared sources to the pinned RAM base, and creates an ext3 image in an offline Alpine guest. The same base contains the bundled KOReader runtime, time-zone tables, verified hardware binaries, and the USB report filesystem. Keep a separate copy of these local inputs for use after a fresh clone.

| Place under the repository root | Origin |
| --- | --- |
| `inputs/stock-reader-koreader-app.cpio.gz` | Pinned December 6 RAM archive, SHA-256 `f91348b30a14cb55b99483c2b465cefae11c38fe4279cbf7c3a4e45e8fb69ef1` |
| `inputs/kindle-d01200-stock-kernel.uImage` | The matching stock kernel, SHA-256 `5ae4a4b20f4cf1c4fc285d87261873416869867712f0427ccf3ee2e03ae3e404` |
| `inputs/vm/alpine.iso` | Alpine Virt 3.22.8 x86-64, SHA-256 `93ccf2243ee4fc19c78063774f92ff3d328390bae76bda5bfeaf42db46ce5059` |
| `inputs/vm/boot/vmlinuz-virt` and `inputs/vm/boot/initramfs-virt` | The two boot files from the pinned ISO |
| `inputs/vm/qemu/qemu-system-x86_64.exe` and its runtime files | QEMU 11.1.0 for Windows |

The image builder reads the ISO with Windows `tar.exe` or `7z.exe`. The guest checks the filesystem, mounts it read-only, and verifies the system payload. Fresh ext3 images include filesystem metadata that can change between builds. The release ZIP preserves the exact December 6 image.

The build produces `build/system.ext3`, `build/kindle-firmware.zip`, `build/stock-reader.cpio.gz`, and RAM archives for preview and read-only backup. PowerShell can show their SHA-256 digests with `Get-FileHash build/*.ext3,build/*.cpio.gz`.

## Device workflow

Use the saved D01200 USB maintenance kit to open writable **Kindle** library mode. The kit includes the verified Windows i.MX USB loader, barebox RAM image, and PySerial. To enter downloader mode, hold **Power** until the LED goes dark, then press and hold **Home** while Power is held. Release Power, then release Home once Windows detects `15A2:0052`. The barebox loader uses USB serial `0525:A4A7` after a verified RAM transfer.

Stage the image as `KindleCustom/system.ext3`, safely eject the library, and load the saved barebox image again. With the Kindle's barebox USB serial port present, start the RAM preview:

```powershell
$env:PYTHONPATH = (Resolve-Path inputs/pyserial-3.5.whl).Path
python -B firmware/src/boot_over_usb.py --stock-probe build/stock-system-preview.cpio.gz
```

Inspect `D01200PROBE/DISPLAY.TXT`, open Home and the library, and exercise the changed features. The RAM preview checks the image without writing p1. The app folders already present on p4 may override freshly built bundled apps during the preview.

Create install and restore archives only after verifying the preview and the complete original p1 backup from the specific Kindle. From the repository root in PowerShell:

```powershell
$imageHash = (Get-FileHash build/system.ext3).Hash
$baseHash = (Get-FileHash build/stock-reader.cpio.gz).Hash
$backupHash = (Get-FileHash 'C:\path\to\private\stock\MAIN.BIN').Hash
python -B firmware/src/build_main_partition_tools.py --base build/stock-reader.cpio.gz --base-sha256 $baseHash --system build/system.ext3 --system-sha256 $imageHash --backup-sha256 $backupHash --output build
```

The install and restore archives write p1. The installer checks the staged `KindleCustom/Recovery/MAIN.BIN` and system image, writes the first 64 MiB, and verifies the read-back. Restore writes the complete original p1 backup. Wait for the matching `System: ... write verified.` report before a **Power-only** restart. Keep stock backups, books, and settings private.
