"""Render a forecast PNG for the legacy laptop-hosted Weather prototype."""

import argparse
from datetime import date, datetime
from pathlib import Path
import re
import sys
from time import monotonic
from urllib.error import URLError

from kindle_weather import CONDITIONS, REFRESH_SECONDS, find_location, get_forecast, metric

sys.path.insert(0, str(Path(__file__).resolve().parents[3] / "firmware/src"))
from build_initramfs import draw_forecast


def forecast_for_zip(zip_code):
    if not re.fullmatch(r"[0-9]{5}", zip_code):
        raise ValueError("Enter a five-digit U.S. ZIP code.")
    location = find_location(zip_code)
    if location is None:
        raise ValueError("That ZIP code was not found.")
    forecast = get_forecast(location["latitude"], location["longitude"], int(monotonic() // REFRESH_SECONDS))
    return location, forecast


def live_card(location, forecast, *, refresh_label=None):
    current = forecast["current"]
    daily = forecast["daily"]
    place = ", ".join(dict.fromkeys(part for part in (location["name"], location.get("admin1")) if part))
    temperature = metric(current["temperature_2m"], "°F", missing="–")
    valid_at = datetime.fromisoformat(current["time"])
    local_time = valid_at.strftime("%I:%M %p").lstrip("0")
    days = []
    for index, (day, high, low, precip) in enumerate(zip(
        daily["time"], daily["temperature_2m_max"], daily["temperature_2m_min"],
        daily["precipitation_probability_max"], strict=True,
    )):
        days.append((
            date.fromisoformat(day).strftime("%A") if index else "Today",
            metric(high, "°", missing="–"),
            metric(low, "°", missing="–"),
            metric(precip, "%", missing="–"),
        ))

    footer = f"As of {valid_at:%b} {valid_at.day}, {local_time} · Open-Meteo"
    if refresh_label:
        footer += f" · {refresh_label}"
    card = draw_forecast(
        subtitle=place,
        temperature=temperature,
        conditions=CONDITIONS.get(current["weather_code"], "Conditions unavailable"),
        high_low=f"High {days[0][1]}   Low {days[0][2]}",
        days=days,
        footer=footer,
    )
    return card, place, temperature, valid_at


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--zip", required=True, help="Five-digit U.S. ZIP code")
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    try:
        location, forecast = forecast_for_zip(args.zip)
        card, place, temperature, valid_at = live_card(location, forecast)
    except ValueError as error:
        parser.error(str(error))
    except (URLError, TimeoutError) as error:
        parser.exit(1, f"Could not retrieve the forecast ({error}).\n")
    card.save(args.output)
    print(f"{place} | {temperature} | {valid_at.isoformat(timespec='minutes')} {forecast['timezone']} | {args.output}")


if __name__ == "__main__":
    main()
