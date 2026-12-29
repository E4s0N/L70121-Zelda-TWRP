"""Verify the packed ROW615 TWRP candidate without starting the device."""

import argparse
import gzip
import hashlib
from pathlib import Path
import struct
import subprocess


def aligned(length, page):
    return (length + page - 1) // page * page


def cpio_entries(archive):
    offset = 0
    while archive[offset : offset + 6] in (b"070701", b"070702"):
        header = archive[offset : offset + 110]
        size = int(header[54:62], 16)
        name_size = int(header[94:102], 16)
        name_start = offset + 110
        name = archive[name_start : name_start + name_size - 1].decode("utf-8")
        offset = aligned(name_start + name_size, 4)
        if name == "TRAILER!!!":
            return
        yield name.removeprefix("./").lstrip("/"), archive[offset : offset + size]
        offset = aligned(offset + size, 4)
    raise ValueError("Recovery ramdisk has an invalid CPIO structure")


def verify(image, source):
    raw = image.read_bytes()
    if raw[:8] != b"ANDROID!" or len(raw) < 4096:
        raise ValueError("Missing Android boot image header")
    kernel_size, ramdisk_size, second_size, page, version = (
        struct.unpack_from("<I", raw, offset)[0] for offset in (8, 16, 24, 36, 40)
    )
    addresses = tuple(struct.unpack_from("<I", raw, offset)[0] for offset in (12, 20, 32))
    overlay_size, overlay_start = struct.unpack_from("<IQ", raw, 1632)
    dtb_size, dtb_address = struct.unpack_from("<IQ", raw, 1648)
    if (page, version, addresses, dtb_address) != (
        4096, 2, (0x8000, 0x1000000, 0x100), 0x1F00000
    ):
        raise ValueError("Boot geometry differs from the inspected ROW615 header")

    ramdisk_start = page + aligned(kernel_size, page)
    if overlay_start != ramdisk_start + aligned(ramdisk_size, page) + aligned(second_size, page):
        raise ValueError("Recovery DTBO offset differs from the v2 layout")
    dtb_start = overlay_start + aligned(overlay_size, page)
    packed = {
        "kernel": raw[page : page + kernel_size],
        "dtb.img": raw[dtb_start : dtb_start + dtb_size],
        "recovery-dtbo.img": raw[overlay_start : overlay_start + overlay_size],
    }
    for name, blob in packed.items():
        if blob != (source / name).read_bytes():
            raise ValueError(f"Packed {name} differs from the recorded ROW615 input")

    compression = raw[ramdisk_start : ramdisk_start + ramdisk_size]
    if compression.startswith(b"\x1f\x8b"):
        ramdisk = gzip.decompress(compression)
    elif compression[:4] in (b"\x02\x21\x4c\x18", b"\x04\x22\x4d\x18"):
        ramdisk = subprocess.run(
            ["lz4", "-d", "-c"], input=compression, capture_output=True, check=True
        ).stdout
    else:
        ramdisk = compression
    files = dict(cpio_entries(ramdisk))
    recovery = files.get("system/bin/recovery", b"")
    if recovery[:5] != b"\x7fELF\x02" or struct.unpack_from("<H", recovery, 18)[0] != 183:
        raise ValueError("The ramdisk does not contain an ARM64 recovery executable")
    if not any("/twres/" in f"/{name}" for name in files):
        raise ValueError("The ramdisk does not contain TeamWin UI resources")
    print(f"{image.name}: {len(raw)} bytes")
    print(f"SHA-256: {hashlib.sha256(raw).hexdigest()}")
    print("Verified ROW615 boot payloads, boot header v2 and TWRP ARM64 ramdisk.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("image", type=Path)
    parser.add_argument("--input-dir", type=Path, default=Path(__file__).parent / "row615-inputs")
    args = parser.parse_args()
    verify(args.image, args.input_dir)


if __name__ == "__main__":
    main()
