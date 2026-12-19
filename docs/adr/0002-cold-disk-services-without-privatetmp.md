# The services that mount the cold disk run without PrivateTmp

Every other service unit sets `PrivateTmp`, as the project rules ask. The orchestrator run
and the restore drill do not: `PrivateTmp` gives a service its own mount namespace, so a
mount or unmount of the cold disk inside it would never reach the host's shared one.
Backrest runs as a separate service and sees only mounts in that shared namespace: a cold
disk mounted by an orchestrator run with `PrivateTmp` would be invisible to it, and the
backup would find only the empty mountpoint and fail before any handoff. For the same
reason the cold disk would stay mounted on the host after a restore drill that took it
over.

Backrest itself keeps `PrivateTmp`: mounts made in the host's namespace propagate into an
isolated service, but not the other way. So Backrest sees the cold disk the orchestrator
run mounts on the host.

A test in the lab on systemd 255 showed how quietly this fails: test units with
`PrivateTmp` that mounted and unmounted the disk finished successfully, while nothing
changed on the host.

Verified in the lab (systemd 255, December 2026): with `PrivateTmp` on either service,
`make lab-verify` fails.

- **On the orchestrator run:** the weekly-c backup fails, as Backrest finds no repository
  on the empty mountpoint, and the check "Wait for the orchestrator run to hand the cold
  disk off to the restore drill" fails, as no handoff comes.
- **On the restore drill:** the drill itself passes, but the check "Check the cold disk is
  unmounted again" fails: the drill's unmount never reaches the host, and the cold disk
  stays mounted there.

Both services are root scripts that make their work directories with `mktemp` (mode 0700)
under `/var/tmp`, never with a fixed name in a shared directory, so the risk `PrivateTmp`
guards against is covered there.

## Considered Options

- **Mount through systemd** (`systemd-mount`, or starting a `.mount` unit), which mounts in
  the host's namespace and would let both services keep `PrivateTmp`. Rejected:
  - the cold disk would be handled by two mechanisms, systemd mounting it and the scripts
    deciding when and who, which makes it harder to tell who mounted the disk and who must
    unmount it, above all across a handoff;
  - the unmount logic the scripts already have (retries while the disk is busy, an alert
    when it stays mounted, the check that the disk is attached) would have to be rebuilt
    around systemd's error codes and timeouts;
  - with `mktemp` already in place, `PrivateTmp` would add little protection for that cost.

## Consequences

- A new service that mounts or unmounts the cold disk also has to go without `PrivateTmp`,
  and make its temporary files the same way. Any other service keeps `PrivateTmp`.
