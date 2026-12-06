#!/probe/bin/busybox sh

box=/probe/bin/busybox
pid_file=/probe/network-clock.pid
ready=/probe/network-clock-ready
retry_interval=900
check_interval=21600
sleeper=
reload=0
trap 'reload=1; if [ -n "$sleeper" ]; then kill "$sleeper" 2>/dev/null; fi' USR1
trap 'if [ -n "$sleeper" ]; then kill "$sleeper" 2>/dev/null; fi; "$box" rm -f "$pid_file"' EXIT
trap 'exit 0' TERM INT
echo "$$" > "$pid_file"

if "$box" timeout -s KILL -t 80 "$box" sh /probe/wifi-reader-init network && [ -s /probe/wifi-address ]; then
    echo online > /probe/wifi-state
else
    echo offline > /probe/wifi-state
fi

export LD_LIBRARY_PATH=/koreader/libs:/lib:/usr/lib
cd /koreader || exit 1
network=
next_ntp=0
next_zone=0
while :; do
    reload=0
    changed=
    wifi_state=
    [ ! -r /probe/wifi-state ] || read -r wifi_state < /probe/wifi-state
    if [ "$wifi_state" = online ]; then
        read -r uptime idle < /proc/uptime
        now=${uptime%%.*}
        lease=
        [ ! -r /probe/clock-network ] || read -r lease < /probe/clock-network
        if [ "$network" != "$lease" ]; then
            network=$lease
            next_ntp=0
            next_zone=0
            changed=yes
        fi
        if [ "$now" -ge "$next_ntp" ]; then
            next_ntp=$((now + retry_interval))
            if "$box" timeout -s KILL -t 18 "$box" ntpd -n -q -p time.cloudflare.com; then
                echo 'Clock synchronized using NTP'
                "$box" date -u +%s > /probe/clock-last-sync
                next_ntp=$((now + check_interval))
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
                next_zone=$((now + retry_interval))
                if "$box" timeout -s KILL -t 12 ./luajit -e 'require("setupkoenv"); assert(dofile("/probe/clock-zone.lua").detect())'; then
                    next_zone=$((now + check_interval))
                fi
            fi
        fi
    fi

    if [ ! -f "$ready" ] || [ "$changed" = yes ]; then
        : > "$ready"
        if [ -n "$KINDLE_NETWORK_HOOK" ]; then
            "$box" sh "$KINDLE_NETWORK_HOOK" network-ready
        fi
    fi

    if [ "$reload" -eq 0 ]; then
        "$box" sleep "$retry_interval" &
        sleeper=$!
        if [ "$reload" -ne 0 ]; then kill "$sleeper" 2>/dev/null; fi
        wait "$sleeper" 2>/dev/null
        wait "$sleeper" 2>/dev/null
        sleeper=
    fi
done
