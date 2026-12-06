#!/probe/bin/busybox sh

box=/probe/bin/busybox
loop=/dev/loop2
log=/probe/usb-library.log

share_library() {
    "$box" sh /probe/persistent-storage userstore || return 1
    read -r offset < /probe/userstore-offset || return 1
    "$box" umount /mnt/us || return 1
    if "$box" losetup "$loop" >/dev/null 2>&1; then
        "$box" losetup -d "$loop" || return 1
    fi
    "$box" losetup -o "$offset" "$loop" /dev/mmcblk0p4 || return 1
    "$box" insmod /lib/modules/arcotg_udc.ko || return 1
    "$box" insmod /lib/modules/g_file_storage.ko file="$loop" ro=0 \
        removable=1 stall=0 recovery_mode=1 vendor=0x0525 product=0xa4a5
}

if share_library >"$log" 2>&1; then
    while :; do "$box" sleep 60; done
fi
{
    echo 'The USB library could not be shared.'
    "$box" tail -n 16 "$log"
} > /probe/display-report.txt
"$box" dd if=/probe/display-report.txt of=/probe/signal.fat bs=512 seek=18 count=8 conv=notrunc
[ ! -d /sys/module/arcotg_udc ] || "$box" rmmod arcotg_udc
exec /probe/init
