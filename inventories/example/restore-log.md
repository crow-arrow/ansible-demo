# Restore log

The values of your hosts for the formulas in [docs/restore-notes.md](../../docs/restore-notes.md#rto-and-rpo).
Keep this file in your private inventory, not in a public repository.

## Parameters

| Symbol | Value | Date | Measured by |
|---|---|---|---|
| `V` | | | `du -sh /mnt/data` |
| `R_B` | | | full restore, restore drill |
| `R_C` | | | restore drill |
| `U_B` | | | first `nightly-b` |
| `W_C` | | | first orchestrator run |
| `T_1` ... `T_6` | | | run of the scenario |

## Runs

| Date | Scenario | Data volume | Fixed restore time | Restore time | Result |
|---|---|---|---|---|---|
| | | | | | |
