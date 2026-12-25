#!/bin/bash
set -euo pipefail
action=$1

if [[ $action == prune ]]; then
  echo "=== $(date +%T) start the weekly maintenance job of the backup server"
  systemctl start backup-server-maintenance@prune.service
fi

snapshots=$(sudo -u restic restic --no-cache -r /mnt/backup-b/restic/family-cloud \
  --password-file /etc/backup-server/family-cloud.pass snapshots --json </dev/null)
python3 -I -c '
import json, sys
for s in json.load(sys.stdin):
    print(s["time"][:19], s["short_id"], ",".join(s.get("tags") or ["no tag"]))
' <<<"$snapshots"
du -sh /mnt/backup-b/restic/family-cloud
ids=$(python3 -I -c '
import json, sys
print(" ".join(s["short_id"] for s in json.load(sys.stdin)))
' <<<"$snapshots")
echo "RESULT ${ids:-none}"
