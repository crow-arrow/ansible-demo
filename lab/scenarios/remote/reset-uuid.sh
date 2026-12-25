#!/bin/bash
set -euo pipefail
part=/dev/disk/by-id/$1-part1
uuid=$2
mountpoint=$3
shift 3

echo "=== $(date +%T) lab only: give $part its fixed lab UUID back"
if (( $# > 0 )); then
  systemctl stop "$@"
fi
if findmnt "$mountpoint" >/dev/null; then
  umount "$mountpoint"
fi
fsck_status=0
e2fsck -f -p "$part" || fsck_status=$?
if (( fsck_status > 1 )); then
  echo "ERROR: e2fsck on $part ended with $fsck_status"
  exit "$fsck_status"
fi
tune2fs -U "$uuid" "$part" </dev/null
udevadm trigger --action=change --settle "$(realpath "$part")"
blkid -s UUID -o value "$part"
