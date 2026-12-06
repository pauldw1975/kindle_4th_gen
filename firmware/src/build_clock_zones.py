"""Package IANA time zones for the Kindle's 32-bit glibc."""

from datetime import UTC, datetime, timedelta
from io import BytesIO
from struct import pack, unpack_from
from zipfile import ZipFile
from zoneinfo import ZoneInfo

from build_reader_probe import add_file
from build_system_image import digest


TZDATA_SHA256 = "0a10eec6e13ef16b627fabed9a5f2ba61a62b1c67f327305f4e7e412a70b4aec"
EPOCH = datetime(1970, 1, 1, tzinfo=UTC)
MIN_TIME, MAX_TIME = -(2**31), 2**31 - 1


def legacy_zone(data):
    # The Kindle reads the 32-bit TZif block, which is a placeholder in slim files.
    # Retain exact IANA transitions and expand the recurring footer to January 2038.
    utc, standard, leaps, times, types, names = unpack_from(">6I", data, 20)
    header = 44 + times * 5 + types * 6 + names + leaps * 8 + standard + utc
    (count,) = unpack_from(">I", data, header + 32)
    explicit = unpack_from(f">{count}q", data, header + 44)
    zone = ZoneInfo.from_file(BytesIO(data))

    def state(second):
        local = (EPOCH + timedelta(seconds=second)).astimezone(zone)
        return int(local.utcoffset().total_seconds()), bool(local.dst()), local.tzname()

    changes = [(second, state(second)) for second in (MIN_TIME, *(
        second for second in explicit if MIN_TIME < second <= MAX_TIME
    ))]
    second, previous = changes[-1]
    # POSIX footers have at most two seasonal transitions per year. The explicit
    # block above retains irregular transitions and historical rule changes.
    if b"," in data.split(b"\n")[-2]:
        day = 86400
        while second < MAX_TIME:
            end = min(second + day, MAX_TIME)
            current = state(end)
            if current != previous:
                low, high = second, end
                while high - low > 1:
                    mid = (low + high) // 2
                    if state(mid) == previous:
                        low = mid
                    else:
                        high = mid
                changes.append((high, current))
                previous = current
            second = end

    types, abbreviations, indices = {}, {}, bytearray()
    records, names = bytearray(), bytearray()
    for _, entry in changes:
        offset, daylight, abbreviation = entry
        if entry not in types:
            types[entry] = len(types)
            if abbreviation not in abbreviations:
                abbreviations[abbreviation] = len(names)
                names.extend(abbreviation.encode("ascii") + b"\0")
            records.extend(pack(">iBB", offset, daylight, abbreviations[abbreviation]))
        indices.append(types[entry])

    header = b"TZif" + bytes(16) + pack(">6I", 0, 0, 0, len(changes), len(types), len(names))
    return header + pack(f">{len(changes)}i", *(second for second, _ in changes)) + indices + records + names


def add_clock_zones(entries, wheel):
    data = wheel.read_bytes()
    if digest(data) != TZDATA_SHA256:
        raise ValueError("Expected the verified tzdata 2026.6 wheel from PyPI")
    with ZipFile(BytesIO(data)) as package:
        zones = package.read("tzdata/zones").decode("ascii").splitlines()
        converted = {}
        for name in zones:
            original = package.read(f"tzdata/zoneinfo/{name}")
            if original not in converted:
                converted[original] = legacy_zone(original)
            add_file(entries, f"usr/share/zoneinfo/{name}", converted[original])
        add_file(entries, "probe/clock-zones", ("\n".join(sorted(zones)) + "\n").encode("ascii"))
        license_path = "tzdata-2026.6.dist-info/licenses/LICENSE"
        add_file(entries, "usr/share/zoneinfo/LICENSE", package.read(license_path))
