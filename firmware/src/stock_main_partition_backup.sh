#!/probe/bin/busybox sh

box=/probe/bin/busybox
disk=/dev/mmcblk0p1
sys=/sys/class/block/mmcblk0p1
volume=/mnt/us
folder=$volume/KindleCustom/Recovery
loop=/dev/loop2
log=/probe/backup.log

save_partition() {
    "$box" sh /probe/persistent-storage backup || return 1
    read -r start < "$sys/start" && read -r size < "$sys/size" &&
        [ "$start" -eq 65536 ] && [ "$size" -eq 716800 ] || return 1
    read -r numbers < "$sys/dev" || return 1
    [ -b "$disk" ] || "$box" mknod "$disk" b "${numbers%:*}" "${numbers#*:}" || return 1
    "$box" blockdev --setro "$disk" &&
        [ "$("$box" blockdev --getro "$disk")" -eq 1 ] || return 1
    [ "$("$box" od -An -tu2 -j 1080 -N 2 "$disk")" -eq 61267 ] || return 1

    "$box" mkdir -p "$folder" || return 1
    cd "$folder" || return 1
    if [ -e MAIN.BIN ] || [ -e MAIN.pending ] || [ -e MAIN.SHA256 ]; then
        echo 'The recovery folder already contains a backup or a partial copy.'
        return 1
    fi
    available=$("$box" df -Pk "$volume" | "$box" awk 'NR == 2 {print $4}')
    [ "$available" -ge 360448 ] || return 1
    "$box" dd if="$disk" of=MAIN.pending bs=1048576 count=350 || return 1
    [ "$("$box" stat -c %s MAIN.pending)" -eq 367001600 ] || return 1
    source_sum=$("$box" sha256sum "$disk") || return 1
    copied_sum=$("$box" sha256sum MAIN.pending) || return 1
    [ "${source_sum%% *}" = "${copied_sum%% *}" ] || return 1
    printf '%s  MAIN.BIN\n' "${source_sum%% *}" > MAIN.SHA256.pending || return 1
    "$box" mv MAIN.pending MAIN.BIN && "$box" mv MAIN.SHA256.pending MAIN.SHA256 || return 1
    "$box" sync
}

share_backup() {
    read -r offset < /probe/userstore-offset || return 1
    "$box" umount "$volume" || return 1
    if "$box" losetup "$loop" >/dev/null 2>&1; then
        "$box" losetup -d "$loop" || return 1
    fi
    "$box" losetup -o "$offset" "$loop" /dev/mmcblk0p4 &&
        "$box" blockdev --setro "$loop" || return 1
    "$box" insmod /lib/modules/arcotg_udc.ko || return 1
    "$box" insmod /lib/modules/g_file_storage.ko file="$loop" ro=1 \
        removable=1 stall=0 recovery_mode=1 vendor=0x0525 product=0xa4a5
}

if (save_partition) >"$log" 2>&1 && share_backup >>"$log" 2>&1; then
    while :; do "$box" sleep 60; done
fi
"$box" umount "$volume" 2>/dev/null
{
    echo 'The main-partition backup could not be completed.'
    "$box" tail -n 18 "$log"
} > /probe/display-report.txt
"$box" dd if=/probe/display-report.txt of=/probe/signal.fat bs=512 seek=18 count=8 conv=notrunc
[ ! -d /sys/module/arcotg_udc ] || "$box" rmmod arcotg_udc
exec /probe/init
