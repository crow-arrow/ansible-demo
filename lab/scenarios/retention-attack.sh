#!/bin/bash
# shellcheck source=SCRIPTDIR/lib.sh
source "$(dirname "$0")/lib.sh"

put_repository_back() {
  local status=$?
  trap - ERR
  on_vm backup repository-copy.sh restore || log "ERROR: remote-b is not restored, the copy is on disk B"
  close_ssh_connections
  rm -rf -- "$ssh_socket_dir"
  exit "$status"
}

log "step 1: keep a copy of remote-b"
on_vm backup repository-copy.sh save
trap put_repository_back EXIT

log "step 2, control: the maintenance job without an attack"
on_vm_result backup prune-and-list.sh list
real_snapshots=$vm_result
on_vm_result backup prune-and-list.sh prune
if [[ $real_snapshots == none || $vm_result != "$real_snapshots" ]]; then
  log "ERROR: the control changed the snapshots, the test proves nothing: $real_snapshots, then $vm_result"
  exit 2
fi
log "OK: the control kept the real snapshots: $real_snapshots"

log "step 3: the attack from the family cloud host, with its own append-only login"
on_vm family-cloud add-future-snapshots.sh "$LAB_BACKUP_IP"

log "step 4: the same maintenance job after the attack"
on_vm_result backup prune-and-list.sh prune
lost=""
for id in $real_snapshots; do
  [[ " $vm_result " == *" $id "* ]] || lost="$lost $id"
done

if [[ -n $lost ]]; then
  log "ERROR: the maintenance job deleted real snapshots after the attack:$lost"
  exit 1
fi
log_done
