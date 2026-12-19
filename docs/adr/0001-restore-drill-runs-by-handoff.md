# The restore drill has no timer of its own; the orchestrator run starts it

On Saturday a timer starts the orchestrator run. After a successful backup it checks
whether the restore drill is due, that is whether no pass has happened within the drill
interval. If the drill is due, the orchestrator run hands it the cold disk, still mounted,
through a handoff; the drill restores the snapshot just written and unmounts the disk. If
not, the orchestrator run unmounts the disk itself.

The restore drill can also be run by hand at any time (`restore-drill.yml`), and such a
pass counts like any other: the next handoff comes a drill interval later.

We chose this over a monthly timer of the drill's own. The cold disk is attached only on
Saturdays, so a drill on its own schedule could find it missing, and it would mount and
unmount the disk a second time. By handoff the disk is mounted once, and the drill always
checks the newest snapshot.

## Considered Options

- **A monthly systemd timer for the drill.** Implemented first, then replaced, for the
  reasons above.
- **systemd mount units for the cold disk**, which the backup and the drill both require.
  Rejected after a test in the lab: a busy disk stayed mounted with no alert, and a disk
  mounted by hand was unmounted again at once. The test used a mount unit with
  `StopWhenUnneeded=yes` and a disk that was busy when it was unmounted, on systemd 255,
  in December 2026.

## Consequences

- The two scripts share an exit-code protocol: 0 means the drill took the disk over, 75
  that it is not due; any other code is a failed orchestrator run, which then unmounts the
  disk.
- When the weekly-c backup fails, the orchestrator run hands nothing off and no drill runs
  that week. The drill waits for the next successful run, and its monitored job in
  Healthchecks goes down by that job's own period and grace, not by the drill interval,
  with no fail report of its own; the alert for the failed orchestrator run comes first and
  says why.
