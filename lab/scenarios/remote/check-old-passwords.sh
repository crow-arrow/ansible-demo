#!/bin/bash
set -euo pipefail
password_file=$1
backup_ip=$2

work=$(mktemp -d /var/tmp/check-old-passwords.XXXXXX)
trap 'rm -rf --one-file-system -- "$work"; rm -f -- "$password_file"' EXIT
immich="http://$(hostname -I | awk '{print $1}'):2283/api"
printf 'machine %s login family-cloud password %s\n' "$backup_ip" "$(<"$password_file")" > "$work/rest-server"
printf 'machine 127.0.0.1 login admin password %s\n' "$(<"$password_file")" > "$work/backrest"

expect_code() {
  local expected=$1 what=$2 code
  shift 2
  code=$(curl -s -o /dev/null -w '%{http_code}' "$@")
  if [[ $code != "$expected" ]]; then
    echo "ERROR: $what: HTTP $code, expected $expected"
    exit 1
  fi
  echo "OK: $what: HTTP $code"
}

immich_login() {
  printf '{"email":"admin@example.com","password":"%s"}' "$1" > "$work/login"
  expect_code "$2" "$3" -H 'Content-Type: application/json' -d @"$work/login" "$immich/auth/login"
}

echo "=== $(date +%T) the old passwords after the rebuild"
expect_code 401 "old rest-server login" --netrc-file "$work/rest-server" "http://$backup_ip:8000/family-cloud/config"
expect_code 401 "old Backrest login" --netrc-file "$work/backrest" -H 'Content-Type: application/json' \
  -d '{}' http://127.0.0.1:9898/v1.Backrest/GetConfig

echo "=== $(date +%T) scenario 4 step 13: reset the Immich password"
old=$(<"$password_file")
immich_login "$old" 201 "Immich login from the restored database"
curl -fsS -H 'Content-Type: application/json' -d @"$work/login" "$immich/auth/login" > "$work/session"
user_id=$(python3 -I -c 'import json, sys; print(json.load(sys.stdin)["userId"])' < "$work/session")
python3 -I -c 'import json, sys; print("Authorization: Bearer " + json.load(sys.stdin)["accessToken"])' \
  < "$work/session" > "$work/auth"
printf '{"password":"%s-new"}' "$old" > "$work/reset"
curl -fsS -o /dev/null -X PUT -H @"$work/auth" -H 'Content-Type: application/json' -d @"$work/reset" \
  "$immich/admin/users/$user_id"
immich_login "$old" 401 "old Immich password"
immich_login "$old-new" 201 "new Immich password"
