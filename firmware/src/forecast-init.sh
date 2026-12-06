#!/forecast/bin/busybox sh

# PID 1 for the Kindle Touch display test. The installed system supplies
# matching kernel modules through a read-only mount.
box=/forecast/bin/busybox
log=/run/forecast-boot.log
export PATH=/bin:/sbin:/usr/bin:/usr/sbin
export FBINK_NO_INKVIEW=1

idle() {
    while :; do "$box" sleep 30; done
}

render() {
    "$box" mdev -s
    [ -c /dev/fb0 ] || "$box" mknod /dev/fb0 c 29 0
    if /bin/forecast-fbink -f -g 'file=/forecast/sample.png'; then
        echo "Sample forecast rendered on the e-ink display"
        return 0
    fi
    echo "The e-ink rendering command failed"
    return 1
}

start_usb_log() {
    "$box" mdev -s
    if [ -c /dev/ttyGS0 ]; then
        (
            while :; do
                "$box" cat "$log" > /dev/ttyGS0
                "$box" sleep 3
            done
        ) &
    fi
}

exec >"$log" 2>&1
echo "D01200 forecast prototype"
"$box" mount -t proc proc /proc || idle
"$box" mount -t sysfs sysfs /sys || idle

if [ -f /forecast/embedded ]; then
    echo "Running from the embedded initramfs"
    "$box" uname -r
    start_usb_log
    for attempt in 1 2 3 4 5; do
        [ -d /sys/class/graphics/fb0 ] && break
        "$box" sleep 1
    done
    "$box" cat /proc/fb
    render
    idle
fi

shown=0
if [ -f /lib/modules/mxc_epdc_fb.ko ]; then
    "$box" insmod /lib/modules/eink_fb_waveform.ko
    if "$box" insmod /lib/modules/mxc_epdc_fb.ko default_panel_hw_init=1 default_update_mode=1 waveform_to_use=built-in && render; then
        shown=1
    fi
fi

for attempt in 1 2 3 4 5 6 7 8 9 10 11 12; do
    [ -r /sys/class/block/mmcblk0p1/dev ] && break
    "$box" sleep 1
done
"$box" mdev -s

for pair in 'mmcblk0 0' 'mmcblk0p1 1'; do
    set -- $pair
    [ -b "/dev/$1" ] || "$box" mknod "/dev/$1" b 179 "$2"
done
"$box" blockdev --setro /dev/mmcblk0 || idle
"$box" blockdev --setro /dev/mmcblk0p1 || idle
"$box" mount -t ext4 -o ro,noload /dev/mmcblk0p1 /stock ||
    "$box" mount -t ext3 -o ro,noload /dev/mmcblk0p1 /stock || idle
echo "Stock modules available on a read-only mount"
"$box" mkdir -p /lib/modules /lib/firmware
"$box" mount -o bind /stock/lib/modules /lib/modules || idle
if [ -d /stock/lib/firmware ]; then
    "$box" mount -o bind /stock/lib/firmware /lib/firmware
fi

if "$box" modprobe g_serial; then
    start_usb_log
fi

if [ "$shown" -eq 0 ]; then
    "$box" modprobe eink_fb_waveform
    "$box" modprobe mxc_epdc_fb default_panel_hw_init=1 default_update_mode=1 waveform_to_use=built-in || idle
    render
fi
idle
