#!/bin/bash
# shellcheck source=SCRIPTDIR/lib.sh
source "$(dirname "$0")/lib.sh"

lab_disk_dir=/var/lib/lab
sink_log=$(lab_var lab lab_sink_log)
data_path=$(lab_var family_cloud disk_a_path)

wait_for_vm() {
  local ip
  sleep 20
  for _ in $(seq 1 30); do
    ip=$(vm_ip "$1")
    if [[ -n $ip ]] && ssh -o BatchMode=yes -o ConnectTimeout=5 "ubuntu@$ip" true 2>/dev/null; then
      log "$1 is back after the reboot"
      refresh_ips
      return 0
    fi
    sleep 10
  done
  log "ERROR: $1 did not come back after the reboot"
  return 1
}

log "check 1: take disk A away and reboot family-cloud"
on_vm_result family-cloud data-disk-image.sh away "$lab_disk_dir" "$sink_log"
wait_for_vm family-cloud

log "check 2: the host runs without disk A, Immich does not, the system disk stays clean"
without_disk_ok=yes
if ! on_vm family-cloud check-boot-without-data-disk.sh "$data_path" "$sink_log" "$vm_result"; then
  without_disk_ok=no
fi

log "check 3: put disk A back and reboot family-cloud"
on_vm_result family-cloud data-disk-image.sh back "$lab_disk_dir" "$sink_log"
wait_for_vm family-cloud

log "check 4: Immich serves again after a reboot with disk A"
on_vm_result family-cloud check-boot-with-data-disk.sh "$data_path" "$sink_log" "$vm_result"
immich_after_reboot=$vm_result

finish

if [[ $without_disk_ok != yes ]]; then
  log "ERROR: check 2 failed, see the log above"
  exit 1
fi
if [[ $immich_after_reboot != immich-up ]]; then
  log "WARNING: Immich did not come back by itself after the reboot with disk A"
fi
