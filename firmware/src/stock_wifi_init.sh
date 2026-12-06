#!/probe/bin/busybox sh

box=/probe/bin/busybox
log=/probe/display.log
module=/lib/modules/2.6.31-rt11-lab126/kernel/drivers/net/wireless/ar6003/ar6003.ko
profile=${KINDLE_WIFI_PROFILE:-/probe/wifi.conf}
state=/probe/wifi-state
address=/probe/wifi-address

wpa() {
    /usr/bin/wpa_cli -p /probe/wpa_ctrl -i wlan0 "$@"
}

lease() {
    "$box" udhcpc -i wlan0 -n -q -t "${1:-10}" -T 3 -s /probe/wifi-dhcp
}

wait_for_association() {
    waited=0
    while [ "$waited" -lt "$1" ]; do
        if wpa status 2>/dev/null | "$box" grep -q '^wpa_state=COMPLETED$'; then
            return 0
        fi
        "$box" sleep 1
        waited=$((waited + 1))
    done
    echo 'The saved Wi-Fi network did not associate.'
    return 1
}

start_radio() {
    echo /sbin/hotplug > /proc/sys/kernel/hotplug || return 1
    echo 'Loading stock AR6003 Wi-Fi driver'
    "$box" insmod "$module" bmienable=1 wlaninitmode=3 enable_diversity=0 || return 2
    waited=0
    while [ ! -d /sys/class/net/wlan0 ] && [ "$waited" -lt 20 ]; do
        "$box" sleep 1
        waited=$((waited + 1))
    done
    "$box" ifconfig wlan0 up || return 3
}

start_supplicant() {
    [ -c /dev/urandom ] || "$box" mknod /dev/urandom c 1 9
    /usr/bin/wpa_supplicant -B -D wext -i wlan0 -c "$profile"
}

join_saved_network() {
    wait_for_association "$1" && lease "$2" && [ -s "$address" ] || return 1
    echo 'Wi-Fi address acquired'
}

has_saved_network() {
    "$box" grep -q '^[[:space:]]*network[[:space:]]*=' "$profile"
}

clear_lease() {
    "$box" rm -f "$address" /etc/resolv.conf
    "$box" timeout -s KILL -t 5 "$box" ifconfig wlan0 0.0.0.0 2>/dev/null
    "$box" route del default dev wlan0 2>/dev/null
}

if [ "$1" = network ]; then
    start_radio || exit $?
    start_supplicant || exit 5
    if ! has_saved_network; then
        echo 'Wi-Fi is ready to join a network from the Apps menu'
        exit 0
    fi
    join_saved_network 25 10
    exit $?
fi

supplicant_running() {
    local executable
    case "$1" in ''|*[!0-9]*) return 1 ;; esac
    [ "$1" -gt 1 ] || return 1
    executable=$("$box" readlink "/proc/$1/exe") || return 1
    [ "${executable##*/}" = wpa_supplicant ]
}

stop_radio() {
    local pid
    pid=$("$box" pidof wpa_supplicant)
    if [ -n "$pid" ]; then
        supplicant_running "$pid" || return 1
        wpa terminate >/dev/null 2>&1 || kill "$pid" 2>/dev/null
        for second in 1 2 3; do
            supplicant_running "$pid" || break
            "$box" sleep 1
        done
        supplicant_running "$pid" && return 1
    fi
    "$box" rm -f /probe/wpa_ctrl/wlan0
    "$box" timeout -s KILL -t 5 "$box" ifconfig wlan0 down 2>/dev/null
    if [ -d /sys/module/ar6003 ]; then
        "$box" timeout -s KILL -t 10 "$box" rmmod ar6003 || return 1
    fi
    echo 'Wi-Fi radio stopped.'
}

if [ "$1" = suspend ]; then
    wifi_state=
    [ ! -r "$state" ] || read -r wifi_state < "$state"
    case "$wifi_state" in starting|connecting|reconnecting) exit 0 ;; esac
    echo sleeping > "$state"
    clear_lease
    stop_radio
    exit $?
fi

resume_wifi() {
    if [ ! -d /sys/module/ar6003 ]; then
        start_radio && start_supplicant && has_saved_network && join_saved_network 25 10
        return $?
    fi
    has_saved_network || return 1
    clear_lease
    if "$box" timeout -s KILL -t 5 "$box" ifconfig wlan0 up &&
        wpa disconnect 2>/dev/null | "$box" grep -q '^OK$' &&
        wpa reconnect 2>/dev/null | "$box" grep -q '^OK$' &&
        join_saved_network 10 5; then
        echo 'Wi-Fi resumed with the existing driver.'
        return 0
    fi
    echo 'Wi-Fi resume is restarting the driver and supplicant.'
    clear_lease
    stop_radio && start_radio && start_supplicant && join_saved_network 20 5
}

if [ "$1" = resume ]; then
    wifi_state=
    [ ! -r "$state" ] || read -r wifi_state < "$state"
    case "$wifi_state" in starting|connecting|reconnecting) exit 0 ;; esac
    echo reconnecting > "$state"
    trap 'echo offline > "$state"' EXIT
    resume_wifi || exit 1
    echo online > "$state"
    trap - EXIT
    pid_file=/probe/network-clock.pid
    [ -x /probe/network-clock ] || pid_file=/probe/wral-worker.pid
    if [ -r "$pid_file" ] && read -r pid < "$pid_file"; then
        case "$pid" in ''|*[!0-9]*) ;; *) [ "$pid" -le 1 ] || kill -USR1 "$pid" 2>/dev/null ;; esac
    fi
    exit 0
fi

fetch_card() {
    "$box" timeout -t 15 "$box" wget -q -O /probe/incoming.gray "$server/card.gray" || return 1
    if [ "$("$box" wc -c < /probe/incoming.gray)" -ne 480000 ]; then
        echo 'Discarded an incomplete weather card'
        return 1
    fi
    if ! "$box" cmp -s /probe/incoming.gray /probe/sample.gray; then
        "$box" mv /probe/sample.gray /probe/previous.gray || return 1
        "$box" mv /probe/incoming.gray /probe/sample.gray || return 1
        if ! "$box" timeout -s KILL -t 25 /probe/bin/draw-forecast; then
            "$box" mv /probe/previous.gray /probe/sample.gray
            return 1
        fi
        "$box" rm /probe/previous.gray
        card_hash=$("$box" sha256sum /probe/sample.gray)
        rendered=${card_hash%% *}
        echo "Wi-Fi card drawn with SHA-256 $rendered"
    fi
    if [ -n "$rendered" ]; then
        "$box" timeout -t 10 "$box" wget -q -O /dev/null "$server/rendered/$rendered" || return 1
        rendered=
    fi
}

"$box" timeout -s KILL -t 25 "$box" sh /probe/display-init draw >"$log" 2>&1
display_status=$?
"$box" timeout -s KILL -t 65 "$box" sh /init network >>"$log" 2>&1
wifi_status=$?
read -r server < /probe/weather-url
if [ "$wifi_status" -eq 0 ]; then
    fetch_card >>"$log" 2>&1
    echo "Initial Wi-Fi refresh exit status $?" >>"$log"
    (
        consecutive_failures=0
        while :; do
            "$box" sleep 15
            if fetch_card; then
                consecutive_failures=0
            else
                consecutive_failures=$((consecutive_failures + 1))
                if [ "$consecutive_failures" -ge 2 ]; then
                    lease
                    consecutive_failures=0
                fi
            fi
        done
    ) >/dev/null 2>&1 &
fi

{
    echo "Initial display exit status $display_status"
    echo "Wi-Fi setup exit status $wifi_status"
    "$box" cat "$log"
    [ ! -f /probe/wifi-firmware.log ] || "$box" cat /probe/wifi-firmware.log
    "$box" dmesg | "$box" tail -n 20
} > /probe/display-report.txt
"$box" dd if=/probe/display-report.txt of=/probe/signal.fat bs=512 seek=18 count=8 conv=notrunc
exec /probe/init
