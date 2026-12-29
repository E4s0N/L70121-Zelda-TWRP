#!/usr/bin/env bash
set -eo pipefail

project="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
mount_dir=/mnt/zelda-twrp-build
disk="$project/twrp-work.sparse.ext4"
log="$project/build-eea.log"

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
set +e
runuser -u tk -- bash build-eea.sh > "$log" 2>&1
rc=$?
set -e
exit "$rc"
