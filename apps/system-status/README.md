# System Status

System Status shows the current time, battery status, RAM usage, and internal storage. Open **Internal storage** to see used, free, and total library space. **Apps** lists installed package sizes, including KOReader. **Backups & recovery** shows the names and sizes of items on the Kindle library.

`make system-status` writes `build/kindle-system-status.zip`. The [screen](src/kindle_system_status.lua), [storage breakdown](src/kindle_storage_breakdown.lua), and Home icon live in [src](src/). Clock and the time zone come from shared firmware services.

Update `KindleCustom/SystemStatus/` using the [common app update procedure](../../README.md#ready-to-use-packages).
