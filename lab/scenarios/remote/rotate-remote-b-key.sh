#!/bin/bash
set -euo pipefail
password_file=$1
trap 'rm -f -- "$password_file"' EXIT
chown restic "$password_file"

echo "=== $(date +%T) scenario 4 step 1: stop the prune job"
systemctl stop backup-server-prune.timer backup-server-maintenance@prune.service

sudo -u restic bash -s -- "$password_file" <<'AS_RESTIC'
set -euo pipefail
echo "=== $(date +%T) scenario 4 step 5: the new password of remote-b"
work=$(mktemp -d)
trap 'rm -rf --one-file-system -- "$work"' EXIT
cat "$1" > "$work/new"
export RESTIC_REPOSITORY=/mnt/backup-b/restic/family-cloud
export RESTIC_PASSWORD_FILE=/etc/backup-server/family-cloud.pass
export RESTIC_CACHE_DIR="$work/cache"

echo "=== $(date +%T) scenario 4 step 6: add the new password"
restic key add --new-password-file "$work/new" </dev/null
old_key=$(restic key list </dev/null | sed -n 's/^\*\([0-9a-f]*\).*/\1/p')

echo "=== $(date +%T) scenario 4 steps 7 and 8: remove the old key"
restic key remove "$old_key" --password-file "$work/new" </dev/null
keys=$(restic key list --password-file "$work/new" --json </dev/null | python3 -I -c 'import json, sys; print(len(json.load(sys.stdin)))')
if [[ $keys != 1 ]]; then
  echo "ERROR: $keys keys, expected 1"
  exit 1
fi
if restic snapshots </dev/null >/dev/null 2>&1; then
  echo "ERROR: the old password still opens remote-b"
  exit 1
fi
echo "OK: the old password of remote-b is refused"

echo "=== $(date +%T) scenario 4 steps 9 and 10: the last snapshot before the compromise"
read -r good bad < <(restic snapshots --path /mnt/data --json --password-file "$work/new" </dev/null |
  python3 -I -c 'import json, sys; s = json.load(sys.stdin); print(s[-2]["short_id"], s[-1]["short_id"])')
restic diff "$good" "$bad" --password-file "$work/new" </dev/null | tee "$work/diff"
if [[ $(grep -c '^-.*IMG_' "$work/diff") != 2 ]]; then
  echo "ERROR: restic diff does not show the two deleted photos"
  exit 1
fi
echo "RESULT $good"
AS_RESTIC
