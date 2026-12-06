"""Serve a simple weather display for older Kindle browsers on a home network."""

import argparse
from datetime import date, datetime
from functools import lru_cache
from html import escape
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import re
from time import monotonic
from urllib.error import URLError
from urllib.parse import parse_qs, urlencode, urlsplit
from urllib.request import urlopen


REFRESH_SECONDS = 300
CONDITIONS = {
    0: "Clear", 1: "Mostly clear", 2: "Partly cloudy", 3: "Overcast",
    45: "Fog", 48: "Freezing fog", 51: "Light drizzle", 53: "Drizzle", 55: "Heavy drizzle",
    56: "Freezing drizzle", 57: "Freezing drizzle", 61: "Light rain", 63: "Rain",
    65: "Heavy rain", 66: "Freezing rain", 67: "Freezing rain", 71: "Light snow",
    73: "Snow", 75: "Heavy snow", 77: "Snow grains", 80: "Light showers",
    81: "Showers", 82: "Heavy showers", 85: "Snow showers", 86: "Heavy snow showers",
    95: "Thunderstorms", 96: "Thunderstorms", 97: "Thunderstorms", 99: "Thunderstorms",
}


def fetch_json(endpoint, **params):
    with urlopen(f"{endpoint}?{urlencode(params)}", timeout=8) as response:
        return json.load(response)


@lru_cache(maxsize=32)
def find_location(zip_code):
    matches = fetch_json(
        "https://geocoding-api.open-meteo.com/v1/search",
        name=zip_code, countryCode="US", count=1,
    ).get("results", [])
    return next(iter(matches), None)


@lru_cache(maxsize=32)
def get_forecast(latitude, longitude, refresh_interval):
    return fetch_json(
        "https://api.open-meteo.com/v1/forecast",
        latitude=latitude, longitude=longitude, timezone="auto", temperature_unit="fahrenheit",
        current="temperature_2m,weather_code",
        daily="temperature_2m_max,temperature_2m_min,precipitation_probability_max",
        forecast_days=3,
    )


def metric(value, suffix, missing="&ndash;"):
    return missing if value is None else f"{round(value)}{suffix}"


def weather_content(location, forecast):
    current = forecast["current"]
    daily = forecast["daily"]
    place = escape(", ".join(dict.fromkeys(part for part in (location["name"], location.get("admin1")) if part)))
    temperature = metric(current["temperature_2m"], "&deg;F")
    conditions = CONDITIONS.get(current["weather_code"], "Conditions unavailable")
    valid_at = datetime.fromisoformat(current["time"]).strftime("%I:%M %p").lstrip("0")
    rows = []
    for index, (day, high, low, precip) in enumerate(zip(
        daily["time"], daily["temperature_2m_max"], daily["temperature_2m_min"],
        daily["precipitation_probability_max"], strict=True,
    )):
        label = date.fromisoformat(day).strftime("%a") if index else "Today"
        rows.append(
            f'<tr><th scope="row">{label}</th><td>{metric(high, "&deg;")}</td>'
            f'<td>{metric(low, "&deg;")}</td><td>{metric(precip, "%")}</td></tr>'
        )
    return f"""<h1>{place}</h1>
<p class="temperature">{temperature}</p>
<p class="conditions">{conditions}</p>
<table aria-label="Three-day forecast">
  <thead><tr><th scope="col">Day</th><th scope="col">High</th><th scope="col">Low</th>
  <th scope="col">Precip.</th></tr></thead>
  <tbody>{''.join(rows)}</tbody>
</table>
<p class="footer">Conditions at {valid_at} &middot; <a href="https://open-meteo.com/">Open-Meteo</a></p>"""


def location_form(message="Enter a U.S. ZIP code to see the forecast."):
    return f"""<h1>Weather</h1><p>{message}</p>
<form action="/" method="get">
  <label for="zip">ZIP code</label><br>
  <input id="zip" name="zip" type="text" inputmode="numeric" size="6" maxlength="5">
  <input type="submit" value="Show weather">
</form>"""


def page(content, refresh=None):
    refresh_tag = f'<meta http-equiv="refresh" content="{refresh}">' if refresh else ""
    return f"""<!doctype html>
<html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">{refresh_tag}
<title>Weather</title><style>
body {{ max-width: 540px; margin: 0 auto; padding: 16px; background: white; color: black;
        font: 20px Arial, sans-serif; }}
h1 {{ margin: 0; font-size: 28px; border-bottom: 2px solid black; padding-bottom: 8px; }}
.temperature {{ margin: 8px 0 0; font: bold 86px Georgia, serif; }}
.conditions {{ margin: 0 0 16px; font-size: 26px; }}
table {{ width: 100%; border-collapse: collapse; text-align: right; }}
th, td {{ border-bottom: 1px solid black; padding: 8px 4px; }}
th:first-child {{ text-align: left; }}
input {{ font: inherit; margin-top: 6px; }}
.footer {{ font-size: 16px; }}
a {{ color: black; }}
</style></head><body>{content}</body></html>""".encode("utf-8")


class WeatherHandler(BaseHTTPRequestHandler):
    def do_GET(self):
        request = urlsplit(self.path)
        if request.path != "/":
            self.send_error(404)
            return

        zip_code = parse_qs(request.query, keep_blank_values=True).get("zip", [None])[0]
        status, content, refresh = self.forecast_response(zip_code)
        body = page(content, refresh)
        self.send_response(status)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def forecast_response(self, zip_code):
        if zip_code is None:
            return 200, location_form(), None
        if not re.fullmatch(r"[0-9]{5}", zip_code):
            return 400, location_form("Enter a five-digit U.S. ZIP code."), None

        try:
            location = find_location(zip_code)
            if location is None:
                return 404, location_form("That ZIP code was not found. Try another."), None
            forecast = get_forecast(location["latitude"], location["longitude"], int(monotonic() // REFRESH_SECONDS))
            return 200, weather_content(location, forecast), REFRESH_SECONDS
        except (URLError, TimeoutError, KeyError, ValueError) as error:
            self.log_error("Weather provider error: %s", error)
            return 503, '<h1>Weather</h1><p>Forecast temporarily unavailable. Retrying in one minute.</p>', 60


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bind", default="127.0.0.1", help="Laptop's local Wi-Fi address")
    parser.add_argument("--port", type=int, default=8765)
    args = parser.parse_args()
    with ThreadingHTTPServer((args.bind, args.port), WeatherHandler) as server:
        print(f"Kindle weather is available at http://{args.bind}:{server.server_port}/", flush=True)
        try:
            server.serve_forever()
        except KeyboardInterrupt:
            pass


if __name__ == "__main__":
    main()
