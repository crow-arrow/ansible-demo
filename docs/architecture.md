# Architecture

How the parts work together. The terms are defined in [GLOSSARY.md](../GLOSSARY.md), the reasons
for the decisions that are hard to reverse are in [adr/](adr/).

## Backups

```text
family cloud host                              backup server
  data disk (A)                                  rest-server, append-only
    |-- nightly-b  Backrest schedule  --------->   remote backup disk (B):
    |                                              retention, prune, repository check
    |                                              (systemd timers, server side)
    `-- weekly-c   orchestrator run
          mount cold disk (C) -> backup -> forget,
          prune -> monthly repository check -> unmount,
          or when a restore drill is due: handoff, the drill unmounts
```

- **nightly-b** runs on Backrest's own schedule. The client keeps every snapshot
  (`keep_all`): it cannot delete on an append-only server. Retention runs on the backup
  server: every snapshot of the last 90 days, then the last one of each month for a year.
  A count such as "7 daily" would not be safe there: the client chooses the time of its
  snapshots, so a compromised host could push the real ones out with empty ones. A
  compromise that nobody notices for 90 days can still cost the older snapshots.
- **weekly-c** goes to the cold disk, which stays unmounted except during an orchestrator
  run and a restore drill it hands the disk off to. The disk is in fstab with `noauto`;
  its empty mountpoint is immutable (`chattr +i`), so a missing disk makes the backup fail
  instead of filling the root filesystem.
- Repositories on a cold disk are never auto-initialized: Backrest gets their id (`guid`),
  so a blank disk is not mistaken for a new repository.
- **Immich's database** is not dumped by an extra step. Immich dumps it itself every night at
  02:00 into `<upload location>/backups` and keeps 14 dumps. nightly-b starts at 02:30 and
  weekly-c on Saturday at 04:30, in the same time zone, so every snapshot holds the photos
  and the dump of the same night. The live postgres files stay out of the backups.

## Restore drill

With a cold disk (`full`, `cold_only`) the orchestrator run starts it: after a successful backup it hands the cold disk off,
still mounted, when the restore drill is due, that is when no pass has happened within the
drill interval of 27 days (`restore_drill_interval_days`): every fourth Saturday. The
drill restores the snapshot the orchestrator run has just written and unmounts the disk at
the end; when no drill is due, the orchestrator run unmounts it itself. A failed drill is
not a pass, so it runs again the next Saturday. A failed orchestrator run, also one whose
backup skipped files, starts no drill: the drill then waits a week longer, and Healthchecks
marks `restore-drill` down after 29 days with no fail ping of its own; the `weekly-c` alert comes first and tells why. If the
handoff command itself fails, the orchestrator run unmounts the disk and reports itself
as failed. The orchestrator timer does not make up a run missed while the host was off:
the cold disk is attached only on Saturdays, so a late run would fail; Healthchecks
reports the miss.

For each repository the drill runs `restic check`, reads a random part of the data
(`restore_drill_sample_percent`), restores a random sample of files
(`restore_drill_sample_mb`, 1 GB) with the newest database dump, compares the files with the
originals and loads the dump into a throwaway postgres. It measures the restore rate of the
sample and sends it to Healthchecks with the success report, for example
`cold-c: restored 1000 MB in 24.0 s, 150.0 GB/h.` (example values). The RTO uses this rate
([restore-notes.md](restore-notes.md#rto-and-rpo)). Before the restore the drill checks that
`restore_drill_tmp_dir` has room for the sample and 1 GB more. If not, it fails and changes
nothing.

Without a cold disk (`remote_only`) nothing hands off. There `restore-drill-due.timer`
checks every Sunday at 05:00 (`restore_drill_on_calendar`) whether the drill is due, with
the same drill interval, and starts it only then; a failed drill runs again the next
Sunday. A check missed while the host was off runs after the next boot: no disk has to be
attached.

Both automatic starts call `restore-drill.sh --if-due`: the orchestrator run through
`backrest_orchestrator_handoff_command`, the timer directly. The script refuses any other
argument, so a wrong handoff command fails the orchestrator run and raises the `weekly-c`
alert instead of running a drill every week.

To run it now and see its log:

```bash
ansible-playbook restore-drill.yml --ask-vault-pass
```

All of them start the same `restore-drill.service`, so a drill never doubles up: started while
the drill handed off by the orchestrator run is running, the playbook waits for it and
reports its result. A pass by hand counts like any other, so the next drill after an
orchestrator run comes a drill interval later. The log is in `journalctl -u
restore-drill`. The repository credentials it needs stay on the family cloud host in
`/etc/restore-drill`, root only, as they already are in Backrest's config.

For each repository (the cold disk is mounted for its turn): a repository check
(`restic check`), read 5% of the data, restore 1 GB of random files of the latest snapshot and
compare them with the originals, then load the newest Immich dump into a throwaway
postgres and count the photos. The lab reads 100% of the data and restores 100 MB.

## Netbird access policy

The access policy, set in the Netbird dashboard, decides which peer may reach which:

| From | To | Port | What for |
|---|---|---|---|
| group `family` (phones, laptops) | `family-cloud` | 2283 | Immich |
| `family-cloud` | `backup-server` | 8000 | backups to rest-server |
| `backup-server` | `family-cloud` | 8090 | its Beszel agent reports to the hub |
| the admin's devices | both | any | administration |

Nothing else.
Without the third rule the backup server drops out of the hub. Netbird Cloud is the default; set `netbird_management_url` for a self-hosted one.

## Admin UIs

The admin opens every admin UI over the overlay, from a device of the admin
(`<family-cloud-address>`: the overlay address of the family cloud host):

| Admin UI | Address | How |
|---|---|---|
| Backrest | `http://<family-cloud-address>:9898` | Backrest listens on `127.0.0.1:9898`; the `admin_ui_proxy` role passes the overlay port to it |
| Beszel hub | `http://<family-cloud-address>:8090` | the hub listens on the overlay address |
| AmneziaWG (optional) | `http://<family-cloud-address>:51821` | as Backrest, when `amneziawg_enabled` is true |

Backrest stays on `127.0.0.1`, so the orchestrator run and the restore drill never depend
on Netbird. For each entry of `admin_ui_proxy_uis` the role installs a socket on the
overlay address and a `systemd-socket-proxyd` service that passes connections to the UI;
the socket binds even before Netbird is up. Each UI keeps its own login. Reasons and the
other options: [ADR 0004](adr/0004-admin-uis-reach-the-overlay-through-systemd-socket-proxyd.md).

If the overlay does not work on the host, open an SSH tunnel instead, for example
`ssh -N -L 9898:127.0.0.1:9898 <family-cloud>`, and open `http://127.0.0.1:9898`
([P8](../RESTORE.md#p8-open-the-backrest-admin-ui)).

## Roles

| Role | What it does |
|---|---|
| `base` | Admin user, key-only SSH, sudo, sysctl hardening, fail2ban, unattended upgrades |
| `disk_preparation` | The data disk and the remote backup disk: checked before any change, mounted by UUID with `nofail` over an immutable mountpoint, a new disk gets a GPT, one partition and ext4 only with `-e disk_preparation_format=<disk>` |
| `docker` | Docker engine from the official apt repository |
| `ufw` | Default-deny firewall; SSH rate-limited, other ports from `ufw_rules` |
| `netbird` | Netbird client from the official apt repository, joins with a setup key |
| `immich` | Immich in Docker Compose, bound to the overlay address, data on the data disk |
| `amneziawg` | Optional exit VPN (`amnezia-wg-easy`), no access to the overlay or private networks |
| `backrest` | Backrest service, repositories and plans, the orchestrator run for the cold disk (plan weekly-c) |
| `admin_ui_proxy` | Admin UIs that listen on `127.0.0.1` reach the overlay address through `systemd-socket-proxyd` |
| `backup_server` | rest-server (append-only, private repositories), prune and repository check on the server |
| `beszel` | Monitoring: the hub in a container, the agent as a hardened systemd service, hardware alerts |
| `notify` | `notify-job`: results of monitored jobs to Healthchecks; `notify-check`: heartbeat and service checks |
| `restore_drill` | The restore drill: handed off by every fourth orchestrator run, started by its own timer without a cold disk, or now with `restore-drill.yml` |

Every download is pinned to a version and checked against a SHA-256 checksum. Admin UIs
listen on `127.0.0.1` or the overlay only.
