# December 6, 2026 release

This is the D01200 release that loaded all six separate app packages after a Power-only restart. Weather includes the 48-hour larger-text layout. System Status includes the KOReader package in its storage inventory.

| ZIP | Contents |
| --- | --- |
| [kindle-firmware.zip](kindle-firmware.zip) | Checked copy of the device-verified `KindleCustom/system.ext3` |
| [kindle-koreader.zip](kindle-koreader.zip) | KOReader v2026.07.1 reader and libraries |
| [kindle-weather.zip](kindle-weather.zip) | Full standalone WRAL app |
| [kindle-clock.zip](kindle-clock.zip) | Clock display and layouts |
| [kindle-sleep.zip](kindle-sleep.zip) | TARDIS Sleep screen and frames |
| [kindle-system-status.zip](kindle-system-status.zip) | System Status and app storage inventory |
| [kindle-wifi.zip](kindle-wifi.zip) | Wi-Fi app UI |

Run `make verify-releases` from the repository root to check [SHA256SUMS](SHA256SUMS) and the individual package manifests. See the [firmware guide](../../firmware/README.md#device-workflow) before staging the firmware image. The [app update procedure](../../README.md#ready-to-use-packages) applies to all six app ZIPs.
