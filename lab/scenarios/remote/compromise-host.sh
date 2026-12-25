#!/bin/bash
set -euo pipefail
password_file=$1

work=$(mktemp -d /var/tmp/compromise-host.XXXXXX)
trap 'rm -rf --one-file-system -- "$work"; rm -f -- "$password_file"' EXIT
printf 'machine 127.0.0.1 login admin password %s\n' "$(<"$password_file")" > "$work/netrc"

nightly_b() {
  curl -fsS --netrc-file "$work/netrc" -H 'Content-Type: application/json' \
    -d '{"value":"nightly-b"}' http://127.0.0.1:9898/v1.Backrest/Backup
  echo
}

echo "=== $(date +%T) the last good nightly-b"
nightly_b
echo "=== $(date +%T) the compromise: two photos deleted, then nightly-b again"
rm -v /mnt/data/photos/2023/IMG_01.jpg /mnt/data/photos/2024/IMG_02.jpg
nightly_b
