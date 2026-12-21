#!/bin/bash
set -euo pipefail
disk=/dev/disk/by-id/$1
mountpoint=$2

echo "=== $(date +%T) make $disk a new empty disk: the wipefs line of scenario 4"
if findmnt "$mountpoint" >/dev/null; then
  umount "$mountpoint"
fi
wipefs -a "$disk-part1" "$disk"
udevadm settle
wipefs --no-act --json --output TYPE "$disk"
