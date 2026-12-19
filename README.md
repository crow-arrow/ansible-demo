# ansible-demo

Ansible for a private family cloud on two hosts, with backups that are tested, not assumed:

- **family_cloud**: hardened Ubuntu host, Immich for family photos, Backrest (restic) with
  two copies of the data, Beszel monitoring hub, optional AmneziaWG exit VPN.
- **backup_server**: a second machine in another place. Append-only restic repositories
  behind rest-server, so a compromised family cloud cannot delete its backups.

Both hosts join a Netbird overlay network. Immich, the Beszel hub and rest-server listen on
the Netbird address only, never on the internet.

Real hostnames, addresses and secrets are not in git. The public files are
`inventories/example/` (placeholders) and `lab/` (test values for throwaway VMs).

## Backups

```text
family_cloud                                   backup_server
  /mnt/data (disk A)                             rest-server, append-only
    |-- nightly-b  Backrest schedule  --------->   disk B: retention, prune, check
    `-- weekly-c   orchestrator                    (systemd timers, server side)
          mount disk C -> backup -> forget,
          prune -> monthly check -> unmount,
          or every 4th week: restore drill, unmount
```

- **nightly-b** runs on Backrest's own schedule. The client keeps every snapshot
  (`keep_all`): it cannot delete on an append-only server. Retention runs on the backup
  server, 7 daily / 4 weekly / 12 monthly.
- **weekly-c** goes to a cold disk that is offline except during the run and the restore
  drill it hands the disk to. The disk is in
  fstab with `noauto`; its empty mountpoint is immutable (`chattr +i`), so a missing disk
  makes the backup fail instead of filling the root filesystem.
- Repositories on a cold disk are never auto-initialized: Backrest gets their id (`guid`),
  so a blank disk is not mistaken for a new repository.
- **Immich's database** is not dumped by an extra job. Immich dumps it itself every night at
  02:00 into `<upload location>/backups` and keeps 14 dumps. nightly-b starts at 02:30 and
  weekly-c on Saturday at 04:30, in the same time zone, so every snapshot holds the photos
  and the dump of the same night. The live postgres files stay out of the backups.

### Notifications

Each problem reaches a person once, from one place:

- **[Healthchecks](https://healthchecks.io): jobs, checks and silence.** Every job and
  check reports start, success, or failure with the reason (`notify-job`, role
  `notify`): nightly-b and weekly-c, prune and check on the backup server, the restore
  drill, and `notify-check` every 5 minutes. Healthchecks raises an alert once when a job
  fails or does not run on time, or a host goes silent, which nothing on a dead host can
  do; and once when it is back. The hosts themselves send no push or email for these.
- **Beszel hub: hardware.** A disk over 85% or the CPU over 90% for 10 minutes, and a
  change in the SMART status of disk B (not tested in the lab: its loop disks have no
  SMART data). It has no "host down" alert: that is the
  heartbeat's, in Healthchecks. A stopped Beszel agent is therefore not reported; the
  hub's own check (below) only covers the hub.
- **Service checks.** `notify-check` also checks that Immich and the Beszel hub answer on
  their Netbird addresses, the ones the family and the admin use, and that the Netbird
  client is connected. The list is `notify_service_checks` in the inventory. The checks
  run on the family cloud itself: the backup server may reach only the Beszel hub there,
  so a broken Netbird policy on the phones' side is not covered.

Where the alerts go: for Healthchecks, its integrations (below); for the hub,
`beszel_alert_channels`: `ntfy` (a push message, [ntfy](https://ntfy.sh)), `email`
(through an SMTP server), or both. Pick one channel per source to get each alert once.

#### Healthchecks setup (manual)

Where alerts go: in the project's **Integrations**, add **ntfy** (topic URL, a priority
for down and for up; **Test!** sends a push), and keep or remove **Email**. Keep one of
them to get each alert once. Integrations marked for new checks are attached to the
checks below as they appear.

Each check appears on its first ping, with a period of one day. Set its schedule in the
Healthchecks UI: until then a dead host is noticed a day late. Use the time zone of
`base_timezone`. Grace is how long a job may run after its start ping, or be late,
before the alert.

| Check | Schedule | Grace | Sent by |
|---|---|---|---|
| `heartbeat-<host>`, one per host | Simple: every 5 minutes | 10 minutes | `notify-check.timer` |
| `immich`, `beszel` | Simple: every 5 minutes | 10 minutes | `notify-check.timer` |
| `nightly-b` | Cron: `30 2 * * *` | 2 hours | Backrest plan hooks |
| `weekly-c` | Cron: `30 4 * * 6` | 4 hours | `backrest-orchestrator.timer` |
| `backup-server-prune` | Cron: `0 13 * * 0` | 2 hours | timer on the backup server |
| `backup-server-check` | Simple: every 35 days | 1 day | timer on the backup server, first Sunday of the month |
| `restore-drill` | Simple: every 28 days | 1 day | weekly-c, every fourth Saturday |

The schedules match the example inventory and the role defaults. Change them here when
you change `backrest_plans`, `backrest_orchestrator_on_calendar`, `backup_server_*_schedule`
or `restore_drill_interval_days`.

### Restore drill

weekly-c starts it: after a successful run it hands disk C over, still mounted, when no
drill has passed for 27 days (`restore_drill_interval_days`), so every fourth Saturday.
The drill restores the snapshot weekly-c has just written and unmounts the disk at the
end; when no drill is due, weekly-c unmounts it itself. A failed drill runs again the
next Saturday. A failed weekly-c starts no drill: the drill then waits a week longer,
and Healthchecks marks `restore-drill` down after 29 days with no fail ping of its own;
the `weekly-c` alert comes first and tells why. If the handoff command itself fails,
weekly-c unmounts the disk and reports the run as failed. The orchestrator timer does
not make up a run missed while the host was off: disk C is attached only on Saturdays,
so a late run would fail; Healthchecks reports the miss.
To run it now and see its log:

```bash
ansible-playbook restore-drill.yml --ask-vault-pass
```

Both start the same `restore-drill.service`, so a run never doubles up: started while
weekly-c's drill is running, the playbook waits for that run and reports its result. A
manual pass counts like a scheduled one, so the next drill after weekly-c comes 27 days
later. The log is in `journalctl -u restore-drill`. The repository credentials it needs
stay on the family cloud in `/etc/restore-drill`, root only, as they already are in
Backrest's config.

For each repository (disk C is mounted for its turn): `restic check`,
read 5% of the data, restore 20 random files of the latest snapshot and compare them with
the originals, then load the newest Immich dump into a throwaway postgres and count the
photos. The lab reads 100% of the data and restores 5 random files.

### Netbird access policy

The Netbird dashboard decides which peer may reach which:

| From | To | Port | What for |
|---|---|---|---|
| group `family` (phones, laptops) | `family-cloud` | 2283 | Immich |
| `family-cloud` | `backup-server` | 8000 | backups to rest-server |
| `backup-server` | `family-cloud` | 8090 | its Beszel agent reports to the hub |
| the admin's devices | both | any | administration |

Nothing else.
Without the third rule the backup server drops out of Beszel. Netbird Cloud is the default; set `netbird_management_url` for a self-hosted one.

## Setup

```bash
ansible-galaxy collection install -r requirements.yml
```

```bash
cp -r inventories/example inventories/prod
```

Edit `inventories/prod/hosts.yml` and the `main.yml` files in `group_vars/`. Put real
secrets into the three `vault.yml` files, then encrypt them:

```bash
ansible-vault encrypt inventories/prod/group_vars/*/vault.yml
```

`inventories/prod/` is gitignored, and `ansible.cfg` uses it as the default inventory.

## Playbook

```bash
ansible-playbook family-cloud.yml --ask-vault-pass
```

`family-cloud.yml` sets up base, firewall and Netbird on both hosts first: services bind to
the Netbird address, and each host needs the other's. Then the family cloud (the Beszel hub
must be up before the backup server's agent registers), then the backup server. Run one
part with tags:

```bash
ansible-playbook family-cloud.yml --ask-vault-pass --limit backup_server --tags backup_server
```

## Roles

| Role | What it does |
|---|---|
| `base` | Admin user, key-only SSH, sudo, sysctl hardening, fail2ban, unattended upgrades |
| `docker` | Docker engine from the official apt repository |
| `ufw` | Default-deny firewall; SSH rate-limited, other ports from `ufw_rules` |
| `netbird` | Netbird client from the official apt repository, joins with a setup key |
| `immich` | Immich in Docker Compose, bound to the Netbird address, data on disk A |
| `amneziawg` | Optional exit VPN (`amnezia-wg-easy`), no access to private networks |
| `backrest` | Backrest service, repos and plans, cold-disk orchestrator for weekly-c |
| `backup_server` | rest-server (append-only, private repos), server-side prune and check |
| `beszel` | Monitoring: hub in a container, agent as a hardened systemd service, alerts |
| `notify` | `notify-job`: job results to Healthchecks, ntfy and email; `notify-check`: host heartbeat and service checks |
| `restore_drill` | The restore drill: after weekly-c every fourth Saturday, or now with `restore-drill.yml` |

Every download is pinned to a version and checked against a SHA-256 checksum. Admin UIs
listen on `127.0.0.1` or the private network only.

## How to test

Everything runs on two throwaway Ubuntu 24.04 VMs made with [Multipass](https://canonical.com/multipass):
`family-cloud` and `backup`, the two hosts of the real setup. It works the same on macOS,
Linux and Windows. The lab uses public test values from `lab/group_vars/`: no vault, no real
secrets, no real host.

- `make lab-up` creates both VMs and their disks (A and C on `family-cloud`, B on `backup`)
  as loop devices, with sample photos on disk A, and a notification sink that stands in
  for ntfy, Healthchecks and the SMTP server.
- `make lab-run` deploys `family-cloud.yml`.
- `make lab-test` deploys again and fails if anything changed, then runs the scenarios
  in `lab/verify.yml`: photos uploaded to Immich and its database dumped, both backups
  run and report, weekly-c hands disk C to a due drill and `restore-drill.yml` started
  meanwhile waits for that run, whose pings reach Healthchecks, the cold disk is offline
  after weekly-c or after the drill, a missing disk makes the backup fail instead of
  filling `/` and reaches Healthchecks only, the backup
  server refuses to delete snapshots, a stopped Immich fails its check on every run and
  reaches Healthchecks only, both hosts send a heartbeat, and a disk alert on the hub
  sends a push message and an email, then the recovery. The lab turns on both hub
  channels to test both.
  Then the restore drill restores everything from both repositories.

Netbird is off in the lab (it needs an account): the VM addresses stand in for Netbird
addresses. Immich runs without face recognition to fit the VM's memory.

The VMs talk over the Multipass network without TLS. In production that traffic goes
through the overlay VPN; restic encrypts the backup data either way.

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
  check, `DONE: all lab checks passed` and `OK: restore drill passed for remote-b, cold-c`.
  It takes a few minutes: the alerts come after the agent has been down a minute.
- `make lab-verify` runs only the checks and the drill again, without the second deploy.

### 3. Clean up

```bash
make lab-destroy
```

This deletes both VMs and their SSH host keys in `~/.ssh/known_hosts`.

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
