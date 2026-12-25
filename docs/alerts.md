# Alerts

Who reports which problem, and the manual setup of Healthchecks. The reasons are in
[ADR 0003](adr/0003-alerts-come-from-healthchecks-not-the-hosts.md).

## Notifications

Each problem reaches a person once, from one place:

- **[Healthchecks](https://healthchecks.io): monitored jobs and silence.** Every monitored
  job reports start, success, or failure with the reason (`notify-job`, role `notify`):
  the nightly-b plan and the orchestrator run, prune and the repository check on the
  backup server, the restore drill, and the heartbeat and service checks every 5 minutes
  (`notify-check`). Healthchecks raises an alert once when a monitored job fails or does
  not run on time, or a host goes silent, which nothing on a dead host can do; and once
  when it is back. The hosts themselves send no push or email for these.
- **Hub: hardware.** A disk over 85% or the CPU over 90% for 10 minutes, and a change in
  the SMART status of the remote backup disk (not tested in the lab: its loop disks have
  no SMART data). It has no "host down" alert: that is the heartbeat's, in Healthchecks.
  A stopped agent is therefore not reported; the hub's own service check (below) only
  covers the hub.
- **Service checks.** `notify-check` also checks that Immich and the hub answer on their
  overlay addresses, the ones the family and the admin use, and that the Netbird client
  is connected. The list is `notify_service_checks` in the inventory. The service checks
  run on the family cloud host itself: the backup server may reach only the hub there, so
  a broken access policy on the phones' side is not covered.

Where the alerts go: for Healthchecks, its integrations (below); for the hub, the channels
in `beszel_alert_channels`: `ntfy` (a push message, [ntfy](https://ntfy.sh)), `email`
(through an SMTP server), or both. Pick one channel per source to get each alert once.

## Healthchecks setup (manual)

Where alerts go: in the project's **Integrations**, add **ntfy** (topic URL, a priority
for down and for up; **Test!** sends a push), and keep or remove **Email**. Keep one of
them to get each alert once. Integrations marked for new checks are attached to the
monitored jobs below as they appear (Healthchecks calls a monitored job a check).

Each monitored job appears on its first ping, with a period of one day. Set its schedule
in the Healthchecks UI: until then a dead host is noticed a day late. Only the jobs of your
[disk layout](setup.md#disk-layouts) appear. Use the time zone of
`base_timezone`. Grace is how long a monitored job may run after its start ping, or be
late, before the alert.

| Monitored job | Disk layouts | Schedule | Grace | Sent by |
|---|---|---|---|---|
| `heartbeat-<host>`, one per host | all | Simple: every 5 minutes | 10 minutes | `notify-check.timer` |
| `immich`, `beszel` | all | Simple: every 5 minutes | 10 minutes | `notify-check.timer` |
| `nightly-b` | `full`, `remote_only` | Cron: `30 2 * * *` | 2 hours | Backrest plan hooks |
| `weekly-c` | `full`, `cold_only` | Cron: `30 4 * * 6` | 4 hours | the orchestrator run, `backrest-orchestrator.timer` |
| `backup-server-prune` | `full`, `remote_only` | Cron: `0 13 * * 0` | 2 hours | timer on the backup server |
| `backup-server-check` | `full`, `remote_only` | Simple: every 35 days | 1 day | timer on the backup server, first Sunday of the month |
| `restore-drill` | all | Simple: every 28 days | 1 day | the restore drill, after every fourth orchestrator run; in `remote_only` from its own timer |
| `full-restore` | all | Simple: every 365 days | 30 days | the admin, at the end of a [full restore](../RESTORE.md#full-restore) |

The success report of `restore-drill` holds the restore rate of each repository in GB/h. A
rate that falls from drill to drill can be an early sign of a failing disk or a slow network;
there is no alert for it.

The schedules match the example inventory and the role defaults. Change them here when
you change `backrest_plans`, `backrest_orchestrator_on_calendar`, `backup_server_*_schedule`
or `restore_drill_interval_days`.
