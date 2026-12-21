#!/bin/bash
# shellcheck source=SCRIPTDIR/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

log "RESTORE.md scenario 2: the data disk fails"
on_vm family-cloud stop-family-cloud.sh
on_vm family-cloud replace-disk.sh a /mnt/data

log "without the format flag the role stops before any change"
expect_failure playbook family-cloud.yml --tags disk_preparation

log "a format flag that names no disk of the inventory stops the run before any change"
expect_failure playbook family-cloud.yml --tags disk_preparation -e disk_preparation_format=/dev/disk/by-id/lab-disk-x

log "scenario 2 step 5: make new-disk"
start=$(date +%s)
playbook family-cloud.yml --tags disk_preparation -e disk_preparation_format=/dev/disk/by-id/lab-disk-a
echo "TIME new-disk: $(( $(date +%s) - start ))s"

log "a second run with the format flag refuses the disk"
expect_failure playbook family-cloud.yml --tags disk_preparation -e disk_preparation_format=/dev/disk/by-id/lab-disk-a

log "scenario 2 steps 6 to 9: P2 from cold-c and remote-b, P3"
on_vm family-cloud restore-data.sh "$LAB_BACKUP_IP" both

log "scenario 2 step 10, P6: restore drill"
playbook restore-drill.yml

on_vm family-cloud stop-family-cloud.sh
on_vm family-cloud reset-uuid.sh lab-disk-a "$(lab_var family_cloud disk_a_uuid)" /mnt/data
finish
