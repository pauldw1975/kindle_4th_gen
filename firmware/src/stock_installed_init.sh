#!/bin/busybox sh

box=/bin/busybox
system=/run/system

prepare_system() {
    cd /boot || return 1
    "$box" sha256sum -c system.sha256 || return 1
    "$box" mount -t tmpfs -o size=96m,mode=0755 tmpfs /run || return 1
    "$box" mkdir "$system" || return 1
    "$box" tar -xzf system.tar.gz -C "$system" || return 1
    [ -x "$system/init" ] && [ -x "$system/probe/bin/busybox" ]
}

if [ "$1" = --prepare ]; then
    prepare_system
    exit $?
fi

if prepare_system; then
    echo 'System: factory startup entered the installed ext3 system.' > "$system/probe/system-startup-status"
    exec "$box" chroot "$system" /init
fi
echo 'Kindle system initialization failed.' >&2
while :; do "$box" sleep 60; done
