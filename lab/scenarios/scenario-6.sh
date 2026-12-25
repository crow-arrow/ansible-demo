#!/bin/bash
# shellcheck source=SCRIPTDIR/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

log "RESTORE.md scenario 6: the cold disk fails"
new_cold_disk "$@"

log "scenario 6 steps 8 and 9"
on_vm family-cloud orchestrator-run.sh

log "scenario 6 step 10, P6: restore drill"
playbook restore-drill.yml -e @"$run_dir/overrides.yml"

on_vm family-cloud reset-uuid.sh lab-disk-c "$(lab_var family_cloud disk_c_uuid)" /mnt/backup-c
finish
