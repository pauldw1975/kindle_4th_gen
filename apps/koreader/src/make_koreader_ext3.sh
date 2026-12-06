#!/bin/busybox sh

box=/bin/busybox
set -eu
trap 'echo "KOReader ext3 image build failed"; "$box" poweroff -f' EXIT
"$box" mount -t proc proc /proc
"$box" mount -t sysfs sysfs /sys
"$box" mount -t devtmpfs devtmpfs /dev
"$box" modprobe virtio_blk
[ -b /dev/vda ]

/sbin/mke2fs -q -F -t ext3 -b 4096 -I 128 -O none,has_journal,filetype,sparse_super \
    -E lazy_itable_init=0,lazy_journal_init=0 -L KOReader -d /stage /dev/vda
/sbin/e2fsck -fn /dev/vda

"$box" mkdir /verify
"$box" modprobe ext4
"$box" mount -t ext4 -o ro,noload /dev/vda /verify
cd /verify
[ -x luajit ] && [ -f reader.lua ] && [ -f .kindle-custom-koreader-v1 ]
"$box" sha256sum -c /reader-files.sha256 >/dev/null
cd /
"$box" umount /verify
echo 'KOReader ext3 image passed guest checks'
trap - EXIT
exec "$box" poweroff -f
