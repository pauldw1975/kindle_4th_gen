"""Copy a Kindle Touch D01200's eMMC startup regions to a read-only USB volume."""

import argparse
import hashlib
from pathlib import Path
import re
import stat
import struct
import zlib

import boot_over_usb as host
from build_stock_display_probe import cpio_entry, probe_entries


SECTOR = 512
STARTUP_SIZE = 0x1C41000
DEVICE_NAMES = {
    "BOOT0.BIN": "/dev/mmc2.boot0",
    "BOOT1.BIN": "/dev/mmc2.boot1",
    "STARTUP.BIN": "/dev/mmc2",
}
ARCHIVE_NAME = "kindle-startup-backup.cpio"
MARKER = b"D01200 startup backup v1\r\n"
DUMP_LINE = re.compile(rb"^([0-9a-f]{8}): ", re.I)


def make_fat(sizes):
    """Create a FAT16 volume whose files each occupy a contiguous extent."""
    cluster_sectors = 4
    cluster_bytes = SECTOR * cluster_sectors
    clusters = (31 * 1024 * 1024) // cluster_bytes
    fat_sectors = ((clusters + 2) * 2 + SECTOR - 1) // SECTOR
    root_entries = 64
    root_sector = 1 + 2 * fat_sectors
    data_sector = root_sector + root_entries * 32 // SECTOR
    total_sectors = data_sector + clusters * cluster_sectors
    disk = bytearray(total_sectors * SECTOR)
    disk[:11] = b"\xeb\x3c\x90MSDOS5.0"
    struct.pack_into("<HBHBHHBHHHII", disk, 11, SECTOR, cluster_sectors, 1, 2, root_entries,
                     total_sectors, 0xF8, fat_sectors, 32, 64, 0, 0)
    disk[36:62] = b"\x80\x00\x29\x12\x00\x02\xd0D01200SAVE FAT16   "
    disk[510:512] = b"\x55\xaa"

    root = root_sector * SECTOR
    disk[root:root + 12] = b"D01200SAVE \x08"
    fat = bytearray(fat_sectors * SECTOR)
    struct.pack_into("<HH", fat, 0, 0xFFF8, 0xFFFF)
    next_cluster = 2
    locations = {}
    for index, (name, size) in enumerate(sizes.items(), 1):
        length = (size + cluster_bytes - 1) // cluster_bytes
        end = next_cluster + length
        if end > clusters + 2:
            raise ValueError("Startup backup exceeds the FAT volume")
        for cluster in range(next_cluster, end):
            struct.pack_into("<H", fat, cluster * 2, 0xFFFF if cluster + 1 == end else cluster + 1)
        record = root + index * 32
        head, suffix = name.split(".")
        disk[record:record + 12] = (head.ljust(8) + suffix.ljust(3)).encode("ascii") + b"\x21"
        struct.pack_into("<HI", disk, record + 26, next_cluster, size)
        locations[name] = data_sector * SECTOR + (next_cluster - 2) * cluster_bytes
        next_cluster = end
    for fat_start in (SECTOR, (1 + fat_sectors) * SECTOR):
        disk[fat_start:fat_start + len(fat)] = fat
    marker_position = locations.pop("BACKUP.TXT")
    disk[marker_position:marker_position + len(MARKER)] = MARKER
    return disk, locations


def make_archive(base, sizes):
    sizes = {"BACKUP.TXT": len(MARKER), **sizes}
    disk, locations = make_fat(sizes)
    payload = bytearray()
    for index, (name, mode, data) in enumerate(probe_entries(base), 1):
        if name == "probe/signal.fat":
            start = len(payload) + ((110 + len(name) + 1 + 3) & ~3)
            locations = {entry: start + offset for entry, offset in locations.items()}
            data = disk
        payload.extend(cpio_entry(name, index, mode, data))
    payload.extend(cpio_entry("TRAILER!!!", index + 1, 0))
    return payload, locations


def read_sectors(port, device, offset, size):
    host.type_command(port, f"md -b -s {device} {offset}+{size}")
    _, serial_data = host.receive(port, (host.BAREBOX_PROMPT,), 15)
    result = bytearray()
    for line in serial_data.splitlines():
        match = DUMP_LINE.match(line)
        if match:
            if int(match[1], 16) != offset + len(result):
                raise ValueError("The USB console skipped a storage read position")
            result.extend(bytes.fromhex(line[9:61].decode("ascii")))
    if len(result) != size:
        raise ValueError("The USB console returned an incomplete sector sample")
    return bytes(result)


def validate_partition_table(mbr, disk_size):
    if mbr[-2:] != b"\x55\xaa":
        raise ValueError("The installed eMMC lacks the expected DOS partition signature")
    for index in range(4):
        offset = 446 + 16 * index
        _, first, count = struct.unpack_from("<B3xII", mbr, offset + 4)
        if count and (first * SECTOR < STARTUP_SIZE or (first + count) * SECTOR > disk_size):
            raise ValueError("The live partition table overlaps the reserved startup area or exceeds the device")


def prepare_backup(base, destination, reuse_snapshot=False):
    from serial import Serial
    from serial.tools import list_ports

    ports = [port.device for port in list_ports.comports() if (port.vid, port.pid) == (0x0525, 0xA4A7)]
    if len(ports) != 1:
        raise RuntimeError("Expected one D01200 barebox USB serial port")
    with Serial(ports[0], 115200, timeout=0.2, write_timeout=4) as port:
        port.reset_input_buffer()
        port.write(b"\r")
        host.receive(port, (host.BAREBOX_PROMPT,), 8)
        listing = host.run_command(port, "ls -l /dev/mmc2 /dev/mmc2.boot0 /dev/mmc2.boot1")
        sizes = {}
        for name, device in DEVICE_NAMES.items():
            match = re.search(rf"\b(\d+)\s+{re.escape(device)}\s*$", listing, re.MULTILINE)
            if not match:
                raise ValueError("A required storage area was absent from the RAM console")
            sizes[name] = int(match[1])
        disk_size = sizes["STARTUP.BIN"]
        sizes["STARTUP.BIN"] = STARTUP_SIZE
        validate_partition_table(read_sectors(port, DEVICE_NAMES["STARTUP.BIN"], 0, SECTOR), disk_size)
        if sizes["BOOT0.BIN"] != 1024 * 1024 or sizes["BOOT1.BIN"] != 1024 * 1024:
            raise ValueError("The boot areas do not match the measured D01200 device")
        print(f"Identified the partition table, two boot areas, and reserved startup region on {ports[0]}.", flush=True)

        payload, locations = make_archive(base, sizes)
        if reuse_snapshot:
            staged = host.run_command(port, f"ls -l /{ARCHIVE_NAME}")
            if f"{len(payload)} /{ARCHIVE_NAME}" not in staged:
                raise ValueError("The expected snapshot is no longer present in RAM")
        else:
            host.upload(port, ARCHIVE_NAME, payload)
        sample_manifest = []
        for name, device in DEVICE_NAMES.items():
            size = sizes[name]
            where = locations[name]
            if not reuse_snapshot:
                command = f"memcpy -b -s {device} -d /{ARCHIVE_NAME} 0 {where} {size}"
                response = host.run_command(
                    port, f"if {command}; then echo READ_OK; else echo READ_FAILED; fi", timeout=100)
                if not re.search(r"(?m)^READ_OK\r?$", response):
                    raise RuntimeError(f"Read-only snapshot failed for {name}")
            offsets = (0, size - SECTOR)
            if name == "BOOT0.BIN":
                offsets += (0x3F000, 0x40200)
            if name == "STARTUP.BIN":
                offsets += (0x41000, 0xE41000)
            for offset in offsets:
                source = read_sectors(port, device, offset, SECTOR)
                copied = read_sectors(port, "/" + ARCHIVE_NAME, where + offset, SECTOR)
                if source != copied:
                    raise ValueError(f"The RAM snapshot did not match the device for {name}")
                sample_manifest.append(f"{name} {offset} {hashlib.sha256(source).hexdigest()}")
            print(f"Read {size:,} bytes from {name} and verified sample sectors.", flush=True)

        start_args = "root=/dev/mmcblk0p1 rootwait ro"
        for command in (
            "global.bootm.boot_atag=true",
            "global.bootm.appendroot=false",
            "armlinux_architecture=2955",
            'armlinux_system_serial="$global.board.ocotp_serial"',
            f'global linux.bootargs.dyn.root="{start_args}"',
        ):
            result = host.run_command(port, command)
            if any(problem in result.lower() for problem in ("command not found", "no such", "invalid argument")):
                raise RuntimeError("The stock-kernel boot setup failed")
        target = f"-r /{ARCHIVE_NAME} /dev/mmc2.kernel"
        dry_run = host.run_command(port, f"bootm -d -v {target}", timeout=30)
        if any(marker not in dry_run for marker in ("Linux-2.6.31-rt11-lab126", "Dryrun. Aborted", "initrd at 0x")):
            raise RuntimeError("The stock-kernel boot dry run failed")
        (destination / "startup-sector-samples.txt").write_text("\n".join(sample_manifest) + "\n", encoding="ascii")
        host.run_command(port, "global.bootm.dryrun=false")
        host.type_command(port, f"bootm -v {target}")
        host.capture_kernel_handoff(port)
        print("The stock kernel is opening the backup volume for read-only USB transfer.", flush=True)


def verify_kernel(image, offset):
    header = image[offset:offset + 64]
    magic, header_crc, _, length, _, _, data_crc = struct.unpack(">7I", header[:28])
    payload = image[offset + 64:offset + 64 + length]
    if (magic != 0x27051956 or zlib.crc32(header[:4] + bytes(4) + header[8:]) != header_crc
            or len(payload) != length or zlib.crc32(payload) != data_crc):
        raise ValueError(f"Invalid kernel or kernel checksum at {offset:#x}")
    return header + payload


def copy_backup(drive, destination):
    if (drive / "BACKUP.TXT").read_bytes() != MARKER:
        raise ValueError("Unexpected marker on the read-only backup volume")
    samples = (destination / "startup-sector-samples.txt").read_text(encoding="ascii").splitlines()
    outputs = {}
    for name in DEVICE_NAMES:
        image = (drive / name).read_bytes()
        expected_length = STARTUP_SIZE if name == "STARTUP.BIN" else 1024 * 1024
        if len(image) != expected_length:
            raise ValueError(f"Unexpected saved length for {name}")
        for sample in samples:
            file, offset, expected = sample.split()
            if file == name:
                start = int(offset)
                if hashlib.sha256(image[start:start + SECTOR]).hexdigest() != expected:
                    raise ValueError(f"USB backup did not match the verified device sectors for {name}")
        outputs[name] = image
    startup = outputs["STARTUP.BIN"]
    kernel = verify_kernel(startup, 0x41000)
    if hashlib.sha256(kernel).hexdigest() != "5ae4a4b20f4cf1c4fc285d87261873416869867712f0427ccf3ee2e03ae3e404":
        raise ValueError("The imaged stock kernel differs from the verified on-device baseline")
    verify_kernel(startup, 0xE41000)
    manifest = []
    for name, image in outputs.items():
        path = destination / name
        path.write_bytes(image)
        digest = hashlib.sha256(image).hexdigest()
        if hashlib.sha256(path.read_bytes()).hexdigest() != digest:
            raise IOError(f"Saved copy read-back failed for {name}")
        manifest.append(f"{digest}  {name}")
    (destination / "startup-files.sha256").write_text("\n".join(manifest) + "\n", encoding="ascii")
    print("Verified the startup images, sampled device sectors, and both kernel checksums.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument("--probe", type=Path, help="Verified stock USB probe archive")
    source.add_argument("--drive", type=Path, help="Mounted read-only backup volume")
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--reuse-snapshot", action="store_true", help="Recheck an already populated RAM snapshot")
    args = parser.parse_args()
    if args.probe:
        prepare_backup(args.probe.read_bytes(), args.output, args.reuse_snapshot)
    else:
        copy_backup(args.drive, args.output)


if __name__ == "__main__":
    main()
