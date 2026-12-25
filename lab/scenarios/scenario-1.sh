#!/bin/bash
# shellcheck source=SCRIPTDIR/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

log "RESTORE.md scenario 1: some photos are deleted"
log "scenario 1 step 4: copy the script to the host"
scp "${ssh_options[@]}" scripts/deleted-photos.sh "ubuntu@$LAB_IP:"
password_file=$(lab_test_password | copy_secret_to_vm family-cloud)
on_vm family-cloud delete-and-restore-photos.sh "$LAB_BACKUP_IP" "$password_file"
finish
