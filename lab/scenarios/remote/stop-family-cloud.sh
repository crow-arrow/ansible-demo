#!/bin/bash
set -euo pipefail

echo "=== $(date +%T) stop Backrest, the orchestrator timer and Immich"
systemctl stop backrest.service backrest-orchestrator.timer
docker compose --project-directory /opt/immich down
