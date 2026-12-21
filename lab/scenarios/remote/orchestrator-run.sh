#!/bin/bash
set -euo pipefail

echo "=== $(date +%T) start an orchestrator run"
start=$(date +%s)
systemctl start backrest-orchestrator.service
echo "TIME orchestrator: $(( $(date +%s) - start ))s"
journalctl -u backrest-orchestrator.service -n 6 --no-pager -o cat
result=$(systemctl show -p Result --value backrest-orchestrator.service)
if [[ $result != success ]]; then
  echo "ERROR: the orchestrator run ended with $result"
  exit 1
fi
echo "OK: weekly-c success"
