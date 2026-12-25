#!/bin/bash
set -euo pipefail
action=$1
repo=/mnt/backup-b/restic/family-cloud
copy=/mnt/backup-b/lab-retention-attack-copy

case $action in
  save)
    if [[ -e $copy ]]; then
      echo "ERROR: $copy is left from an earlier run, look at it first"
      exit 1
    fi
    systemctl stop rest-server
    trap 'systemctl start rest-server' EXIT
    cp -a -- "$repo" "$copy.partial"
    mv -- "$copy.partial" "$copy"
    echo "OK: remote-b copied"
    ;;
  restore)
    [[ -f $copy/config ]]
    systemctl stop rest-server
    trap 'systemctl start rest-server' EXIT
    rm -rf --one-file-system -- "$repo"
    mv -- "$copy" "$repo"
    echo "OK: remote-b is back as before the test"
    ;;
  *)
    echo "ERROR: unknown action $action"
    exit 2
    ;;
esac
