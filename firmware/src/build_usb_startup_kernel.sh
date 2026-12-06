#!/bin/sh
set -eu

if [ "$#" -ne 5 ]; then
    echo "Usage: $0 KERNEL_SOURCE FORECAST_ROOT USB_INIT CROSS_PREFIX OUTPUT" >&2
    exit 2
fi

source_dir=$1
forecast_root=$2
usb_init=$3
export ARCH=arm CROSS_COMPILE=$4
output=$5
driver=$source_dir/drivers/video/mxc/mxc_epdc_fb.c

cd "$source_dir"
grep -Fx "CONFIG_INITRAMFS_SOURCE=\"$forecast_root\"" .config
grep -qx 'CONFIG_USB_G_SERIAL=y' .config
grep -qx '# CONFIG_MMC is not set' .config

work=$(mktemp -d "$(dirname "$forecast_root")/usb-startup.XXXXXX")
restore_forecast() {
    if [ -f "$work/mxc_epdc_fb.c" ]; then
        cp "$work/mxc_epdc_fb.c" "$driver"
    fi
    if [ -d "$work/forecast-root" ]; then
        if [ -d "$forecast_root" ]; then
            mv "$forecast_root" "$work/usb-root"
        fi
        mv "$work/forecast-root" "$forecast_root"
        touch "$forecast_root"
    fi
}
trap restore_forecast EXIT

cp "$driver" "$work/mxc_epdc_fb.c"
awk '
    /^static int __init mxc_epdc_fb_init\(void\)$/ { in_init = 1 }
    in_init && /return platform_driver_register\(&mxc_epdc_fb_driver\);/ {
        sub(/return platform_driver_register\(&mxc_epdc_fb_driver\);/, "return 0;")
        changed++
    }
    in_init && /^}$/ { in_init = 0 }
    { print }
    END { if (changed != 1) exit 1 }
' "$work/mxc_epdc_fb.c" > "$driver"

mv "$forecast_root" "$work/forecast-root"
mkdir -p "$forecast_root/dev" "$forecast_root/sys" "$forecast_root/forecast/bin"
cp -p "$work/forecast-root/forecast/bin/busybox" "$forecast_root/forecast/bin/busybox"
cp "$usb_init" "$forecast_root/init"
chmod 755 "$forecast_root/init"
mknod "$forecast_root/dev/console" c 5 1

echo 'Building with USB serial and the EPDC driver registration bypassed'
make -j10 HOSTCFLAGS='-O2 -fcommon' zImage
mkimage -A arm -O linux -T kernel -C none -a 0x70008000 -e 0x70008000 \
    -n 'Linux-D01200-USB-Startup' -d arch/arm/boot/zImage "$output"
cp usr/initramfs_data.cpio.lzma "${output%.uImage}.cpio.lzma"
sha256sum "$output"
