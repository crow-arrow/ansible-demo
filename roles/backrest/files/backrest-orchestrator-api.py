"""Reads Backrest API answers for backrest-orchestrator.sh, on stdin.

Run with "python3 -I": the orchestrator runs as root, and isolated mode keeps
modules of the current directory and PYTHONPATH out of it.

  statuses      GetOperations answer: prints one status per operation
  operation-id  DoRepoTask answer: prints the operation id, 0 when none
"""

import json
import sys


def main(argv):
    match argv:
        case ["statuses"]:
            for op in json.load(sys.stdin).get("operations", []):
                print(op.get("status", "STATUS_UNKNOWN"))
        case ["operation-id"]:
            print(json.load(sys.stdin).get("operationId", "0"))
        case _:
            sys.exit(__doc__)


if __name__ == "__main__":
    main(sys.argv[1:])
