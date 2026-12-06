#!/probe/bin/busybox sh

box=/probe/bin/busybox
package=/mnt/us/KindleCustom/KOReader
target=/probe/koreader-app
loop=/dev/loop4

verify_package() (
    cd "$package" || exit 1
    size=$("$box" stat -c %s koreader.ext3) || exit 1
    [ "$size" -ge 8388608 ] && [ "$size" -le 134217728 ] && [ "$((size % 4096))" -eq 0 ] || exit 1
    actual=$("$box" sha256sum koreader.ext3) || exit 1
    printf '%s\n' "$actual" | "$box" cmp -s SHA256SUMS -
)

detach_package() {
    if "$box" losetup "$loop" >/dev/null 2>&1; then
        "$box" losetup -d "$loop"
    fi
}

case "$1" in
    mount)
        verify_package || exit 1
        "$box" mkdir -p "$target" || exit 1
        [ -b "$loop" ] || "$box" mknod "$loop" b 7 4 || exit 1
        "$box" losetup -r "$loop" "$package/koreader.ext3" || exit 1
        "$box" mount -t ext3 -o ro,nosuid,nodev "$loop" "$target" ||
            { detach_package; exit 1; }
        if [ -f "$target/.kindle-custom-koreader-v1" ] && [ -x "$target/luajit" ] && [ -s "$target/reader.lua" ]; then
            exit 0
        fi
        "$box" umount "$target" && detach_package
        exit 1
        ;;
    unmount)
        "$box" umount "$target" && detach_package
        ;;
    *) exit 1 ;;
esac
