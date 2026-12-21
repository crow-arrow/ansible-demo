#!/bin/bash
# shellcheck source=SCRIPTDIR/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

log "RESTORE.md scenario 6: the cold disk fails"
on_vm family-cloud replace-disk.sh c /mnt/backup-c

log "scenario 6 step 2: P7 on the new cold disk"
on_vm_result family-cloud prepare-backup-disk.sh lab-disk-c
uuid=$vm_result
log "scenario 6 step 3: the new UUID in disk_c_uuid"
printf 'disk_c_uuid: %s\n' "$uuid" > "$run_dir/overrides.yml"

log "scenario 6 steps 4 to 6: the repository cold-c and its ID"
on_vm_result family-cloud init-cold-c.sh
guid=$vm_result
cp lab/.state/cold-c.guid "$run_dir/cold-c.guid.before"
printf '%s\n' "$guid" > lab/.state/cold-c.guid

log "scenario 6 step 7, P5"
playbook family-cloud.yml --flush-cache -e @"$run_dir/overrides.yml"

log "scenario 6 steps 8 and 9"
on_vm family-cloud orchestrator-run.sh

log "scenario 6 step 10, P6: restore drill"
playbook restore-drill.yml -e @"$run_dir/overrides.yml"

on_vm family-cloud reset-uuid.sh lab-disk-c "$(lab_var family_cloud disk_c_uuid)" /mnt/backup-c
finish
