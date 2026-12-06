# Weather

Weather fetches WRAL directly from the Kindle. It shows current conditions and seven days of forecasts. Tap the current temperature for 48 hourly forecasts, shown 12 hours per page with wind speed in mph. Use **Later** and **Earlier** to page, or **7-day forecast** to return. The city or ZIP code persists, with Dunn, NC (28334) as the initial location.

The worker refreshes every 15 minutes while awake and refreshes after Wi-Fi reconnects. Tap **Refresh** beside the fetched time for an immediate request. Firmware provides Wi-Fi and clock synchronization for HTTPS. The full package includes the job, fetcher, screens, city index, and CA bundle.

`make weather` writes `build/kindle-weather.zip`. Edit the forecast UI in [wral_weather_ui.lua](src/wral_weather_ui.lua), and edit the default refresh delay in [weather_worker.sh](src/weather_worker.sh). The checked-in index and trust bundle are in [src](src/).

Update `KindleCustom/Weather/` using the [common app update procedure](../../README.md#ready-to-use-packages). The December 6 release carries the full standalone package with the larger-text hourly layout.
