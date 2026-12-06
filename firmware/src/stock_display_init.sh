#!/probe/bin/busybox sh

box=/probe/bin/busybox
modules=/lib/modules
log=/probe/display.log

if [ "$1" = draw ]; then
    echo 'Mounting proc and sysfs'
    [ -d /proc/self ] || "$box" mount -t proc proc /proc || exit 1
    [ -d /sys/class ] || "$box" mount -t sysfs sysfs /sys || exit 1

    if [ -d /sys/module/eink_fb_waveform ]; then
        echo 'Using the e-ink waveform module loaded during factory startup'
    else
        echo 'Loading the stock e-ink waveform module'
        "$box" insmod "$modules/eink_fb_waveform.ko" || exit 2
    fi
    waveform_log=/probe/panel-waveform-status
    if [ -x /probe/stage-panel-waveform ]; then
        if /probe/stage-panel-waveform > "$waveform_log" 2>&1; then
            echo 'Factory waveform cache staged in RAM.' >> "$waveform_log"
            if [ -d /sys/module/mxc_epdc_fb ]; then
                "$box" rmmod mxc_epdc_fb >> "$waveform_log" 2>&1 ||
                    echo 'The active framebuffer is still in use.' >> "$waveform_log"
            fi
        else
            "$box" rm -f /mnt/wfm/waveform_to_use.gz
            echo 'Factory cache unavailable. Trying the stock driver waveform selection.' >> "$waveform_log"
        fi
        if [ -d /sys/module/mxc_epdc_fb ]; then
            echo 'Using the active EPDC framebuffer.' >> "$waveform_log"
        elif ! "$box" insmod "$modules/mxc_epdc_fb.ko" default_panel_hw_init=1 default_update_mode=1 >> "$waveform_log" 2>&1; then
            echo 'Stock driver initialization failed. Trying the built-in waveform.' >> "$waveform_log"
        fi
    fi
    if [ ! -d /sys/module/mxc_epdc_fb ]; then
        "$box" insmod "$modules/mxc_epdc_fb.ko" default_panel_hw_init=1 \
            default_update_mode=1 waveform_to_use=built-in || exit 3
    fi
    for field in path version; do
        if [ -r "/proc/wf/$field" ]; then
            printf 'Waveform %s: ' "$field" >> "$waveform_log"
            "$box" cat "/proc/wf/$field" >> "$waveform_log"
        fi
    done
    "$box" dmesg | "$box" grep -i 'waveform' | "$box" tail -n 6 >> "$waveform_log"

    echo 'Checking the framebuffer'
    "$box" cat /proc/fb
    [ -c /dev/fb0 ] || exit 4
    echo 'Drawing the startup image'
    exec /probe/bin/draw-forecast
fi

"$box" timeout -s KILL -t 25 "$box" sh /init draw >"$log" 2>&1
status=$?
{
    echo "Display command exit status $status"
    "$box" cat "$log"
    "$box" dmesg | "$box" tail -n 20
} > /probe/display-report.txt
"$box" dd if=/probe/display-report.txt of=/probe/signal.fat bs=512 seek=18 count=8 conv=notrunc

exec /probe/init
