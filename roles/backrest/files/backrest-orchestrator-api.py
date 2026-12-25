"""Reads Backrest API answers for backrest-orchestrator.sh, on stdin.

Run with "python3 -I": the orchestrator runs as root, and isolated mode keeps
modules of the current directory and PYTHONPATH out of it.

  statuses             GetOperations answer: prints one status per operation
  backup-status SINCE  GetOperations answer: prints the status of the latest
                       finished backup started at SINCE (Unix time in ms) or
                       later, STATUS_UNKNOWN when there is none
  operation-id         DoRepoTask answer: prints the operation id, 0 when none
"""

import json
import sys

UNFINISHED = ("STATUS_PENDING", "STATUS_INPROGRESS")


def start_ms(op):
    return int(op.get("unixTimeStartMs", 0))


def backup_status(operations, since_ms):
    finished = [
        op
        for op in operations
        if "operationBackup" in op and op.get("status") not in UNFINISHED and start_ms(op) >= since_ms
    ]
    return max(finished, key=start_ms).get("status", "STATUS_UNKNOWN") if finished else "STATUS_UNKNOWN"


def main(argv):
    match argv:
        case ["statuses"]:
            for op in json.load(sys.stdin).get("operations", []):
                print(op.get("status", "STATUS_UNKNOWN"))
        case ["backup-status", since_ms]:
            print(backup_status(json.load(sys.stdin).get("operations", []), int(since_ms)))
        case ["operation-id"]:
            print(json.load(sys.stdin).get("operationId", "0"))
        case _:
            sys.exit(__doc__)


if __name__ == "__main__":
    main(sys.argv[1:])
