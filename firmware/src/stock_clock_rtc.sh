#!/probe/bin/busybox sh

box=/probe/bin/busybox
rtc=/dev/rtc0
if [ ! -c "$rtc" ]; then
    read -r number < /sys/class/rtc/rtc0/dev || exit 1
    "$box" mknod "$rtc" c "${number%:*}" "${number#*:}" || [ -c "$rtc" ] || exit 1
fi
exec "$box" hwclock "$1" -u -f "$rtc"
