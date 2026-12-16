"""Reads 'netbird status --json' on stdin and prints the daemon status
(Connected when the client is up), for notify-check. Run with "python3 -I".
"""

import json
import sys

print(json.load(sys.stdin).get("daemonStatus", ""))
