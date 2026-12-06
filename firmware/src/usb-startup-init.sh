#!/forecast/bin/busybox sh

box=/forecast/bin/busybox

idle() {
    while :; do "$box" sleep 30; done
}

"$box" mount -t sysfs sysfs /sys || idle
tty=/sys/class/tty/ttyGS0/dev
for attempt in 1 2 3 4 5 6 7 8 9 10; do
    [ -r "$tty" ] && break
    "$box" sleep 1
done

IFS=: read -r major minor < "$tty" || idle
"$box" mknod /dev/ttyGS0 c "$major" "$minor" || idle

while :; do
    {
        echo 'D01200 Linux USB startup confirmed'
        "$box" uname -r
    } > /dev/ttyGS0
    "$box" sleep 2
done
