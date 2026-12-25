# Testing

The checks that need no VM, the role tests in containers, and the lab: the whole system on two
throwaway VMs.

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

`make molecule` tests five roles one at a time with [Molecule](https://docs.ansible.com/projects/molecule/):
`base`, `docker`, `backup_server`, `backrest` and `beszel` (the agent only). `make molecule ROLE=base`
tests one. Each role runs in its own throwaway Ubuntu 26.04 container with systemd: Molecule applies it
with the role defaults, applies it again and fails if anything changed, checks the result on the host
(`molecule/<role>/verify.yml`), then gives some roles a wrong input and checks that the right task
refuses it. The CI runs the same on every pull request and once a week, to notice a broken download or
package early. The image installs `sudo-rs` next to `sudo`, because an Ubuntu Server 26.04 uses it
by default and a minimal container does not. It needs a running Docker, so it is not part of
`make check`. The containers are privileged, and the passwords in `molecule/` are public test values.

Molecule tests a role alone. Firewall, disks, backups over the network and restores are tested in the lab.

The lab is two throwaway Ubuntu 26.04 VMs made with [Multipass](https://canonical.com/multipass):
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
  The restore drill reports the restore rate of every repository.
  Then a second restore drill reads all data of both repositories and restores a random
  sample of 100 MB from each.

Netbird is off in the lab (it needs an account): the VM addresses stand in for overlay
addresses. Immich runs without face recognition to fit the VM's memory.

The VMs talk over the Multipass network without TLS. In production that traffic goes
through the overlay; restic encrypts the backup data either way.

### 1. Install the tools

Pick your system. You need Ansible, Multipass and an SSH key. Use ansible-core 2.20.11, 2.21.6,
2.22 or later (`ansible --version`): older releases lack a fix for the password prompt of `sudo-rs`,
the default sudo of Ubuntu 26.04.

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

   On Windows 10 WSL may not reach the VM. Use a small cloud VM instead ([Any other VM](#any-other-vm)).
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

From here the commands are the same on every system. Run them in this order. If you do
not use Multipass, see [Any other VM](#any-other-vm) first.

```bash
git clone https://github.com/crow-arrow/family-cloud-ansible.git && cd family-cloud-ansible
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

The test is complete. These runs are optional, and each one tests a different part:

- `make lab-verify` runs only the scenarios and the restore drill again, without the
  second deploy.
- `make lab-scenario-1` to `make lab-scenario-6` run a restore scenario of
  [RESTORE.md](../RESTORE.md) in the lab: they make the failure (deleted photos, a new empty
  disk, a lost VM), run the steps of the scenario, put the lab back to its baseline and end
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
- `make lab-retention-attack` adds empty snapshots with chosen times to `remote-b`, as a
  compromised family cloud host could, runs the weekly prune and checks that the real
  snapshots are still there. Then it puts the repository back. Under a minute.
- `make lab-partial-cold-backup` gives Backrest a photo it cannot read and checks that
  `nightly-b` and `weekly-c` both report a failure. Under a minute.

### 3. Clean up

```bash
make lab-destroy
```

This deletes both VMs, their SSH host keys in `~/.ssh/known_hosts` and `lab/.state`
with the logs of the lab runs.

To start again from new VMs and keep the logs, run `make lab-rebuild`: it deletes the VMs
and their host keys, then runs `make lab-up`.

### Any other VM

Do these steps only if you do not use Multipass. They replace `make lab-up`, `make lab-run` and
`make lab-test`. Any two Ubuntu 26.04 machines that can reach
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
