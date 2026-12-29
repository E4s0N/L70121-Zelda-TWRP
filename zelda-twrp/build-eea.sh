#!/usr/bin/env bash
# Incremental TWRP rebuild using the EEA boot_a / recovery_a payloads.
set -eo pipefail

project="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
build_root="${ZELDA_BUILD_ROOT:-/mnt/zelda-twrp-build}"
source_tree="$build_root/twrp-12.1"
payload_dir="$project/eea-inputs"
out_dir="$project/output/eea"
target="$out_dir/twrp-Zelda-EEA-14.0.693-fbe-mtp.img"

if ! mountpoint -q "$build_root"; then
    printf 'Mount the project build filesystem at %s first.\n' "$build_root" >&2
    exit 1
fi
if [ ! -f "$source_tree/build/envsetup.sh" ]; then
    printf 'TWRP source tree is missing at %s\n' "$source_tree" >&2
    exit 1
fi
for payload in kernel dtb.img recovery-dtbo.img; do
    if [ ! -s "$payload_dir/$payload" ]; then
        printf 'Missing EEA payload: %s\n' "$payload_dir/$payload" >&2
        exit 1
    fi
done

device_dir="$source_tree/device/lenovo/Zelda"
rm -rf "$device_dir"
mkdir -p "$device_dir"
cp -a "$project/device/lenovo/Zelda/." "$device_dir/"
rm -rf "$device_dir/prebuilt"
mkdir -p "$device_dir/prebuilt/eea"
cp "$payload_dir/kernel" "$device_dir/prebuilt/eea/kernel"
cp "$payload_dir/dtb.img" "$device_dir/prebuilt/eea/dtb.img"
cp "$payload_dir/recovery-dtbo.img" "$device_dir/prebuilt/eea/recovery-dtbo.img"
# Make sure the Android build system notices the rewritten product config and
# prebuilt payloads even when the project copies kept older mtimes.
find "$device_dir" -type f -exec touch {} +

# Apply the TWRP source patches.  Reverse dry-run detects a patch that is
# already present in the reused build tree; otherwise apply it forward.
for patch_file in "$project"/patches/*.patch; do
    [ -f "$patch_file" ] || continue
    if patch -d "$source_tree" -p1 -R --dry-run -s -f < "$patch_file" >/dev/null 2>&1; then
        printf 'Patch already applied: %s\n' "$(basename "$patch_file")"
    else
        printf 'Applying patch: %s\n' "$(basename "$patch_file")"
        patch -d "$source_tree" -p1 --forward < "$patch_file"
    fi
done

grep -q 'TARGET_PREBUILT_KERNEL := $(DEVICE_PATH)/prebuilt/eea/kernel' "$device_dir/BoardConfig.mk"
grep -q 'TARGET_PREBUILT_DTB := $(DEVICE_PATH)/prebuilt/eea/dtb.img' "$device_dir/BoardConfig.mk"
grep -q 'BOARD_PREBUILT_RECOVERY_DTBOIMAGE := $(DEVICE_PATH)/prebuilt/eea/recovery-dtbo.img' "$device_dir/BoardConfig.mk"

printf 'EEA payloads staged in device tree:\n'
(cd "$device_dir/prebuilt/eea" && sha256sum kernel dtb.img recovery-dtbo.img)

product_dir="$source_tree/out/target/product/Zelda"
rm -f "$product_dir/recovery.img" \
      "$product_dir/ramdisk-recovery.img" \
      "$product_dir/ramdisk-recovery.cpio" \
      "$product_dir/ramdisk.img"

cd "$source_tree"
export ALLOW_MISSING_DEPENDENCIES=true
source build/envsetup.sh
lunch twrp_Zelda-eng
m -j "${ZELDA_BUILD_JOBS:-8}" recoveryimage

image="$source_tree/out/target/product/Zelda/recovery.img"
test -s "$image"
mkdir -p "$out_dir"
cp "$image" "$target"
(
    cd "$out_dir"
    sha256sum "$(basename "$target")" > "$(basename "$target").sha256"
)
printf 'EEA TWRP candidate available at %s\n' "$target"
