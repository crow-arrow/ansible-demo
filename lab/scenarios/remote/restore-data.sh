#!/bin/bash
set -euo pipefail
backup_ip=$1
sources=$2
snapshot=${3:-latest}
restic_bin=/var/lib/backrest/data/restic
cold_repo=/mnt/backup-c/restic
remote_repo="rest:http://${backup_ip}:8000/family-cloud/"

load_repo_env() {
  local line
  while IFS= read -r line; do
    if [[ $line == *=* ]]; then
      export "${line?}"
    fi
  done < "/etc/restore-drill/$1.env"
}

echo "=== $(date +%T) findmnt shows the data disk"
findmnt /mnt/data
grep /mnt/data /etc/fstab
lsblk -o NAME,TYPE,FSTYPE,PARTLABEL /dev/disk/by-id/lab-disk-a

echo "=== $(date +%T) the mountpoint under the data disk is immutable"
view=$(mktemp -d /var/tmp/restore-data-rootfs.XXXXXX)
trap 'umount "$view" 2>/dev/null || true; rmdir "$view"' EXIT
mount --bind / "$view"
lsattr -d "$view/mnt/data"
umount "$view"

echo "=== $(date +%T) P2 steps 1 to 3: Backrest, the timer and Immich stopped"
systemctl stop backrest.service backrest-orchestrator.timer
docker compose --project-directory /opt/immich down
p2_start=$(date +%s)

if [[ $sources == both ]]; then
  echo "=== $(date +%T) P2 steps 4 to 6: restore cold-c"
  mount /mnt/backup-c
  (
    load_repo_env cold-c
    "$restic_bin" -r "$cold_repo" snapshots --path /mnt/data </dev/null | tail -n 4
    start=$(date +%s)
    "$restic_bin" -r "$cold_repo" restore "$snapshot:/mnt/data" --path /mnt/data --target /mnt/data </dev/null
    echo "TIME restore-cold-c: $(( $(date +%s) - start ))s"
  )
else
  echo "=== $(date +%T) P2 step 4: no snapshot on the cold disk, go to step 7"
fi

echo "=== $(date +%T) P2 steps 7 to 9: restore remote-b on top"
(
  load_repo_env remote-b
  start=$(date +%s)
  "$restic_bin" -r "$remote_repo" restore "$snapshot:/mnt/data" --path /mnt/data --target /mnt/data \
    --overwrite if-changed --delete </dev/null
  echo "TIME restore-remote-b: $(( $(date +%s) - start ))s"
  echo "=== $(date +%T) P2 steps 10 and 11: sizes"
  "$restic_bin" -r "$remote_repo" stats "$snapshot" --path /mnt/data --mode restore-size </dev/null | grep 'Total Size'
)
du -sh --apparent-size /mnt/data
if [[ $sources == both ]]; then
  echo "=== $(date +%T) P2 step 12: unmount the cold disk"
  umount /mnt/backup-c
fi
echo "TIME P2: $(( $(date +%s) - p2_start ))s"

echo "=== $(date +%T) lab only: the sample photos are identical"
(cd /mnt/data && sha256sum --quiet -c photos.sha256)
echo "OK: sample photos identical"

echo "=== $(date +%T) P3: load the Immich database dump"
p3_start=$(date +%s)
dump=$(find /mnt/data/immich/backups -name '*.sql.gz' -printf '%T@ %p\n' | sort -n | tail -n 1 | cut -d' ' -f2-)
echo "$dump"
docker compose --project-directory /opt/immich down
rm -rf --one-file-system -- /var/lib/immich/postgres
docker compose --project-directory /opt/immich up -d database
until docker exec immich_postgres pg_isready -q -U postgres -d immich; do
  sleep 2
done
gunzip -c "$dump" |
  docker exec -i immich_postgres psql -q -U postgres -d immich -v ON_ERROR_STOP=1 --single-transaction >/dev/null
echo "assets: $(docker exec immich_postgres psql -tA -U postgres -d immich -c 'SELECT count(*) FROM asset WHERE "deletedAt" IS NULL')"
docker compose --project-directory /opt/immich up -d
for _ in $(seq 1 60); do
  if curl -fsS "http://$(hostname -I | awk '{print $1}'):2283/api/server/ping"; then
    echo
    break
  fi
  sleep 5
done
echo "TIME P3: $(( $(date +%s) - p3_start ))s"

echo "=== $(date +%T) start Backrest and the orchestrator timer"
systemctl start backrest.service backrest-orchestrator.timer
systemctl is-active backrest.service backrest-orchestrator.timer
