# Setup

These are the steps to install the family cloud on your own hosts. Do the sections in this order.

- To try the project on throwaway VMs first, see [testing.md](testing.md).
- To bring hosts that already run to a new release, see [upgrading.md](upgrading.md).

## Before you start

Select a disk layout first ([Disk layouts](#disk-layouts)). Then prepare these items:

1. **Your computer:** Install Ansible and make an SSH key
   ([how to install them](testing.md#1-install-the-tools)). You do not need Multipass: it is only
   for the lab.
2. **Hosts:** Install Ubuntu Server 26.04 on the family cloud host. If your disk layout is `full`
   or `remote_only`, install it on the backup server too. On each host:
   - Make the user from `ansible_user`. In the example inventory, this user is `admin`.
   - Add your SSH key to this user.
   - Give this user sudo rights and a password. The password goes into `vault_admin_password` of
     this host.

   CAUTION: Make sure that you can log in with the SSH key. After the first run, only this user can
   log in over SSH, and only with a key.
3. **Disks:** Attach the data disk and the remote backup disk. To find their names in
   `/dev/disk/by-id/`, do steps 1 and 2 of [P9](../RESTORE.md#p9-find-a-new-disk). Write the names
   down.
4. **Netbird:** Make an account and a setup key. Set the
   [access policy](architecture.md#netbird-access-policy).
5. **Healthchecks:** Make a project and copy its ping URL.
6. **Hub alerts:** Prepare an ntfy topic URL, an SMTP server, or both
   ([Notifications](alerts.md#notifications)).

## Disk layouts

Disk A is the data disk. Disk B is the remote backup disk, on the backup server. Disk C is the cold
disk. The project needs disk A and at least one backup disk: B, C, or both.

Select the disk layout before you write the inventory:

| Disk layout | Disks | In the inventory | Restore drill | RPO |
|---|---|---|---|---|
| `full` | A, B, C | `remote-b` and `cold-c` in `backrest_repos`, `nightly-b` and `weekly-c` in `backrest_plans`, disk C in `backrest_fstab_mounts` and `backrest_required_mounts`, a host in `backup_server` | handed off by the orchestrator run | about a day |
| `remote_only` | A, B | `remote-b` and `nightly-b` only, `backrest_fstab_mounts: []`, disk A alone in `backrest_required_mounts`, a host in `backup_server` | its own weekly timer, runs when due | about a day |
| `cold_only` | A, C | `cold-c` and `weekly-c` only, disk C as in `full`, no host in `backup_server` | handed off by the orchestrator run | up to a week |

The project does not support disk A alone, and the playbook stops with a message. If you want Immich
without backups, install it without this project.

CAUTION: Do not change the disk layout of hosts that already run. The project does not support this
change.

### How the playbook uses the disk layout

You do not need this part for an installation.

- The file [group_vars/all.yml](../group_vars/all.yml) next to the playbooks turns parts of the roles
  on and off for each disk layout. These parts are the orchestrator run, its timer and the timer of
  the restore drill.
- Do not set these switches in the inventory. In the group vars or host vars of a host, a different
  value stops the playbook. In `group_vars/all` of the inventory, the value has no effect.
- The pre-flight play compares the inventory with the disk layout before any change. It shows all
  differences in one message.
- The pre-flight play finds the type of a repository from its `uri`. A local path is on the cold
  disk. All other addresses, for example `rest:`, are on the backup server.

## Inventory

1. Install the Ansible collections:

   ```bash
   ansible-galaxy collection install -r requirements.yml
   ```

2. Copy the example inventory:

   ```bash
   cp -r inventories/example inventories/prod
   ```

   Git ignores `inventories/prod/`. It is the default inventory in `ansible.cfg`.
3. Set the addresses and the users of your hosts in `inventories/prod/hosts.yml`. If your disk layout
   is `cold_only`, delete the host in `backup_server`.
4. Set `family_cloud_disk_layout` in `inventories/prod/group_vars/all/main.yml`.
5. Edit the `main.yml` files of the two host groups. The example is for `full`. For a different disk
   layout, make the changes from the table in [Disk layouts](#disk-layouts).
6. Set `disk_preparation_device` of each host to `/dev/disk/by-id/<disk-id>`.
7. Put your secrets into the three `vault.yml` files. The setup key goes into
   `vault_netbird_setup_key`, and the ping URL into `vault_notify_healthchecks_url`.
8. Encrypt the three files:

   ```bash
   ansible-vault encrypt inventories/prod/group_vars/*/vault.yml
   ```

## Cold disk

If your disk layout is `remote_only`, skip this section.

The playbook does not prepare the cold disk, because this disk is attached only for a backup. The
playbook needs the UUID of the disk and the ID of its repository.

1. Do [steps 1 to 6 of scenario 6](../RESTORE.md#6-the-cold-disk-fails) in RESTORE.md. They make the
   file system and the repository, and set the two values in the inventory.

## Playbook

1. Find the line for your data disk and remote backup disk. Run its command:

   | Disks | What to run |
   |---|---|
   | No disk is new: each disk has one partition with ext4 | `make deploy` |
   | One disk is new and empty | `make deploy-new-disk DISK=/dev/disk/by-id/<disk-id>` |
   | Both disks are new and empty | Do [Two new disks](#two-new-disks). |

2. Verify: the recap shows `failed=0` for each host.

If you replace a disk on a host that already runs, do not use this table. Do the scenario in
RESTORE.md for the [data disk](../RESTORE.md#2-the-data-disk-fails) or the
[remote backup disk](../RESTORE.md#5-the-backup-server-is-lost).

### Two new disks

Do these steps only if the data disk and the remote backup disk are both new. The playbook formats
only one disk in each run. It stops if it finds a different empty disk.

1. Prepare the data disk. This command runs only on the family cloud host:

   ```bash
   ansible-playbook family-cloud.yml --ask-vault-pass --limit family_cloud --tags disk_preparation \
     -e disk_preparation_format=/dev/disk/by-id/<ID of the data disk>
   ```

2. Run the full playbook. It prepares the remote backup disk first:

   ```bash
   make deploy-new-disk DISK=/dev/disk/by-id/<ID of the remote backup disk>
   ```

### What the commands do

- `make deploy` runs `family-cloud.yml` on all hosts with a fresh fact cache. It mounts the disks that
  have a file system.
- `make deploy-new-disk` does the same. Before that, it makes a GPT, one partition and ext4 on the new
  disk.
- `make new-disk` only prepares the disk. It does not change the services.

The last two commands set `disk_preparation_format` for one run. The playbook formats the disk only on
the host with the same `disk_preparation_device`. If no host has this disk, the playbook stops before
any change.

CAUTION: Do not put `disk_preparation_format` into the inventory.

The playbook does its work in this order:

1. The pre-flight play compares the inventory with the disk layout and checks the disks. It changes
   nothing.
2. Both hosts get the base settings, the firewall and Netbird. The services use the overlay address,
   and each host needs the address of the other host.
3. The family cloud host gets its services. The hub must run before the agent of the backup server
   connects to it.
4. The backup server gets its services.

## After the first run

1. Set the schedules in Healthchecks ([Healthchecks setup](alerts.md#healthchecks-setup-manual)). The
   monitored jobs appear there after their first ping.
2. Prepare for a failure: do [Before you need this](../RESTORE.md#before-you-need-this) in RESTORE.md.

For later changes, you can run one part of the playbook with tags. This example runs only the backup
server:

```bash
ansible-playbook family-cloud.yml --ask-vault-pass --limit backup_server --tags backup_server
```
