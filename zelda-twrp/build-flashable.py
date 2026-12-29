#!/usr/bin/env python3
"""Build a TWRP-flashable ZIP for the Lenovo L70121 (Zelda_eea, slot A).

The package restores the current EEA Android 11 system (super + attached boot
chain) without touching recovery, misc or user data.  It is deliberately
restricted to the active A slot and to the exact stock EEA super image that
matches the device's current system.

Run from anywhere:
    python -B zelda-twrp/build-flashable.py            # stage + compress
    python -B zelda-twrp/build-flashable.py --stage-only
"""

from __future__ import annotations

import argparse
import datetime as _dt
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import sys


PROJECT = Path(__file__).resolve().parent
ROOT = PROJECT.parent
BACKUP = ROOT / "stock-partition-backup" / "14.0.693_210630"
WORK = PROJECT / "flashable-work"
STAGE = WORK / "package"
OUT_DIR = PROJECT / "output" / "eea"
ZIP_NAME = "L70121-Zelda-EEA-14.0.693_210630-A-magisk-root-TWRP.zip"
ZIP_PATH = OUT_DIR / ZIP_NAME
SEVEN_ZIP = Path(r"C:\Program Files\7-Zip\7z.exe")

DEVICE = "Zelda"
SLOT = "_a"
FINGERPRINT = "Lenovo/Zelda_eea/Zelda:11/RKQ1.210209.002/14.0.693_210630:user/release-keys"
BUILD_ID = "14.0.693_210630"
UPDATER = WORK / "updater-bin" / "updater"

# (zip entry, source file, destination block device, sha256)
IMAGES = [
    (
        "images/super.img",
        BACKUP / "edl" / "super.img",
        "/dev/block/by-name/super",
        "e605de3cde1b6a37ac8df5de09756fb42c96f7b71d32f03e21aafa1fca0994b6",
    ),
    (
        "images/boot.img",
        BACKUP / "magisk-root" / "boot_a.magisk-patched.img",
        "/dev/block/by-name/boot_a",
        "2ed08426e6f0fa011de4c36ca8d8f677b7e5f7aab6ddf057b223d6f7e79d4a2d",
    ),
    (
        "images/dtbo.img",
        BACKUP / "edl" / "dtbo_a.img",
        "/dev/block/by-name/dtbo_a",
        "5df194fc986041e0455e69e7257119a389a8c21680dcd1f8bfffdc7865e30344",
    ),
    (
        "images/vbmeta.img",
        BACKUP / "edl" / "vbmeta_a.img",
        "/dev/block/by-name/vbmeta_a",
        "fdae341301164dac3aa0328d8cd432f8f56a2fda03ac37f4480aa7f76bb3411d",
    ),
    (
        "images/vbmeta_system.img",
        BACKUP / "edl" / "vbmeta_system_a.img",
        "/dev/block/by-name/vbmeta_system_a",
        "bacc63cb95d1552298fbd476a427e8aef8d0db9bef23834ef3eedb9761e9e545",
    ),
]

UPDATER_SCRIPT = """# Lenovo L70121 (Zelda_eea) current-system restore, slot A
# Android 11 / 14.0.693_210630 / Magisk-patched boot_a
assert(getprop("ro.product.device") == "Zelda");
assert(getprop("ro.boot.slot_suffix") == "_a");

ui_print("==================================================");
ui_print(" Lenovo L70121 Zelda_eea");
ui_print(" 14.0.693_210630 system restore (slot A)");
ui_print(" super: stock EEA  boot_a: Magisk-patched");
ui_print(" recovery / misc / data are NOT touched");
ui_print("==================================================");
ui_print("");
ui_print("Writing super (6.4 GB) - this takes a few minutes...");
assert(package_extract_file("images/super.img", "/dev/block/by-name/super"));
ui_print("super written.");

ui_print("Writing boot_a...");
assert(package_extract_file("images/boot.img", "/dev/block/by-name/boot_a"));
ui_print("Writing dtbo_a...");
assert(package_extract_file("images/dtbo.img", "/dev/block/by-name/dtbo_a"));
ui_print("Writing vbmeta_a...");
assert(package_extract_file("images/vbmeta.img", "/dev/block/by-name/vbmeta_a"));
ui_print("Writing vbmeta_system_a...");
assert(package_extract_file("images/vbmeta_system.img", "/dev/block/by-name/vbmeta_system_a"));
ui_print("Boot chain written.");

ui_print("Verifying SHA-256 of all written images...");
assert(package_extract_file("verify.sha256", "/tmp/verify.sha256"));
assert(run_program("/system/bin/sha256sum", "-c", "/tmp/verify.sha256") == 0);
ui_print("All images verified successfully.");
ui_print("");
ui_print("Done. Do NOT wipe data; select Reboot -> System now.");
"""


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(8 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest()


def verify_sources() -> list[tuple[str, Path, str, str, int]]:
    if not UPDATER.is_file():
        raise SystemExit(
            f"Missing updater binary: {UPDATER}\n"
            "Build it first (see zelda-twrp/patches/0008-*.patch and README)."
        )
    rows = []
    for entry, source, dest, expected in IMAGES:
        if not source.is_file():
            raise SystemExit(f"Missing source image: {source}")
        actual = sha256_file(source)
        if actual != expected:
            raise SystemExit(
                f"SHA-256 mismatch for {source}:\n  expected {expected}\n  actual   {actual}"
            )
        rows.append((entry, source, dest, actual, source.stat().st_size))
    return rows


def write_text(path: Path, text: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", encoding="utf-8", newline="\n") as handle:
        handle.write(text)


def stage_package(rows: list[tuple[str, Path, str, str, int]]) -> None:
    if STAGE.exists():
        shutil.rmtree(STAGE)
    (STAGE / "META-INF" / "com" / "google" / "android").mkdir(parents=True)
    (STAGE / "META-INF" / "com" / "android").mkdir(parents=True)
    (STAGE / "images").mkdir(parents=True)

    shutil.copy2(UPDATER, STAGE / "META-INF" / "com" / "google" / "android" / "update-binary")
    write_text(STAGE / "META-INF" / "com" / "google" / "android" / "updater-script", UPDATER_SCRIPT)

    metadata = (
        "ota-type=BRICK\n"
        f"pre-device={DEVICE}\n"
        f"pre-build={FINGERPRINT}\n"
        f"pre-build-incremental={BUILD_ID}\n"
        f"post-build={FINGERPRINT}\n"
        f"post-build-incremental={BUILD_ID}\n"
    )
    write_text(STAGE / "META-INF" / "com" / "android" / "metadata", metadata)

    verify_lines = []
    for entry, source, dest, digest, size in rows:
        verify_lines.append(f"{digest}  {dest}")
        target = STAGE / entry
        try:
            os.link(source, target)
        except OSError:
            shutil.copy2(source, target)
    write_text(STAGE / "verify.sha256", "\n".join(verify_lines) + "\n")

    now = _dt.datetime.now().strftime("%Y-%m-%d %H:%M:%S")
    table = "\n".join(
        f"  {entry.replace('images/', ''):<20} -> {dest:<38} {size:>12,} bytes  {digest}"
        for entry, source, dest, digest, size in rows
    )
    info = f"""Lenovo L70121 (Zelda_eea) current-system restore package
=====================================================================
Built:               {now}
Target device:       Lenovo L70121 / Zelda_eea (product device: Zelda)
Build:               Android 11 / {BUILD_ID}
Fingerprint:         {FINGERPRINT}
Active slot:         A (_a) ONLY
Boot image:          Magisk-patched boot_a (root preserved)
Recovery:            NOT included or modified (keeps your TWRP)
Data / misc:         NOT included or modified (keeps user data)

Contents written by the package
---------------------------------------------------------------------
{table}

SHA-256 of the ZIP itself is in the adjacent .sha256 file.

Requirements
---------------------------------------------------------------------
- Current slot must be A (_a), device codename Zelda.
- TWRP must support ZIP64 and libziparchive (the current Zelda TWRP
  build, SHA-256 6254e4dc612148c3feab62ed1386cd8a0608334de741729c5ce8fe88182898a9,
  is the validated recovery).
- Sufficient free space for the ZIP on internal storage, microSD or
  USB OTG. The updater writes images straight to block devices and
  only needs a tiny temporary file for the checksum list.
- Battery at least 30-50%.

How to flash
---------------------------------------------------------------------
1. Copy this ZIP to microSD, USB OTG or /sdcard/Download.
2. Boot the device into TWRP (see current TWRP status).
3. TWRP -> Install -> choose the ZIP -> Swipe to confirm.
   The updater shows progress and verifies SHA-256 of every image
   after writing. Wait for "All images verified successfully".
4. Do not wipe data. Select Reboot -> System.
   TWRP's ZIP installer logs to recovery.log; the updater output is
   appended there.

Notes
---------------------------------------------------------------------
- The package does not unmount TWRP's read-only /vendor and /apex
  mounts; it writes the exact stock super.img that is already on this
  device. On a device whose super has been changed, the raw write still
  replaces all dynamic-partition metadata and data, and the first
  reboot makes the new super visible. Do not interrupt flashing and do
  not manually unmap partitions while the ZIP is running.
- To build an unrooted stock-boot variant, replace images/boot.img with
  stock-partition-backup/14.0.693_210630/edl/boot_a.img (SHA-256
  c1cdc01fec51884e6fddbd3415365d30684a862f17e372b8bf23d570c33e311d,
  identical to boot_b) and update the boot_a line in verify.sha256.
  The default package keeps the current Magisk-patched boot_a.
- Source snapshot and TWRP port: https://github.com/E4s0N/L70121-Zelda-TWRP
"""
    write_text(STAGE / "flash-info.txt", info)


def compress() -> None:
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    if ZIP_PATH.exists():
        ZIP_PATH.unlink()
    if not SEVEN_ZIP.is_file():
        raise SystemExit(f"7-Zip not found at {SEVEN_ZIP}")
    cmd = [
        str(SEVEN_ZIP),
        "a",
        "-tzip",
        "-mx=5",
        "-mm=Deflate",
        "-bd",
        "-bso0",
        "-bsp0",
        "-y",
        str(ZIP_PATH),
        "*",
    ]
    print("Compressing with 7-Zip (ZIP64 will be used automatically for super.img)...", flush=True)
    subprocess.run(cmd, cwd=STAGE, check=True)
    if not ZIP_PATH.is_file():
        raise SystemExit("7-Zip did not create the expected archive")
    digest = sha256_file(ZIP_PATH)
    sha_path = ZIP_PATH.with_name(ZIP_PATH.name + ".sha256")
    # sha256sum-compatible line (LF), basename for portable checking.
    write_text(sha_path, f"{digest}  {ZIP_PATH.name}\n")
    print(f"Created: {ZIP_PATH}")
    print(f"Size:    {ZIP_PATH.stat().st_size:,} bytes")
    print(f"SHA-256: {digest}")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--stage-only", action="store_true", help="stage files without creating ZIP")
    parser.add_argument("--compress-only", action="store_true", help="skip staging and compress existing stage")
    args = parser.parse_args()
    rows = verify_sources()
    if not args.compress_only:
        stage_package(rows)
        print(f"Staged package in {STAGE}")
        for entry, source, dest, digest, size in rows:
            print(f"  {entry:<28} {size:>12,} bytes -> {dest}")
        if not args.stage_only:
            compress()
    else:
        if not STAGE.is_dir():
            raise SystemExit(f"No staged package at {STAGE}")
        compress()


if __name__ == "__main__":
    main()
