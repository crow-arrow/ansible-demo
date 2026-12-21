#!/bin/bash
set -euo pipefail
disk=/dev/disk/by-id/$1
start=$(date +%s)

echo "=== $(date +%T) P7 step 3: GPT with one partition"
parted --script "$disk" mklabel gpt mkpart backup-disk ext4 0% 100%
udevadm settle
echo "=== $(date +%T) P7 step 4: the partition"
ls -l "$disk-part1"
echo "=== $(date +%T) P7 step 5: the file system"
mkfs.ext4 -q "$disk-part1"
echo "=== $(date +%T) P7 step 6: the UUID"
echo "TIME P7: $(( $(date +%s) - start ))s"
echo "RESULT $(blkid -s UUID -o value "$disk-part1")"
