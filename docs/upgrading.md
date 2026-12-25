# Upgrading

These are the steps to bring hosts that already run to a new release. For a new installation, you
need only [setup.md](setup.md).

## Every update

The hosts do not update the services automatically. Do these steps for each update.

1. Show your release:

   ```bash
   git describe --tags --match 'v*'
   ```

   If the answer is `No tags can describe`, your release is older than `v1.0.0`.
2. Open the [releases on GitHub](https://github.com/crow-arrow/family-cloud-ansible/releases).
   Read the part "BREAKING CHANGES" of each release that is newer than yours. If a release does
   not have this part, it has no manual steps.
3. Make sure that the last backup is complete.
4. Get the new release:

   ```bash
   git fetch --tags && git checkout <release>
   ansible-galaxy collection install -r requirements.yml
   ```

5. If a newer release has a part "BREAKING CHANGES", do its steps from this file. Start with the
   oldest release.
6. Run the playbook:

   ```bash
   make deploy
   ```

## To v2.0.0: PostgreSQL 14 to 19

Immich 4 uses PostgreSQL 19. Only a host from before `v2.0.0` can have a database of PostgreSQL 14.

To see if your host has one, show the version on the family cloud host. The path is the default of
`immich_db_data_location`:

```bash
sudo cat /var/lib/immich/postgres/PG_VERSION
```

- If the answer is `14`, do the steps below.
- If the answer is `No such file or directory`, skip this part. The host is new, or its database is
  already in the folder `19`.

Do the steps before you run the new playbook. If you ran it before these steps, you did not lose
data: the normal image stops and does not change the old database. Do the steps now.

1. Make sure that the last backup is complete.
2. Upgrade the database. Immich does not work during this step:

   ```bash
   ansible-playbook family-cloud.yml --ask-vault-pass --limit family_cloud --tags immich \
     -e immich_postgres_image=ghcr.io/immich-app/postgres:19-vectorchord1.5.0-upgrade@sha256:2f889bba4bae8f4dea738d6211339cd062a9ff59793d8eeafc820e2874c4d5ed
   ```

3. Verify: `sudo docker logs immich_postgres` shows `Major upgrade 14 -> 19 complete`.
4. Run `make deploy`. It installs the normal image again. The upgrade image is only for one start.
5. Verify: the photos are in the timeline, and the search finds photos.
6. Delete the old database. It is the folder `14.bak` in `immich_db_data_location`.

   CAUTION: Do this step only after step 5. Without `14.bak`, you cannot go back to `v1.0.0`.

### Back to v1.0.0

Do these steps only if Immich does not work correctly after the upgrade. They are possible only
while the folder `14.bak` exists.

CAUTION: Do not start Immich 3 on the database of Immich 4. Change the images and the database
together.

1. Copy the photos that the family added after the upgrade. The old database does not have them.
2. On the family cloud host, stop Immich and put the old database back.

   CAUTION: Do step 1 first. This step deletes the new database.

   ```bash
   sudo docker compose --project-directory /opt/immich down
   sudo bash -c 'cd /var/lib/immich/postgres && test -s 14.bak/PG_VERSION && rm -rf -- 19 && mv 14.bak/* . && rmdir 14.bak'
   ```

3. Verify: `sudo cat /var/lib/immich/postgres/PG_VERSION` shows `14`.
4. On your computer, get the last release with PostgreSQL 14:

   ```bash
   git checkout v1.0.0
   ```

5. Run the playbook:

   ```bash
   make deploy
   ```

The lab tested steps 2 and 3 on a copy of the database. It did not test Immich 3 after them.
