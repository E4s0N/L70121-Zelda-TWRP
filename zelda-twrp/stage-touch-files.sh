#!/usr/bin/env bash
# Copy the EEA vendor touch modules and Novatek firmware into the TWRP ramdisk
# tree as a fallback for the case where the logical /vendor partition is not
# mounted.  Also needed because nvt_touch_i2c.ko requests its firmware from a
# delayed workqueue after the module has been loaded.
set -eo pipefail

project="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
vendor_image="${1:-/mnt/d/Code/Android/L70121-Zelda/stock-partition-backup/14.0.693_210630/extracted/vendor_a.img}"
mount_dir=/mnt/vendor_a
dest="$project/device/lenovo/Zelda/recovery/root/vendor"

if ! mountpoint -q "$mount_dir"; then
    mkdir -p "$mount_dir"
    mount -o loop,ro "$vendor_image" "$mount_dir"
fi
if [ ! -d "$mount_dir/lib/modules" ] || [ ! -f "$mount_dir/firmware/novatek_ts_fw.bin" ]; then
    printf 'Vendor image is not mounted correctly at %s\n' "$mount_dir" >&2
    exit 1
fi

mkdir -p "$dest/lib/modules" "$dest/firmware"
for file in ontim_hwinfo_debug_core.ko nvt_touch_i2c.ko modules.dep modules.alias modules.softdep; do
    cp "$mount_dir/lib/modules/$file" "$dest/lib/modules/$file"
done
cp "$mount_dir/firmware/novatek_ts_fw.bin" "$dest/firmware/novatek_ts_fw.bin"

cd "$dest"
printf 'Staged touch files in %s:\n' "$dest"
find . -type f -printf '%p %s bytes\n' | sort
sha256sum lib/modules/* firmware/*
