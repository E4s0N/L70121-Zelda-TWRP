"""Verify the EEA-payload TWRP candidate offline.

Checks that the packed kernel, DTB and recovery DTBO are byte-identical to the
EEA inputs extracted from the device's boot_a / recovery_a backups.
"""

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
    raise ValueError("Ramdisk has an invalid CPIO structure")


def verify(image, source, baseline):
    raw = image.read_bytes()
    if raw[:8] != b"ANDROID!" or len(raw) < 4096:
        raise ValueError("Missing Android boot image header")
    cmdline = raw[64:576].split(b"\x00", 1)[0].decode(errors="replace")
    if "androidboot.selinux=permissive" not in cmdline:
        raise ValueError("Boot cmdline does not request permissive SELinux")
    kernel_size, ramdisk_size, second_size, page, version = (
        struct.unpack_from("<I", raw, offset)[0] for offset in (8, 16, 24, 36, 40)
    )
    addresses = tuple(
        struct.unpack_from("<I", raw, offset)[0] for offset in (12, 20, 32)
    )
    overlay_size, overlay_start = struct.unpack_from("<IQ", raw, 1632)
    dtb_size, dtb_address = struct.unpack_from("<IQ", raw, 1648)
    if (page, version, addresses, dtb_address) != (
        4096,
        2,
        (0x8000, 0x1000000, 0x100),
        0x1F00000,
    ):
        raise ValueError("Boot geometry differs from the EEA stock boot/recovery header")

    kernel = raw[page : page + kernel_size]
    ramdisk_start = page + aligned(kernel_size, page)
    if overlay_start != ramdisk_start + aligned(ramdisk_size, page) + aligned(second_size, page):
        raise ValueError("Recovery DTBO offset differs from the v2 boot layout")
    dtb_start = overlay_start + aligned(overlay_size, page)
    packed = {
        "kernel": kernel,
        "dtb.img": raw[dtb_start : dtb_start + dtb_size],
        "recovery-dtbo.img": raw[overlay_start : overlay_start + overlay_size],
    }
    for name, blob in packed.items():
        expected = (source / name).read_bytes()
        if blob != expected:
            raise ValueError(
                f"Packed {name} differs from the EEA input "
                f"(packed sha256={hashlib.sha256(blob).hexdigest()}, "
                f"input sha256={hashlib.sha256(expected).hexdigest()})"
            )

    compressed = raw[ramdisk_start : ramdisk_start + ramdisk_size]
    if compressed.startswith(b"\x1f\x8b"):
        ramdisk = gzip.decompress(compressed)
    elif compressed[:4] in (b"\x02\x21\x4c\x18", b"\x04\x22\x4d\x18"):
        ramdisk = subprocess.run(
            ["lz4", "-d", "-c"], input=compressed, capture_output=True, check=True
        ).stdout
    else:
        ramdisk = compressed
    files = dict(cpio_entries(ramdisk))
    recovery = files.get("system/bin/recovery", b"")
    if recovery[:5] != b"\x7fELF\x02" or struct.unpack_from("<H", recovery, 18)[0] != 183:
        raise ValueError("The ramdisk does not contain an ARM64 recovery executable")
    if not any("/twres/" in f"/{name}" for name in files):
        raise ValueError("The ramdisk does not contain TeamWin UI resources")
    if baseline:
        if b"Starting MTP" in recovery or b"mtp,adb" in recovery:
            raise ValueError("Expected the baseline image with MTP excluded")
    else:
        if b"Starting MTP" not in recovery or b"TW_INCLUDE_CRYPTO := true" not in recovery:
            raise ValueError("MTP or FBE support is missing from recovery")
        qcom_init = files.get("init.recovery.qcom.rc", b"")
        for rule in (
            b"mount functionfs mtp /dev/usb-ffs/mtp",
            b"property:sys.usb.ffs.ready=1 && property:sys.usb.ffs.mtp.ready=1",
            b"functions/ffs.mtp /config/usb_gadget/g1/configs/b.1/f1",
            b"functions/ffs.adb /config/usb_gadget/g1/configs/b.1/f2",
            b"/vendor/bin/hw/android.hardware.keymaster@4.1-service-qti",
            b"/vendor/bin/hw/android.hardware.gatekeeper@1.0-service-qti",
            b"/vendor/bin/hw/android.hardware.boot@1.1-service",
            b"install_keyring",
            b"on property:twrp.crypto.start=1",
        ):
            if rule not in qcom_init:
                raise ValueError(f"Missing Zelda init rule: {rule.decode()}")
        init = files.get("system/etc/init/hw/init.rc", files.get("init.rc", b""))
        if b"rm /config/usb_gadget/g1/configs/b.1/f2" not in init:
            raise ValueError("Recovery init does not remove the second USB function on teardown")
        if b"ro.vendor.build.security_patch=2021-05-05" not in files.get("prop.default", b"").splitlines():
            raise ValueError("Recovery does not advertise the original EEA vendor patch level")
    if b"Attempting to load modules" not in recovery:
        raise ValueError("Vendor module loader is not compiled into recovery")
    if b"ontim_hwinfo_debug_core.ko nvt_touch_i2c.ko" not in recovery:
        raise ValueError("Vendor touch modules are not requested by recovery")

    required_ramdisk = [
        "vendor/lib/modules/ontim_hwinfo_debug_core.ko",
        "vendor/lib/modules/nvt_touch_i2c.ko",
        "vendor/lib/modules/modules.dep",
        "vendor/lib/modules/modules.alias",
        "vendor/lib/modules/modules.softdep",
        "vendor/firmware/novatek_ts_fw.bin",
        "system/lib64/libbootloader_message.so",
    ]
    if not baseline:
        required_ramdisk.extend(
            (
                "system/bin/hwservicemanager",
                "system/bin/keystore2",
                "system/etc/twrp.flags",
                "system/etc/vintf/manifest.xml",
                "system/lib64/libion.so",
                "system/lib64/libresetprop.so",
                "system/lib64/libxml2.so",
            )
        )
    missing = [path for path in required_ramdisk if not files.get(path)]
    if missing:
        raise ValueError(f"Ramdisk is missing required files: {missing}")
    bm_lib = files["system/lib64/libbootloader_message.so"]
    if b"/dev/block/by-name/misc" not in bm_lib:
        raise ValueError("libbootloader_message does not contain the BCB misc fallback")

    fstab = files.get("system/etc/recovery.fstab", b"")
    fstab_text = fstab.decode(errors="replace")
    entries = [
        line.split()
        for line in fstab_text.splitlines()
        if line.strip() and not line.lstrip().startswith("#")
    ]
    expected_columns = 4 if baseline else 5
    if any(len(cols) != expected_columns for cols in entries):
        raise ValueError(f"Expected {expected_columns} columns per recovery.fstab entry")
    mount_index = 0 if baseline else 1
    mount_points = {cols[mount_index] for cols in entries}
    expected_mounts = {
        "/system", "/system_ext", "/vendor", "/product", "/metadata",
        "/data", "/misc", "/boot", "/dtbo", "/recovery", "/vbmeta",
    }
    if not baseline:
        expected_mounts.update(("/external_sd", "/usb_otg"))
        data = next((cols for cols in entries if cols[1] == "/data"), ())
        if (
            len(data) != 5
            or "inlinecrypt" not in data[3].split(",")
            or not {
                "keydirectory=/metadata/vold/metadata_encryption",
                "fileencryption=aes-256-xts:aes-256-cts:v2+inlinecrypt_optimized+wrappedkey_v0",
                "metadata_encryption=aes-256-xts:wrappedkey_v0",
            }.issubset(data[4].split(","))
        ):
            raise ValueError("Recovery fstab lacks the stock Zelda UFS encryption policy")
    missing_mounts = sorted(expected_mounts - mount_points)
    if missing_mounts:
        raise ValueError(f"recovery.fstab is missing mount points: {missing_mounts}")
    flags_index = 3 if baseline else 4
    logical_entries = [cols for cols in entries if "logical" in cols[flags_index]]
    if len(logical_entries) != 4:
        raise ValueError(f"Expected 4 logical partitions, found {len(logical_entries)}")

    print(f"{image.name}: {len(raw)} bytes")
    print(f"SHA-256: {hashlib.sha256(raw).hexdigest()}")
    print(f"kernel: {len(kernel)} bytes (EEA, {hashlib.sha256(kernel).hexdigest()})")
    print(f"dtb: {len(packed['dtb.img'])} bytes (EEA, {hashlib.sha256(packed['dtb.img']).hexdigest()})")
    print(f"recovery_dtbo: {overlay_size} bytes (EEA/ROW identical, {hashlib.sha256(packed['recovery-dtbo.img']).hexdigest()})")
    print(f"ramdisk: {ramdisk_size} bytes compressed, {len(ramdisk)} bytes uncompressed, {len(files)} CPIO entries")
    print(f"recovery ELF: {len(recovery)} bytes, ARM64, TWRP resources present")
    print(f"recovery.fstab: {len(fstab)} bytes, {len(entries)} entries, {len(logical_entries)} logical partitions")
    print("cmdline: SELinux permissive requested")
    print("vendor touch: ontim_hwinfo_debug_core.ko + nvt_touch_i2c.ko + novatek_ts_fw.bin present")
    if baseline:
        print("USB: baseline with MTP excluded")
    else:
        print("USB: MTP and ADB configfs setup and teardown present")
        print("FBE: metadata key directory, inlinecrypt and HAL service definitions present")
    print("BCB: /misc by-name fallback present in libbootloader_message.so")
    print("Verified EEA boot payloads, boot header v2 and TWRP ARM64 ramdisk.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("image", type=Path)
    parser.add_argument("--input-dir", type=Path, default=Path(__file__).parent / "eea-inputs")
    parser.add_argument("--baseline", action="store_true", help="Verify the previous ADB-only image")
    args = parser.parse_args()
    verify(args.image, args.input_dir, args.baseline)


if __name__ == "__main__":
    main()
