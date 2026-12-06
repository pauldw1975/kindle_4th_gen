"""Bundle the D01200 installer, recovery writer, and USB library maintenance boot."""

import argparse
from pathlib import Path
import re

from build_system_image import digest, source, write_usb_probe
from build_stock_display_probe import probe_entries


SYSTEM_SIZE = 64 * 1024 * 1024


def sha256_value(value):
    if not re.fullmatch(r"[a-fA-F0-9]{64}", value):
        raise argparse.ArgumentTypeError("Expected a 64-digit SHA-256 digest")
    return value.lower()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base", type=Path, required=True)
    parser.add_argument("--base-sha256", type=sha256_value, required=True)
    parser.add_argument("--system", type=Path, required=True)
    parser.add_argument("--system-sha256", type=sha256_value, required=True)
    parser.add_argument("--backup-sha256", type=sha256_value, required=True)
    parser.add_argument("--output", type=Path, required=True, help="Directory for the USB RAM archives.")
    args = parser.parse_args()
    data = args.system.read_bytes()
    if len(data) != SYSTEM_SIZE or digest(data) != args.system_sha256:
        parser.error("The system image does not match the verified size and digest")
    files = {name: (mode, contents) for name, mode, contents in probe_entries(
        args.base.read_bytes(), expected_sha256=args.base_sha256,
    )}
    userstore = {"probe/persistent-storage": (source("stock_persistent_storage.sh"), 0o755)}
    checks = {
        **userstore,
        "probe/install-checks": (source("stock_install_preflight.sh"), 0o644),
        "probe/main.sha256": (f"{args.backup_sha256}  MAIN.BIN\n".encode("ascii"), 0o644),
    }
    for operation in ("install", "restore"):
        output = args.output / f"stock-main-partition-{operation}.cpio.gz"
        extras = {**checks, "probe/write-operation": (f"{operation}\n".encode("ascii"), 0o644)}
        if operation == "install":
            extras["probe/system.sha256"] = (f"{args.system_sha256}  system.ext3\n".encode("ascii"), 0o644)
        write_usb_probe(files, "stock_main_partition_write.sh", output, extras)
        print(f"{output.name} ({output.stat().st_size:,} bytes, SHA-256 {digest(output.read_bytes())})")

    output = args.output / "stock-usb-library.cpio.gz"
    write_usb_probe(files, "stock_usb_library.sh", output, userstore)
    print(f"{output.name} ({output.stat().st_size:,} bytes, SHA-256 {digest(output.read_bytes())})")


if __name__ == "__main__":
    main()
