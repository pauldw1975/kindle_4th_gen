"""Build a D01200 ext3 system image and its reversible USB preview."""

import argparse
import gzip
import hashlib
import io
import os
from pathlib import Path
import stat
import struct
import subprocess
import tarfile
import tempfile

from build_reader_probe import add_file
from build_stock_display_probe import cpio_entry, probe_entries
from source_files import source


KERNEL_SHA256 = "5ae4a4b20f4cf1c4fc285d87261873416869867712f0427ccf3ee2e03ae3e404"
ALPINE_SHA256 = "93ccf2243ee4fc19c78063774f92ff3d328390bae76bda5bfeaf42db46ce5059"
IMAGE_SIZE = 64 * 1024 * 1024
STOCK_MODULES = {
    "arcotg_udc.ko", "g_file_storage.ko", "eink_fb_waveform.ko", "mxc_epdc_fb.ko", "whitney_button.ko",
}
STOCK_DEVICES = {"dev/console", "dev/null", "dev/zero", "dev/tty", "dev/fb", "dev/fb/0", "dev/fb0", "dev/input"}
GUEST_PACKAGES = (
    "e2fsprogs-1.47.2-r2", "e2fsprogs-libs-1.47.2-r2", "libblkid-2.41.6-r1",
    "libcom_err-1.47.2-r2", "libuuid-2.41.6-r1",
)


def digest(data):
    return hashlib.sha256(data).hexdigest()


def kernel_files(data):
    if digest(data) != KERNEL_SHA256:
        raise ValueError("The stock kernel does not match the verified D01200 image")
    # This is the start of the uncompressed newc archive in the verified kernel.
    offset = 0x19080
    while data[offset:offset + 6] == b"070701":
        fields = [int(data[pos:pos + 8], 16) for pos in range(offset + 6, offset + 110, 8)]
        name_end = offset + 110 + fields[11]
        name = data[offset + 110:name_end - 1].decode("ascii").lstrip("/")
        if name == "TRAILER!!!":
            return
        start = (name_end + 3) & ~3
        end = start + fields[6]
        yield name, fields[1], data[start:end], (fields[9], fields[10])
        offset = (end + 3) & ~3
    raise ValueError("The stock kernel's embedded archive did not end as expected")


def system_tar(entries, kernel):
    files = {name: (mode, data, (0, 0)) for name, (mode, data) in entries.items()}
    for name in ("dev", "proc", "sys", "lib", "lib/modules"):
        files.setdefault(name, (stat.S_IFDIR | 0o755, b"", (0, 0)))
    for name, mode, data, device in kernel_files(kernel):
        if name in STOCK_DEVICES or name in {f"lib/modules/{module}" for module in STOCK_MODULES}:
            files[name] = mode, data, device
    if any(f"lib/modules/{module}" not in files for module in STOCK_MODULES) or STOCK_DEVICES - files.keys():
        raise ValueError("The verified kernel is missing a required hardware file")
    files["init"] = stat.S_IFREG | 0o755, source("stock_reader_init.sh"), (0, 0)
    output = io.BytesIO()
    with gzip.GzipFile(fileobj=output, mode="wb", mtime=0) as compressed:
        with tarfile.open(fileobj=compressed, mode="w|", format=tarfile.USTAR_FORMAT) as archive:
            for name, (mode, data, device) in sorted(files.items()):
                member = tarfile.TarInfo(name)
                member.mode = stat.S_IMODE(mode)
                kinds = {stat.S_IFDIR: tarfile.DIRTYPE, stat.S_IFLNK: tarfile.SYMTYPE,
                         stat.S_IFCHR: tarfile.CHRTYPE, stat.S_IFBLK: tarfile.BLKTYPE, stat.S_IFREG: tarfile.REGTYPE}
                member.type = kinds[stat.S_IFMT(mode)]
                if member.issym():
                    member.linkname = data.decode("utf-8")
                if member.isdev():
                    member.devmajor, member.devminor = device
                member.size = len(data) if member.isfile() else 0
                archive.addfile(member, io.BytesIO(data) if member.isfile() else None)
    return output.getvalue()


def guest_tools(iso):
    files = {}
    for package in GUEST_PACKAGES:
        member = f"apks/x86_64/{package}.apk"
        try:
            data = subprocess.check_output(["7z.exe", "x", "-so", str(iso), member])
        except OSError:
            if os.name != "nt":
                raise
            tar = Path(os.environ["SystemRoot"]) / "System32/tar.exe"
            data = subprocess.check_output([str(tar), "-xOf", str(iso), member])
        with tarfile.open(fileobj=io.BytesIO(gzip.decompress(data)), ignore_zeros=True) as archive:
            for entry in archive:
                if entry.isfile() and entry.name in ("sbin/mke2fs", "sbin/e2fsck", "etc/mke2fs.conf"):
                    add_file(files, entry.name, archive.extractfile(entry).read(), entry.mode)
                elif entry.name.startswith("usr/lib/"):
                    if entry.isfile():
                        add_file(files, entry.name, archive.extractfile(entry).read(), entry.mode)
                    elif entry.issym():
                        add_file(files, entry.name, entry.linkname.encode("utf-8"), entry.mode, stat.S_IFLNK)
    return files


def write_archive(files, output, devices=None):
    devices = devices or {}
    for index, (name, (mode, data)) in enumerate(files.items(), 1):
        output.write(cpio_entry(name, index, mode, data, devices.get(name, (0, 0))))
    output.write(cpio_entry("TRAILER!!!", len(files) + 1, 0))


def write_usb_probe(files, startup, output, extra_files=None):
    wrapper = {}
    for path in ("probe/bin/busybox", "probe/init", "probe/signal.fat"):
        mode, data = files[path]
        add_file(wrapper, path, data, stat.S_IMODE(mode))
    add_file(wrapper, "init", source(startup), 0o755)
    for name, (data, permissions) in (extra_files or {}).items():
        add_file(wrapper, name, data, permissions)
    with output.open("wb") as handle, gzip.GzipFile(fileobj=handle, mode="wb", mtime=0) as archive:
        write_archive(wrapper, archive)


def ext3_guest_files(vm, script, script_source):
    iso = vm / "alpine.iso"
    if digest(iso.read_bytes()) != ALPINE_SHA256:
        raise ValueError("The Alpine build ISO does not match its verified SHA-256")
    files = guest_tools(iso)
    add_file(files, script, source(script_source), 0o755)
    return files


def build_ext3(vm, image, files, script, success, devices=None):
    with (
        tempfile.NamedTemporaryFile(prefix="kindle-initrd-", dir=image.parent, delete_on_close=False) as initrd_file,
        tempfile.NamedTemporaryFile(prefix="kindle-ext3-", dir=image.parent, delete_on_close=False) as disk_file,
    ):
        initrd = Path(initrd_file.name)
        disk = Path(disk_file.name)
        prefix = (vm / "boot/initramfs-virt").read_bytes()
        initrd_file.write(prefix + b"\0" * (-len(prefix) % 4))
        write_archive(files, initrd_file, devices)
        disk_file.truncate(IMAGE_SIZE)
        initrd_file.close()
        disk_file.close()
        guest = subprocess.run(
            [str(vm / "qemu/qemu-system-x86_64.exe"), "-m", "384", "-display", "none", "-serial", "stdio",
             "-monitor", "none", "-nic", "none", "-no-reboot",
             "-kernel", str(vm / "boot/vmlinuz-virt"), "-initrd", str(initrd),
             "-append", f"console=ttyS0 quiet rdinit=/{script}",
             "-drive", f"if=virtio,format=raw,file={disk}"],
            capture_output=True, timeout=85,
        )
        log = (guest.stdout + guest.stderr).decode(errors="replace")
        if guest.returncode or success not in log:
            raise RuntimeError(log[-4000:])
        data = disk.read_bytes()
        superblock = data[1024:2048]
        if len(data) != IMAGE_SIZE or superblock[56:58] != b"\x53\xef" or struct.unpack_from("<3I", superblock, 92) != (4, 2, 1):
            raise ValueError("The ext3 superblock uses unexpected features")
        image.write_bytes(data)


def make_ext3(vm, image, busybox, payload):
    script = "build-kindle-image"
    files = ext3_guest_files(vm, script, "make_system_ext3.sh")
    add_file(files, "stage/bin/busybox", busybox, 0o755)
    add_file(files, "stage/sbin/init", source("stock_installed_init.sh"), 0o755)
    add_file(files, "stage/boot/system.tar.gz", payload)
    add_file(files, "stage/boot/system.sha256", f"{digest(payload)}  system.tar.gz\n".encode("ascii"))
    for directory in ("stage/dev", "stage/run"):
        files[directory] = stat.S_IFDIR | 0o755, b""
    for name, mode in (("stage/dev/console", 0o600), ("stage/dev/null", 0o666)):
        files[name] = stat.S_IFCHR | mode, b""
    build_ext3(vm, image, files, script, "Kindle ext3 image passed guest checks",
               {"stage/dev/console": (5, 1), "stage/dev/null": (1, 3)})


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base", type=Path, required=True)
    parser.add_argument("--base-sha256", required=True)
    parser.add_argument("--kernel", type=Path, required=True)
    parser.add_argument("--vm", type=Path, required=True)
    parser.add_argument("--image", type=Path, required=True)
    parser.add_argument("--preview", type=Path, required=True)
    parser.add_argument("--backup-probe", type=Path, help="Also build a USB probe to copy the original main partition.")
    args = parser.parse_args()
    files = {name: (mode, data) for name, mode, data in probe_entries(
        args.base.read_bytes(), expected_sha256=args.base_sha256,
    )}
    busybox = files["probe/bin/busybox"][1]
    payload = system_tar(files, args.kernel.read_bytes())
    make_ext3(args.vm, args.image, busybox, payload)
    image_digest = digest(args.image.read_bytes())
    write_usb_probe(files, "stock_system_preview.sh", args.preview, {
        "probe/persistent-storage": (source("stock_persistent_storage.sh"), 0o755),
        "probe/system.sha256": (f"{image_digest}  system.ext3\n".encode("ascii"), 0o644),
    })
    if args.backup_probe:
        write_usb_probe(files, "stock_main_partition_backup.sh", args.backup_probe, {
            "probe/persistent-storage": (source("stock_persistent_storage.sh"), 0o755),
        })
    print(f"{args.image.name} ({args.image.stat().st_size:,} bytes, SHA-256 {image_digest})")
    print(f"{args.preview.name} ({args.preview.stat().st_size:,} bytes, SHA-256 {digest(args.preview.read_bytes())})")


if __name__ == "__main__":
    main()
