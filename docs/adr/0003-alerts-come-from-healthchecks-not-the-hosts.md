# Healthchecks alerts a person about monitored jobs; the hosts send no alerts themselves

Each problem reaches a person once, from one place. Every monitored job (the plans, the
orchestrator run, the restore drill, the service checks, the heartbeat) reports its start,
success or failure to Healthchecks, and only Healthchecks turns that into an alert. The
hosts send no push message or email for these. The hub alerts only about hardware (disk,
CPU, SMART), which Healthchecks cannot measure.

Why:

- **A dead host is silent.** A host that is down or offline cannot report its own failure,
  and a job that never started sends nothing. Only an outside watcher notices the silence.
- **One problem, one alert.** When the hosts sent their own messages next to Healthchecks,
  one failure arrived two or three times, which teaches people to ignore alerts.
- **Channels in one place.** Where alerts about monitored jobs go, a push message or an
  email, is set in the Healthchecks integrations; the scripts on the hosts need no mail or
  push credentials. Only the hub holds them, for its hardware alerts.

## Considered Options

- **The hosts send their own alerts**, through push and email channels, with Healthchecks
  alongside. Implemented first, then removed: it sent duplicates, and a dead host still
  sent nothing.
- **Everything through the hub**, including its host-down alert. Rejected: the hub runs on
  the family cloud host and cannot report that host's own failure.

## Consequences

- Alerts depend on an outside service, healthchecks.io. This is deliberate: the watcher must
  live outside the hosts it watches. A self-hosted Healthchecks in a third place could
  replace it without code changes, as only its address would change.
- A stopped agent is not reported: the hub has no host-down alert, and the heartbeat
  covers a host that is down.
