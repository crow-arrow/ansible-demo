#!/bin/bash
set -euo pipefail
backup_ip=$1
api_password_file=$2
admin_ui=$3
restic_bin=/var/lib/backrest/data/restic

work=$(mktemp -d /var/tmp/append-only-check.XXXXXX)
trap 'rm -rf --one-file-system -- "$work"; rm -f -- "$api_password_file"' EXIT
printf 'machine %s login admin password %s\n' "${admin_ui%:*}" "$(cat "$api_password_file")" > "$work/netrc"
rm -f -- "$api_password_file"

echo "=== $(date +%T) scenario 5 steps 10 and 11, P8: start nightly-b now, the API call of the button in the admin UI on the overlay"
for _ in $(seq 1 30); do
  if curl -fsS -o /dev/null --netrc-file "$work/netrc" "http://$admin_ui/"; then
    break
  fi
  sleep 2
done
start=$(date +%s)
curl -fsS --netrc-file "$work/netrc" -H 'Content-Type: application/json' \
  -d '{"value":"nightly-b"}' "http://$admin_ui/v1.Backrest/Backup"
echo
echo "TIME nightly-b: $(( $(date +%s) - start ))s"

while IFS= read -r line; do
  if [[ $line == *=* ]]; then
    export "${line?}"
  fi
done < /etc/restore-drill/remote-b.env
export RESTIC_REPOSITORY="rest:http://${backup_ip}:8000/family-cloud/"
"$restic_bin" snapshots --path /mnt/data </dev/null | tail -n 3

echo "=== $(date +%T) scenario 5 step 13: a test snapshot"
echo test > "$work/append-only-test"
out=$("$restic_bin" backup --tag append-only-test "$work/append-only-test" </dev/null)
id=$(sed -n 's/^snapshot \([0-9a-f]*\) saved$/\1/p' <<<"$out")
echo "test snapshot: $id"

echo "=== $(date +%T) scenario 5 steps 14 and 15: the delete must fail"
if "$restic_bin" forget "$id" </dev/null; then
  echo "ERROR: forget succeeded, the server is not append-only"
  exit 1
fi
grep -q "$id" <<<"$("$restic_bin" snapshots "$id" </dev/null)"
echo "OK: forget refused, the test snapshot stays"
echo "RESULT $id"
