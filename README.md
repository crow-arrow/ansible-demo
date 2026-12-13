# ansible-demo

Ansible for a private family cloud on two hosts, with backups that are tested, not assumed:

- **family_cloud**: hardened Ubuntu host, Backrest (restic) with two copies of the data,
  Beszel monitoring hub, optional AmneziaWG exit VPN.
- **backup_server**: a second machine in another place. Append-only restic repositories
  behind rest-server, so a compromised family cloud cannot delete its backups.

Real hostnames, addresses and secrets are not in git. The public files are
`inventories/example/` (placeholders) and `lab/` (test values for throwaway VMs).

## Backups

```text
family_cloud                                   backup_server
  /mnt/data (disk A)                             rest-server, append-only
    |-- nightly-b  Backrest schedule  --------->   disk B: retention, prune, check
    `-- weekly-c   orchestrator                    (systemd timers, server side)
          mount disk C -> backup -> forget,
          prune -> monthly check -> unmount
```

- **nightly-b** runs on Backrest's own schedule. The client keeps every snapshot
  (`keep_all`): it cannot delete on an append-only server. Retention runs on the backup
  server, 7 daily / 4 weekly / 12 monthly.
- **weekly-c** goes to a cold disk that is offline except during the run. The disk is in
  fstab with `noauto`; its empty mountpoint is immutable (`chattr +i`), so a missing disk
  makes the backup fail instead of filling the root filesystem.
- Repositories on a cold disk are never auto-initialized: Backrest gets their id (`guid`),
  so a blank disk is not mistaken for a new repository.

## Setup

```bash
ansible-galaxy collection install -r requirements.yml
```

```bash
cp -r inventories/example inventories/prod
```

Edit `inventories/prod/hosts.yml` and the `main.yml` files in `group_vars/`. Put real
secrets into both `vault.yml` files, then encrypt them:

```bash
ansible-vault encrypt inventories/prod/group_vars/family_cloud/vault.yml inventories/prod/group_vars/backup_server/vault.yml
```

`inventories/prod/` is gitignored, and `ansible.cfg` uses it as the default inventory.

## Playbook

```bash
ansible-playbook family-cloud.yml --ask-vault-pass
```

`family-cloud.yml` sets up the family cloud first (the Beszel hub must be up before the
backup server's agent registers), then the backup server. Run one part with tags:

```bash
ansible-playbook family-cloud.yml --ask-vault-pass --limit backup_server --tags backup_server
```

## Roles

| Role | What it does |
|---|---|
| `base` | Admin user, key-only SSH, sudo, sysctl hardening, fail2ban, unattended upgrades |
| `docker` | Docker engine from the official apt repository |
| `ufw` | Default-deny firewall; SSH rate-limited, other ports from `ufw_rules` |
| `amneziawg` | Optional exit VPN (`amnezia-wg-easy`), no access to private networks |
| `backrest` | Backrest service, repos and plans, cold-disk orchestrator for weekly-c |
| `backup_server` | rest-server (append-only, private repos), server-side prune and check |
| `beszel` | Monitoring: hub in a container, agent as a hardened systemd service |

Every download is pinned to a version and checked against a SHA-256 checksum. Admin UIs
listen on `127.0.0.1` or the private network only.

Not here yet: overlay VPN (Netbird), Immich, a restore drill and email alerts.

## How to test

Everything runs on two throwaway Ubuntu 24.04 VMs made with [Multipass](https://canonical.com/multipass):
`family-cloud` and `backup`, the two hosts of the real setup. It works the same on macOS,
Linux and Windows. The lab uses public test values from `lab/group_vars/`: no vault, no real
secrets, no real host.

What the lab covers:

- `make lab-up` creates both VMs and runs `lab/prepare.yml`: disk C (cold storage) on
  `family-cloud` and disk B on `backup` as loop devices with ext4, which the roles mount by
  UUID like real disks; about 300 MB of sample "photos" in `/mnt/data` with saved checksums;
  the `cold-c` repository on disk C.
- `make lab-run` deploys `family-cloud.yml`, every role except the optional AmneziaWG.
- `make lab-test` deploys again and fails if anything changed, then runs `lab/verify.yml`:
  SSH, firewall and the Beszel agent on both VMs; Backrest running and disk C offline behind
  an immutable mountpoint; `nightly-b` writes to the backup server; `weekly-c` mounts disk C,
  backs up and unmounts; with disk C pulled `weekly-c` fails and writes nothing onto `/`;
  deleting a snapshot from `family-cloud` is refused (append-only); prune and check on the
  backup server; the Beszel hub sees both hosts.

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
  check, and ends with `DONE: all lab checks passed`.
- `make lab-verify` runs only the checks again, without the second deploy.
  Each run adds a snapshot to disk B and disk C.

### 3. Clean up

```bash
make lab-destroy
```

This deletes both VMs, their SSH host keys in `~/.ssh/known_hosts` and `lab/.state`.
Cached facts are flushed by the next `make lab-up`.

### Any other VM

Multipass is only a convenient way to get VMs. Any two Ubuntu 24.04 machines that can reach
each other work: cloud servers for an hour, UTM, VirtualBox or Hyper-V. Each needs a user
`ubuntu` that accepts your SSH key and has passwordless sudo. Then:

```bash
export LAB_IP=<address of the first machine> LAB_BACKUP_IP=<address of the second>
```

```bash
make lab-prepare lab-run lab-test
```

Delete the machines when you are done.
