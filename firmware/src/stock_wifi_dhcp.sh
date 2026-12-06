#!/probe/bin/busybox sh

case "$1" in
    bound|renew)
        /probe/bin/busybox ifconfig "$interface" "$ip" netmask "${subnet:-255.255.255.0}" up
        ;;
esac
