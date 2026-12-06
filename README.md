# Kindle Touch D01200 custom firmware

This project builds a custom system image and six apps for the fourth-generation Kindle Touch Wi-Fi, model **D01200** with serial prefix **B011**. The firmware uses the matching Amazon 5.3.7.3 kernel and factory boot chain. It starts on a two-column Home grid. The physical Home button returns to page one, and additional pages appear when there are more than six apps.

| Component | Customization | Build |
| --- | --- | --- |
| [Firmware and Home](firmware/README.md) | Startup, Home launcher, hardware services, app loading, and recovery | `make firmware` |
| [KOReader](apps/koreader/README.md) | Library and reading with saved positions | `make koreader` |
| [Weather](apps/weather/README.md) | Direct WRAL seven-day forecast and 48 hourly forecasts | `make weather` |
| [Clock](apps/clock/README.md) | Time sync, automatic or manual time zone, and selectable faces | `make clock` |
| [Sleep](apps/sleep/README.md) | TARDIS animation, suspend, and Power-button wake | `make sleep` |
| [System Status](apps/system-status/README.md) | Time, battery, RAM, storage, and package inventory | `make system-status` |
| [Wi-Fi](apps/wifi/README.md) | Scan, join, and recover supported 2.4 GHz networks | `make wifi` |

Firmware and each app have their own `src/` directory. Shared Lua modules live in [shared/src](shared/src/), and [tools/build.py](tools/build.py) coordinates the existing component builders.

## Build on Windows

Use Windows Python 3.14 and GNU Make. Use `mingw32-make` in place of `make` if that is the name of your Make executable.

The local copy includes a portable [GNU Make](https://packages.msys2.org/package/mingw-w64-ucrt-x86_64-make) under `inputs/make/`. From the repository root in PowerShell:

```powershell
$env:Path = "$(Resolve-Path .\inputs\make);$env:Path"

make                  # firmware and all six apps
make apps             # all six app packages
make clock            # a single app
make verify-releases   # included ZIPs and their inner manifests
```

Set `PYTHON` on the Make command line if you use a versioned interpreter or a Python executable outside PATH. For example, `make 'PYTHON=py -3.14'`. Firmware and KOReader also need the [local build inputs](firmware/README.md#build-inputs). The other five apps can build directly from a fresh checkout. Output goes to `build/`.

## Ready-to-use packages

The [December 6, 2026 release](releases/2026-12-06/) contains the device-verified firmware image and six standalone app ZIPs. Each app ZIP contains a complete `KindleCustom/<App>/` folder. On a Kindle already running this firmware:

1. Open writable **Kindle** USB library mode using the saved D01200 maintenance kit. The normal diagnostic volume is labeled **D01200PROBE**.
2. Save the current app folder for rollback, then put the entire new app folder under `KindleCustom/`. Leave the other app folders, recovery folder, and `documents/` in place.
3. Safely eject the library and restart with **Power alone**. `D01200PROBE/DISPLAY.TXT` identifies the app package selected at startup.
4. Restore the saved folder to roll back, or move the update folder aside to boot the firmware's bundled copy.

See [firmware installation and recovery](firmware/README.md#device-workflow) for the separate firmware workflow. Device-private backups and saved Wi-Fi settings belong with the recovery kit. The local build inputs and outputs are Git-ignored.
