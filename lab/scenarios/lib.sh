#!/bin/bash
set -euo pipefail

scenarios_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
repo_dir=$(cd "$scenarios_dir/../.." && pwd)
cd "$repo_dir"

run_dir="$repo_dir/lab/.state/scenarios/$(basename "$0" .sh)-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$run_dir"
exec > >(tee -a "$run_dir/run.log") 2>&1
scenario_start=$(date +%s)

log() {
  echo "=== $(date +%T) $*"
}

report_error() {
  log "ERROR: $(basename "$0") stopped with exit code $1 at line $2, log in $run_dir"
}

set -E
trap 'report_error $? $LINENO' ERR

ssh_socket_dir=$(mktemp -d /tmp/lab-ssh.XXXXXX)
trap 'close_ssh_connections; rm -rf -- "$ssh_socket_dir"' EXIT
ssh_options=(
  -o BatchMode=yes
  -o ControlMaster=auto
  -o ControlPersist=60s
  -o "ControlPath=$ssh_socket_dir/%C"
  -o ServerAliveInterval=15
  -o ServerAliveCountMax=4
)

close_ssh_connections() {
  local socket
  for socket in "$ssh_socket_dir"/*; do
    if [[ -S $socket ]]; then
      ssh -o "ControlPath=$socket" -O exit lab 2>/dev/null || true
    fi
  done
}

vm_ip() {
  multipass info "$1" | awk '/IPv4/ {print $2; exit}' | tr -d '\r'
}

refresh_ips() {
  LAB_IP=$(vm_ip family-cloud)
  LAB_BACKUP_IP=$(vm_ip backup)
  export LAB_IP LAB_BACKUP_IP
}

on_vm() {
  local vm=$1 script=$2
  shift 2
  # shellcheck disable=SC2029
  ssh "${ssh_options[@]}" "ubuntu@$(vm_ip "$vm")" "sudo bash -s --$(printf ' %q' "$@")" \
    < "$scenarios_dir/remote/$script"
}

copy_secret_to_vm() {
  ssh "${ssh_options[@]}" "ubuntu@$(vm_ip "$1")" \
    'f=$(sudo mktemp /var/tmp/lab-secret.XXXXXX); sudo tee "$f" >/dev/null; echo "$f"'
}

lab_var() {
  sed -n "s/^$2: //p" "lab/group_vars/$1.yml"
}

on_vm_result() {
  local out=$run_dir/$2.out
  on_vm "$@" | tee "$out"
  vm_result=$(result_of < "$out")
  if [[ -z $vm_result ]]; then
    log "ERROR: $2 printed no RESULT line"
    return 1
  fi
}

lab_test_password() {
  sed -n 's/^lab_test_password: "\(.*\)"$/\1/p' lab/group_vars/lab.yml
}

result_of() {
  sed -n 's/^RESULT //p' | tail -n 1
}

with_own_fds() {
  "$@" </dev/null 2>&1 | cat
}

playbook() {
  refresh_ips
  with_own_fds ansible-playbook -i lab/inventory.yml "$@"
}

expect_failure() {
  if "$@"; then
    log "ERROR: this step should have failed: $*"
    exit 1
  fi
  log "OK: the step failed as expected"
}

lose_vm() {
  local ip
  ip=$(vm_ip "$1")
  ssh-keygen -R "$ip" >/dev/null 2>&1 || true
  close_ssh_connections
  multipass delete --purge "$1"
  log "$1 is lost"
}

rebuild_lab_vms() {
  with_own_fds make --no-print-directory lab-up
  refresh_ips
}

new_cold_disk() {
  log "scenario 6 step 2: P7 on the new cold disk"
  on_vm family-cloud replace-disk.sh c /mnt/backup-c
  on_vm_result family-cloud prepare-cold-disk.sh lab-disk-c
  log "scenario 6 step 3: the new UUID in disk_c_uuid"
  printf 'disk_c_uuid: %s\n' "$vm_result" > "$run_dir/overrides.yml"
  log "scenario 6 steps 4 to 6: the repository cold-c and its ID"
  on_vm_result family-cloud init-cold-c.sh
  printf '%s\n' "$vm_result" > lab/.state/cold-c.guid
  log "scenario 6 step 7, P5"
  playbook family-cloud.yml --flush-cache "$@" -e @"$run_dir/overrides.yml"
}

log_data_volume() {
  echo "DATA volume: $(ssh "${ssh_options[@]}" "ubuntu@$LAB_IP" sudo du -sh --apparent-size /mnt/data | cut -f1)"
}

log_done() {
  log "DONE: $(basename "$0" .sh) passed in $(( $(date +%s) - scenario_start ))s, log in $run_dir"
}

finish() {
  log "back to the lab baseline: deploy without overrides, then make lab-test"
  playbook family-cloud.yml
  log_data_volume
  with_own_fds make --no-print-directory lab-test
  log_done
}

refresh_ips
