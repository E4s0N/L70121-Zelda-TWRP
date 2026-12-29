#!/usr/bin/env bash
set -euo pipefail

project="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
mount_dir=/mnt/zelda-twrp-build
disk="$project/twrp-work.sparse.ext4"
proxy="${1:?Pass the proxy URL reachable from WSL}"

mkdir -p "$mount_dir"
if ! mountpoint -q "$mount_dir"; then
    mount -o loop "$disk" "$mount_dir"
fi
device="$(findmnt -n -o SOURCE --mountpoint "$mount_dir")"
if [ "$(losetup -n -O BACK-FILE "$device")" != "$disk" ]; then
    printf 'The build mount is not backed by %s.\n' "$disk" >&2
    exit 1
fi
chown tk:tk "$mount_dir"

cd "$project"
exec runuser -u tk -- env http_proxy="$proxy" https_proxy="$proxy" \
    bash build-row615.sh > build-row615.log 2>&1
