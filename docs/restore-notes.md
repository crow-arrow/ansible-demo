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

The table is for the `full` disk layout ([setup.md](setup.md#disk-layouts)). In the
smaller disk layouts:

- `remote_only`: the same RPO. When the backup server is lost, no copy is left until the
  first `nightly-b` on a new one.
- `cold_only`: `I_C + G_C` in place of `I_B + G_B` everywhere, up to a week. When the cold
  disk fails, no copy is left until the first orchestrator run on a new one. After a
  compromise the only copy is the cold disk, which the host could change. Every RTO
  uses `R_C` in place of `R_B`.

RTO:

| Scenario | RTO |
|---|---|
| Some photos are deleted | `T_1 + v / R_B` |
| The data disk fails | `T_2 + V / R_C + dV / R_B`. Without the cold disk: `T_2 + V / R_B` |
| The family cloud host is lost | `T_3 + V / R_B`. With the cold disk: `T_3 + V / R_C + dV / R_B` |
| The family cloud host is compromised | `T_4 + V / R_B` |
| The backup server is lost | Immich keeps working. A new `remote-b` after `T_5 + V / U_B` |
| The cold disk fails | Immich keeps working. A new `cold-c` after `T_6 + V / W_C` |

The data part is a size divided by a rate. Use the same units for both: the size in GB
(10^9 bytes), the restore rate in GB/h. The result is in hours. For example, 500 GB at
100 GB/h takes 5 hours. This is an example, not a measured rate.

To calculate the RTO of your hosts:

1. Get `V` on the family cloud host: `sudo du -s --si /mnt/data`.
2. Get `R_B` and `R_C` from the latest restore drill. They are in its success report in
   Healthchecks and in its log: `sudo journalctl -u restore-drill | grep GB/h`.
3. Take the fixed restore time of the scenario from the [lab log](#lab-log), or from
   `inventories/prod/restore-log.md` if you have a run on your hosts.

### Parameters

The values are from the lab only: two VMs on one computer, loop files as disks. They are
preliminary until a run on real hosts. The values of your hosts are in
`inventories/prod/restore-log.md`.

| Symbol | Meaning | Lab value | Source |
|---|---|---|---|
| `I_B` | Interval of `nightly-b` | 24 h | `backrest_plans` |
| `G_B` | Grace of `nightly-b` in Healthchecks | 2 h | [alerts.md](alerts.md#healthchecks-setup-manual) |
| `I_C` | Interval of `weekly-c` | 7 days | `backrest_orchestrator_on_calendar` |
| `G_C` | Grace of `weekly-c` in Healthchecks | 4 h | [alerts.md](alerts.md#healthchecks-setup-manual) |
| `V` | Size of the data disk contents | 560 MiB | `du -s --si /mnt/data` |
| `v` | Size of the deleted photos | not measured | |
| `dV` | Data changed since the latest `cold-c` snapshot: up to one week of uploads | not measured | |
| `R_B` | Restore rate of `remote-b` | 224 to 370 GB/h, not representative | restore drill, full restore |
| `R_C` | Restore rate of `cold-c` | 278 to 596 GB/h, not representative | restore drill |
| `U_B` | Upload rate to the backup server, with `--limit-upload` | 560 MiB in 8 s, no limit in the lab | first `nightly-b` |
| `W_C` | Backup rate to the cold disk | 560 MiB in 15 s | first orchestrator run |
| `T_1` ... `T_6` | Fixed restore time of scenarios 1 to 6 | see the [lab log](#lab-log) | lab run of the scenario |

## Explanations

- **Formulas, not numbers.** The fixed restore time does not change when the library grows.
  The data part does. The lab measures the fixed restore time. The restore drill and the
  full restore on the real hosts measure the restore rate.
- **How the drill measures the restore rate.** Every restore drill restores a random sample
  of the latest snapshot from each repository, 1 GB by default (`restore_drill_sample_mb`),
  and measures only the time of `restic restore`. The list of files is loaded before that,
  and the files of a repository on a local disk are dropped from the page cache, so the
  drill reads the disk and not the memory. A snapshot smaller than the sample is restored
  whole.
- **Limits of the measured rate.** The start of restic is part of the time, so a small
  sample gives a rate that is too low. The sample goes to the system disk
  (`restore_drill_tmp_dir`), not to the data disk: a slower data disk makes a real restore
  slower. The page cache of the backup server is not dropped, so `remote-b` can look faster
  than its disk. The [full restore](../RESTORE.md#full-restore) measures the whole snapshot
  once a year. If the two rates differ, use the lower one.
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
  The `disk_preparation` role checks it on every run. Under a mounted disk it binds `/`
  to a temporary directory, without the disks mounted on it, and checks the mountpoint
  there, so a host that had the disk mounted before the role gets it too. The remote
  backup disk gets the same mountpoint, so rest-server cannot write snapshots to the
  system disk.
- **Files in the unmounted mountpoint stop the run.** Such files were written while the data
  disk was missing, for example uploads. The mount would hide them. The playbook stops
  before any change and lists some of them. Move them out, then run it again.
- **The data disk by its ID, the file system by its UUID.** The inventory names the whole
  disk in `/dev/disk/by-id/`. The file system is on its partition 1. The playbook reads the
  UUID of that file system and writes it to `/etc/fstab`. A replaced disk needs only a new
  `disk_preparation_device`. The remote backup disk works the same way.
- **A partition, not a file system on the whole disk.** A disk without a partition table
  looks empty to installers and disk tools, which offer to initialize it. A GPT with one
  partition marks the disk as used. All three disks have this layout: the playbook makes
  it on a new data disk and a new remote backup disk and accepts no other; procedure P7
  makes it on a new cold disk. The `backrest` role mounts the cold disk by UUID, so a cold
  disk from before P7, with a file system on the whole disk, still works. A remote backup
  disk with a file system on the whole disk stops the playbook: move its repository to a
  partitioned disk first.
- **The format flag only on the command line.** `make deploy-new-disk` and
  `make new-disk` give `-e disk_preparation_format=<disk>`, which makes a partition and a
  file system on the new disk of the host that has this `disk_preparation_device`, and on
  no other disk. A path that no host has stops the run. In the inventory the flag would
  stay on for every later run. The playbook checks the disk in its first play, before any change, and refuses a disk with a file
  system or a partition table. Erasing a disk stays a manual step (`wipefs`).
- **The owner of a new `cold-c`.** Backrest runs as the user `backup`. A repository made by
  root cannot get a lock, and the orchestrator run fails. The playbook does not change the
  owner, because the cold disk is not mounted during a deploy.
- **The thumbnail job after a load.** A dump made just after an upload can lack the
  thumbnails of the newest photos. The original files are complete. The thumbnail job
  makes the missing thumbnails again.
- **Deleted photos are found by a comparison, not by a name.** A family member remembers a
  holiday or an album, not `IMG_0001.jpg`. Immich stores each original under a generated
  name, such as `upload/<user>/2c/3c/<uuid>.jpg`, and only the database links the file to
  its owner, date and albums. The dump in the snapshot is loaded into a temporary database
  and compared with the live database: a photo in the snapshot that the live database does
  not have is deleted. Names that repeat on many phones do not matter. A photo uploaded
  after the dump of that night is in the snapshot, but not in its dump: the snapshot of the
  next night has both.
- **Photos that were in the trash.** Immich empties the trash by itself after 30 days.
  The last snapshot before a photo disappeared then has the photo in the trash, with a
  value in `deletedAt`. The comparison includes these photos and shows the date when each
  went to the trash: a photo deleted on purpose long ago is easy to tell apart.
- **The upload goes to the account of the owner.** The web UI uploads only to the account
  of the user who is logged in. An API key of the owner with only `asset.upload` can add
  photos, but cannot read them (HTTP 403). After the owner deletes the key, it gets
  HTTP 401.
- **A deleted album keeps its photos.** Immich deletes only the album; the photos stay in
  the timeline. The comparison of the albums finds the album, and the admin makes it again
  with the same photos.
- **The temporary database.** It uses the pinned postgres image of Immich, has no network
  and is removed with its volume (`docker rm -v`), as in the restore drill.
- **The date of a restored photo.** Immich reads the date from the file (EXIF). A photo
  without a date in the file gets the date of the upload.
- **The restic versions.** `--overwrite` and `--delete` need restic 0.17 or later. The
  restic of Backrest and the `restic` of apt (0.18 on Ubuntu 26.04) both have them. P1 uses
  the restic of Backrest, because the same version wrote the snapshots.

## What is lost

The backups hold only the data disk. A rebuild makes all other files again from the
playbook. These items are lost:

- The history of the hub: the metrics of both hosts.
- The log of Backrest: the history of the plan runs. The snapshots stay.
- The peer of the host in Netbird and maybe its overlay address.
- The machine learning models of Immich and its cache in `/var/lib/immich/cache`. Immich
  downloads them again.
- The live database, when the family cloud host is lost: the dump replaces it.

## Not verified in the lab yet

- The Immich app itself. The lab checks only the answer of the server.
- The name of the thumbnail job in the Immich admin UI. The lab started the job with the API.
- The Netbird steps: the lab has no overlay.
- Immich 3 on the old database after the way back from PostgreSQL 19.
- P8 from a device of the admin over Netbird. The lab opens the Backrest admin UI on a
  stand-in overlay address on the family cloud host itself, and does not try the SSH
  tunnel.
- The browser steps of scenario 1: the Immich trash, the upload in the web UI and the
  albums. The lab did these steps with the Immich API.
- The Immich CLI in step 12 of scenario 1. The lab uploaded with the same API and an
  upload-only API key of the owner, with `curl`.
- In scenario 4: the Netbird steps, and the rotation of the sudo password and of the Beszel,
  AmneziaWG and Healthchecks secrets.
- AmneziaWG on Ubuntu 26.04 (kernel 7.0). Its image does not start on the arm64 lab VMs of a
  Mac with Apple Silicon (`exec format error`).
- Real disks. The lab uses loop files. A udev rule of the lab gives them a name in
  `/dev/disk/by-id/`, as real disks have.

## Lab log

Preliminary values: the time of the commands, without the time to read and type them.

| Date | Scenario | Data volume | Fixed restore time | Restore time | Result |
|---|---|---|---|---|---|
| 2026-12-19 | 2. The data disk fails | 560 MiB | about 1 min | `cold-c` 2 s, then `remote-b` 1 s | Pass |
| 2026-12-19 | 6. The cold disk fails | 560 MiB | about 1.5 min | orchestrator run 15 s | Pass after a fix: owner of the repository |
| 2026-12-19 | 5. The backup server is lost | 560 MiB | about 2.5 min | first `nightly-b` 8 s | Pass |
| 2026-12-19 | 3. The family cloud host is lost | 560 MiB | about 4 min | `remote-b` 2 s | Pass after fixes: hub user settings, thumbnail job |
| 2026-12-19 | 6. The cold disk fails: the `trap` of step 4 | test disk, 512 MiB | - | - | Pass. Shell closed before `umount`: by `exit`, the `trap` unmounts the disk; by SIGHUP on a busy disk, `umount` and `rmdir` fail, the disk stays mounted. The password file is removed in both cases. `rm -rf --one-file-system` does not cross into a disk mounted inside the work directory. The repository is intact after each case. |
| 2026-12-19 | 1. Some photos are deleted | 1 photo | under 1 min | path from the dump, `restic dump` 1 s | Pass. Deleted and trash emptied with the API; the restored file is identical (sha256); upload with the API, the photo is in the timeline with a thumbnail; `scp` as `admin` works. The browser steps are verified with the API only. Finding: the Backrest UI cannot find a photo by name, the steps now use the dump. |
| 2026-12-19 | 1. Some photos are deleted: comparison with the live database | 2 photos, 1 album | under 1 min | find and restore 15 s | Pass. Two photos of the album `Lab vacation` deleted with the trash emptied, and the album `Lab party` deleted: the comparison listed exactly the two photos with owner, date and album, and the album with its photo, which Immich kept. The restored photos uploaded with the API are in Immich again. No volume left. |
| 2026-12-19 | 1. Some photos are deleted: photo in the trash at the time of the snapshot, second user | 1 photo | under 1 min | - | Pass after a fix. The photo of a second user went to the trash before the snapshot, then the trash was emptied: the old query (`deletedAt IS NULL`) listed nothing, the new one lists the photo with its owner and trash date. The restored file is identical. Upload with an upload-only API key of the owner: the photo belongs to the owner; the key cannot read assets (HTTP 403) and is refused after its deletion (HTTP 401). |
| 2026-12-19 | 4. The family cloud host is compromised | - | about 1 min plus scenario 3 | - | Pass for the key rotation: `restic key add`, then `key remove` of the old key (12 s); the old password is refused. Playbook with new test passwords for `remote-b` and the rest-server login: the old login gets HTTP 401, `nightly-b`, the server repository check and the restore drill pass. Immich user password reset with the admin API: the old password gets HTTP 401. The lab then returned to the test passwords. Netbird steps not verified. |
| 2026-12-20 | 2. The data disk fails, with the `data_disk` role | 318 MiB | about 1 min | `make lab-new-data-disk` 5 s, `cold-c` 2 s, then `remote-b` 1 s, database 16 s | Pass. New empty disk: without the flag the role stops in pre-flight with no change; `make lab-new-data-disk` makes GPT, partition 1 and ext4 and mounts it by UUID; a second run with the flag refuses the disk. Photos identical (sha256), restore drill passes, the next deploy changes nothing. |
| 2026-12-20 | 3. The family cloud host is lost, with the `data_disk` role | 318 MiB | about 6 min, of it 2.5 min deploy | `remote-b` 2 s, database 18 s | Pass. New VM, disk A made empty with the `wipefs` line of scenario 4, then the full deploy with `-e data_disk_format=true` (`make deploy-new-data-disk`): partition, file system, mount. New cold disk without snapshots: P2 from `remote-b` only; orchestrator run 21 s, restore drill passes. |
| 2026-12-20 | 6. The cold disk fails, with P7 | 318 MiB | about 1.5 min | P7 1 s, `restic init` 4 s, P5 50 s, orchestrator run 15 s | Pass. P7 with `parted` on the new disk C, `cold-c` on partition 1, new UUID and GUID in the inventory; `weekly-c` success, restore drill passes. |
| 2026-12-20 | 5. The backup server is lost, with P7 | 318 MiB | about 3 min plus the new VM | P7 1 s, P5 62 s, first `nightly-b` 7 s | Pass. P7 with `parted` on the new disk B; `forget` from the family cloud host gets HTTP 403, the server deletes the test snapshot; restore drill passes. |
| 2026-12-21 | A start of the family cloud host without the data disk | - | - | - | Pass. Disk A image taken away, then a reboot: the host comes up (`degraded`), `/mnt/data` is not mounted and stays empty and immutable, `immich_server` does not start (`mkdir /mnt/data/immich: operation not permitted`), Backrest runs, the `immich` check sends a fail ping and `beszel` a success ping. Disk A back, then a reboot: the disk is mounted and Immich answers without a deploy. Script `make lab-boot-without-data-disk`. |
| 2026-12-21 | 2. The data disk fails, with the `disk_preparation` role | 443 MiB | about 1 min | `make lab-new-disk DISK=...` 8 s, `cold-c` 2 s, then `remote-b` under 1 s, database 16 s | Pass. Without the flag the role stops in pre-flight; a flag with a disk that no host has (`lab-disk-x`) stops the run before any change; the flag with `lab-disk-a` formats only disk A; a second run with the flag refuses the disk. Restore drill passes, the next deploy changes nothing. |
| 2026-12-21 | 3. The family cloud host is lost, with the `disk_preparation` role | 443 MiB | about 6 min, of it 2 min deploy | `remote-b` 2 s, database 17 s | Pass. Full deploy with `-e disk_preparation_format=/dev/disk/by-id/lab-disk-a` (`make deploy-new-disk`) on both hosts: only disk A formatted, disk B unchanged. Orchestrator run 20 s, restore drill passes. |
| 2026-12-21 | 5. The backup server is lost, with the `disk_preparation` role | 443 MiB | about 2 min plus the new VM | P5 with the new disk 67 s, first `nightly-b` 8 s | Pass. No P7: the deploy with `-e disk_preparation_format=/dev/disk/by-id/lab-disk-b` partitions, formats and mounts the new disk B by UUID over an immutable mountpoint. `forget` from the family cloud host is refused, the server deletes the test snapshot; restore drill passes. |
| 2026-12-21 | 6. The cold disk fails, with P7 for the cold disk only | 443 MiB | about 1.5 min | P7 1 s, `restic init` 4 s, orchestrator run 15 s | Pass. P7 with `parted` (partition `backup-c`) on the new disk C, new UUID and GUID in the inventory; `weekly-c` success, restore drill passes. |
| 2026-12-21 | `chattr +i` under a mounted disk | - | - | - | Pass. Attribute removed by hand under the mounted disk B (bind mount of `/`); `--tags disk_preparation` sets it again (`changed=1` on the backup server only), the next run changes nothing; no bind mount or temporary directory left, rest-server keeps running. |
| 2026-12-21 | Disk layout `remote_only` (`make lab-layout LAYOUT=remote_only`) | 318 MiB | - | - | Pass. Rebuilt lab with `remote-b` and `nightly-b` only: pre-flight passes, the second deploy changes nothing, `restore-drill-due.timer` is there and `backrest-orchestrator.timer` is not; `restore-drill-due.service` starts a due drill, which passes for `remote-b`, and starts nothing when no drill is due. Then the lab rebuilt as `full` passes `make lab-test`. 16 min in all. |
| 2026-12-21 | Disk layout `cold_only` (`make lab-layout LAYOUT=cold_only`) | 318 MiB | - | - | Pass. Rebuilt lab without the backup server (`lab/inventory-cold-only.yml`), `cold-c` and `weekly-c` only: pre-flight passes, the second deploy changes nothing, only `backrest-orchestrator.timer`; the orchestrator run hands off to the drill, which passes for `cold-c`; a pulled cold disk fails the run without writing onto `/`. Then the lab rebuilt as `full` passes `make lab-test`. 14 min in all. |
| 2026-12-21 | 2. The data disk fails, with the disk layouts | 318 MiB | about 1 min | `make lab-new-disk DISK=...` 7 s, `cold-c` 2 s, then `remote-b` under 1 s, database 16 s | Pass. P2 with the new steps 7, 8 and 13 in the `full` disk layout. 7 min with `make lab-test`. |
| 2026-12-21 | 3. The family cloud host is lost, with the disk layouts | 318 MiB | about 4 min, of it 2.5 min deploy | `remote-b` 2 s, database 25 s, orchestrator run 21 s | Pass. 12 min with the new VM and `make lab-test`. |
| 2026-12-21 | 5. The backup server is lost, with the disk layouts | 318 MiB | about 2 min plus the new VM | P5 with the new disk 86 s, first `nightly-b` 7 s | Pass. 10 min with the new VM and `make lab-test`. |
| 2026-12-21 | 6. The cold disk fails, with the disk layouts | 318 MiB | about 1.5 min | P7 under 1 s, `restic init` 3 s, orchestrator run 15 s | Pass. The handoff command with `--if-due`. 8 min with `make lab-test`. |
| 2026-12-21 | 4. The family cloud host is compromised, `cold_only` branch of step 12 | 318 MiB | about 2 min plus scenario 6 | `make deploy-new-disk` 52 s, `cold-c` 1 s, database 18 s | Pass. Lab in the `cold_only` disk layout, a `cold-c` snapshot, then two photos deleted and a second snapshot. New system disk stood in by removing the Immich database (the lab disk images live on the VM, a new VM would lose the cold disk), data disk wiped with the `wipefs` line, `make deploy-new-disk`. In P2 the cold disk stays mounted from step 4 to step 13; `restic diff` shows the two deleted photos, the snapshot before them restores them, sha256 identical. Then scenario 6 with a new cold disk and P6: the drill passes for `cold-c`. Found on the way: with the old database on a new data disk Immich does not start (its folder check misses the `.immich` files), so the new system disk of step 12 is needed. |
| 2026-12-21 | Admin UIs over the overlay (`make lab-test`) | 318 MiB | - | - | Pass. The second deploy changes nothing. The Backrest admin UI answers on the stand-in overlay address (dummy interface `lab-overlay`, 198.51.100.10); port 9898 is open only on `127.0.0.1` and that address, and closed on the LAN address. The orchestrator run and the restore drill pass with the stand-in interface deleted; after it is back, the UI answers again through the same socket (`FreeBind`). |
| 2026-12-21 | 5. The backup server is lost, with P8 | 318 MiB | about 2 min plus the new VM | P5 with the new disk 69 s, first `nightly-b` 8 s | Pass. Steps 10 and 11 call the Backrest API on the stand-in overlay address, as P8 opens the admin UI. Scenario steps 3 min with the new VM; the run log shows 7.3 h because the controller slept during the return to the baseline. |
| 2026-12-24 | Ubuntu 26.04 in place of 24.04 (`make lab-test`) | 318 MiB | - | - | Pass. New VMs with Ubuntu 26.04.1, kernel 7.0, `sudo-rs` 0.2.13 and the Rust coreutils 0.10: the first deploy needs no change in a role, the second changes nothing. Sudo with a password on the backup VM: the `base` role as `admin` over SSH changes nothing, a wrong password is refused. |
| 2026-12-24 | 1. Some photos are deleted, on Ubuntu 26.04 | 3 photos, 1 album | under 1 min | find and restore 16 s | Pass. Two photos of an album and a photo of a second user that was in the trash at the time of the snapshot, all trash emptied, and one album deleted: the comparison lists exactly these. The restored files are identical, `scp` as `admin` works, the upload-only API key cannot read (HTTP 403) and is refused after its deletion (HTTP 401). The browser steps are done with the API. |
| 2026-12-24 | 2. The data disk fails, on Ubuntu 26.04 | 390 MiB | about 1 min | `make lab-new-disk DISK=...` 7 s, `cold-c` 2 s, then `remote-b` 1 s, database 16 s | Pass. 7 min with `make lab-test`. |
| 2026-12-24 | 3. The family cloud host is lost, on Ubuntu 26.04 | 336 MiB | about 4 min, of it 2.5 min deploy | `remote-b` 3 s, database 16 s, orchestrator run 21 s | Pass on the second run, 12.5 min with the new VM and `make lab-test`. The first run passed the scenario steps, then one SSH connection stalled during the return to the baseline: the Mac stopped acknowledging its packets while other connections to the same VM worked. Cause not found. |
| 2026-12-24 | 4. The family cloud host is compromised, on Ubuntu 26.04 | 426 MiB | about 5 min plus the new VM | deploy 136 s, `remote-b` 2 s, database 17 s | Pass. Two photos deleted before the last `nightly-b`: `restic diff` shows them, P2 from the ID of the snapshot before brings them back. New values for the `remote-b` key, `cold-c`, the rest-server login, the Backrest login and the Immich database: the old key, rest-server login and Backrest API login are refused, the restore drill passes for both repositories. Immich password reset with the API: the old one gets HTTP 401. Run in parts, because the runner of the test was stopped by the SSH rate limit of ufw. |
| 2026-12-24 | 4. The family cloud host is compromised, `cold_only` branch of step 12, on Ubuntu 26.04 | 318 MiB | about 2 min plus scenario 6 | `make deploy-new-disk` 49 s | Pass. As on 2026-12-21: new system disk stood in by removing the Immich database, restore from the ID of the `cold-c` snapshot before the compromise, sha256 identical, then scenario 6 with a new cold disk and the restore drill. |
| 2026-12-24 | 5. The backup server is lost, on Ubuntu 26.04 | not measured | about 2 min plus the new VM | P5 with the new disk 75 s, first `nightly-b` 8 s | Pass. 10 min with the new VM and `make lab-test`. |
| 2026-12-24 | 6. The cold disk fails, on Ubuntu 26.04 | not measured | about 1.5 min | P7 under 1 s, `restic init` 5 s, orchestrator run 15 s | Pass. 7 min with `make lab-test`. |
| 2026-12-24 | A start of the family cloud host without the data disk, on Ubuntu 26.04 | - | - | - | Pass (`make lab-boot-without-data-disk`), 8 min. |
| 2026-12-24 | Disk layouts `remote_only` and `cold_only`, on Ubuntu 26.04 | 318 MiB | - | - | Pass. In both the second deploy changes nothing. After each, the lab rebuilt as `full` passes `make lab-test`. |
| 2026-12-24 | Plain restic, no Ansible, on Ubuntu 26.04 | 318 MiB | - | 2 s for each repository | Pass. restic 0.18.1 of apt restores `remote-b` on the backup server as the user `restic`, and `cold-c` from the cold disk. sha256 of the sample photos identical. |
| 2026-12-24 | 1. Some photos are deleted, with `scripts/deleted-photos.sh` | 354 MiB, 3 photos, 1 album | under 1 min | find and restore 18 s | Pass (`make lab-scenario-1`), 7 min with `make lab-test`. The script lists the photos of two owners, one of them from the trash, and the deleted album. A photo whose line is deleted from the list is not restored, the others are identical. |
| 2026-12-24 | 4. The family cloud host is compromised, with the shorter RESTORE.md | 318 MiB | about 5 min plus the new VM | deploy 152 s, `remote-b` 2 s, database 17 s | Pass (`make lab-scenario-4`), 20 min with new VMs at the end. The first run failed: rest-server reads a changed password file only every 30 s, so the old login still worked and the new one did not. The `backup_server` role now restarts rest-server when the file changes. |
| 2026-12-24 | 2. The data disk fails, with the shorter RESTORE.md | not measured | about 1 min | `make lab-new-disk DISK=...` 8 s, `cold-c` 1 s, then `remote-b` 1 s, database 16 s | Pass. 7 min with `make lab-test`. |
| 2026-12-25 | 5. The backup server is lost, with the shorter RESTORE.md | 318 MiB | about 2 min plus the new VM | P5 with the new disk 72 s, first `nightly-b` 7 s | Pass. 11 min with the new VM and `make lab-test`. |
| 2026-12-25 | 6. The cold disk fails, with the shorter RESTORE.md | 336 MiB | about 1.5 min | P7 1 s, `restic init` 3 s, orchestrator run 14 s | Pass. 7 min with `make lab-test`. |
| 2026-12-25 | 3. The family cloud host is lost, with the shorter RESTORE.md | 336 MiB | about 4 min, of it 2.5 min deploy | `remote-b` 2 s, database 16 s, orchestrator run 20 s | Pass. Run from rolled-back VMs, 4 min, then `make lab-test`. Two earlier runs stopped at `Start Immich`: the image registry refused a download with a retry delay below 1 ms. The `immich` role now tries the start again. An earlier `make lab-scenario-3` passed all restore steps, and its final check failed on a stale UUID in udev after the lab gave disk A its fixed UUID back. The lab script now makes udev read the disk again. |
| 2026-12-24 | A start of the family cloud host without the data disk, with the shared SSH connection | - | - | - | Pass (`make lab-boot-without-data-disk`), 9 min. The shared connection survives both reboots. |
| 2026-12-25 | The restore drill measures the restore rate (`make lab-test`) | not measured | - | - | Pass. Each drill restores a random sample of 100 to 130 MB per repository and reports its rate; the check finds a rate for `remote-b` and `cold-c`. The first deploy failed: the clocks of both VMs were 9 h 42 min slow after a sleep of the Mac, and apt refused package lists from the future. `chronyc makestep` on both VMs corrected them. |
| 2026-12-25 | 2. The data disk fails, with the measured restore rate | 390 MiB | about 1 min | `make lab-new-disk DISK=...` 9 s, `cold-c` 1 s, then `remote-b` 1 s, database 26 s | Pass. Drill: `cold-c` 277.5 GB/h, `remote-b` 223.8 GB/h. 8 min with `make lab-test`. |
| 2026-12-25 | 3. The family cloud host is lost, with the measured restore rate | 390 MiB | about 4 min, of it 3 min deploy | `remote-b` 2 s, database 21 s, orchestrator run 20 s | Pass. Drill: `cold-c` 522.8 GB/h, `remote-b` 262.8 GB/h. 15 min with the new VM and `make lab-test`. |
| 2026-12-25 | 5. The backup server is lost, with the measured restore rate | 407 MiB | about 2 min plus the new VM | P5 with the new disk 100 s, first `nightly-b` 8 s | Pass. Drill: `cold-c` 573.2 GB/h, `remote-b` 314.9 GB/h. 13 min with the new VM and `make lab-test`. |
| 2026-12-25 | 6. The cold disk fails, with the measured restore rate | 425 MiB | about 1.5 min | P7 under 1 s, `restic init` 3 s, orchestrator run 15 s | Pass. Drill: `cold-c` 482.7 GB/h, `remote-b` 358.7 GB/h. 9 min with `make lab-test`. |
| 2026-12-25 | 4. The family cloud host is compromised, with the measured restore rate | 318 MiB | about 5 min plus the new VM | deploy 174 s, `remote-b` 2 s, database 26 s | Pass. Drill: `cold-c` 349.9 GB/h, `remote-b` 304.8 GB/h. 21 min with new VMs at the end. Two earlier runs stopped before the drill: the image registry refused the Immich download in all tries of the role, then ufw on the backup VM refused an SSH connection of `make lab-up` (more than 6 in 30 s). |
| 2026-12-25 | A rebuild while the image registry does not answer (`make lab-rebuild lab-run lab-test`) | not measured | - | - | Pass. `ghcr.io` was unreachable from the new family cloud host until 45 s after the Immich compose file was there: the step `Download the Immich images` failed twice, then went on by itself; the second deploy changes nothing. `make lab-up` now opens two SSH connections to each VM in place of four, so it stays below the ufw limit. |
| 2026-12-25 | Empty snapshots with chosen times on `remote-b` (`make lab-retention-attack`) | 318 MiB | - | - | Pass after a fix. 12 snapshots, one for each of the next 12 months, added with the append-only login of the family cloud host: with 7 daily / 4 weekly / 12 monthly the prune deleted the only real snapshot, 320 MB became 1.1 MB. With `--keep-within 90d` the real snapshots stay. Not tested: real snapshots older than 90 days. |
| 2026-12-25 | A photo that Backrest cannot read (`make lab-partial-cold-backup`) | 318 MiB | - | - | Pass after a fix. `nightly-b` reported a failure, `weekly-c` a success, although its snapshot missed the photo. The orchestrator run now reads the status of the backup and reports the failure; the next complete run reports a success. The read error is a missing permission, not a bad disk. |
| 2026-12-25 | 4. The family cloud host is compromised, with the prune job stopped in step 1 | 318 MiB | about 6 min with the new VM | deploy 164 s, `remote-b` 3 s, database 27 s | Pass (`make lab-scenario-4`), 23 min with new VMs at the end. Drill: `cold-c` 347.4 GB/h, `remote-b` 295.6 GB/h. Not run: the deletion of later snapshots in step 10, for a snapshot older than 90 days. |
| 2026-12-25 | Immich 3.4.2 with PostgreSQL 14 to Immich 4.0.1 with PostgreSQL 19 ([upgrading.md](upgrading.md#to-v200-postgresql-14-to-19)) | - | - | the run with the upgrade image 45 s | Pass. All photos are there, the next run changes to the normal image. Both repositories: a dump of PostgreSQL 14 loads into PostgreSQL 19. On a copy of the database: the normal image stops at the old database and leaves it as it is, and PostgreSQL 14 starts again from `14.bak`. Not tested: Immich 3 on the old database after the way back, the smart search (machine learning is off in the lab). |
| 2026-12-25 | 1. Some photos are deleted, with Immich 4.0.1 and PostgreSQL 19 | - | - | find and restore 16 s | Pass (`make lab-scenario-1`). Drill: `cold-c` 548.5 GB/h, `remote-b` 334.3 GB/h. 6.5 min with `make lab-test`. |
| 2026-12-25 | 2. The data disk fails, with Immich 4.0.1 and PostgreSQL 19 | 390 MiB | about 1 min | new disk 9 s, `cold-c` 1 s, then `remote-b` 1 s, database 23 s | Pass (`make lab-scenario-2`). Drill: `cold-c` 584.6 GB/h, `remote-b` 327.3 GB/h. 7 min with `make lab-test`. |
| 2026-12-26 | New installation with two new, empty disks ([setup.md](setup.md#two-new-disks)) | not measured | - | data disk 6 s, then the full playbook with the remote backup disk 145 s | Pass. New VMs, disks A and B made empty with `wipefs`. Without the format flag, and with the flag for disk A only, the run stops in pre-flight on the empty disk and changes nothing. With the two steps of setup.md both disks have a partition and ext4 and are mounted by UUID. Then `make lab-test` passes: the second deploy changes nothing, the restore drill passes for `remote-b` and `cold-c`. |
