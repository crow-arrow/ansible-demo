#!/bin/bash
set -euo pipefail
backup_ip=$1
restic_bin=/var/lib/backrest/data/restic

while IFS= read -r line; do
  if [[ $line == *=* ]]; then
    export "${line?}"
  fi
done < /etc/restore-drill/remote-b.env
export RESTIC_REPOSITORY="rest:http://${backup_ip}:8000/family-cloud/"

echo "=== $(date +%T) 12 empty snapshots of /mnt/data, one for each of the next 12 months"
for month in $(seq 1 12); do
  "$restic_bin" --no-cache --quiet backup /mnt/data --exclude '/mnt/data/*' \
    --tag lab-attack --time "$(date -d "$(date +%Y-%m-15) +$month month" '+%F %T')" </dev/null
done
echo "=== $(date +%T) one more with the time of now"
"$restic_bin" --no-cache --quiet backup /mnt/data --exclude '/mnt/data/*' --tag lab-attack </dev/null
echo "OK: the append-only server accepted all 13"
