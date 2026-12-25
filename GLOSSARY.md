# Family cloud

A private photo cloud for one family on two hosts, with backups that are restored regularly to prove they work.

## Hosts and disks

A disk is named by its role. Disks A, B and C are the current disks in those roles; a new disk, such as a second cold disk D, takes one of the roles below.

**Family cloud host**:
The host that serves the family's photos and runs the backups and the hub.
_Avoid_: server, main server, NAS

**Backup server**:
A second host in another place that holds the remote backup disk.
_Avoid_: remote server, backup host

**Data disk**:
A disk on the family cloud host that holds the originals: the photos and the photo database dumps. Disk A is the current data disk.
_Avoid_: main disk, source disk

**Remote backup disk**:
A disk on the backup server, always online, holding a repository the family cloud host can add snapshots to but never delete from. Disk B is the current remote backup disk.
_Avoid_: offsite disk, disk B (for the role)

**Cold disk**:
A backup disk on the family cloud host that stays unmounted except while an orchestrator run or a restore drill uses it, so nothing on the running system can reach it the rest of the time. Disk C is the current cold disk.
_Avoid_: cold backup disk (a cold backup is a backup of a stopped system), cold-storage disk, disk C (for the role)

**Disk layout**:
Which backup disks the family has next to the data disk. There are three: **full** (a remote backup disk and a cold disk), **remote only** (a remote backup disk, no cold disk) and **cold only** (a cold disk, no backup server). A data disk with no backup disk is not a disk layout of the family cloud.
_Avoid_: setup, configuration, variant

## Access

**Overlay**:
The private network that joins the hosts and the family's devices; services listen on it and never on the internet.
_Avoid_: VPN, tunnel, mesh

**Peer**:
A device or host joined to the overlay.
_Avoid_: node, client

**Access policy**:
The rules that say which peer may reach which service over the overlay.
_Avoid_: firewall rules, ACL

**Admin**:
The person who runs the family cloud and the only one with access to the admin UIs.
_Avoid_: operator, root

**Admin UI**:
A web interface for managing a service, such as the Backrest or hub interface, reachable only from its own host or the overlay.
_Avoid_: dashboard, console

**Exit VPN**:
An optional VPN that sends a device's internet traffic out through the family cloud host, with no access to the overlay.
_Avoid_: VPN (alone), overlay

## Monitoring

**Hub**:
The Beszel server on the family cloud host that collects what the agents report and raises hardware alerts.
_Avoid_: monitoring server, Beszel (alone)

**Agent**:
The Beszel program on each host that reports its CPU, memory, disks and SMART status to the hub.
_Avoid_: collector, client

**Monitored job**:
Anything that reports its start, success or failure to Healthchecks, so that a failure or a missed run raises an alert: a plan, an orchestrator run, the restore drill, a service check or a heartbeat.
_Avoid_: check (Healthchecks' own word for it), job (alone)

**Heartbeat**:
A monitored job each host reports every few minutes; when it stops, Healthchecks raises the host-down alert.
_Avoid_: ping (alone), keepalive

**Alert**:
A message to a person about one problem, and one more when it is over, sent from exactly one place: Healthchecks for monitored jobs, the hub for hardware.
_Avoid_: warning, notification (for the message itself)

**Channel**:
Where alerts reach a person: a push message or an email.
_Avoid_: integration, target

## Backups

**Plan**:
A Backrest definition of what to back up and into which repository, such as `nightly-b` or `weekly-c`. A plan says what happens; it is not the act of running it.
_Avoid_: job, backup (for the definition)

**Repository**:
A restic store of snapshots, named after the disk it lives on: `remote-b` on the remote backup disk, `cold-c` on the cold disk. A repository is not the disk that holds it.
_Avoid_: disk, repo

**Orchestrator run**:
One weekly cycle for the cold disk: mount it, back up with the `weekly-c` plan, prune, run a repository check when one is due, then unmount the disk or hand it off.
_Avoid_: weekly-c (for the run), weekly-c run

**Handoff**:
An orchestrator run giving the cold disk, still mounted, to a restore drill that is due; the restore drill then unmounts the disk.
_Avoid_: hand-over, transfer

## Restore drill

**Restore drill**:
A practice restore from every repository that proves the backups can be restored.
_Avoid_: drill test, restore test, check

**Pass**:
A restore drill that succeeded, however it was started: after a handoff or by hand.
_Avoid_: success, OK run

**Drill interval**:
How long a pass counts for: about four weeks, so the restore drill comes after every fourth orchestrator run, or about every fourth week where there is no cold disk.
_Avoid_: drill period, schedule

**Due**:
The state of the restore drill when no pass has happened within the drill interval.
_Avoid_: overdue, scheduled

## Checks

**Repository check**:
A verification of a repository's structure and of a sample of its data.
_Avoid_: check, integrity check

**Service check**:
A probe that a family cloud service, such as the photo service or the hub, answers on the overlay.
_Avoid_: check, health check

## Lab

**Lab**:
Two throwaway virtual machines that stand in for the family cloud host and the backup server, where every change is deployed and tested.
_Avoid_: staging, test environment, sandbox

**Test value**:
A public, obviously fake setting used only in the lab and never reused anywhere else.
_Avoid_: dummy, default

**Notification sink**:
A lab stand-in for Healthchecks, the push service and the mail server that records every alert and report, so scenarios can check what reached a person.
_Avoid_: mock, fake Healthchecks

**Scenario**:
A lab test of one real situation from start to end, such as a pulled cold disk or a stopped photo service, judged by what reaches the notification sink.
_Avoid_: test case, check

## Recovery

**Snapshot**:
A restic record of the data disk at one time, stored in a repository.
_Avoid_: backup (for one snapshot), archive

**Restore**:
Copying files from a snapshot back to a disk.
_Avoid_: recovery (for this step), rollback

**Rebuild**:
Setting a host up again from nothing: a new install of the operating system, then the playbook.
_Avoid_: restore (for a host), reinstall

**RPO**:
The most data the family can lose in one failure, given as a time: from the last safe snapshot to the failure. Here it is the interval of a plan plus the time until its alert.
_Avoid_: data loss window

**RTO**:
The time from the start of a restore until the family can use the photo service again. Here it is the fixed restore time plus the data volume divided by the restore rate.
_Avoid_: downtime, recovery time

**Restore rate**:
How fast one repository gives back data during a restore, in gigabytes per hour. Each repository has its own restore rate. The restore drill measures it on a sample, the full restore on the whole snapshot.
_Avoid_: speed, throughput

**Fixed restore time**:
The part of the RTO that does not grow with the data: the rebuild, the playbook run, the database load and the checks.
_Avoid_: overhead, setup time

**Full restore**:
A restore of the whole latest snapshot to a clean computer, once a year, to measure the restore rate and to prove the restore steps.
_Avoid_: disaster recovery test, restore drill (a restore drill restores a sample only)
