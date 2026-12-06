#!/probe/bin/busybox sh

KINDLE_LOAD_INSTALL_CHECKS=yes
. /probe/install-checks

write_main_partition() {
    read -r operation < /probe/write-operation || return 1
    case "$operation" in
        install)
            blocks=64
            image="$userstore/system.ext3"
            manifest=/probe/system.sha256
            check_target && check_install_image && check_recovery_image || return 1
            ;;
        restore)
            blocks=350
            image="$userstore/Recovery/MAIN.BIN"
            manifest=/probe/main.sha256
            check_target && check_recovery_image || return 1
            ;;
        *) return 1 ;;
    esac
    read -r expected filename < "$manifest" || return 1

    (
        trap '"$box" blockdev --setro "$disk"' EXIT
        "$box" blockdev --setrw "$disk" && [ "$("$box" blockdev --getro "$disk")" -eq 0 ] || exit 1
        echo "Writing $blocks MiB to the main system partition."
        "$box" dd if="$image" of="$disk" bs=1048576 count="$blocks" conv=notrunc || exit 1
        "$box" sync && "$box" blockdev --flushbufs "$disk" || exit 1
    ) || return 1
    [ "$("$box" blockdev --getro "$disk")" -eq 1 ] || return 1

    actual=$("$box" dd if="$disk" bs=1048576 count="$blocks" | "$box" sha256sum) || return 1
    [ "${actual%% *}" = "$expected" ] || { echo 'The written bytes failed read-back verification.'; return 1; }
    echo "System: $operation write verified."
}

{
    if ! write_main_partition; then
        echo 'System: write failed or did not pass verification.'
    fi
} > /probe/display-report.txt 2>&1
"$box" dd if=/probe/display-report.txt of=/probe/signal.fat bs=512 seek=18 count=8 conv=notrunc
exec /probe/init
