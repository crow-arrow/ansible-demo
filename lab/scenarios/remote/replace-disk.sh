#!/bin/bash
set -euo pipefail
letter=$1
mountpoint=$2
image=/var/lib/lab/disk-$letter.img

echo "=== $(date +%T) disk $letter fails and is replaced: a new empty image"
if findmnt "$mountpoint" >/dev/null; then
  umount "$mountpoint"
fi
loop=$(losetup -j "$image" -n -O NAME)
losetup -d "$loop"
rm -f -- "$image"
truncate -s 2G "$image"
chmod 0600 "$image"
/usr/local/sbin/lab-disks >/dev/null
udevadm settle

echo "=== $(date +%T) P7 steps 1 and 2: find the new disk"
ls -l /dev/disk/by-id/lab-disk-"$letter"*
wipefs --no-act --json --output TYPE,USAGE "/dev/disk/by-id/lab-disk-$letter"

echo "=== $(date +%T) the mountpoint without its disk"
findmnt "$mountpoint" || echo "$mountpoint not mounted"
lsattr -d "$mountpoint"
echo "entries: $(find "$mountpoint" -mindepth 1 -maxdepth 1 | wc -l)"
