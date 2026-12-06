#!/probe/bin/busybox sh

box=/probe/bin/busybox
disk=/dev/mmcblk0
cache=/probe/panel-waveform.fat
loop=/dev/loop0
mountpoint=/probe/panel-waveform
waveform=/mnt/wfm/waveform_to_use.gz

fail() {
    echo "$1"
    exit 1
}

waited=0
while [ ! -r /sys/class/block/mmcblk0/dev ] && [ "$waited" -lt 4 ]; do
    "$box" sleep 1
    waited=$((waited + 1))
done
read -r dev < /sys/class/block/mmcblk0/dev || fail 'The eMMC device did not appear in sysfs.'
[ -b "$disk" ] || "$box" mknod "$disk" b "${dev%:*}" "${dev#*:}" || fail 'The eMMC device node could not be created.'
[ -b "$loop" ] || "$box" mknod "$loop" b 7 0 || fail 'The RAM image loop device node could not be created.'

# The factory wfm_mount script uses offset 4096 * 7233 and a 3836 KiB FAT area.
# Copy only that area to RAM. The loop device never refers to internal storage.
"$box" dd if="$disk" of="$cache" bs=4096 skip=7233 count=959 || fail 'Reading the factory waveform area failed.'
[ "$("$box" wc -c < "$cache")" -eq 3928064 ] || fail 'The factory waveform area read was incomplete.'
"$box" mkdir -p "$mountpoint" /mnt/wfm || fail 'The RAM waveform directories could not be created.'
"$box" losetup "$loop" "$cache" || fail 'The RAM waveform image could not be attached to the loop device.'

status=1
if "$box" mount -t vfat -o ro "$loop" "$mountpoint"; then
    if [ ! -s "$mountpoint/waveform_to_use.gz" ]; then
        echo 'The factory FAT volume has no cached waveform file.'
    elif "$box" gunzip -c "$mountpoint/waveform_to_use.gz" > /dev/null &&
        "$box" cp "$mountpoint/waveform_to_use.gz" "$waveform"; then
        status=0
    else
        echo 'The cached waveform failed gzip validation or could not be copied to RAM.'
    fi
    "$box" umount "$mountpoint" || fail 'The RAM waveform volume could not be unmounted.'
else
    echo 'The RAM copy of the factory waveform FAT volume could not be mounted.'
fi
# BusyBox umount can detach the loop device. Check that it is still bound
# before treating a second detach failure as an error.
if ! "$box" losetup -d "$loop" 2>/dev/null && "$box" losetup "$loop" >/dev/null 2>&1; then
    fail 'The RAM waveform image could not be detached from the loop device.'
fi
"$box" rm -f "$cache"
exit "$status"
