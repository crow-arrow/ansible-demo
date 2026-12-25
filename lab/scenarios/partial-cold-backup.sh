#!/bin/bash
# shellcheck source=SCRIPTDIR/lib.sh
source "$(dirname "$0")/lib.sh"

log "step 1: both plans with a photo that cannot be read"
on_vm_result family-cloud partial-backup.sh "$(lab_var lab lab_sink_log)"
read -r nightly_status nightly_ping weekly_status weekly_ping in_snapshot <<<"$vm_result"

log "step 2: a complete weekly-c again"
on_vm family-cloud orchestrator-run.sh

if [[ $nightly_status != STATUS_WARNING || $weekly_status != STATUS_WARNING || $in_snapshot != no ]]; then
  log "ERROR: the backups were not partial, the test proves nothing: $vm_result"
  exit 2
fi
if [[ $nightly_ping != fail ]]; then
  log "ERROR: the control nightly-b reported $nightly_ping for a partial backup"
  exit 2
fi
if [[ $weekly_ping != fail ]]; then
  log "ERROR: weekly-c skipped a photo and reported $weekly_ping, nightly-b reported fail"
  exit 1
fi
log_done
