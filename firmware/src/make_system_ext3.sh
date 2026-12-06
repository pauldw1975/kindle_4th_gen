#!/bin/busybox sh

box=/bin/busybox
set -eu
trap 'echo "Kindle ext3 image build failed"; "$box" poweroff -f' EXIT
"$box" mount -t proc proc /proc
"$box" mount -t sysfs sysfs /sys
"$box" mount -t devtmpfs devtmpfs /dev
"$box" modprobe virtio_blk
[ -b /dev/vda ]

/sbin/mke2fs -q -F -t ext3 -b 4096 -I 128 -O none,has_journal,filetype,sparse_super \
    -E lazy_itable_init=0,lazy_journal_init=0 -L KindleCustom -d /stage /dev/vda
/sbin/e2fsck -fn /dev/vda

"$box" mkdir -p /verify /unpacked
"$box" modprobe ext4
"$box" mount -t ext4 -o ro,noload /dev/vda /verify
cd /verify/boot
"$box" sha256sum -c system.sha256
"$box" tar -xzf system.tar.gz -C /unpacked
[ -x /unpacked/init ] && [ -x /unpacked/probe/bin/busybox ]
[ -L /unpacked/dev/fb0 ] && [ -c /unpacked/dev/fb/0 ]
[ -x /verify/sbin/init ] && [ -c /verify/dev/console ]
"$box" sh -n /verify/sbin/init
"$box" sh -n /unpacked/init
cd /
"$box" umount /verify
"$box" sync
echo 'Kindle ext3 image passed guest checks'
trap - EXIT
exec "$box" poweroff -f
