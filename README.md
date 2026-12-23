# ansible-demo

Ansible for a private family cloud on two hosts, with backups that are tested, not assumed:

- **Family cloud host** (group `family_cloud`): hardened Ubuntu host, Immich for family
  photos, Backrest (restic) with one or two copies of the data (see
  [Disk layouts](#disk-layouts)), the Beszel hub, optional AmneziaWG exit VPN.
- **Backup server** (group `backup_server`): a second machine in another place.
  Append-only restic repositories behind rest-server, so a compromised family cloud host
  cannot delete its backups.

Both hosts join the Netbird overlay. Immich, the hub, rest-server and the Backrest admin UI
listen on the overlay address only, never on the internet. The terms used here are defined in
[GLOSSARY.md](GLOSSARY.md), and the decisions that are hard to reverse are recorded in
[docs/adr/](docs/adr/):

- [0001](docs/adr/0001-restore-drill-runs-by-handoff.md): the restore drill has no timer
  of its own; the orchestrator run starts it. Without a cold disk it gets a weekly timer.
- [0002](docs/adr/0002-cold-disk-services-without-privatetmp.md): the services that mount
  the cold disk run without `PrivateTmp`.
- [0003](docs/adr/0003-alerts-come-from-healthchecks-not-the-hosts.md): Healthchecks
  alerts a person about monitored jobs; the hosts send no alerts themselves.
- [0004](docs/adr/0004-admin-uis-reach-the-overlay-through-systemd-socket-proxyd.md): admin
  UIs that listen on `127.0.0.1` reach the overlay through `systemd-socket-proxyd`.

The steps to restore after a failure, with RTO and RPO, are in [RESTORE.md](RESTORE.md).

Real hostnames, addresses and secrets are not in git. The public files are
`inventories/example/` (placeholders) and `lab/` (test values for throwaway VMs).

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
in one place, [group_vars/all.yml](group_vars/all.yml) next to the playbooks:
the orchestrator run and its timer, and the timer of the restore drill. Do not set these
switches in the inventory. Before any change the pre-flight play compares the inventory
with the disk layout: the kind of each repository comes from its `uri` (a local path is
on the cold disk, any other URI, such as `rest:`, on the backup server), and every
mismatch is listed in one failure. A switch set in the inventory's group or host vars
wins over the disk layout, so the pre-flight play lists it as a mismatch. One set in the
inventory's `group_vars/all` has no effect: the file next to the playbooks wins over it.

Changing the disk layout of a running install is not supported: the project covers an
install with the chosen disk layout.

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
  server, 7 daily / 4 weekly / 12 monthly.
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

### Notifications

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

#### Healthchecks setup (manual)

Where alerts go: in the project's **Integrations**, add **ntfy** (topic URL, a priority
for down and for up; **Test!** sends a push), and keep or remove **Email**. Keep one of
them to get each alert once. Integrations marked for new checks are attached to the
monitored jobs below as they appear (Healthchecks calls a monitored job a check).

Each monitored job appears on its first ping, with a period of one day. Set its schedule
in the Healthchecks UI: until then a dead host is noticed a day late. Use the time zone of
`base_timezone`. Grace is how long a monitored job may run after its start ping, or be
late, before the alert.

| Monitored job | Schedule | Grace | Sent by |
|---|---|---|---|
| `heartbeat-<host>`, one per host | Simple: every 5 minutes | 10 minutes | `notify-check.timer` |
| `immich`, `beszel` | Simple: every 5 minutes | 10 minutes | `notify-check.timer` |
| `nightly-b` | Cron: `30 2 * * *` | 2 hours | Backrest plan hooks |
| `weekly-c` | Cron: `30 4 * * 6` | 4 hours | the orchestrator run, `backrest-orchestrator.timer` |
| `backup-server-prune` | Cron: `0 13 * * 0` | 2 hours | timer on the backup server |
| `backup-server-check` | Simple: every 35 days | 1 day | timer on the backup server, first Sunday of the month |
| `restore-drill` | Simple: every 28 days | 1 day | the restore drill, after every fourth orchestrator run |
| `full-restore` | Simple: every 365 days | 30 days | the admin, at the end of a [full restore](RESTORE.md#full-restore) |

The schedules match the example inventory and the role defaults. Change them here when
you change `backrest_plans`, `backrest_orchestrator_on_calendar`, `backup_server_*_schedule`
or `restore_drill_interval_days`.

### Restore drill

With a cold disk (`full`, `cold_only`) the orchestrator run starts it: after a successful backup it hands the cold disk off,
still mounted, when the restore drill is due, that is when no pass has happened within the
drill interval of 27 days (`restore_drill_interval_days`): every fourth Saturday. The
drill restores the snapshot the orchestrator run has just written and unmounts the disk at
the end; when no drill is due, the orchestrator run unmounts it itself. A failed drill is
not a pass, so it runs again the next Saturday. A failed orchestrator run starts no drill:
the drill then waits a week longer, and Healthchecks marks `restore-drill` down after 29
days with no fail ping of its own; the `weekly-c` alert comes first and tells why. If the
handoff command itself fails, the orchestrator run unmounts the disk and reports itself
as failed. The orchestrator timer does not make up a run missed while the host was off:
the cold disk is attached only on Saturdays, so a late run would fail; Healthchecks
reports the miss.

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
(`restic check`), read 5% of the data, restore 20 random files of the latest snapshot and
compare them with the originals, then load the newest Immich dump into a throwaway
postgres and count the photos. The lab reads 100% of the data and restores 5 random files.

### Netbird access policy

The access policy, set in the Netbird dashboard, decides which peer may reach which:

| From | To | Port | What for |
|---|---|---|---|
| group `family` (phones, laptops) | `family-cloud` | 2283 | Immich |
| `family-cloud` | `backup-server` | 8000 | backups to rest-server |
| `backup-server` | `family-cloud` | 8090 | its Beszel agent reports to the hub |
| the admin's devices | both | any | administration |

Nothing else.
Without the third rule the backup server drops out of the hub. Netbird Cloud is the default; set `netbird_management_url` for a self-hosted one.

### Admin UIs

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
other options: [ADR 0004](docs/adr/0004-admin-uis-reach-the-overlay-through-systemd-socket-proxyd.md).

If the overlay does not work on the host, open an SSH tunnel instead, for example
`ssh -N -L 9898:127.0.0.1:9898 <family-cloud>`, and open `http://127.0.0.1:9898`
([P8](RESTORE.md#p8-open-the-backrest-admin-ui)).

## Setup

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
  [RESTORE.md](RESTORE.md#2-the-data-disk-fails).

Both give `-e disk_preparation_format=<DISK>`. Only the host whose `disk_preparation_device`
is this path formats its disk; when no host has it, the run stops before any change. The
flag exists only in these targets: never put `disk_preparation_format` into the inventory.
The cold disk is not in the role: it is attached only for a backup, and a deploy must pass
without it. Prepare it by hand ([P7](RESTORE.md#p7-prepare-a-new-cold-disk)).

`family-cloud.yml` starts with a pre-flight play that changes nothing: it compares the
inventory with the disk layout and checks the disks. Then it sets up base, firewall and Netbird on both hosts: services bind to
the overlay address, and each host needs the other's. Then the family cloud host (the hub
must be up before the backup server's agent registers), then the backup server. Run one
part with tags:

```bash
ansible-playbook family-cloud.yml --ask-vault-pass --limit backup_server --tags backup_server
```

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

## How to test

`make check` runs the checks of the CI without a VM: syntax check, unique handler names
across roles, the pre-flight check of the disk layout against good and broken inventories
(`tests/check-disk-layout.sh`), the rendered shell scripts through shellcheck, ruff, and ansible-lint.
`make check-quick` is the same without ansible-lint, the slowest step. Both use ansible-lint,
shellcheck and ruff from `.venv`, in the versions of `requirements-dev.txt` that the CI
installs too; `make tools` makes the venv, and the checks make it again when the file
changes. `make hooks` makes
git run `make check-quick` before each commit (`.githooks/pre-commit`); ansible-lint runs
in the CI.

The lab is two throwaway Ubuntu 24.04 VMs made with [Multipass](https://canonical.com/multipass):
`family-cloud` and `backup` stand in for the family cloud host and the backup server. It
works the same on macOS, Linux and Windows. The lab uses public test values from
`lab/group_vars/`: no vault, no real secrets, no real host.

- `make lab-up` creates both VMs and their disks as loop devices (data disk A and cold
  disk C on `family-cloud`, remote backup disk B on `backup`), with sample photos on the
  data disk, and a notification sink that stands in for ntfy, Healthchecks and the SMTP
  server.
- `make lab-run` deploys `family-cloud.yml`.
- `make lab-test` deploys again and fails if anything changed, then runs the scenarios in
  `lab/verify.yml`: photos uploaded to Immich and its database dumped; both backups run
  and report; an orchestrator run hands the cold disk off to a due restore drill, and
  `restore-drill.yml` started meanwhile waits for that drill, whose reports reach
  Healthchecks; the cold disk is unmounted after the orchestrator run or after the drill;
  a missing cold disk makes the backup fail instead of filling `/` and reaches Healthchecks
  only; the backup server refuses to delete snapshots; a stopped Immich fails its service
  check every time and reaches Healthchecks only; both hosts send a heartbeat; and a disk
  alert on the hub reaches both channels, a push message and an email, then the recovery.
  The lab turns on both hub channels to test both.
  Then the restore drill restores everything from both repositories.

Netbird is off in the lab (it needs an account): the VM addresses stand in for overlay
addresses. Immich runs without face recognition to fit the VM's memory.

The VMs talk over the Multipass network without TLS. In production that traffic goes
through the overlay; restic encrypts the backup data either way.

### 1. Install the tools

Pick your system. You need Ansible, Multipass and an SSH key.

**macOS**

```bash
brew install ansible
brew install --cask multipass
```

**Linux (Ubuntu, Debian)**

```bash
sudo apt update && sudo apt install -y pipx git make
pipx ensurepath && pipx install --include-deps ansible
sudo snap install multipass
```

Open a new terminal after `pipx ensurepath`.

**Windows 10/11 (WSL2)**

Ansible does not run on Windows itself, so it runs inside WSL2 (Ubuntu inside Windows).
Multipass is a normal Windows app that WSL can call.

1. In PowerShell as administrator, install WSL2 with Ubuntu, then reboot:

   ```bash
   wsl --install -d Ubuntu-24.04
   ```

2. Install Multipass for Windows from https://canonical.com/multipass/install.
   Windows Pro uses Hyper-V. Windows Home needs VirtualBox installed first.
3. Windows 11 only: let WSL share the Windows network, so it can reach the VM.
   Create `C:\Users\<you>\.wslconfig` with these two lines, then run `wsl --shutdown` in PowerShell:

   ```ini
   [wsl2]
   networkingMode=mirrored
   ```

   On Windows 10 WSL may not reach the VM. Use a small cloud VM instead (see "Any other VM" below).
4. Open the Ubuntu app and run everything else there:

   ```bash
   sudo apt update && sudo apt install -y pipx git make
   pipx ensurepath && pipx install --include-deps ansible
   ```

   Open a new Ubuntu window afterwards. In WSL the Multipass program is `multipass.exe`:
   add `MULTIPASS=multipass.exe` to every `make` command below.

Clone the repository into the WSL home folder (`~`), not under `/mnt/c`. On `/mnt/c` Ansible
ignores `ansible.cfg` ("world writable directory") and SSH refuses the key file.

**All systems: an SSH key**

Skip this if `~/.ssh/id_ed25519.pub` exists.

```bash
ssh-keygen -t ed25519
```

### 2. Run the test

From here the commands are the same on every system.

```bash
git clone https://github.com/<owner>/ansible-demo.git && cd ansible-demo
```

```bash
ansible-galaxy collection install -r requirements.yml
```

```bash
make lab-up
```

```bash
make lab-run
```

```bash
make lab-test
```

What to expect:

- `make lab-up` takes a few minutes the first time (it downloads Ubuntu).
- `make lab-run` ends with `failed=0` on both hosts.
- `make lab-test` prints `OK: the second deploy changed nothing`, then an `OK:` line per
  scenario step, `DONE: all lab checks passed` and `OK: restore drill passed for remote-b,
  cold-c`. It takes a few minutes: the alerts come after the agent has been down a minute.
- `make lab-verify` runs only the scenarios and the restore drill again, without the
  second deploy.
- `make lab-scenario-2`, `-3`, `-5` and `-6` run a restore scenario of
  [RESTORE.md](RESTORE.md) in the lab: they make the failure (a new empty disk, a lost
  VM), run the steps of the scenario, put the lab back to its fixed disk UUIDs and end
  with `make lab-test`. The scripts are in `lab/scenarios/`, the logs in
  `lab/.state/scenarios/`. Each takes 5 to 15 minutes. When a step in RESTORE.md
  changes, change its script in the same commit.
- `make lab-layout LAYOUT=remote_only` and `LAYOUT=cold_only` test the smaller disk
  layouts. Each rebuilds the lab, deploys that disk layout (`lab/layouts/<layout>.yml`;
  `cold_only` uses `lab/inventory-cold-only.yml`, which has no backup server) and runs
  `make lab-test`: the second deploy changes nothing, the host has the timers of its disk
  layout and no others, and the restore drill passes. `remote_only` starts the drill as
  its timer does. Then it rebuilds the lab with the full disk layout and runs `make
  lab-test` again. About 30 minutes each.
- `make lab-boot-without-data-disk` starts the family cloud host without disk A and
  checks that it comes up, Immich does not run, nothing lands in the empty mountpoint on
  the system disk and the `immich` check alerts. Then it puts the disk back, reboots,
  checks that Immich answers again and ends with `make lab-test`. About 10 minutes.

### 3. Clean up

```bash
make lab-destroy
```

This deletes both VMs, their SSH host keys in `~/.ssh/known_hosts` and `lab/.state`
with the logs of the lab runs.

To start again from new VMs and keep the logs, run `make lab-rebuild`: it deletes the VMs
and their host keys, then runs `make lab-up`.

### Any other VM

Multipass is only a convenient way to get VMs. Any two Ubuntu 24.04 machines that can reach
each other work (the first with 4 GB RAM for Immich): cloud servers for an hour, UTM,
VirtualBox or Hyper-V. Each needs a user
`ubuntu` that accepts your SSH key and has passwordless sudo. Then:

```bash
export LAB_IP=<address of the first machine> LAB_BACKUP_IP=<address of the second>
```

```bash
make lab-prepare lab-run lab-test
```

Delete the machines when you are done.
