#!/probe/bin/busybox sh

box=/probe/bin/busybox
private=/var/local/kindle-custom
userstore=/mnt/us
weather_update=/probe/weather-update
clock_update=/probe/clock-update
system_status_update=/probe/system-status-update
wifi_update=/probe/wifi-update
sleep_update=/probe/sleep-update
weather_legacy_files='fetch-wral.lua wral-api.lua wral-location.lua wral-weather-ui.lua'
weather_support_files='weather-worker.sh kindle-https.lua wral-cacert.pem wral-cities.tsv home-weather.svg'
umask 077

device_node() {
    read -r numbers < "/sys/class/block/$1/dev" || return 1
    [ -b "/dev/$1" ] || "$box" mknod "/dev/$1" b "${numbers%:*}" "${numbers#*:}"
}

partition_matches() {
    read -r start < "/sys/class/block/$1/start" &&
        read -r size < "/sys/class/block/$1/size" &&
        [ "$start" -eq "$2" ] && [ "$size" -eq "$3" ]
}

mount_userstore() {
    loop_number=${1:-1}
    access=${2:-ro}
    loop=/dev/loop$loop_number
    partition_matches mmcblk0p4 978944 6754304 && device_node mmcblk0p4 || return 1
    "$box" dd if=/dev/mmcblk0p4 of=/probe/userstore-mbr bs=512 count=1 2>/dev/null || return 1
    signature=$("$box" od -An -tu2 -j 510 -N 2 /probe/userstore-mbr)
    [ "$signature" -eq 43605 ] || return 1
    type=$("$box" od -An -tu1 -j 450 -N 1 /probe/userstore-mbr)
    [ "$type" -eq 11 ] || [ "$type" -eq 12 ] || return 1
    set -- $("$box" od -An -tu4 -j 454 -N 8 /probe/userstore-mbr)
    [ "$#" -eq 2 ] && [ "$1" -gt 0 ] && [ "$2" -gt 0 ] && [ "$(($1 + $2))" -le 6754304 ] || return 1

    "$box" mkdir -p "$userstore" || return 1
    [ -b "$loop" ] || "$box" mknod "$loop" b 7 "$loop_number" || return 1
    offset=$(($1 * 512))
    "$box" losetup -o "$offset" "$loop" /dev/mmcblk0p4 || return 1
    if "$box" mount -t vfat -o "$access,nosuid,nodev,noexec,utf8" "$loop" "$userstore"; then
        echo "$offset" > /probe/userstore-offset
        return 0
    fi
    "$box" losetup -d "$loop" 2>/dev/null
    return 1
}

seed_file() {
    [ -f "$2" ] && return 0
    "$box" cp "$1" "$2.next" && "$box" mv "$2.next" "$2"
}

mount_private_state() {
    partition_matches mmcblk0p3 913408 65536 && device_node mmcblk0p3 || return 1
    "$box" mkdir -p /var/local &&
        "$box" mount -t ext3 -o rw,nosuid,nodev,noexec,noatime /dev/mmcblk0p3 /var/local || return 1
    "$box" mkdir -p "$private/reader/patches" && "$box" chmod 700 "$private" || return 1
    seed_file /probe/reader-data/settings.reader.lua "$private/reader/settings.reader.lua" &&
        seed_file /probe/wifi.conf "$private/wifi.conf" && "$box" chmod 600 "$private/wifi.conf" || return 1
    for patch in /probe/reader-data/patches/2-*.lua; do
        target="$private/reader/patches/${patch##*/}"
        "$box" cp "$patch" "$target.next" && "$box" mv "$target.next" "$target" || return 1
    done
    "$box" mount -o bind "$private/reader" /probe/reader-data || return 1
    : > /probe/persistent-state-ready
}

stage_app_files() {
    local source="$1" target="$2" name
    shift 2
    [ -f "$source/SHA256SUMS" ] || return 1
    "$box" mkdir -p "$target" || return 1
    (
        cd "$target" || exit 1
        for name do
            [ -s "$source/$name" ] && "$box" cp "$source/$name" "$name" || exit 1
            "$box" sha256sum "$name" || exit 1
        done
    ) > "$target/SHA256SUMS" || return 1
    "$box" cmp -s "$target/SHA256SUMS" "$source/SHA256SUMS"
}

check_app_lua() (
    app=$1
    [ -c /dev/urandom ] || "$box" mknod /dev/urandom c 1 9 || exit 1
    export LD_LIBRARY_PATH=/koreader/libs:/lib:/usr/lib
    cd /koreader || exit 1
    for name in "$app"/*.lua; do
        KINDLE_APP_CHECK="$name" ./luajit -e 'assert(loadfile(os.getenv("KINDLE_APP_CHECK")))' || exit 1
    done
)

stage_weather_update() {
    local source="$userstore/KindleCustom/Weather" files name
    files=$weather_legacy_files
    if [ -x /probe/network-clock ] && [ -f "$source/weather-worker.sh" ]; then
        files="$files $weather_support_files"
    fi
    stage_app_files "$source" "$weather_update" $files || return 1
    if [ -x /probe/network-clock ]; then
        if [ "$files" = "$weather_legacy_files" ]; then
            # Existing four-file updates keep their forecast UI and use bundled support files.
            for name in $weather_support_files; do
                "$box" cp "/probe/weather-app/$name" "$weather_update/$name" || return 1
            done
        fi
        "$box" sh -n "$weather_update/weather-worker.sh" || return 1
    fi
    check_app_lua "$weather_update" || return 1
    : > /probe/weather-update-ready
}

stage_clock_update() {
    [ -f /probe/clock-ui.lua ] &&
        stage_app_files "$userstore/KindleCustom/Clock" "$clock_update" clock-ui.lua clock-faces.lua home-clock.svg &&
        check_app_lua "$clock_update" && : > /probe/clock-update-ready
}

stage_system_status_update() {
    [ -f /probe/storage-breakdown.lua ] &&
        stage_app_files "$userstore/KindleCustom/SystemStatus" "$system_status_update" \
            system-status.lua storage-breakdown.lua home-system-status.svg &&
        check_app_lua "$system_status_update" && : > /probe/system-status-update-ready
}

stage_wifi_update() {
    [ -f /probe/wifi-app.lua ] &&
        stage_app_files "$userstore/KindleCustom/WiFi" "$wifi_update" wifi-app.lua &&
        check_app_lua "$wifi_update" && : > /probe/wifi-update-ready
}

stage_sleep_update() {
    [ -f /probe/sleep-power.lua ] &&
        stage_app_files "$userstore/KindleCustom/Sleep" "$sleep_update" sleep-ui.lua home-sleep.svg \
            splash.png sleep-scene-0.png sleep-scene-25.png sleep-scene-50.png sleep-scene-75.png sleep-scene-100.png &&
        check_app_lua "$sleep_update" && : > /probe/sleep-update-ready
}

[ -d /proc/self ] || "$box" mount -t proc proc /proc || exit 1
[ -d /sys/class ] || "$box" mount -t sysfs sysfs /sys || exit 1
waited=0
while [ ! -r /sys/class/block/mmcblk0p4/size ] && [ "$waited" -lt 6 ]; do
    "$box" sleep 1
    waited=$((waited + 1))
done

if [ "$1" = userstore ]; then
    mount_userstore 2
    exit $?
fi
if [ "$1" = backup ]; then
    mount_userstore 2 rw
    exit $?
fi

if mount_userstore 1 rw || mount_userstore; then
    if "$box" awk '$2 == "/mnt/us" && $4 ~ /(^|,)rw(,|$)/ { found=1 } END { exit !found }' /proc/mounts; then
        echo 'Books: factory USB library mounted read-write.'
    else
        echo 'Books: factory USB library is read-only. File changes are unavailable in KOReader.'
    fi
    if stage_weather_update; then
        echo 'Weather: verified update selected from the USB library.'
    else
        echo 'Weather: using the bundled app.'
    fi
    if [ -d "$userstore/KindleCustom/Clock" ] && ! stage_clock_update; then
        echo 'Clock: update rejected during verification.'
    fi
    if [ -d "$userstore/KindleCustom/SystemStatus" ] && ! stage_system_status_update; then
        echo 'System Status: update rejected during verification.'
    fi
    if [ -d "$userstore/KindleCustom/WiFi" ] && ! stage_wifi_update; then
        echo 'Wi-Fi: update rejected during verification.'
    fi
    if [ -d "$userstore/KindleCustom/Sleep" ] && ! stage_sleep_update; then
        echo 'Sleep: update rejected during verification.'
    fi
else
    echo 'Books: using the built-in samples. The factory USB library did not mount.'
fi
if mount_private_state; then
    echo 'Settings: using private internal storage for reader state and Wi-Fi.'
else
    echo 'Settings: using RAM. Private internal storage did not mount or initialize.'
fi
