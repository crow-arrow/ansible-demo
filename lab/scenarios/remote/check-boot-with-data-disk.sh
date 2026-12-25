#!/bin/bash
set -euo pipefail
data_path=$1
sink_log=$2
sink_before=$3

echo "system state: $(systemctl is-system-running --wait || true)"
mountpoint -q "$data_path"
echo "OK: $data_path is mounted"

for _ in $(seq 1 12); do
  systemctl start notify-check.service || true
  if grep -q '/hc/immich?' <<<"$(tail -n +"$(( sink_before + 1 ))" "$sink_log")"; then
    echo "OK: Immich answers after the reboot"
    echo "RESULT immich-up"
    exit 0
  fi
  sleep 10
done
echo "immich_server: running=$(docker inspect -f '{{.State.Running}}' immich_server) error=$(docker inspect -f '{{.State.Error}}' immich_server)"
echo "WARNING: Immich does not answer 2 minutes after a reboot with disk A"
echo "RESULT immich-down"
