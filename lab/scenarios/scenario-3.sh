#!/bin/bash
# shellcheck source=SCRIPTDIR/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

log "RESTORE.md scenario 3: the family cloud host is lost"
lose_vm family-cloud

log "scenario 3 step 2, P4: a new host"
rebuild_lab_vms
on_vm family-cloud wipe-disk.sh lab-disk-a /mnt/data

log "scenario 3 step 5, P5: make deploy-new-disk"
start=$(date +%s)
playbook family-cloud.yml --flush-cache -e disk_preparation_format=/dev/disk/by-id/lab-disk-a
echo "TIME deploy-new-disk: $(( $(date +%s) - start ))s"

log "scenario 3 steps 6 to 10: P2 from remote-b only, the new cold disk has no snapshot; P3"
on_vm family-cloud restore-data.sh "$LAB_BACKUP_IP" remote-b

log "scenario 3 step 11: the cold disk is new, start an orchestrator run"
on_vm family-cloud orchestrator-run.sh

log "P6: restore drill"
playbook restore-drill.yml

on_vm family-cloud stop-family-cloud.sh
on_vm family-cloud reset-uuid.sh lab-disk-a "$(lab_var family_cloud disk_a_uuid)" /mnt/data
finish
