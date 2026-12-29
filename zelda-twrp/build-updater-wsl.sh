#!/usr/bin/env bash
# Build the recovery updater used as META-INF/com/google/android/update-binary
# in the TWRP flashable ZIP.  Run from Windows/WSL as root:
#   wsl.exe -d Debian -u root -- bash /mnt/d/.../zelda-twrp/build-updater-wsl.sh
#
# Requires the EEA build tree to have been configured at least once by
# build-eea.sh (so out/ and the device tree exist).  Patches in patches/ are
# applied idempotently; patch 0008 fixes the TWRP android-12.1 updater sources
# that are not compiled by the normal recoveryimage target.
set -eo pipefail

project="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
build_root="${ZELDA_BUILD_ROOT:-/mnt/zelda-twrp-build}"
disk="$project/twrp-work.sparse.ext4"
source_tree="$build_root/twrp-12.1"
out_dir="$project/flashable-work/updater-bin"
log="$project/build-updater.log"

if ! mountpoint -q "$build_root"; then
    mount -o loop "$disk" "$build_root"
fi
mountpoint -q "$build_root"
if [ ! -f "$source_tree/build/envsetup.sh" ]; then
    printf 'TWRP source tree is missing at %s\n' "$source_tree" >&2
    exit 1
fi

# Apply the same source patches as build-eea.sh, skipping already-applied ones.
for patch_file in "$project"/patches/*.patch; do
    [ -f "$patch_file" ] || continue
    if patch -d "$source_tree" -p1 -R --dry-run -s -f < "$patch_file" >/dev/null 2>&1; then
        printf 'Patch already applied: %s\n' "$(basename "$patch_file")"
    else
        printf 'Applying patch: %s\n' "$(basename "$patch_file")"
        patch -d "$source_tree" -p1 --forward < "$patch_file"
    fi
done

runuser -u tk -- bash -c "cd '$source_tree' && export ALLOW_MISSING_DEPENDENCIES=true && source build/envsetup.sh && lunch twrp_Zelda-eng && m -j '${ZELDA_BUILD_JOBS:-8}' updater" 2>&1 | tee "$log"

built="$source_tree/out/target/product/Zelda/system/bin/updater"
test -s "$built"
mkdir -p "$out_dir"
cp "$built" "$out_dir/updater"
chmod 0755 "$out_dir/updater"
printf 'Updater copied to %s\n' "$out_dir/updater"
sha256sum "$out_dir/updater"
file "$out_dir/updater"
readelf -d "$out_dir/updater" | grep NEEDED && printf 'WARNING: updater is dynamically linked\n' || true
