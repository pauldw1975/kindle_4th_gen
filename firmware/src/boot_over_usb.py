"""Transfer and boot a D01200 RAM image over barebox's USB serial console."""

import argparse
from binascii import crc_hqx
from pathlib import Path
import re
import time

import serial
from serial.tools import list_ports


BAREBOX_PROMPT = b"Amazon Kindle D01200:/"
ARCHIVE_NAME = "forecast.cpio.gz"
EMBEDDED_KERNEL_NAME = "kindle-d01200-forecast.uImage"
USB_STARTUP_KERNEL_NAME = "kindle-d01200-usb-startup.uImage"
RAM_BOOT_ARGUMENTS = "root=/dev/ram0 ro rdinit=/forecast-init init=/forecast-init"
STOCK_PROBE_ARGUMENTS = "root=/dev/mmcblk0p1 rootwait ro rdinit=/probe/init"
EMBEDDED_BOOT_ARGUMENTS = (
    "rdinit=/init mxc_epdc_fb.default_panel_hw_init=1 "
    "mxc_epdc_fb.default_update_mode=1 mxc_epdc_fb.waveform_to_use=built-in"
)
ACK, NAK, CANCEL, EOT = b"\x06", b"\x15", b"\x18", b"\x04"


def receive(port, markers, timeout):
    received = bytearray()
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        received.extend(port.read(1))
        for marker in markers:
            if received.endswith(marker):
                return marker, bytes(received)
    raise TimeoutError(f"Timed out waiting for {markers!r}: {bytes(received[-300:])!r}")


def type_command(port, command):
    # Pace the command so the legacy USB console receives each character.
    for character in (" " + command + "\r").encode("ascii"):
        port.write(bytes([character]))
        time.sleep(0.025)


def run_command(port, command, timeout=10):
    type_command(port, command)
    _, received = receive(port, (BAREBOX_PROMPT,), timeout)
    return received.decode("ascii", errors="replace")


def capture_kernel_handoff(port, timeout=5):
    # The last console lines are printed just before barebox shuts down USB.
    received = bytearray()
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        try:
            received.extend(port.read(1))
        except serial.SerialException:
            break
        if received.endswith((b"arch_number: 2955\r\n", b"arch_number: 2955\n")):
            break
    return received.decode("ascii", errors="replace")


def send_packet(port, sequence, data):
    size = 128 if len(data) <= 128 else 1024
    block = data.ljust(size, b"\x00")
    checksum = crc_hqx(block, 0).to_bytes(2, "big")
    sequence %= 256
    packet = bytes((1 if size == 128 else 2, sequence, 255 - sequence)) + block + checksum
    for _ in range(6):
        port.write(packet)
        marker, _ = receive(port, (ACK, NAK, CANCEL), 8)
        if marker == ACK:
            return
        if marker == CANCEL:
            break
    raise RuntimeError(f"Barebox rejected Y-Modem block {sequence}")


def upload(port, filename, payload):
    run_command(port, "cd /")
    type_command(port, "loady -t usbserial")
    receive(port, (b"bps...\r\n", b"bps...\n"), 8)
    receive(port, (b"C",), 8)
    metadata = f"{filename}\0{len(payload)}\0".encode("ascii")
    send_packet(port, 0, metadata)
    receive(port, (b"C",), 8)
    for sequence, offset in enumerate(range(0, len(payload), 1024), 1):
        send_packet(port, sequence, payload[offset:offset + 1024])
        if sequence % 128 == 0:
            print(f"Transferred {min(offset + 1024, len(payload)):,} of {len(payload):,} bytes", flush=True)
    port.write(EOT)
    marker, _ = receive(port, (ACK, NAK), 8)
    if marker == NAK:
        port.write(EOT)
        receive(port, (ACK,), 8)
    receive(port, (b"C",), 8)
    send_packet(port, 0, b"")
    receive(port, (BAREBOX_PROMPT,), 10)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("image", type=Path, help="Gzip CPIO RAM archive or embedded kernel image")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--embedded-kernel", action="store_true", help="Boot a local uImage with its own initramfs")
    mode.add_argument("--stock-probe", action="store_true",
                      help="Use the stock kernel with a D01200 preview or maintenance archive")
    parser.add_argument("--reboot-probe-seconds", type=int, help="Use BusyBox to restart after this delay in the USB startup image")
    parser.add_argument("--dry-run", action="store_true", help="Transfer and validate the boot without starting Linux")
    parser.add_argument("--reuse-archive", action="store_true", help="Use the file already transferred to barebox RAM")
    args = parser.parse_args()

    payload = args.image.read_bytes()
    if args.embedded_kernel:
        if len(payload) < 64 or payload[:4] != b"\x27\x05\x19\x56":
            parser.error("The embedded kernel must be a U-Boot uImage")
        header_name = payload[32:64].rstrip(b"\0")
        if header_name == b"Linux-D01200-USB-Startup":
            filename = USB_STARTUP_KERNEL_NAME
            startup_args = "rdinit=/init"
        else:
            filename = EMBEDDED_KERNEL_NAME
            startup_args = EMBEDDED_BOOT_ARGUMENTS
        boot_target = f"/{filename}"
    else:
        if not payload.startswith(b"\x1f\x8b"):
            parser.error("The RAM filesystem must be a gzip-compressed CPIO archive")
        filename = "kindle-stock-probe.cpio.gz" if args.stock_probe else ARCHIVE_NAME
        boot_target = f"-r /{filename} /dev/mmc2.kernel"
        startup_args = STOCK_PROBE_ARGUMENTS if args.stock_probe else RAM_BOOT_ARGUMENTS
    if args.reboot_probe_seconds is not None:
        if filename != USB_STARTUP_KERNEL_NAME:
            parser.error("--reboot-probe-seconds requires the USB startup image with --embedded-kernel")
        if not 1 <= args.reboot_probe_seconds <= 2_147_483_647:
            parser.error("The reboot delay must be a positive signed 32-bit integer")
        startup_args = f"rdinit=/forecast/bin/busybox reboot -f -d {args.reboot_probe_seconds}"
    ports = [p.device for p in list_ports.comports() if (p.vid, p.pid) == (0x0525, 0xA4A7)]
    if len(ports) != 1:
        raise RuntimeError("Expected one Kindle barebox USB serial port")

    with serial.Serial(ports[0], 115200, timeout=0.2, write_timeout=4) as port:
        port.reset_input_buffer()
        port.write(b"\r")
        receive(port, (BAREBOX_PROMPT,), 8)
        print(f"Kindle D01200 verified on {ports[0]}", flush=True)
        if not args.reuse_archive:
            upload(port, filename, payload)
        uploaded = run_command(port, f"ls -l /{filename}")
        if not re.search(rf"\b{len(payload)} /{re.escape(filename)}\b", uploaded):
            raise RuntimeError("The file in barebox RAM does not have the expected size")

        eink = () if args.stock_probe else (
            'global.linux.bootargs.eink="eink=fslepdc video=mxcepdcfb:E60,bpp=8,x_mem=2M"',
        )
        commands = (
            "global.bootm.boot_atag=true",
            "global.bootm.appendroot=false",
            "armlinux_architecture=2955",
            'armlinux_system_serial="$global.board.ocotp_serial"',
            *eink,
            f'global linux.bootargs.dyn.root="{startup_args}"',
        )
        for command in commands:
            reply = run_command(port, command)
            if any(error in reply.lower() for error in ("command not found", "no such", "invalid argument")):
                raise RuntimeError(reply)

        boot_args = run_command(port, "printenv global.linux.bootargs.dyn.root")
        if startup_args not in boot_args:
            raise RuntimeError(f"RAM-only boot arguments did not apply:\n{boot_args}")

        preview = run_command(port, f"bootm -d -v {boot_target}", timeout=30)
        print(preview.strip(), flush=True)
        expected = "Starting kernel at 0x" if args.embedded_kernel else "initrd at 0x"
        if "Dryrun. Aborted" not in preview or expected not in preview:
            raise RuntimeError("Dry run did not confirm the RAM-only Linux startup")
        if args.stock_probe and "Linux-2.6.31-rt11-lab126" not in preview:
            raise RuntimeError("Dry run did not find the expected stock Kindle kernel")
        if not args.dry_run:
            run_command(port, "global.bootm.dryrun=false")
            type_command(port, f"bootm -v {boot_target}")
            print("Issued the RAM-only Linux boot command", flush=True)
            startup = capture_kernel_handoff(port)
            if startup:
                print(startup.strip(), flush=True)
            final_args = re.search(r"^commandline: ([^\r\n]+)\r*\n", startup, re.MULTILINE)
            if final_args is None:
                print("The final Linux command line was not captured", flush=True)
            elif startup_args not in final_args.group(1):
                print("The final Linux command line is missing the requested startup arguments", flush=True)


if __name__ == "__main__":
    main()
