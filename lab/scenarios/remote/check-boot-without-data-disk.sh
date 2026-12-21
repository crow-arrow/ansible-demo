#!/bin/bash
set -euo pipefail
data_path=$1
sink_log=$2
sink_before=$3

echo "system state: $(systemctl is-system-running --wait || true)"
systemctl --failed --no-legend --plain | sed 's/^/failed unit: /'

if mountpoint -q "$data_path"; then
  echo "ERROR: $data_path is mounted, disk A should be missing" >&2
  exit 1
fi
echo "OK: $data_path is not mounted"

if [[ $(lsattr -d "$data_path" | cut -d' ' -f1) != *i* ]]; then
  echo "ERROR: $data_path is not immutable" >&2
  exit 1
fi
echo "OK: $data_path is immutable"

echo "immich_server: running=$(docker inspect -f '{{.State.Running}}' immich_server) error=$(docker inspect -f '{{.State.Error}}' immich_server)"
if [[ $(docker inspect -f '{{.State.Running}}' immich_server) == true ]]; then
  echo "ERROR: immich_server runs without disk A" >&2
  exit 1
fi
echo "OK: immich_server does not run"

entries=$(find "$data_path" -mindepth 1 | head -n 5)
if [[ -n $entries ]]; then
  echo "ERROR: something wrote to $data_path on the system disk:" >&2
  echo "$entries" >&2
  exit 1
fi
echo "OK: $data_path on the system disk is still empty"

systemctl is-active --quiet backrest.service
echo "OK: Backrest is active"

systemctl start notify-check.service || true
new_lines=$(tail -n +"$(( sink_before + 1 ))" "$sink_log")
if ! grep -q '/hc/immich/fail' <<<"$new_lines"; then
  echo "ERROR: no Healthchecks fail ping for immich in $sink_log" >&2
  exit 1
fi
echo "OK: the immich check sent a fail ping to Healthchecks"
if ! grep -q '/hc/beszel?' <<<"$new_lines"; then
  echo "ERROR: no Healthchecks success ping for beszel in $sink_log" >&2
  exit 1
fi
echo "OK: the Beszel hub answers, its check sent a success ping"
