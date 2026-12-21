#!/bin/bash
set -euo pipefail

echo "=== $(date +%T) scenario 5 step 7: stop Backrest"
systemctl stop backrest.service

echo "=== $(date +%T) scenario 5 step 8: remove the ID of the old remote-b"
python3 -I - /var/lib/backrest/config.json <<'EOF'
import json, sys
path = sys.argv[1]
with open(path) as f:
    config = json.load(f)
for repo in config["repos"]:
    if repo["id"] == "remote-b":
        repo["guid"] = ""
with open(path, "w") as f:
    json.dump(config, f, indent=2)
EOF
python3 -I -c 'import json; print([(r["id"], bool(r.get("guid"))) for r in json.load(open("/var/lib/backrest/config.json"))["repos"]])'
