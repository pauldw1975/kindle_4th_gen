#!/probe/bin/busybox sh

[ "$ACTION" = add ] && [ "$SUBSYSTEM" = firmware ] || exit 0

device="/sys$DEVPATH"
[ -w "$device/loading" ] || exit 1
case "$FIRMWARE" in
    /opt/ar6k/target/AR6003/*)
        if [ -f "$FIRMWARE" ]; then
            if echo 1 > "$device/loading" && /probe/bin/busybox cat "$FIRMWARE" > "$device/data"; then
                echo 0 > "$device/loading"
                echo "Loaded radio firmware ${FIRMWARE##*/}" >> /probe/wifi-firmware.log
                exit 0
            fi
        fi
        ;;
esac

echo -1 > "$device/loading"
echo "Unavailable radio firmware ${FIRMWARE##*/}" >> /probe/wifi-firmware.log
exit 1
