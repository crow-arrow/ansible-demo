#!/bin/bash
set -euo pipefail
disk=/dev/disk/by-id/lab-disk-c
start=$(date +%s)

echo "=== $(date +%T) scenario 6 step 4: make the repository cold-c"
command -v restic >/dev/null || apt-get install -y restic >/dev/null
work=$(mktemp -d /var/tmp/init-cold-c.XXXXXX)
mnt=$(mktemp -d /var/tmp/init-cold-c-disk.XXXXXX)
trap 'umount "$mnt" 2>/dev/null || true; rmdir "$mnt"; rm -rf --one-file-system -- "$work"' EXIT
mount "$disk-part1" "$mnt"
install -m 0600 /etc/restore-drill/cold-c.pass "$work/pass"
restic init --repo "$mnt/restic" --password-file "$work/pass" </dev/null | head -n 1
chown -R backup:backup "$mnt/restic"

echo "=== $(date +%T) scenario 6 step 5: the ID of the repository"
guid=$(restic -r "$mnt/restic" --password-file "$work/pass" cat config --json </dev/null |
  python3 -I -c 'import json, sys; print(json.load(sys.stdin)["id"])')
echo "=== $(date +%T) scenario 6 step 6: unmount the disk"
umount "$mnt"
echo "TIME init-cold-c: $(( $(date +%s) - start ))s"
echo "RESULT $guid"
