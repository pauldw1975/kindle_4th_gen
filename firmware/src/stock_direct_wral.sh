#!/probe/bin/busybox sh

box=/probe/bin/busybox
status=/probe/wral-status
attempt=0
refresh_interval=900
sleeper=
reload=0
trap 'reload=1; if [ -n "$sleeper" ]; then kill "$sleeper" 2>/dev/null; fi' USR1
echo "$$" > /probe/wral-worker.pid
trap '"$box" rm -f /probe/wral-worker.pid' EXIT

echo starting > /probe/wifi-state
if "$box" timeout -s KILL -t 80 "$box" sh /probe/wifi-reader-init network && [ -s /probe/wifi-address ]; then
    echo online > /probe/wifi-state
else
    echo offline > /probe/wifi-state
fi

read -r seed < /probe/clock-seed
if [ "$("$box" date -u +%Y)" -lt 2025 ]; then
    if ! "$box" date -u -s "$seed"; then
        echo 'WRAL: could not initialize the clock' > "$status"
        exit 1
    fi
fi
export TZ='EST5EDT,M3.2.0,M11.1.0'
export LD_LIBRARY_PATH=/koreader/libs:/lib:/usr/lib
cd /koreader || exit 1
network=
next_ntp=0
next_zone=0
while :; do
    reload=0
    read -r wifi_state < /probe/wifi-state
    if [ "$wifi_state" = online ]; then
        read -r uptime idle < /proc/uptime
        now=${uptime%%.*}
        lease=
        [ ! -r /probe/clock-network ] || read -r lease < /probe/clock-network
        if [ "$network" != "$lease" ]; then
            network=$lease
            next_ntp=0
            next_zone=0
        fi
        if [ "$now" -ge "$next_ntp" ]; then
            next_ntp=$((now + refresh_interval))
            if "$box" timeout -s KILL -t 18 "$box" ntpd -n -q -p time.cloudflare.com; then
                echo 'Clock synchronized using NTP'
                "$box" date -u +%s > /probe/clock-last-sync
                next_ntp=$((now + 21600))
                if [ -x /probe/clock-rtc ] && ! "$box" timeout -s KILL -t 3 /probe/clock-rtc -w; then
                    echo 'Clock: hardware clock could not be updated'
                fi
            else
                echo 'NTP unavailable, using current clock for HTTPS validation'
            fi
        fi
        if [ -f /probe/clock-zone.lua ]; then
            detect=
            if [ -f /probe/clock-detect-now ]; then
                "$box" rm -f /probe/clock-detect-now
                detect=yes
            fi
            if [ "$now" -ge "$next_zone" ] || [ "$detect" = yes ]; then
                next_zone=$((now + refresh_interval))
                if "$box" timeout -s KILL -t 12 ./luajit -e 'require("setupkoenv"); assert(dofile("/probe/clock-zone.lua").detect())'; then
                    next_zone=$((now + 21600))
                fi
            fi
        fi
        [ ! -f "$status" ] || echo 'WRAL: fetching forecast' > "$status"
        if "$box" timeout -s KILL -t 35 ./luajit "${KINDLE_WEATHER_APP:-/probe}/fetch-wral.lua"; then
            echo 'WRAL: direct HTTPS forecast verified' > "$status"
        else
            echo 'WRAL: forecast request failed' > "$status"
        fi
    else
        echo 'WRAL: Wi-Fi setup failed' > "$status"
    fi
    attempt=$((attempt + 1))
    printf '%s\n' "$attempt" > /probe/wral-attempt
    if [ "$reload" -eq 0 ]; then
        "$box" sleep "$refresh_interval" &
        sleeper=$!
        if [ "$reload" -ne 0 ]; then kill "$sleeper" 2>/dev/null; fi
        wait "$sleeper" 2>/dev/null
        wait "$sleeper" 2>/dev/null
        sleeper=
    fi
done
