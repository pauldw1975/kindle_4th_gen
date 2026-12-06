#!/bin/sh
set -eu

if [ "$#" -ne 5 ]; then
    echo "Usage: $0 KERNEL_SOURCE KINDLE_CONFIG FORECAST_ROOT CROSS_PREFIX JOBS" >&2
    exit 2
fi

source_dir=$1
config=$2
forecast_root=$3
export ARCH=arm CROSS_COMPILE=$4
jobs=$5

"${CROSS_COMPILE}gcc" --version | head -n 1
cd "$source_dir"
cp "$config" .config

set_config() {
    key=$1
    value=$2
    sed -i "/^$key=/d; /^# $key is not set$/d" .config
    printf '%s=%s\n' "$key" "$value" >> .config
}

set_config CONFIG_LOCALVERSION '"-d01200-forecast"'
set_config CONFIG_INITRAMFS_SOURCE "\"$forecast_root\""
set_config CONFIG_CMDLINE '"console=ttymxc0,115200n8 consoleblank=0 rdinit=/init eink=fslepdc video=mxcepdcfb:E60,bpp=8,x_mem=2M mxc_epdc_fb.default_panel_hw_init=1 mxc_epdc_fb.default_update_mode=1 mxc_epdc_fb.waveform_to_use=built-in"'
set_config CONFIG_FB_EINK y
set_config CONFIG_FB_EINK_WAVEFORM y
set_config CONFIG_FB_MXC y
set_config CONFIG_FB_MXC_EINK_PANEL y
set_config CONFIG_USB_GADGET y
set_config CONFIG_USB_ARC y
set_config CONFIG_USB_G_SERIAL y
set_config CONFIG_MMC n

yes '' | make HOSTCFLAGS='-O2 -fcommon' oldconfig
for required in CONFIG_FB_EINK CONFIG_FB_EINK_WAVEFORM CONFIG_FB_MXC_EINK_PANEL CONFIG_USB_ARC CONFIG_USB_G_SERIAL; do
    grep -qx "$required=y" .config
done
grep -qx '# CONFIG_MMC is not set' .config
grep -Fx "CONFIG_INITRAMFS_SOURCE=\"$forecast_root\"" .config
echo 'D01200 embedded configuration verified'
make -j"$jobs" HOSTCFLAGS='-O2 -fcommon' uImage
