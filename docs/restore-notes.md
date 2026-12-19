# Restore notes

Background for [RESTORE.md](../RESTORE.md): the RTO and RPO formulas, the reasons for
the steps, what a restore does not bring back, and the lab log. The terms are defined in
[GLOSSARY.md](../GLOSSARY.md).

## RTO and RPO

### Formulas

RPO:

| Scenario | RPO |
|---|---|
| Some photos are deleted | `I_B + G_B`: the photo is in a snapshot if it was on the host for one night |
| The data disk fails | `I_B + G_B` |
| The family cloud host is lost | `I_B + G_B` |
| The family cloud host is compromised | The age of the selected snapshot, at least `I_B + G_B` |
| The backup server is lost | No data loss. Only `cold-c` is a copy until the first `nightly-b`: `I_C + G_C` |
| The cold disk fails | No data loss. Only `remote-b` is a copy until the next orchestrator run |

RTO:

| Scenario | RTO |
|---|---|
| Some photos are deleted | `T_1 + v / R_B` |
| The data disk fails | `T_2 + V / R_C + dV / R_B`. Without the cold disk: `T_2 + V / R_B` |
| The family cloud host is lost | `T_3 + V / R_B`. With the cold disk: `T_3 + V / R_C + dV / R_B` |
| The family cloud host is compromised | `T_4 + V / R_B` |
| The backup server is lost | Immich keeps working. A new `remote-b` after `T_5 + V / U_B` |
| The cold disk fails | Immich keeps working. A new `cold-c` after `T_6 + V / W_C` |

### Parameters

The values are from the lab only: two VMs on one computer, loop files as disks. They are
preliminary: scenario 2 changes after item 16b. The values of your hosts are in
`inventories/prod/restore-log.md`.

| Symbol | Meaning | Lab value | Source |
|---|---|---|---|
| `I_B` | Interval of `nightly-b` | 24 h | `backrest_plans` |
| `G_B` | Grace of `nightly-b` in Healthchecks | 2 h | [README](../README.md#healthchecks-setup-manual) |
| `I_C` | Interval of `weekly-c` | 7 days | `backrest_orchestrator_on_calendar` |
| `G_C` | Grace of `weekly-c` in Healthchecks | 4 h | [README](../README.md#healthchecks-setup-manual) |
| `V` | Size of the data disk contents | 560 MiB | `du -sh /mnt/data` |
| `v` | Size of the deleted photos | not measured | |
| `dV` | Data changed since the latest `cold-c` snapshot: up to one week of uploads | not measured | |
| `R_B` | Restore rate of `remote-b` | 560 MiB in 2 s, not representative | full restore, restore drill |
| `R_C` | Restore rate of `cold-c` | 549 MiB in 2 s, not representative | restore drill |
| `U_B` | Upload rate to the backup server, with `--limit-upload` | 560 MiB in 8 s, no limit in the lab | first `nightly-b` |
| `W_C` | Backup rate to the cold disk | 560 MiB in 15 s | first orchestrator run |
| `T_2`, `T_3`, `T_5`, `T_6` | Fixed restore time of scenarios 2, 3, 5 and 6 | see the [lab log](#lab-log) | lab run of the scenario |
| `T_1`, `T_4` | Fixed restore time of scenarios 1 and 4 | not measured | |

## Explanations

- **Formulas, not numbers.** The fixed restore time does not change when the library grows.
  The data part does. The lab measures the fixed restore time. The restore drill and the
  full restore on the real hosts measure the restore rate.
- **RPO includes the alert.** A failed `nightly-b` does not lose data at once. The RPO
  grows every day until the alert comes. So the RPO is the interval of the plan plus the
  grace in Healthchecks.
- **Cold disk first, then `remote-b`.** The cold disk is local and fast, but its snapshot
  can be one week old. `remote-b` is one night old, but it comes over the network. restic
  restores only the changed files on top. So only one week of uploads crosses the network.
- **The database of the snapshot is the default.** The photos and the dump in one snapshot
  are from the same night. The Immich app is expected to upload again each photo that the
  server does not have. The lab verifies the server side: after the load, the server
  reports a later photo as missing. The lab does not verify the app.
- **The risk of the live database.** The live database knows photos that the restored disk
  does not have. The Immich app does not upload them again: the server reports them as
  present (verified in the lab). You must find them and upload them by hand.
- **Not every photo comes back.** The Immich app uploads again only photos that are still on
  the phone. Photos deleted from the phone after the upload, and photos uploaded in the web
  UI, are lost after the RPO with both databases.
- **The cold disk is suspect after a compromise.** `remote-b` is append-only: the host
  cannot delete its snapshots. The host mounts the cold disk every week and has its
  password. An attacker on the host can change it.
- **The overlay address can change.** A rebuilt host is a new peer. Netbird can give it a
  new address. rest-server, Immich and the hub listen on the address. The playbook reads
  it, so it must run on both hosts.
- **An immutable mountpoint for the data disk.** The line in `/etc/fstab` has `nofail`,
  so the host starts without the disk. Immich restarts by itself. On an empty mountpoint it
  would write to the system disk. `chattr +i` makes this write fail, as for the cold disk.
- **The owner of a new `cold-c`.** Backrest runs as the user `backup`. A repository made by
  root cannot get a lock, and the orchestrator run fails. The playbook does not change the
  owner, because the cold disk is not mounted during a deploy.
- **The thumbnail job after a load.** A dump made just after an upload can lack the
  thumbnails of the newest photos. The original files are complete. The thumbnail job
  makes the missing thumbnails again.
- **The restic versions.** `restic` of apt (0.16) restores a snapshot and makes a
  repository. `--overwrite` and `--delete` need 0.17 or later: the restic of Backrest.

## What is lost

The backups hold only the data disk. A rebuild makes all other files again from the
playbook. These items are lost:

- The history of the hub: the metrics of both hosts.
- The log of Backrest: the history of the plan runs. The snapshots stay.
- The peer of the host in Netbird and maybe its overlay address.
- The machine learning model cache of Immich. Immich downloads it again.
- The live database, when the family cloud host is lost: the dump replaces it.

## Not verified in the lab yet

- The Immich app itself. The lab checks only the answer of the server.
- The name of the thumbnail job in the Immich admin UI. The lab started the job with the API.
- The Netbird steps: the lab has no overlay.
- Scenarios 1 and 4. Scenario 4 uses the steps of scenario 3; the rotation of the secrets
  and of the `remote-b` key did not run.
- Real disks. The lab uses loop files, which have no name in `/dev/disk/by-id/`.

## Lab log

Preliminary values: the time of the commands, without the time to read and type them.

| Date | Scenario | Data volume | Fixed restore time | Restore time | Result |
|---|---|---|---|---|---|
| 2026-12-19 | 2. The data disk fails | 560 MiB | about 1 min | `cold-c` 2 s, then `remote-b` 1 s | Pass |
| 2026-12-19 | 6. The cold disk fails | 560 MiB | about 1.5 min | orchestrator run 15 s | Pass after a fix: owner of the repository |
| 2026-12-19 | 5. The backup server is lost | 560 MiB | about 2.5 min | first `nightly-b` 8 s | Pass |
| 2026-12-19 | 3. The family cloud host is lost | 560 MiB | about 4 min | `remote-b` 2 s | Pass after fixes: hub user settings, thumbnail job |
