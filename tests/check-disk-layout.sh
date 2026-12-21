#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
failed=0
inventory=inventories/example/hosts.yml
export LAB_IP="${LAB_IP:-192.0.2.10}" LAB_BACKUP_IP="${LAB_BACKUP_IP:-192.0.2.20}"

run_case() {
  local name=$1 output rc expect missing=""
  local -a expected=()
  shift
  while [[ "$1" != -- ]]; do
    expected+=("$1")
    shift
  done
  shift
  rc=0
  output=$(ansible-playbook -i "$inventory" tests/check-disk-layout.yml "$@" 2>&1) || rc=$?
  if [[ "${#expected[@]}" -eq 0 ]]; then
    if [[ "$rc" -eq 0 ]]; then
      echo "OK: ${name}: passes"
      return 0
    fi
    echo "ERROR: ${name}: expected to pass, failed with exit code ${rc}:"
    echo "$output"
    failed=1
    return 0
  fi
  for expect in "${expected[@]}"; do
    grep -qF -- "$expect" <<<"$output" || missing="${missing} \"${expect}\""
  done
  if [[ "$rc" -ne 0 && -z "$missing" ]]; then
    echo "OK: ${name}: stops with every expected message"
  else
    echo "ERROR: ${name}: exit code ${rc}, missing messages:${missing:- none}"
    echo "$output"
    failed=1
  fi
}

run_case "full disk layout of the example inventory" --
run_case "no disk layout" \
  "Set it to one of: full, remote_only, cold_only" \
  -- -e family_cloud_disk_layout=
run_case "data disk only" \
  "A data disk alone is not a supported disk layout" \
  -- -e '{"backrest_repos": [], "backrest_plans": []}'
run_case "remote only with a cold disk, every mismatch in one failure" \
  "has no cold disk, but backrest_repos has cold-c" \
  "has no cold disk, but backrest_fstab_mounts has" \
  -- -e family_cloud_disk_layout=remote_only
run_case "cold only with a backup server" \
  "has no backup server, but backrest_repos has remote-b" \
  "has no backup server, but the backup_server group has backup" \
  -- -e family_cloud_disk_layout=cold_only
run_case "a plan for a repository that is not there" \
  "plan weekly-c uses repository cold-c, which is not in backrest_repos" \
  -- -e family_cloud_disk_layout=remote_only \
  -e '{"backrest_repos": [{"id": "remote-b", "uri": "rest:http://192.0.2.20:8000/family-cloud/"}], "backrest_fstab_mounts": []}'
run_case "a switch set in the inventory" \
  "backrest_orchestrator_enabled is false, but disk layout full sets it to true" \
  -- -i tests/switch-override.yml

inventory=lab/inventory.yml
run_case "lab, full disk layout" --
run_case "lab, remote only disk layout" -- -e @lab/layouts/remote_only.yml
inventory=lab/inventory-cold-only.yml
run_case "lab, cold only disk layout" -- -e @lab/layouts/cold_only.yml

exit "$failed"
