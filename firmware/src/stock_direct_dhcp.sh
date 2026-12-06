#!/probe/bin/busybox sh

box=/probe/bin/busybox
case "$1" in
    bound|renew)
        "$box" ifconfig "$interface" "$ip" netmask "${subnet:-255.255.255.0}" up || exit 1
        set -- $router
        if [ -n "$1" ]; then
            "$box" route del default dev "$interface" 2>/dev/null
            "$box" route add default gw "$1" dev "$interface" || exit 1
        fi
        for server in $dns; do printf 'nameserver %s\n' "$server"; done > /etc/resolv.conf
        printf '%s\n' "$ip" > /probe/wifi-address
        if read -r uptime idle < /proc/uptime; then printf '%s\n' "$uptime" > /probe/clock-network; fi
        ;;
esac
