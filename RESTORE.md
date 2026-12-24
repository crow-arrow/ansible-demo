# Restore

These are the steps to restore the family cloud after a failure. The terms are defined in
[GLOSSARY.md](GLOSSARY.md).

Do the [Before you need this](#before-you-need-this) steps now. They do not help after a
failure.

The RTO and RPO formulas, the reasons for the steps and the lab log are in
[docs/restore-notes.md](docs/restore-notes.md).

The steps are written for the `full` disk layout. In a smaller disk layout
([docs/setup.md](docs/setup.md#disk-layouts)), the Layouts column below says which scenarios apply,
and:

- `remote_only` has no cold disk: skip the steps for `cold-c` and the cold disk. Where a
  step stops or starts `backrest-orchestrator.timer`, use `restore-drill-due.timer`.
- `cold_only` has no backup server: skip the steps for `remote-b` and the backup server.
  Where a step restores from `remote-b`, restore from `cold-c`; its newest snapshot can be
  a week old.

## Scenarios

| Scenario | How you notice | Steps | Layouts |
|---|---|---|---|
| Some photos are deleted | A family member tells you. | [1](#1-some-photos-are-deleted) | all |
| The data disk fails | A disk or SMART alert from the hub. Alerts for `immich` and `nightly-b` (`weekly-c` in `cold_only`). | [2](#2-the-data-disk-fails) | all |
| The family cloud host is lost | Alerts for `heartbeat-<family cloud host>`, `immich` and `beszel`. | [3](#3-the-family-cloud-host-is-lost) | all |
| The family cloud host is compromised | Unknown logins, processes or files. There is no alert. | [4](#4-the-family-cloud-host-is-compromised) | all; `cold_only` has no copy the host could not change |
| The backup server is lost | An alert for `heartbeat-<backup server>`, then for `nightly-b`. | [5](#5-the-backup-server-is-lost) | `full`, `remote_only` |
| The cold disk fails | Alerts for `weekly-c` or `restore-drill`. A SMART alert from the hub. | [6](#6-the-cold-disk-fails) | `full`, `cold_only`; in `cold_only` no copy is left until it is done |
| Once a year | A `full-restore` alert from Healthchecks. | [Full restore](#full-restore) | all |

Placeholders in the steps:

- `<family-cloud>`, `<backup-server>`: the SSH address of the host.
- `<backup-server-address>`: the overlay address of the backup server.
- `<family-cloud-address>`: the overlay address of the family cloud host.
- `<disk-id>`: the name of a whole disk in `/dev/disk/by-id/`, without `-part1`. The file
  system is on `<disk-id>-part1`.
- `inventories/prod`: your inventory.

## Procedures

The scenarios use these procedures.

### P1. Open a repository

Do these steps on the family cloud host.

1. If you are not root, get a root shell:

   ```bash
   sudo -i
   ```

2. Use the restic of Backrest:

   ```bash
   RESTIC=/var/lib/backrest/data/restic
   "$RESTIC" version
   ```

3. Verify: the version is 0.17.0 or later. Do not use the `restic` of apt (0.16 on Ubuntu
   24.04). It does not have `--overwrite` and `--delete`.
4. For `remote-b` (disk layouts `full` and `remote_only`), load the credentials and set the address:

   ```bash
   while IFS= read -r line; do [[ $line == *=* ]] && export "$line"; done < /etc/restore-drill/remote-b.env
   export RESTIC_REPOSITORY='rest:http://<backup-server-address>:8000/family-cloud/'
   ```

5. For `cold-c` (disk layouts `full` and `cold_only`), attach the cold disk, then mount it and load the credentials:

   ```bash
   mount /mnt/backup-c
   while IFS= read -r line; do [[ $line == *=* ]] && export "$line"; done < /etc/restore-drill/cold-c.env
   export RESTIC_REPOSITORY=/mnt/backup-c/restic
   ```

6. List the snapshots:

   ```bash
   "$RESTIC" snapshots --path /mnt/data
   ```

7. Verify: the list shows the snapshots, the newest at the end.

### P2. Restore the data disk

1. Stop Backrest and the orchestrator timer:

   ```bash
   sudo systemctl stop backrest.service backrest-orchestrator.timer
   ```

2. Stop Immich:

   ```bash
   sudo docker compose --project-directory /opt/immich down
   ```

3. Verify: the data disk is mounted:

   ```bash
   findmnt /mnt/data
   ```

4. If the cold disk works, has a snapshot of `cold-c` and is not suspect, open `cold-c` with
   [P1](#p1-open-a-repository). If not, go to step 8. In the `cold_only` disk layout,
   open `cold-c` in any case: it is the only copy.
5. Restore the latest snapshot of `cold-c`:

   ```bash
   time "$RESTIC" restore latest:/mnt/data --path /mnt/data --target /mnt/data
   ```

   To restore an older snapshot, use its ID in place of `latest`.
6. Verify: restic shows no error. Write down the time.
7. In the `cold_only` disk layout there is no `remote-b`: keep the cold disk mounted and go
   to step 11. Otherwise unmount the cold disk:

   ```bash
   umount /mnt/backup-c
   ```

8. Open `remote-b` with [P1](#p1-open-a-repository).
9. Restore the latest snapshot of `remote-b` on top:

   ```bash
   time "$RESTIC" restore latest:/mnt/data --path /mnt/data --target /mnt/data --overwrite if-changed --delete
   ```

   CAUTION: Keep `latest:/mnt/data` and `--target /mnt/data` together. With another
   target, `--delete` deletes files outside the data disk.

   To restore an older snapshot, use its ID in place of `latest`.
10. Verify: restic shows no error. Write down the time.
11. Compare the size of the snapshot with the size of the data disk:

    ```bash
    "$RESTIC" stats latest --path /mnt/data --mode restore-size
    du -sh --apparent-size /mnt/data
    ```

12. Verify: the two sizes are almost the same.
13. If the cold disk is still mounted, unmount it:

    ```bash
    umount /mnt/backup-c
    ```

### P3. Load the Immich database dump

1. If you are not root, get a root shell:

   ```bash
   sudo -i
   ```

2. Find the newest dump on the data disk:

   ```bash
   dump=$(ls -t /mnt/data/immich/backups/*.sql.gz | head -n 1)
   echo "$dump"
   ```

3. Verify: the date in the name is the night of the restored snapshot.
4. Make sure that Immich is stopped:

   ```bash
   docker compose --project-directory /opt/immich down
   ```

5. Delete the live database:

   CAUTION: This deletes all changes since the dump. Do this step only after step 3.

   ```bash
   rm -rf -- /var/lib/immich/postgres
   ```

6. Start only the database:

   ```bash
   docker compose --project-directory /opt/immich up -d database
   ```

7. Wait until postgres is ready:

   ```bash
   until docker exec immich_postgres pg_isready -q -U postgres -d immich; do sleep 2; done
   ```

8. Load the dump:

   ```bash
   gunzip -c "$dump" | docker exec -i immich_postgres psql -q -U postgres -d immich -v ON_ERROR_STOP=1 --single-transaction >/dev/null
   ```

9. Count the photos and videos:

   ```bash
   docker exec immich_postgres psql -tA -U postgres -d immich -c 'SELECT count(*) FROM asset WHERE "deletedAt" IS NULL'
   ```

10. Verify: the count is not 0. It is near the count before the failure.
11. Start Immich:

    ```bash
    docker compose --project-directory /opt/immich up -d
    ```

12. Verify: Immich answers on the overlay:

    ```bash
    curl -fsS http://<family-cloud-address>:2283/api/server/ping
    ```

    The answer is `{"res":"pong"}`.

13. In the Immich admin UI, start the thumbnail job for missing thumbnails.
14. Verify: all photos in the timeline show an image.

`postgres` and `immich` are the values of `immich_db_username` and `immich_db_name`. Do
not change `immich_version` before the end of the restore.

### P4. Connect to a rebuilt host

1. Install Ubuntu Server 24.04. Give the host its old hostname.
2. Prepare it as for the first deploy: a user that accepts your SSH key and can use sudo.
3. On your computer, remove the old host key:

   ```bash
   ssh-keygen -R <host>
   ```

4. On the console of the host, show the fingerprint of the new host key:

   ```bash
   ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub
   ```

5. Connect with SSH.
6. Verify: SSH shows the fingerprint from step 4. Accept the key only if it is the same.

   CAUTION: Do not turn off host key checking.
7. In the Netbird dashboard, delete the old peer of this host. If you do not delete it,
   the new peer cannot get the same name.
8. Make sure that the setup key in `vault_netbird_setup_key` is valid. If not, make a new
   setup key and put it into the vault.

### P5. Run the playbook on both hosts

1. Run the playbook on both hosts, with a fresh fact cache:

   ```bash
   make deploy
   ```

   It runs `ansible-playbook family-cloud.yml --ask-vault-pass --flush-cache`.

   CAUTION: Do not use `--limit`. The playbook reads the overlay address of the other
   host. With `--limit`, it can use an old address from the fact cache.
2. Verify: the recap shows `failed=0` for both hosts.
3. If the overlay address of the family cloud host changed, and the phones use the
   address, set the new address in the Immich app on each phone.

### P6. Back to normal

1. Attach the cold disk, if your disk layout has one.
2. Run a restore drill:

   ```bash
   ansible-playbook restore-drill.yml --ask-vault-pass
   ```

3. Verify: the restore drill passes for each repository of your disk layout: `remote-b`
   and `cold-c` in `full`.
4. Detach the cold disk.
5. Verify: in Healthchecks, all monitored jobs are up.
6. Verify: the next `nightly-b` sends a success.
7. Write the result in `inventories/prod/restore-log.md`: the date, the scenario, the
   data volume and the time of each step.

### P7. Prepare a new cold disk

The playbook prepares a new data disk and a new remote backup disk. Prepare the cold disk by
hand, with the same layout: a GPT with one partition over the whole disk, and an ext4 file
system on the partition. Steps 1 and 2 also find a new data disk or remote backup disk.

1. Find the new disk:

   ```bash
   lsblk -o NAME,SIZE,MODEL,SERIAL,MOUNTPOINTS
   ls -l /dev/disk/by-id/
   ```

2. Make sure that `<disk-id>` is the new disk: compare the serial number with the label
   on the disk.

   CAUTION: The next step erases the disk. A wrong `<disk-id>` erases another disk.
3. Make a GPT with one partition over the whole disk:

   ```bash
   sudo parted --script /dev/disk/by-id/<disk-id> mklabel gpt mkpart backup-c ext4 0% 100%
   sudo udevadm settle
   ```

4. Verify: `ls -l /dev/disk/by-id/<disk-id>-part1` shows the partition.
5. Make a file system on the partition:

   ```bash
   sudo mkfs.ext4 /dev/disk/by-id/<disk-id>-part1
   ```

6. Show the UUID of the new file system:

   ```bash
   sudo blkid -s UUID -o value /dev/disk/by-id/<disk-id>-part1
   ```

### P8. Open the Backrest admin UI

Backrest listens only on `127.0.0.1` of the family cloud host. The admin UI is on the
overlay address, port 9898.

1. On a device of the admin in the overlay, open `http://<family-cloud-address>:9898`.
2. Log in as `admin`.
3. If the page does not open, the overlay can be down on the family cloud host. This
   occurs on a rebuilt host before P5. Then use an SSH tunnel. On your computer, do:

   ```bash
   ssh -N -L 9898:127.0.0.1:9898 <family-cloud>
   ```

   Open `http://127.0.0.1:9898`. Stop the tunnel with Ctrl+C when you are done.

## 1. Some photos are deleted

Lab run: 2026-12-19, see the [lab log](docs/restore-notes.md#lab-log).

1. Ask the family member what is missing: the dates, the albums, and when the photos
   disappeared.
2. In the Immich web UI, open the trash.
3. If the photos are in the trash, restore them there. Verify: they are in the timeline.
   Stop here.
4. On the family cloud host, open `remote-b` with [P1](#p1-open-a-repository).
5. Select the last snapshot before the photos disappeared. Write down its ID.
6. Make a temporary directory for the restore:

   ```bash
   dir=$(mktemp -d /var/tmp/restore-photos.XXXXXX)
   echo "$dir"
   ```

   Do not use a directory on the data disk.
7. Find the newest database dump in the snapshot:

   ```bash
   dump=$("$RESTIC" ls <snapshot ID> /mnt/data/immich/backups | grep '\.sql\.gz$' | sort | tail -n 1)
   echo "$dump"
   ```

8. Start a temporary database with this dump:

   ```bash
   image=$(docker inspect --format '{{.Config.Image}}' immich_postgres)
   docker run -d --name restore-photos-db --network none -e POSTGRES_HOST_AUTH_METHOD=trust -e POSTGRES_USER=postgres -e POSTGRES_DB=immich "$image"
   until docker logs restore-photos-db 2>&1 | grep -q 'PostgreSQL init process complete' && docker exec restore-photos-db pg_isready -q -U postgres -d immich; do sleep 2; done
   "$RESTIC" dump <snapshot ID> "$dump" | gunzip | docker exec -i restore-photos-db psql -q -U postgres -d immich -v ON_ERROR_STOP=1 --single-transaction >/dev/null
   ```

9. Copy the IDs of the photos and albums of the live database into it:

   ```bash
   {
     echo 'CREATE TABLE live_asset (id uuid); CREATE TABLE live_album (id uuid);'
     echo 'COPY live_asset FROM STDIN;'
     docker exec immich_postgres psql -tA -U postgres -d immich -c 'SELECT id FROM asset'
     echo '\.'
     echo 'COPY live_album FROM STDIN;'
     docker exec immich_postgres psql -tA -U postgres -d immich -c 'SELECT id FROM album WHERE "deletedAt" IS NULL'
     echo '\.'
   } | docker exec -i restore-photos-db psql -q -U postgres -d immich -v ON_ERROR_STOP=1
   ```

10. List the photos that are in the snapshot, but not in the live database:

    ```bash
    docker exec -i restore-photos-db psql -tA -F "$(printf '\t')" -U postgres -d immich > "$dir/deleted-photos.tsv" <<'SQL'
    SELECT u.email, a."fileCreatedAt"::date, a."originalFileName", a."originalPath",
           coalesce(string_agg(DISTINCT al."albumName", ', '), ''),
           coalesce(a."deletedAt"::date::text, '')
    FROM asset a
    JOIN "user" u ON u.id = a."ownerId"
    LEFT JOIN album_asset aa ON aa."assetId" = a.id
    LEFT JOIN album al ON al.id = aa."albumId"
    WHERE a.id NOT IN (SELECT id FROM live_asset)
    GROUP BY u.email, a.id
    ORDER BY 1, 2;
    SQL
    cut -f1-3,5,6 "$dir/deleted-photos.tsv"
    ```

    Each line shows the owner, the date, the name and the albums of one photo. The last
    value is the date when the photo went to the trash. It is empty if the photo was not
    in the trash at the time of the snapshot.
11. List the albums that are in the snapshot, but not in the live database:

    ```bash
    docker exec -i restore-photos-db psql -tA -F "$(printf '\t')" -U postgres -d immich > "$dir/deleted-albums.tsv" <<'SQL'
    SELECT al."albumName", a."originalFileName", a."fileCreatedAt"::date
    FROM album al
    JOIN album_asset aa ON aa."albumId" = al.id
    JOIN asset a ON a.id = aa."assetId"
    WHERE al."deletedAt" IS NULL AND al.id NOT IN (SELECT id FROM live_album)
    ORDER BY 1, 3;
    SQL
    cat "$dir/deleted-albums.tsv"
    ```

12. Remove the temporary database:

    ```bash
    docker rm -f -v restore-photos-db
    ```

13. Verify: the lists show what the family member misses. If the lists are empty, go to
    step 5 and select an older snapshot.
14. In `$dir/deleted-photos.tsv`, delete the lines of the photos that the family member
    does not want back.
15. Restore the photos, with one directory for each owner:

    ```bash
    while IFS=$'\t' read -r email day name path albums trashed; do
      mkdir -p "$dir/$email"
      out="$dir/$email/$name"
      n=1
      while [[ -e "$out" ]]; do n=$((n + 1)); out="$dir/$email/$n-$name"; done
      "$RESTIC" dump <snapshot ID> "/mnt/data/immich${path#/data}" > "$out"
    done < "$dir/deleted-photos.tsv"
    ```

16. Give the directory to the admin:

    ```bash
    chown -R admin:admin "$dir"
    ```

17. Copy the directory to your computer:

    ```bash
    scp -r admin@<family-cloud>:/var/tmp/restore-photos.<suffix> .
    ```

18. Upload the photos of each directory to the account of its owner. The admin cannot
    upload to the account of another user in the web UI. Do one of these:
    - Give the directory to the owner. The owner uploads the photos in the Immich web UI.
    - Ask the owner to make an API key with only the permission `asset.upload`, in the
      Immich web UI under Account Settings, API Keys. On your computer, upload with the
      Immich CLI:

      ```bash
      read -rs -p 'API key: ' IMMICH_API_KEY
      export IMMICH_API_KEY IMMICH_INSTANCE_URL=http://<family-cloud-address>:2283/api
      npx @immich/cli upload --recursive restore-photos.<suffix>/<email of the owner>
      unset IMMICH_API_KEY
      ```

      Then ask the owner to delete the API key.
19. Verify: the photos are in the timeline.
20. Add the photos to their albums again. The albums are in the last column of
    `deleted-photos.tsv`.
21. For each album in `deleted-albums.tsv`, make a new album with the same name. Add the
    photos of the list. These photos are still in Immich.
22. Delete the temporary directory on the host:

    ```bash
    rm -rf --one-file-system -- "$dir"
    ```

23. Delete the copy on your computer.

## 2. The data disk fails

Lab run: 2026-12-21, see the [lab log](docs/restore-notes.md#lab-log).

1. Stop Backrest, the orchestrator timer and Immich:

   ```bash
   sudo systemctl stop backrest.service backrest-orchestrator.timer
   sudo docker compose --project-directory /opt/immich down
   ```

2. Shut down the host. Replace the data disk. Start the host.
3. Find the new disk: do steps 1 and 2 of [P7](#p7-prepare-a-new-cold-disk).
   Do not do the other steps of P7: the playbook does them.
4. In the inventory, set `disk_preparation_device` of the family cloud host to
   `/dev/disk/by-id/<disk-id>`.
5. Make a partition and a file system on the new disk, and mount it:

   ```bash
   make new-disk DISK=/dev/disk/by-id/<disk-id>
   ```

   It runs `ansible-playbook family-cloud.yml --ask-vault-pass --tags disk_preparation
   -e disk_preparation_format=/dev/disk/by-id/<disk-id>` and changes nothing else on the
   hosts. Only the disk with this ID is formatted. If no host in the inventory has this
   `disk_preparation_device`, the run stops before any change.

   The playbook refuses a disk that has a file system or a partition table. It makes a GPT
   with one partition over the whole disk and an ext4 file system on it, writes its UUID to
   `/etc/fstab` and mounts it.

   CAUTION: Use `make new-disk` only for a new disk. Do not put `disk_preparation_format`
   into the inventory.

   If the run fails after it made the file system, run it again without the flag, so that
   Backrest and Immich stay stopped:

   ```bash
   ansible-playbook family-cloud.yml --ask-vault-pass --tags disk_preparation
   ```
 If it stopped between the partition and the file system,
   make the disk empty first: `sudo wipefs -a /dev/disk/by-id/<disk-id>`.
6. Verify: `findmnt /mnt/data` shows the new disk.
7. Do [P2](#p2-restore-the-data-disk).
8. Select the database:
    - (a) Default: the database of the snapshot. Do [P3](#p3-load-the-immich-database-dump).
    - (b) The live database: use it only if it has important changes after the snapshot.
      Start Immich:

      ```bash
      sudo docker compose --project-directory /opt/immich up -d
      ```

      List the photos that have no file on the data disk:

      ```bash
      sudo docker exec immich_postgres psql -tA -U postgres -d immich -c 'SELECT "originalPath", "originalFileName", "fileCreatedAt" FROM asset WHERE "deletedAt" IS NULL' | while IFS='|' read -r path name created; do sudo test -e "/mnt/data/immich${path#/data}" || echo "$name $created"; done
      ```

      Find these photos in Immich by their date. Delete them. Ask the family to upload them
      again. The Immich app does not upload them again by itself.
9. Start Backrest and the orchestrator timer:

   ```bash
   sudo systemctl start backrest.service backrest-orchestrator.timer
   ```

10. Do [P6](#p6-back-to-normal).

## 3. The family cloud host is lost

Lab run: 2026-12-21, see the [lab log](docs/restore-notes.md#lab-log).

1. If the host is compromised, do [scenario 4](#4-the-family-cloud-host-is-compromised).
2. Do [P4](#p4-connect-to-a-rebuilt-host) for the family cloud host.
3. Install the data disk: the old one if it works, or a new one. Find it: do steps 1 and 2
   of [P7](#p7-prepare-a-new-cold-disk).
4. If the disk is not the one in the inventory, set `disk_preparation_device` of the family
   cloud host to `/dev/disk/by-id/<disk-id>`.
5. If the old cold disk works, attach it. If not, do steps 1 to 6 of
   [scenario 6](#6-the-cold-disk-fails) with a new cold disk.
6. Do [P5](#p5-run-the-playbook-on-both-hosts). For a new data disk, run
   `make deploy-new-disk DISK=/dev/disk/by-id/<disk-id>` in place of `make deploy`: it
   partitions and formats the disk first. The playbook makes the empty mountpoint immutable, writes the data disk to
   `/etc/fstab` and mounts it. If the run fails after it made the file system, run
   `make deploy`.
7. Verify: `findmnt /mnt/data` shows the data disk.
8. If the old data disk is in the host, do [P3](#p3-load-the-immich-database-dump). Go to
   step 11.
9. Do [P2](#p2-restore-the-data-disk).
10. Do [P3](#p3-load-the-immich-database-dump).
11. Start Backrest and the orchestrator timer:

    ```bash
    sudo systemctl start backrest.service backrest-orchestrator.timer
    ```

12. If the cold disk is new, start an orchestrator run:

    ```bash
    sudo systemctl start backrest-orchestrator.service
    ```

13. Verify: `weekly-c` sends a success.
14. Do [P6](#p6-back-to-normal).

## 4. The family cloud host is compromised

Lab run: 2026-12-19, the data disk change of step 12 on 2026-12-20, the `cold_only`
branch of steps 11 and 12 on 2026-12-21, see the [lab log](docs/restore-notes.md#lab-log).

1. Disconnect the host from the network. Do not log in to it.
2. In the Netbird dashboard, delete the peer of the host.
3. Revoke the setup key in the Netbird dashboard.
4. Make new values for these secrets. Put them into the vault:
   - `vault_admin_password`
   - `vault_restic_remote_password`
   - `vault_restic_password`
   - `vault_backup_server_family_cloud_password` and `vault_backup_server_family_cloud_bcrypt`
   - `vault_backrest_password_bcrypt`, `vault_backrest_api_password`
   - `vault_beszel_user_password`, `vault_beszel_smtp_password`, `vault_beszel_ntfy_url`
   - `vault_amneziawg_ui_password`
   - `vault_immich_db_password`
   - `vault_netbird_setup_key`: the new setup key
   - `vault_notify_healthchecks_url`: make a new ping key in Healthchecks first
5. On the backup server, make a temporary directory with the new password of `remote-b`:

   ```bash
   sudo -u restic bash
   work=$(mktemp -d)
   trap 'rm -rf --one-file-system -- "$work"' EXIT
   read -rs -p 'New remote-b password: ' pw; printf '%s\n' "$pw" > "$work/new"; unset pw
   export RESTIC_REPOSITORY=/mnt/backup-b/restic/family-cloud
   export RESTIC_PASSWORD_FILE=/etc/backup-server/family-cloud.pass
   export RESTIC_CACHE_DIR="$work/cache"
   ```

6. Add the new password, then show the keys:

   ```bash
   restic key add --new-password-file "$work/new"
   restic key list
   ```

7. Remove the old key. The old key is the one marked with `*`:

   ```bash
   restic key remove <old key ID> --password-file "$work/new"
   ```

8. Verify: `restic key list --password-file "$work/new"` shows one key.
9. Find the last snapshot before the compromise:

   ```bash
   restic snapshots --password-file "$work/new"
   restic diff <older ID> <newer ID> --password-file "$work/new"
   ```

10. Write down the snapshot ID. Leave the shell.
11. Treat the cold disk as suspect. Do not attach it to any host. In the `cold_only` disk
    layout steps 5 to 10 do not apply, and the cold disk is the only copy: the host had
    its password and mounted it every week, so an attacker could change or forget its
    snapshots. Do not attach it to the compromised host; attach it to the rebuilt host in
    step 12.
12. Do [scenario 3](#3-the-family-cloud-host-is-lost), with these changes:
    - Install a new system disk. Do not keep the old one: with its old Immich database
      on the new data disk, Immich does not start.
    - Remove the file system from the data disk, also if it works, before
      [P5](#p5-run-the-playbook-on-both-hosts):
      `sudo wipefs -a /dev/disk/by-id/<disk-id>-part1 /dev/disk/by-id/<disk-id>`.
      Then it is a new data disk: in step 6 of scenario 3, run
      `make deploy-new-disk DISK=/dev/disk/by-id/<disk-id>`.
      As with `mkfs`, the old data blocks stay on the disk until they are overwritten.
    - Do [scenario 6](#6-the-cold-disk-fails) for the cold disk.
    - In [P2](#p2-restore-the-data-disk), restore only from `remote-b`. Use the snapshot
      ID from step 10 in place of `latest`.
    - In the `cold_only` disk layout, in place of the two items above: in
      [P2](#p2-restore-the-data-disk), restore from `cold-c`. In step 5 of P2, use the
      ID of the last snapshot before the compromise in place of `latest`: find it with
      `"$RESTIC" snapshots` and `"$RESTIC" diff <older ID> <newer ID>`. Check the restored
      photos with the family. After the restore, do [scenario 6](#6-the-cold-disk-fails)
      with a new cold disk.
13. In the Immich admin UI, reset the password of each user. Give each user the new
    password. The restored database has the old password hashes.

## 5. The backup server is lost

Lab run: 2026-12-21, see the [lab log](docs/restore-notes.md#lab-log).

1. Attach the cold disk to the family cloud host.
2. Start an orchestrator run:

   ```bash
   sudo systemctl start backrest-orchestrator.service
   ```

3. Verify: `weekly-c` sends a success.
4. Do [P4](#p4-connect-to-a-rebuilt-host) for the backup server.
5. Find the new remote backup disk: do steps 1 and 2 of
   [P7](#p7-prepare-a-new-cold-disk) on the backup server. Do not do the other steps of
   P7: the playbook does them.
6. In the inventory, set `disk_preparation_device` of the backup server to
   `/dev/disk/by-id/<disk-id>`.
7. On the family cloud host, stop Backrest:

   ```bash
   sudo systemctl stop backrest.service
   ```

8. Remove the ID of the old `remote-b` from the Backrest config:

   ```bash
   sudo python3 -I - /var/lib/backrest/config.json <<'EOF'
   import json, sys
   path = sys.argv[1]
   with open(path) as f:
       config = json.load(f)
   for repo in config["repos"]:
       if repo["id"] == "remote-b":
           repo["guid"] = ""
   with open(path, "w") as f:
       json.dump(config, f, indent=2)
   EOF
   ```

9. Do [P5](#p5-run-the-playbook-on-both-hosts). Run
   `make deploy-new-disk DISK=/dev/disk/by-id/<disk-id>` in place of `make deploy`: it
   partitions and formats the new remote backup disk first, writes it to `/etc/fstab` and
   mounts it. If the run fails after it made the file system, run `make deploy`. Verify:
   `findmnt /mnt/backup-b` on the backup server shows the new disk.
10. Open the Backrest admin UI ([P8](#p8-open-the-backrest-admin-ui)). Verify: the
    repository `remote-b` has no error.
11. In the Backrest admin UI, start the plan `nightly-b` now.
12. Verify: `nightly-b` sends a success. Write down the time.
13. On the family cloud host, make a test snapshot:

    ```bash
    sudo -i
    ```

    Then do steps 2 to 4 of [P1](#p1-open-a-repository), and:

    ```bash
    work=$(mktemp -d)
    trap 'rm -rf --one-file-system -- "$work"' EXIT
    echo test > "$work/append-only-test"
    "$RESTIC" backup --tag append-only-test "$work/append-only-test"
    ```

    Write down the ID from `snapshot <ID> saved`.
14. Try to delete the test snapshot:

    ```bash
    "$RESTIC" forget <test snapshot ID>
    ```

15. Verify: restic shows an error and the snapshot stays. If the delete succeeds, the
    server is not append-only. Stop and fix `rest-server`.
16. On the backup server, delete the test snapshot:

    ```bash
    sudo -u restic restic --no-cache -r /mnt/backup-b/restic/family-cloud --password-file /etc/backup-server/family-cloud.pass forget <test snapshot ID>
    ```

17. Do [P6](#p6-back-to-normal).

## 6. The cold disk fails

Lab run: 2026-12-21, see the [lab log](docs/restore-notes.md#lab-log).

1. Attach the new cold disk to the family cloud host.
2. Find the new disk, make a partition and a file system on it: do
   [P7](#p7-prepare-a-new-cold-disk).
3. Set the new UUID in `disk_c_uuid` in the inventory.
4. Make the repository `cold-c` on the new disk:

   ```bash
   sudo -i
   apt-get install -y restic
   work=$(mktemp -d)
   disk=$(mktemp -d)
   trap 'umount "$disk" 2>/dev/null; rmdir "$disk"; rm -rf --one-file-system -- "$work"' EXIT
   mount /dev/disk/by-id/<disk-id>-part1 "$disk"
   read -rs -p 'cold-c password: ' pw; printf '%s\n' "$pw" > "$work/pass"; unset pw
   restic init --repo "$disk/restic" --password-file "$work/pass"
   chown -R backup:backup "$disk/restic"
   ```

   Use the password in `vault_restic_password`. The restic of apt is sufficient for
   `restic init`. The restic of Backrest is necessary only for a restore with `--overwrite`
   and `--delete`.
5. Show the ID of the repository:

   ```bash
   restic -r "$disk/restic" --password-file "$work/pass" cat config --json
   ```

6. Set the `id` from the output as `guid` of `cold-c` in the inventory. Unmount the disk:

   ```bash
   umount "$disk"
   ```

   Leave the shell.
7. Do [P5](#p5-run-the-playbook-on-both-hosts).
8. Start an orchestrator run:

   ```bash
   sudo systemctl start backrest-orchestrator.service
   ```

9. Verify: `weekly-c` sends a success.
10. Do [P6](#p6-back-to-normal).

## Full restore

Do this once a year. Use a clean computer. Join it to the overlay as a device of the admin.

1. Do [Plain restic, no Ansible](#plain-restic-no-ansible) for `remote-b`. Restore the
   whole latest snapshot. Write down the time.
2. Verify: the restored size is the size from `restic stats latest --mode restore-size`.
3. Open some photos and videos from the restored `immich` directory.
4. Calculate the restore rate of `remote-b`: the size in GB divided by the time in hours.
5. Write the restore rate and the time in `inventories/prod/restore-log.md`.
6. Delete the restored files.
7. On the family cloud host, send a success for the monitored job `full-restore`:

   ```bash
   sudo /usr/local/bin/notify-job full-restore success
   ```

## Before you need this

Keep these items outside the family cloud host, the backup server and your computer:

1. The code: this repository on GitHub.
2. The inventory, as one of:
   - a new private repository with the inventory and the encrypted vault. Do not fork
     this repository: a fork of a public repository is public;
   - a copy of `inventories/prod` outside Git.
3. In a password manager:
   - the vault password;
   - the password of `remote-b`;
   - the address of rest-server and the login `family-cloud` with its password;
   - the password of `cold-c`. The repository is in the directory `restic` on the cold disk;
   - the disk IDs from `/dev/disk/by-id/` of the data disk, the remote backup disk and the
     cold disk.
4. Access to the Netbird account and to the Healthchecks account.
5. A copy of this file, outside the hosts.

Then:

1. In the Immich app on each phone, use the Netbird DNS name of the family cloud host,
   not its overlay address.
2. In Healthchecks, set the schedule of `full-restore`: every 365 days, grace 30 days.

## Plain restic, no Ansible

Use these steps when Ansible or the family cloud host does not work. You need restic
0.16.0 or later and the items in your password manager.

1. Open a shell. Make a private directory:

   ```bash
   work=$(mktemp -d)
   disk=$(mktemp -d)
   trap 'sudo umount "$disk" 2>/dev/null; rmdir "$disk"; rm -rf --one-file-system -- "$work"' EXIT
   ```

   On macOS, remove `--one-file-system`: the `rm` of macOS does not have this option.

2. For `remote-b`, from a peer of the admin:

   ```bash
   read -rs -p 'remote-b password: ' pw; printf '%s\n' "$pw" > "$work/pass"; unset pw
   read -rs -p 'rest-server password: ' RESTIC_REST_PASSWORD; export RESTIC_REST_PASSWORD
   export RESTIC_REST_USERNAME=family-cloud
   export RESTIC_REPOSITORY='rest:http://<backup-server-address>:8000/family-cloud/'
   export RESTIC_PASSWORD_FILE="$work/pass"
   ```

   If the overlay does not work, log in to the backup server. Get a shell as the user
   `restic`, do step 1 in it, then set the repository:

   ```bash
   sudo -u restic bash
   ```

   ```bash
   export RESTIC_REPOSITORY=/mnt/backup-b/restic/family-cloud
   export RESTIC_PASSWORD_FILE=/etc/backup-server/family-cloud.pass
   export RESTIC_CACHE_DIR="$work/cache"
   ```

   Restore into `"$work/restore"`. Copy the files out before you leave the shell.

3. For `cold-c`, attach the cold disk to a Linux computer and mount it. A cold disk
   prepared before [P7](#p7-prepare-a-new-cold-disk) had a partition has its file
   system on the whole disk: mount `/dev/disk/by-id/<disk-id>` without `-part1`.

   ```bash
   sudo mount /dev/disk/by-id/<disk-id>-part1 "$disk"
   read -rs -p 'cold-c password: ' pw; printf '%s\n' "$pw" > "$work/pass"; unset pw
   export RESTIC_REPOSITORY="$disk/restic"
   export RESTIC_PASSWORD_FILE="$work/pass"
   ```

4. List the snapshots:

   ```bash
   restic snapshots
   ```

5. Restore the latest snapshot into an empty directory:

   ```bash
   restic restore latest:/mnt/data --target <empty directory>
   ```

6. Verify: the photos and videos are in `<empty directory>/immich`.
