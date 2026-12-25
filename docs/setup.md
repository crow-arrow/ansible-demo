# Setup

How to install the family cloud on your own hosts: choose a disk layout, write the inventory,
run the playbook. To try it on throwaway VMs first, see [testing.md](testing.md).

## Before you start

Prepare these items before the first run of the playbook:

1. **Your computer:** Ansible and an SSH key
   ([how to install them](testing.md#1-install-the-tools); Multipass is only for the lab).
2. **Hosts:** Ubuntu Server 26.04 on the family cloud host and, unless the disk layout is
   `cold_only`, on the backup server. On each host:
   - the user from `ansible_user` (`admin` in the example) exists and accepts your SSH key;
   - its sudo password is the `vault_admin_password` of that host. After the first run only this
     user can log in over SSH, with a key only.
3. **Disks:** the `/dev/disk/by-id/` name of the data disk and of the remote backup disk. The
   playbook can format a new one ([Playbook](#playbook)). Prepare the cold disk by hand and create
   its repository before the first run: the playbook needs the UUID of the disk and the id of the
   repository ([steps 1 to 6](../RESTORE.md#6-the-cold-disk-fails)).
4. **Netbird:** an account, a setup key for `vault_netbird_setup_key`, and the
   [access policy](architecture.md#netbird-access-policy).
5. **Healthchecks:** a project with its ping URL in `vault_notify_healthchecks_url`. Set the
   schedules after the first run, when the monitored jobs appear
   ([Healthchecks setup](alerts.md#healthchecks-setup-manual)).
6. **Hub alerts:** an ntfy topic URL, an SMTP server, or both
   ([Notifications](alerts.md#notifications)).

When the hosts work, prepare for a failure too: [Before you need this](../RESTORE.md#before-you-need-this).

## Disk layouts

The project needs at least one backup disk: disk B, the remote backup disk on the backup
server, disk C, the cold disk, or both. A disk layout with disk A only is not supported,
and the pre-flight play stops the run with a clear message. If you only need Immich
without backups, install it separately: RESTORE.md and the restore drill do not apply to
such an install.

Choose the disk layout once, when you write the inventory, and set
`family_cloud_disk_layout` in `group_vars/all`:

| Disk layout | Disks | In the inventory | Restore drill | RPO |
|---|---|---|---|---|
| `full` | A, B, C | `remote-b` and `cold-c` in `backrest_repos`, `nightly-b` and `weekly-c` in `backrest_plans`, disk C in `backrest_fstab_mounts` and `backrest_required_mounts`, a host in `backup_server` | handed off by the orchestrator run | about a day |
| `remote_only` | A, B | `remote-b` and `nightly-b` only, `backrest_fstab_mounts: []`, disk A alone in `backrest_required_mounts`, a host in `backup_server` | its own weekly timer, runs when due | about a day |
| `cold_only` | A, C | `cold-c` and `weekly-c` only, disk C as in `full`, no host in `backup_server` | handed off by the orchestrator run | up to a week |

The example inventory is `full`. The disk layout turns the parts of the roles on and off
in one place, [group_vars/all.yml](../group_vars/all.yml) next to the playbooks:
the orchestrator run and its timer, and the timer of the restore drill. Do not set these
switches in the inventory. Before any change the pre-flight play compares the inventory
with the disk layout: the kind of each repository comes from its `uri` (a local path is
on the cold disk, any other URI, such as `rest:`, on the backup server), and every
mismatch is listed in one failure. A switch set in the inventory's group or host vars
wins over the disk layout, so the pre-flight play lists it as a mismatch. One set in the
inventory's `group_vars/all` has no effect: the file next to the playbooks wins over it.

Changing the disk layout of a running install is not supported: the project covers an
install with the chosen disk layout.

## Inventory

```bash
ansible-galaxy collection install -r requirements.yml
```

```bash
cp -r inventories/example inventories/prod
```

Edit `inventories/prod/hosts.yml` and the `main.yml` files in `group_vars/`, for the
disk layout you have ([Disk layouts](#disk-layouts)). Put real
secrets into the three `vault.yml` files, then encrypt them:

```bash
ansible-vault encrypt inventories/prod/group_vars/*/vault.yml
```

`inventories/prod/` is gitignored, and `ansible.cfg` uses it as the default inventory.

## Playbook

```bash
ansible-playbook family-cloud.yml --ask-vault-pass
```

`make deploy` runs the same with a fresh fact cache. A data disk or remote backup disk that
has its file system and is not mounted is mounted by this run. For a new, empty data disk
or remote backup disk, set its `disk_preparation_device` in the inventory, then:

- `make deploy-new-disk DISK=/dev/disk/by-id/<disk-id>`: the whole run, and the new disk
  gets a GPT, one partition and ext4 first. For a new host with a new disk.
- `make new-disk DISK=/dev/disk/by-id/<disk-id>`: only the disks, the services stay as they
  are (`--tags disk_preparation`). For a disk replaced on a running host, see
  [RESTORE.md](../RESTORE.md#2-the-data-disk-fails).

Both give `-e disk_preparation_format=<DISK>`. Only the host whose `disk_preparation_device`
is this path formats its disk; when no host has it, the run stops before any change. The
flag exists only in these targets: never put `disk_preparation_format` into the inventory.
The cold disk is not in the role: it is attached only for a backup, and a deploy must pass
without it. Prepare it by hand ([P7](../RESTORE.md#p7-prepare-a-new-cold-disk)).

`family-cloud.yml` starts with a pre-flight play that changes nothing: it compares the
inventory with the disk layout and checks the disks. Then it sets up base, firewall and Netbird on both hosts: services bind to
the overlay address, and each host needs the other's. Then the family cloud host (the hub
must be up before the backup server's agent registers), then the backup server. Run one
part with tags:

```bash
ansible-playbook family-cloud.yml --ask-vault-pass --limit backup_server --tags backup_server
```

### Upgrade a PostgreSQL 14 database of Immich

A new host starts with PostgreSQL 19. A host that ran Immich with PostgreSQL 14 needs one run
with the upgrade image of Immich. The normal image does not touch the old database: it stops
and names the old version in `docker logs immich_postgres`.

1. Make sure that the last backup is complete.
2. Upgrade the database, Immich is down for the time of the run:

   ```bash
   ansible-playbook family-cloud.yml --ask-vault-pass --limit family_cloud --tags immich \
     -e immich_postgres_image=ghcr.io/immich-app/postgres:19-vectorchord1.5.0-upgrade@sha256:2f889bba4bae8f4dea738d6211339cd062a9ff59793d8eeafc820e2874c4d5ed
   ```

3. Look for `Major upgrade 14 -> 19 complete` in `docker logs immich_postgres`.
4. Run the playbook as usual: it changes to the normal image.
5. Check the photos and the search. Then delete the old database, `14.bak` in the folder of
   `immich_db_data_location`.

To go back while `14.bak` exists: the old database knows nothing of the photos that were added
after the upgrade, so copy them first. Stop Immich, delete the folder `19`, move the contents
of `14.bak` back into the folder of `immich_db_data_location`, check out the release `v1.0.0`
of this repository and run the playbook. It has the last images with PostgreSQL 14. The images
and the database go back together: do not start Immich 3 on the database that Immich 4 has
changed.
