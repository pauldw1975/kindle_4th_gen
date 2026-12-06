# Clock

Clock displays the device time and the current boot's last successful network sync. The firmware synchronizes via NTP after joining Wi-Fi and about every six hours while awake. Automatic time-zone detection uses the network's public IP, keeps the last successful zone offline, and starts with U.S. Eastern when no zone has been saved. The bundled time-zone rules handle the EST and EDT changes offline.

Choose a face in **Layout**, or select a manual zone in **Time zone**. The Kindle remembers both choices. **Detect automatically** resumes automatic time-zone detection.

`make clock` writes `build/kindle-clock.zip` from [src](src/). The package owns the Clock screen, layout options, and Home icon. [Shared time-zone code](../../shared/src/kindle_clock_zone.lua) and the [firmware's time service](../../firmware/src/stock_network_clock.sh) support Clock and System Status.

Update `KindleCustom/Clock/` using the [common app update procedure](../../README.md#ready-to-use-packages).
