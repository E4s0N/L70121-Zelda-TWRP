"""Export Zelda raw partitions from a booted, explicitly read-only recovery."""

import argparse
import hashlib
from pathlib import Path
import shlex
import subprocess


SIZES = {
    "boot_a": 67_108_864,
    "boot_b": 67_108_864,
    "dtbo_a": 25_165_824,
    "dtbo_b": 25_165_824,
    "recovery_a": 100_663_296,
    "recovery_b": 100_663_296,
    "vbmeta_a": 65_536,
    "vbmeta_b": 65_536,
    "vbmeta_system_a": 65_536,
    "vbmeta_system_b": 65_536,
    "super": 6_442_450_944,
}
CHUNK_SIZE = 4 * 1024 * 1024


def text_command(command):
    result = subprocess.run(
        command, check=True, capture_output=True, text=True, timeout=15
    )
    return result.stdout.strip()


def confirm_recovery(adb):
    state = text_command([*adb, "get-state"])
    if state != "recovery":
        raise RuntimeError(f"Expected an ADB recovery session, found {state!r}")
    identity = text_command(
        [*adb, "shell", "id -u; getprop ro.product.device"]
    ).splitlines()
    if len(identity) != 2 or identity[0] != "0" or identity[1].lower() != "zelda":
        raise RuntimeError("The recovery session did not identify as root on Zelda")


def confirm_partition(adb, name, size):
    block = f"/dev/block/by-name/{name}"
    quoted = shlex.quote(block)
    command = (
        f'target=$(readlink -f {quoted}) && '
        'device=${target##*/} && '
        'parent_path=$(readlink -f "/sys/class/block/$device/..") && '
        'parent=${parent_path##*/} && '
        f'blockdev --getro {quoted} && '
        'blockdev --getro "/dev/block/$parent" && '
        f'blockdev --getsize64 {quoted}'
    )
    if text_command([*adb, "shell", command]).splitlines() != ["1", "1", str(size)]:
        raise RuntimeError(f"{name}: block device, parent or length verification failed")
    return block


def read_partition(adb, block, size, output=None):
    digest = hashlib.sha256()
    count = 0
    # exec-out keeps the stream binary on Windows.
    command = [*adb, "exec-out", f"cat {shlex.quote(block)}"]
    with subprocess.Popen(
        command, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE
    ) as process:
        try:
            for chunk in iter(lambda: process.stdout.read(CHUNK_SIZE), b""):
                count += len(chunk)
                if count > size:
                    raise RuntimeError(f"{block}: read exceeded the expected length")
                digest.update(chunk)
                if output is not None:
                    output.write(chunk)
            stderr = process.stderr.read().decode(errors="replace").strip()
            if process.wait() != 0 or count != size:
                raise RuntimeError(f"{block}: read {count}/{size} bytes; {stderr}")
        finally:
            if process.poll() is None:
                process.kill()
    return digest.hexdigest()


def export(adb, destination, name, size):
    block = confirm_partition(adb, name, size)
    target = destination / f"{name}.img"
    partial = target.with_suffix(".img.part")
    if target.exists():
        raise RuntimeError(f"{target.name} already exists")
    with partial.open("xb") as output:
        first_read = read_partition(adb, block, size, output)
    block = confirm_partition(adb, name, size)
    if read_partition(adb, block, size) != first_read:
        raise RuntimeError(f"{name}: the two device reads gave different hashes")
    with partial.open("rb") as input_file:
        if hashlib.file_digest(input_file, "sha256").hexdigest() != first_read:
            raise RuntimeError(f"{name}: local image hash differs from the device reads")
    partial.rename(target)
    with (destination / "SHA256SUMS").open("a", encoding="ascii") as manifest:
        manifest.write(f"{first_read}  {target.name}\n")
    print(f"Verified {target.name}: {size} bytes, SHA-256 {first_read}", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--serial", required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--probe", action="store_true", help="Validate access without dumping")
    args = parser.parse_args()
    adb = ["adb", "-s", args.serial]
    try:
        confirm_recovery(adb)
    except (RuntimeError, subprocess.SubprocessError) as error:
        parser.exit(1, f"{error}\n")
    if not args.probe:
        args.output.mkdir(parents=True, exist_ok=True)
    failed = False
    for name, size in SIZES.items():
        try:
            if args.probe:
                print(f"{name}: {confirm_partition(adb, name, size)}, {size} bytes")
            else:
                export(adb, args.output, name, size)
        except (OSError, RuntimeError, subprocess.SubprocessError) as error:
            failed = True
            print(f"{name}: {error}", flush=True)
    return int(failed)


if __name__ == "__main__":
    raise SystemExit(main())
