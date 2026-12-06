#!/probe/bin/busybox sh

box=/probe/bin/busybox
image=/mnt/us/KindleCustom/system.ext3
target=/probe/installed-system
scratch=/probe/system.ext3
runtime=/probe/system-run
log=/probe/system-preview.log

detach_loop() {
    if "$box" losetup "$1" >/dev/null 2>&1; then
        "$box" losetup -d "$1"
    fi
}

prepare_preview() {
    "$box" sh /probe/persistent-storage userstore || return 1
    echo 'USB library mounted.'
    [ -f "$image" ] && [ "$("$box" stat -c %s "$image")" -eq 67108864 ] ||
        { echo 'The USB library does not contain a 64 MiB system image.'; return 1; }
    "$box" cp "$image" "$scratch" || return 1
    "$box" umount /mnt/us && detach_loop /dev/loop2 || return 1
    echo 'The image was copied to RAM and the USB library was unmounted.'
    (cd /probe && "$box" sha256sum -c /probe/system.sha256) || return 1
    if [ -f /probe/stage-preview-apps ]; then
        "$box" sh /probe/stage-preview-apps || return 1
    fi
    "$box" mkdir -p "$target" "$runtime" || return 1
    [ -b /dev/loop3 ] || "$box" mknod /dev/loop3 b 7 3 || return 1
    "$box" losetup -r /dev/loop3 "$scratch" || return 1
    "$box" mount -t ext3 -o ro,nosuid,nodev /dev/loop3 "$target" || return 1
    echo 'The ext3 image mounted read-only.'
    "$box" chroot "$target" /sbin/init --prepare || return 1
    echo 'The installed startup unpacked its RAM payload.'
    "$box" mount -o move "$target/run" "$runtime" || return 1
    "$box" umount "$target" && detach_loop /dev/loop3 || return 1
    "$box" rm "$scratch" || return 1
    echo 'System: booted the verified ext3 image file from the USB library.' \
        > "$runtime/system/probe/system-startup-status"
}

report_progress() {
    {
        echo "$1"
        "$box" tail -n 20 "$log"
        for file in storage-status reader-ready reader-boot.log reader-weather.log; do
            path="$runtime/system/probe/$file"
            [ ! -f "$path" ] || "$box" head -n 8 "$path"
        done
        "$box" dmesg | "$box" grep -E 'EXT3|loop3|Out of memory' | "$box" tail -n 8
    } > /probe/display-report.txt
    "$box" dd if=/probe/display-report.txt of=/probe/signal.fat bs=512 seek=18 count=8 conv=notrunc
}

(
    "$box" sleep 60
    [ ! -d /sys/module/g_file_storage ] || exit 0
    report_progress 'System: preview startup watchdog reached 60 seconds.'
    [ -d /sys/module/arcotg_udc ] || "$box" insmod /lib/modules/arcotg_udc.ko || exit 1
    "$box" insmod /lib/modules/g_file_storage.ko file=/probe/signal.fat \
        ro=1 removable=1 stall=0 recovery_mode=1 vendor=0x0525 product=0xa4a5
) &
watchdog=$!

if prepare_preview > "$log" 2>&1; then
    echo 'Entering the prepared system.' >> "$log"
    exec "$box" chroot "$runtime/system" /init
fi
kill "$watchdog" 2>/dev/null
report_progress 'System: reversible ext3 preview failed before app startup.'
exec /probe/init
