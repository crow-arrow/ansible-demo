#!/bin/bash
set -euo pipefail

key=$1
status=$(timeout 300 cloud-init status --wait | awk '/^status:/ {print $2}') || true
case "$status" in
  done | degraded*) ;;
  *)
    echo "ERROR: cloud-init on $(hostname): ${status:-no answer}" >&2
    exit 1
    ;;
esac
grep -qxF "$key" ~/.ssh/authorized_keys || printf '%s\n' "$key" >> ~/.ssh/authorized_keys
