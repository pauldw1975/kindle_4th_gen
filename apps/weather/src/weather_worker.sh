#!/probe/bin/busybox sh

box=/probe/bin/busybox
pid_file=/probe/wral-worker.pid
status=/probe/wral-status
refresh_interval=900

if [ "$1" = network-ready ]; then
    [ -r "$pid_file" ] && read -r pid < "$pid_file" || exit 0
    case "$pid" in ''|*[!0-9]*) exit 0 ;; esac
    [ "$pid" -le 1 ] || kill -USR1 "$pid" 2>/dev/null
    exit 0
fi

attempt=0
sleeper=
reload=0
trap 'reload=1; if [ -n "$sleeper" ]; then kill "$sleeper" 2>/dev/null; fi' USR1
trap 'if [ -n "$sleeper" ]; then kill "$sleeper" 2>/dev/null; fi; "$box" rm -f "$pid_file"' EXIT
trap 'exit 0' TERM INT
echo "$$" > "$pid_file"

export TZ='EST5EDT,M3.2.0,M11.1.0'
export LD_LIBRARY_PATH=/koreader/libs:/lib:/usr/lib
cd /koreader || exit 1
while :; do
    reload=0
    if [ -f /probe/network-clock-ready ]; then
        wifi_state=
        [ ! -r /probe/wifi-state ] || read -r wifi_state < /probe/wifi-state
        if [ "$wifi_state" = online ]; then
            [ ! -f "$status" ] || echo 'WRAL: fetching forecast' > "$status"
            if "$box" timeout -s KILL -t 35 ./luajit "$KINDLE_WEATHER_APP/fetch-wral.lua"; then
                echo 'WRAL: direct HTTPS forecast verified' > "$status"
            else
                echo 'WRAL: forecast request failed' > "$status"
            fi
        else
            echo 'WRAL: Wi-Fi setup failed' > "$status"
        fi
        attempt=$((attempt + 1))
        printf '%s\n' "$attempt" > /probe/wral-attempt
    fi
    if [ "$reload" -eq 0 ]; then
        "$box" sleep "$refresh_interval" &
        sleeper=$!
        if [ "$reload" -ne 0 ]; then kill "$sleeper" 2>/dev/null; fi
        wait "$sleeper" 2>/dev/null
        wait "$sleeper" 2>/dev/null
        sleeper=
    fi
done
