#!/probe/bin/busybox sh

box=/probe/bin/busybox
disk=/dev/mmcblk0p1
sys=/sys/class/block/mmcblk0p1
userstore=/mnt/us/KindleCustom

check_target() {
    "$box" sh /probe/persistent-storage userstore || return 1
    read -r start < "$sys/start" && read -r size < "$sys/size" &&
        [ "$start" -eq 65536 ] && [ "$size" -eq 716800 ] ||
        { echo 'The main partition geometry did not match.'; return 1; }
    read -r numbers < "$sys/dev" || return 1
    [ -b "$disk" ] || "$box" mknod "$disk" b "${numbers%:*}" "${numbers#*:}" || return 1
    [ -r /proc/self/mountinfo ] || return 1
    if "$box" awk -v device="$numbers" '$3 == device { found=1 } END { exit !found }' /proc/self/mountinfo; then
        echo 'The main partition is mounted.'
        return 1
    fi
    "$box" blockdev --setro "$disk" && [ "$("$box" blockdev --getro "$disk")" -eq 1 ] || return 1
    echo 'The 350 MiB main partition matches the recorded layout and is unmounted and read-only.'
}

check_install_image() {
    [ "$("$box" od -An -tu2 -j 1080 -N 2 "$disk")" -eq 61267 ] || return 1
    cd "$userstore" || return 1
    [ "$("$box" stat -c %s system.ext3)" -eq 67108864 ] &&
        "$box" sha256sum -c /probe/system.sha256 || return 1
    echo 'The 64 MiB install image matches the tested build.'
}

check_recovery_image() {
    cd "$userstore/Recovery" || return 1
    [ "$("$box" stat -c %s MAIN.BIN)" -eq 367001600 ] &&
        "$box" sha256sum -c /probe/main.sha256 || return 1
    echo 'The full stock recovery image matches the laptop backup.'
}

[ "${KINDLE_LOAD_INSTALL_CHECKS:-}" != yes ] || return 0

{
    echo 'System: read-only install and recovery preflight.'
    if check_target && check_install_image && check_recovery_image; then
        echo 'System: preflight passed.'
    else
        echo 'System: preflight failed.'
    fi
} > /probe/display-report.txt 2>&1
"$box" dd if=/probe/display-report.txt of=/probe/signal.fat bs=512 seek=18 count=8 conv=notrunc
exec /probe/init
