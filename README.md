# family-cloud-ansible

[![Lint](../../actions/workflows/lint.yml/badge.svg)](../../actions/workflows/lint.yml)

Ansible for a private family photo cloud on two hosts, with backups that are tested, not assumed.
It runs [Immich](https://immich.app) at home, keeps a copy in another place that a compromised
host cannot delete, and restores from the backups on a schedule to prove that they work.

```mermaid
flowchart LR
    family["Family phones and laptops"]

    subgraph cloud["Family cloud host"]
        immich["Immich"]
        diskA[("Data disk A")]
        backrest["Backrest (restic)"]
        diskC[("Cold disk C<br/>unmounted between runs")]
        drill["Restore drill"]
    end

    subgraph backup["Backup server, another place"]
        rest["rest-server<br/>append-only"]
        diskB[("Remote backup disk B")]
    end

    hc["Healthchecks<br/>alerts a person"]

    family -- "Netbird" --> immich
    immich --> diskA
    diskA --> backrest
    backrest -- "every week" --> diskC
    backrest -- "every night, over Netbird" --> rest
    rest <--> diskB
    diskC -. "test restore" .-> drill
    rest -. "test restore" .-> drill
    drill -- "result" --> hc
```

## Main decisions

- **A stolen host cannot destroy its backups.** The backup server accepts new snapshots and refuses
  to delete them. Retention runs on the server itself, out of reach of the family cloud host.
- **A backup counts only after a restore.** Every fourth week the restore drill reads part of both
  repositories, compares restored files with the originals and loads the database dump into a
  throwaway postgres ([ADR 0001](docs/adr/0001-restore-drill-runs-by-handoff.md)).
- **The services are not on the internet.** Immich, rest-server and the admin UIs answer on the
  Netbird overlay only ([ADR 0004](docs/adr/0004-admin-uis-reach-the-overlay-through-systemd-socket-proxyd.md)).
- **Each problem reaches a person once.** Healthchecks reports failed jobs and silent hosts, the
  Beszel hub reports hardware ([ADR 0003](docs/adr/0003-alerts-come-from-healthchecks-not-the-hosts.md)).
- **A missing disk stops the job, not the host.** Empty mountpoints are immutable, so a backup or
  Immich fails instead of filling the system disk.

## Try it

The lab deploys the whole system to two throwaway Ubuntu 24.04 VMs. It needs Ansible,
[Multipass](https://canonical.com/multipass) and an SSH key
([how to install them](docs/testing.md#1-install-the-tools)), but no accounts and no secrets.

```bash
git clone https://github.com/crow-arrow/family-cloud-ansible.git && cd family-cloud-ansible
ansible-galaxy collection install -r requirements.yml
make lab-up
make lab-run
make lab-test
```

`make lab-test` deploys a second time and fails if anything changed. Then it runs the backups, pulls
the cold disk, tries to delete snapshots, stops Immich, and restores from both repositories.
`make lab-destroy` removes the VMs.

## Use it on your own hosts

You need two Ubuntu Server 24.04 machines, or one if the only backup is a cold disk, at least one
backup disk, and accounts for Netbird and Healthchecks.

1. Choose a disk layout and copy `inventories/example` to `inventories/prod`.
2. Fill in the addresses, disks and secrets, then encrypt the vault files.
3. Run `make deploy`, or `make deploy-new-disk` for a new, empty disk.

The full steps, with a list of what to prepare, are in [docs/setup.md](docs/setup.md).

## Documentation

| Document | What is in it |
|---|---|
| [Setup](docs/setup.md) | Disk layouts (one or two backup disks), inventory, vault, playbook |
| [Architecture](docs/architecture.md) | Backups, restore drill, network access, admin UIs, roles |
| [Alerts](docs/alerts.md) | What is reported where, Healthchecks setup |
| [Testing](docs/testing.md) | Checks without a VM, the lab, restore scenarios |
| [RESTORE.md](RESTORE.md) | Steps to restore after a failure, with RTO and RPO |
| [Restore notes](docs/restore-notes.md) | RTO and RPO formulas, lab log, what is not verified yet |
| [Decisions](docs/adr/) | Four ADRs with the options that were rejected |
| [GLOSSARY.md](GLOSSARY.md) | The terms used in the code and the documents |

Real hostnames, addresses and secrets are not in git. The public files are `inventories/example/`
(placeholders) and `lab/` (test values for throwaway VMs).

## How this was built

This repository is built with human-in-the-loop agentic development: an AI coding agent (Claude Code)
writes most of the code and the documentation, I decide what to build, make the design decisions and
review the changes. The agent works under written project rules, for example no secrets in the
repository and `RESTORE.md` kept true to the code. Its work must pass the same checks as mine: the
CI, a second deploy in the lab that changes nothing, and the backup and restore scenarios of the lab
([Testing](docs/testing.md)).
