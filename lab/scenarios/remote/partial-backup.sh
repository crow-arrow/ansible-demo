#!/bin/bash
set -euo pipefail
sink_log=$1
api=http://127.0.0.1:9898/v1.Backrest
photo=/mnt/data/lab-unreadable-photo.jpg
cold=/mnt/backup-c
dropin=/run/systemd/system/backrest.service.d

if [[ -z $(find /var/lib/restore-drill/last-pass -mtime -20 2>/dev/null) ]]; then
  echo "ERROR: a restore drill is due or almost due and would take the cold disk, run it first"
  exit 2
fi
if mountpoint -q "$cold" || [[ -e $photo || -e $dropin ]]; then
  echo "ERROR: the cold disk is mounted, or $photo or $dropin exists"
  exit 2
fi

cleanup() {
  umount "$cold" 2>/dev/null || true
  rm -f -- "$photo" "$dropin/lab-read-error.conf"
  rmdir "$dropin" 2>/dev/null || true
  systemctl daemon-reload || true
  systemctl restart backrest || true
}
trap cleanup EXIT

# shellcheck disable=SC1091
source /etc/backrest/orchestrator.env

call() {
  curl -fsS --max-time 300 -H 'Content-Type: application/json' -d "$2" \
    --config <(printf 'user = "%s:%s"\n' "$BACKREST_API_USER" "$BACKREST_API_PASSWORD") "$api/$1"
}

backup_status() {
  call GetOperations "{\"selector\":{\"planId\":\"$1\"},\"lastN\":\"20\"}" | python3 -I -c '
import json, sys
ops = [o for o in json.load(sys.stdin).get("operations", [])
       if "operationBackup" in o and o["status"] not in ("STATUS_PENDING", "STATUS_INPROGRESS")]
print(max(ops, key=lambda o: int(o["unixTimeStartMs"]))["status"])
'
}

last_ping() {
  tail -n "+$((sink_lines + 1))" "$sink_log" | python3 -I -c '
import json, sys
job, last = sys.argv[1], "none"
for line in sys.stdin:
    path = json.loads(line).get("path", "").split("?")[0]
    if path == f"/hc/{job}":
        last = "success"
    elif path == f"/hc/{job}/fail":
        last = "fail"
print(last)
' "$1"
}

echo "=== $(date +%T) a photo that Backrest cannot read"
install -d "$dropin"
printf '[Service]\nAmbientCapabilities=\nCapabilityBoundingSet=\n' > "$dropin/lab-read-error.conf"
head -c 1000000 /dev/urandom > "$photo"
chmod 600 "$photo"
systemctl daemon-reload
systemctl restart backrest
for _ in $(seq 1 30); do
  curl -sS -o /dev/null --max-time 2 http://127.0.0.1:9898/ 2>/dev/null && break
  sleep 1
done
sink_lines=$(wc -l < "$sink_log")

echo "=== $(date +%T) control: nightly-b"
call Backup '{"value":"nightly-b"}' >/dev/null
sleep 3
nightly_status=$(backup_status nightly-b)
nightly_ping=$(last_ping nightly-b)
echo "nightly-b: backup $nightly_status, Healthchecks $nightly_ping"

echo "=== $(date +%T) weekly-c through the orchestrator"
unit=success
systemctl start backrest-orchestrator.service || unit=failed
weekly_status=$(backup_status weekly-c)
weekly_ping=$(last_ping weekly-c)
echo "weekly-c: backup $weekly_status, orchestrator $unit, Healthchecks $weekly_ping"

mount -o ro "$cold"
listing=$(RESTIC_PASSWORD_FILE=/etc/restore-drill/cold-c.pass /var/lib/backrest/data/restic \
  -r "$cold/restic" --no-cache --no-lock ls latest </dev/null)
umount "$cold"
in_snapshot=yes
grep -qxF "$photo" <<<"$listing" || in_snapshot=no
echo "the photo is in the new cold-c snapshot: $in_snapshot"
echo "RESULT $nightly_status $nightly_ping $weekly_status $weekly_ping $in_snapshot"
