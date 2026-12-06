#!/probe/bin/busybox sh

box=/probe/bin/busybox
log=/probe/reader-boot.log

prepare_reader() {
    "$box" timeout -s KILL -t 25 "$box" sh /probe/display-init draw || return 1
    [ -c /dev/urandom ] || "$box" mknod /dev/urandom c 1 9
    [ -d /sys/module/whitney_button ] || "$box" insmod /lib/modules/whitney_button.ko || return 1
    [ -d /sys/module/zforce ] || "$box" insmod /lib/modules/zforce.ko || return 1
    "$box" sleep 1
    for node in /sys/class/input/event*; do
        [ -r "$node/dev" ] || continue
        read -r number < "$node/dev"
        name=${node##*/}
        [ -c "/dev/input/$name" ] || "$box" mknod "/dev/input/$name" c "${number%:*}" "${number#*:}"
    done
    "$box" cat /proc/bus/input/devices
    [ ! -w /proc/whitney_button ] || echo unlock > /proc/whitney_button

    "$box" --install -s /probe/applets
    return 0
}

launch_reader() {
    local reader=$1
    "$box" cp "$reader/koreader.sh" /var/tmp/koreader.sh
    export PATH=/probe/applets:/bin:/sbin:/usr/bin:/usr/sbin
    export KO_HOME=/probe/reader-data
    export HOME=/probe/reader-data
    export LD_LIBRARY_PATH="$reader/libs:/lib:/usr/lib"
    export LC_ALL=C
    if [ -x /probe/network-clock ] || [ -x /probe/direct-weather ]; then
        export KINDLE_WEATHER_SOURCE=wral
    fi
    cd "$reader" || return 1
    exec ./luajit reader.lua "${KINDLE_BOOK_DIR:-/books}"
}

wait_for_reader() {
    local pid=$1 waited=0
    while [ "$waited" -lt 30 ]; do
        kill -0 "$pid" 2>/dev/null || return 1
        [ ! -s /probe/reader-ready ] || return 0
        "$box" sleep 1
        waited=$((waited + 1))
    done
    [ -s /probe/reader-ready ] && kill -0 "$pid" 2>/dev/null
}

start_library() {
    local pid
    prepare_reader || return 1
    if [ -x /probe/reader-package ] && [ -d /mnt/us/KindleCustom/KOReader ]; then
        if "$box" sh /probe/reader-package mount; then
            launch_reader /probe/koreader-app &
            pid=$!
            if wait_for_reader "$pid"; then
                echo 'KOReader: verified update selected from the USB library.' > /probe/koreader-app-status
                return 0
            fi
            if kill -TERM "$pid" 2>/dev/null; then
                "$box" sleep 1
                kill -KILL "$pid" 2>/dev/null
            fi
            wait "$pid" 2>/dev/null || :
            "$box" rm -f /probe/reader-ready
            "$box" sh /probe/reader-package unmount
            echo 'KOReader: update could not open the library.' > /probe/koreader-app-status
        else
            echo 'KOReader: update rejected during verification.' > /probe/koreader-app-status
        fi
    fi
    if [ -x /probe/reader-package ]; then
        echo 'KOReader: using the bundled app.' >> /probe/koreader-app-status
    fi
    launch_reader /koreader &
    wait_for_reader "$!"
}

update_weather() {
    if [ -x /probe/direct-weather ]; then exec /probe/direct-weather; fi
    "$box" timeout -s KILL -t 65 "$box" sh /probe/wifi-reader-init network || return 1
    read -r server < /probe/weather-url
    while :; do
        if "$box" timeout -t 15 "$box" wget -q -O /probe/weather-next.png "$server/card.png" &&
            [ -s /probe/weather-next.png ]; then
            "$box" mv /probe/weather-next.png /probe/weather.png
        fi
        "$box" sleep 15
    done
}

if [ -x /probe/persistent-storage ]; then
    "$box" sh /probe/persistent-storage >/probe/storage-status 2>&1
    if [ -f /probe/persistent-state-ready ]; then
        export KINDLE_WIFI_PROFILE=/var/local/kindle-custom/wifi.conf
    fi
    if [ -d /mnt/us/documents ]; then
        export KINDLE_BOOK_DIR=/mnt/us/documents
    fi
    if [ -f /probe/weather-update-ready ]; then
        export KINDLE_WEATHER_APP=/probe/weather-update
    fi
    if [ -f /probe/clock-update-ready ]; then
        export KINDLE_CLOCK_APP=/probe/clock-update
    fi
    if [ -f /probe/system-status-update-ready ]; then
        export KINDLE_SYSTEM_STATUS_APP=/probe/system-status-update
    fi
    if [ -f /probe/wifi-update-ready ]; then
        export KINDLE_WIFI_APP=/probe/wifi-update
    fi
    if [ -f /probe/sleep-update-ready ]; then
        export KINDLE_SLEEP_APP=/probe/sleep-update
    fi
fi

if [ -x /probe/network-clock ]; then
    export KINDLE_WEATHER_APP=${KINDLE_WEATHER_APP:-/probe/weather-app}
    export KINDLE_NETWORK_HOOK="$KINDLE_WEATHER_APP/weather-worker.sh"
    echo starting > /probe/wifi-state
fi

if [ -f /probe/clock-zone.lua ]; then
    [ -c /dev/urandom ] || "$box" mknod /dev/urandom c 1 9
    if [ "$("$box" date -u +%Y)" -lt 2025 ]; then
        "$box" timeout -s KILL -t 3 /probe/clock-rtc -s >> /probe/clock-init.log 2>&1
        if [ "$("$box" date -u +%Y)" -lt 2025 ] && read -r seed < /probe/clock-seed; then
            "$box" date -u -s "$seed" >> /probe/clock-init.log 2>&1
        fi
    fi
    (
        export LD_LIBRARY_PATH=/koreader/libs:/lib:/usr/lib
        cd /koreader || exit 1
        ./luajit -e 'dofile("/probe/clock-zone.lua").initialize()'
    ) >> /probe/clock-init.log 2>&1
fi

if start_library >"$log" 2>&1; then
    if [ -x /probe/network-clock ]; then
        "$box" sh "$KINDLE_NETWORK_HOOK" >/probe/reader-weather.log 2>&1 &
        /probe/network-clock >/probe/network-clock.log 2>&1 &
        report_timeout=155
    else
        update_weather >/probe/reader-weather.log 2>&1 &
        report_timeout=115
    fi
    if [ -x /probe/network-clock ] || [ -x /probe/direct-weather ]; then
        waited=0
        while [ ! -s /probe/wral-status ] && [ "$waited" -lt "$report_timeout" ]; do
            "$box" sleep 1
            waited=$((waited + 1))
        done
    fi
fi
{
    [ ! -s /probe/system-startup-status ] || "$box" cat /probe/system-startup-status
    if [ -s /probe/reader-ready ]; then
        "$box" cat /probe/reader-ready
    else
        echo 'KOReader library startup was not confirmed.'
    fi
    [ ! -s /probe/storage-status ] || "$box" cat /probe/storage-status
    [ ! -s /probe/koreader-app-status ] || "$box" cat /probe/koreader-app-status
    [ ! -s /probe/clock-app-status ] || "$box" cat /probe/clock-app-status
    [ ! -s /probe/system-status-app-status ] || "$box" cat /probe/system-status-app-status
    [ ! -s /probe/wifi-app-status ] || "$box" cat /probe/wifi-app-status
    [ ! -s /probe/sleep-app-status ] || "$box" cat /probe/sleep-app-status
    [ ! -s /probe/panel-waveform-status ] || "$box" cat /probe/panel-waveform-status
    if [ -x /probe/network-clock ] || [ -x /probe/direct-weather ]; then
        [ ! -s /probe/wral-status ] || "$box" cat /probe/wral-status
        [ ! -s /probe/network-clock.log ] || "$box" tail -n 12 /probe/network-clock.log
        [ ! -s /probe/reader-weather.log ] || "$box" tail -n 24 /probe/reader-weather.log
        "$box" tail -n 16 "$log"
    else
        "$box" tail -n 45 "$log"
    fi
} > /probe/display-report.txt
"$box" dd if=/probe/display-report.txt of=/probe/signal.fat bs=512 seek=18 count=8 conv=notrunc
exec /probe/init
