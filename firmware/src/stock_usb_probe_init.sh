#!/probe/bin/busybox sh

box=/probe/bin/busybox
if "$box" insmod /lib/modules/arcotg_udc.ko &&
    "$box" insmod /lib/modules/g_file_storage.ko file=/probe/signal.fat \
        ro=1 removable=1 stall=0 recovery_mode=1 vendor=0x0525 product=0xa4a5; then
    while :; do "$box" sleep 30; done
fi

exec "$box" reboot -f -d 30
