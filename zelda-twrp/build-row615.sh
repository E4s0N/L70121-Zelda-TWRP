#!/usr/bin/env bash
set -eo pipefail

project="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
build_root="${ZELDA_BUILD_ROOT:-/mnt/zelda-twrp-build}"
source_tree="$build_root/twrp-12.1"
manifest_commit=6dc117d9cbd08430daa16db2013560e1c4017fa8
repo=(python3 "$project/repo-launcher")

if ! mountpoint -q "$build_root"; then
    printf 'Mount the project build filesystem at %s first.\n' "$build_root" >&2
    exit 1
fi

for directory in "$build_root" "$(dirname "$build_root")"; do
    if [ -e "$directory/.repo" ]; then
        printf 'The build root has an enclosing repo checkout: %s\n' "$directory" >&2
        exit 1
    fi
done

mkdir -p "$source_tree" "$project/output"
cd "$source_tree"

export GIT_TERMINAL_PROMPT=0
export REPO_CONFIG_DIR="$build_root"
if [ ! -s "$build_root/git-config" ]; then
    git config --file "$build_root/git-config" user.name 'Zelda Recovery Build'
    git config --file "$build_root/git-config" user.email 'zelda-build@localhost'
fi
export GIT_CONFIG_GLOBAL="$build_root/git-config"

if [ ! -d .repo/manifests ]; then
    "${repo[@]}" init --depth=1 --no-clone-bundle \
        -u https://github.com/minimal-manifest-twrp/platform_manifest_twrp_aosp.git \
        -b "$manifest_commit" --manifest-upstream-branch=refs/heads/twrp-12.1
fi
if [ "$(git -C .repo/manifests rev-parse HEAD)" != "$manifest_commit" ]; then
    echo 'The initialized manifest does not match the pinned commit.' >&2
    exit 1
fi

"${repo[@]}" sync -c --no-clone-bundle --no-tags --optimized-fetch \
    -j "${ZELDA_SYNC_JOBS:-8}"

device_dir="$source_tree/device/lenovo/Zelda"
mkdir -p "$device_dir/prebuilt/row615"
cp -a "$project/device/lenovo/Zelda/." "$device_dir/"
for payload in kernel dtb.img recovery-dtbo.img; do
    cp "$project/row615-inputs/$payload" "$device_dir/prebuilt/row615/$payload"
done
sed -i 's|/prebuilt/eea/|/prebuilt/row615/|g' "$device_dir/BoardConfig.mk"

export ALLOW_MISSING_DEPENDENCIES=true
source build/envsetup.sh
lunch twrp_Zelda-eng
m -j "${ZELDA_BUILD_JOBS:-8}" recoveryimage

image="$source_tree/out/target/product/Zelda/recovery.img"
target="$project/output/twrp-Zelda-ROW615-experimental-NOT-BOOT-TESTED.img"
test -s "$image"
cp "$image" "$target"
(
    cd "$project/output"
    sha256sum "$(basename "$target")" > SHA256SUMS
)
printf 'Offline candidate available at %s\n' "$target"
