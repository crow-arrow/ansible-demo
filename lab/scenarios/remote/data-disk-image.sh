#!/bin/bash
set -euo pipefail
action=$1
image=$2/disk-a.img
sink_log=$3

case $action in
  away) mv -- "$image" "$image.away" ;;
  back) mv -- "$image.away" "$image" ;;
  *)
    echo "ERROR: unknown action $action, use away or back" >&2
    exit 1
    ;;
esac
echo "OK: disk A image moved $action"

echo "RESULT $(wc -l < "$sink_log")"
systemd-run --quiet --on-active=3 --unit=lab-reboot systemctl reboot
echo "reboot in 3 s"
