#!/bin/bash
# shellcheck source=SCRIPTDIR/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

log "RESTORE.md scenario 5: the backup server is lost"
log "scenario 5 steps 1 to 3: an orchestrator run with the cold disk"
on_vm family-cloud orchestrator-run.sh
lose_vm backup

log "scenario 5 step 4, P4: a new backup server"
rebuild_lab_vms
on_vm backup wipe-disk.sh lab-disk-b /mnt/backup-b

log "scenario 5 step 5: P7 on the new remote backup disk"
on_vm_result backup prepare-backup-disk.sh lab-disk-b
uuid=$vm_result
log "scenario 5 step 6: the new UUID in disk_b_uuid"
printf 'disk_b_uuid: %s\n' "$uuid" > "$run_dir/overrides.yml"

on_vm family-cloud clear-remote-b-guid.sh

log "scenario 5 step 9, P5"
playbook family-cloud.yml --flush-cache -e @"$run_dir/overrides.yml"

log "scenario 5 steps 11 to 15"
password_file=$(lab_test_password | copy_secret_to_vm family-cloud)
on_vm_result family-cloud append-only-check.sh "$LAB_BACKUP_IP" "$password_file"
snapshot=$vm_result
on_vm backup forget-on-server.sh "$snapshot"

log "scenario 5 step 17, P6: restore drill"
playbook restore-drill.yml -e @"$run_dir/overrides.yml"

on_vm backup reset-uuid.sh lab-disk-b "$(lab_var backup_server disk_b_uuid)" /mnt/backup-b rest-server.service
finish
