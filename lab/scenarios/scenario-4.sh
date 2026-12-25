#!/bin/bash
# shellcheck source=SCRIPTDIR/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
rotated=lab/scenarios/scenario-4-rotated.yml

log "RESTORE.md scenario 4: the family cloud host is compromised"
password_file=$(lab_test_password | copy_secret_to_vm family-cloud)
on_vm family-cloud compromise-host.sh "$password_file"

log "scenario 4 steps 1 and 4 to 10: the prune job, new secrets, the key of remote-b, the snapshot to restore"
password_file=$(sed -n 's/^lab_test_password: "\(.*\)"$/\1/p' "$rotated" | copy_secret_to_vm backup)
on_vm_result backup rotate-remote-b-key.sh "$password_file"
snapshot=$vm_result

log "scenario 4 step 12, scenario 3 with a new system disk and an empty data disk"
lose_vm family-cloud
rebuild_lab_vms
on_vm family-cloud wipe-disk.sh lab-disk-a /mnt/data
start=$(date +%s)
playbook family-cloud.yml --flush-cache -e @"$rotated" -e disk_preparation_format=/dev/disk/by-id/lab-disk-a
echo "TIME deploy-new-disk: $(( $(date +%s) - start ))s"
on_vm family-cloud restore-data.sh "$LAB_BACKUP_IP" remote-b "$snapshot"

log "scenario 4 step 12, scenario 6: a new cold disk with the new password"
new_cold_disk -e @"$rotated"
on_vm family-cloud orchestrator-run.sh
playbook restore-drill.yml -e @"$rotated" -e @"$run_dir/overrides.yml"

password_file=$(lab_test_password | copy_secret_to_vm family-cloud)
on_vm family-cloud check-old-passwords.sh "$password_file" "$LAB_BACKUP_IP"

log_data_volume
log "back to the lab baseline: new VMs with the old secrets"
close_ssh_connections
with_own_fds make --no-print-directory lab-rebuild
with_own_fds make --no-print-directory lab-run lab-test
log_done
