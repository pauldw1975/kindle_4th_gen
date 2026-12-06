# Wi-Fi

Wi-Fi shows network name, connection state, signal, security, band, IP address, and router information when the driver can report them. **Scan for networks** lists compatible 2.4 GHz networks by signal. Open networks join directly and WPA2-Personal networks prompt for a password. The Kindle tries to restore the previous saved network after a failed network switch.

The firmware waits for association before requesting an IP address. Saved profiles live in the Kindle's private p3 state. On wake, the firmware reloads the radio, rejoins the saved network, and refreshes Weather.

`make wifi` writes `build/kindle-wifi.zip`. The [app UI](src/kindle_wifi_app.lua) is packaged independently. The [shared radio control](../../shared/src/kindle_wifi.lua) and [firmware startup](../../firmware/src/stock_wifi_init.sh) handle the underlying connection.

Update `KindleCustom/WiFi/` using the [common app update procedure](../../README.md#ready-to-use-packages).
