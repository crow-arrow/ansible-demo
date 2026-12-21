#!/bin/bash
set -euo pipefail
snapshot=$1

echo "=== $(date +%T) scenario 5 step 16: delete the test snapshot on the backup server"
sudo -u restic restic --no-cache -r /mnt/backup-b/restic/family-cloud \
  --password-file /etc/backup-server/family-cloud.pass forget "$snapshot" </dev/null
