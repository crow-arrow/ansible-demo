#!/bin/bash
set -euo pipefail
backup_ip=$1
password_file=$2
script=/home/ubuntu/deleted-photos.sh

work=$(mktemp -d /var/tmp/delete-photos.XXXXXX)
restored=""
cleanup() {
  rm -rf --one-file-system -- "$work"
  rm -f -- "$password_file" "$script"
  if [[ -n $restored ]]; then
    rm -rf --one-file-system -- "$restored"
  fi
}
trap cleanup EXIT
password=$(<"$password_file")
immich="http://$(hostname -I | awk '{print $1}'):2283/api"
printf 'machine 127.0.0.1 login admin password %s\n' "$password" > "$work/netrc"

field() {
  python3 -I -c 'import json, sys
value = json.load(sys.stdin)
for key in sys.argv[1].split("."):
    value = value[key]
print(value)' "$1"
}

login() {
  printf '{"email":"%s@example.com","password":"%s"}' "$1" "$password" |
    curl -fsS -H 'Content-Type: application/json' -d @- "$immich/auth/login" > "$work/session"
  echo "Authorization: Bearer $(field accessToken < "$work/session")" > "$work/$1.auth"
}

call() {
  local user=$1 method=$2 path=$3
  shift 3
  curl -fsS -X "$method" -H @"$work/$user.auth" -H 'Content-Type: application/json' "$immich$path" "$@"
}

upload() {
  curl -fsS -H @"$1" -F "assetData=@$2;type=image/jpeg" \
    --form-string fileCreatedAt=2024-07-01T12:00:00.000Z \
    --form-string fileModifiedAt=2024-07-01T12:00:00.000Z "$immich/assets" | field id
}

live_count() {
  docker exec immich_postgres psql -tA -U postgres -d immich -c "SELECT count(*) FROM asset WHERE id IN ($1)"
}

expect() {
  if [[ $2 != "$3" ]]; then
    echo "ERROR: $1: got '$2', expected '$3'"
    exit 1
  fi
  echo "OK: $1"
}

echo "=== $(date +%T) lab only: two owners, four photos, two albums"
login admin
printf '{"email":"second@example.com","name":"Lab Second","password":"%s"}' "$password" |
  call admin POST /admin/users -d @- > "$work/second.json"
second_id=$(field id < "$work/second.json")
login second
sample=$(find /mnt/data/immich/upload -name '*.jpg' -print -quit)
for name in a b c d; do
  { cat "$sample"; head -c 64 /dev/urandom; } > "$work/$name.jpg"
done
a=$(upload "$work/admin.auth" "$work/a.jpg")
b=$(upload "$work/admin.auth" "$work/b.jpg")
c=$(upload "$work/admin.auth" "$work/c.jpg")
d=$(upload "$work/second.auth" "$work/d.jpg")
vacation=$(call admin POST /albums -d "{\"albumName\":\"Lab vacation\",\"assetIds\":[\"$a\",\"$b\"]}" | field id)
party=$(call admin POST /albums -d "{\"albumName\":\"Lab party\",\"assetIds\":[\"$c\"]}" | field id)
call second DELETE /assets -d "{\"ids\":[\"$d\"]}"

echo "=== $(date +%T) lab only: a database dump and nightly-b, then the photos are deleted"
touch "$work/before-dump"
call admin POST /jobs -d '{"name":"backup-database"}'
for _ in $(seq 1 60); do
  if [[ -n $(find /mnt/data/immich/backups -name '*.sql.gz' -newer "$work/before-dump") ]]; then
    break
  fi
  sleep 1
done
sleep 3
curl -fsS --netrc-file "$work/netrc" -H 'Content-Type: application/json' \
  -d '{"value":"nightly-b"}' http://127.0.0.1:9898/v1.Backrest/Backup
echo
call admin DELETE /assets -d "{\"ids\":[\"$a\",\"$b\"]}"
call admin POST /trash/empty
call second POST /trash/empty
echo
call admin DELETE "/albums/$party"
for _ in $(seq 1 60); do
  if [[ $(live_count "'$a','$b','$d'") == 0 ]]; then
    break
  fi
  sleep 1
done
expect "Immich deleted three photos" "$(live_count "'$a','$b','$d'")" 0

echo "=== $(date +%T) scenario 1 steps 5 and 6, P1: open remote-b"
start=$(date +%s)
while IFS= read -r line; do
  if [[ $line == *=* ]]; then
    export "${line?}"
  fi
done < /etc/restore-drill/remote-b.env
export RESTIC_REPOSITORY="rest:http://${backup_ip}:8000/family-cloud/"
snapshot=$(/var/lib/backrest/data/restic snapshots --json --latest 1 --path /mnt/data </dev/null |
  python3 -I -c 'import json, sys; print(json.load(sys.stdin)[-1]["short_id"])')

echo "=== $(date +%T) scenario 1 steps 7 and 8: list the deleted photos and albums"
bash "$script" find "$snapshot" </dev/null | tee "$work/find.out"
restored=$(sed -n 's/^Directory: //p' "$work/find.out")
expect "the list has the three deleted photos" "$(cut -f3 "$restored/deleted-photos.tsv" | sort | xargs)" "a.jpg b.jpg d.jpg"
expect "the list has the deleted album" "$(cut -f1,2 "$restored/deleted-albums.tsv")" "Lab party"$'\t'"c.jpg"

echo "=== $(date +%T) scenario 1 steps 9 and 10: b.jpg is not wanted back, restore the others"
sed -i '/\tb\.jpg\t/d' "$restored/deleted-photos.tsv"
bash "$script" restore "$restored" </dev/null
cmp "$work/a.jpg" "$restored/admin@example.com/a.jpg"
cmp "$work/d.jpg" "$restored/second@example.com/d.jpg"
expect "only the wanted photos are restored" "$(find "$restored" -name '*.jpg' | wc -l)" 2
expect "the directory belongs to the admin" "$(stat -c %U "$restored")" "$SUDO_USER"
expect "the temporary database is gone" "$(docker ps -aq --filter name=deleted-photos-db)" ""
echo "TIME find-and-restore: $(( $(date +%s) - start ))s"

echo "=== $(date +%T) scenario 1 steps 12 and 13: each owner uploads with an upload-only API key"
for photo in admin/a second/d; do
  user=${photo%/*}
  call "$user" POST /api-keys -d '{"name":"restore","permissions":["asset.upload"]}' > "$work/key.json"
  echo "x-api-key: $(field secret < "$work/key.json")" > "$work/key"
  id=$(upload "$work/key" "$restored/$user@example.com/${photo#*/}.jpg")
  expect "$photo.jpg is in Immich again" "$(call "$user" GET "/assets/$id" | field isTrashed)" False
  expect "the key cannot read" "$(curl -s -o /dev/null -w '%{http_code}' -H @"$work/key" "$immich/assets/$id")" 403
  call "$user" DELETE "/api-keys/$(field apiKey.id < "$work/key.json")"
  if [[ $user == admin ]]; then
    a=$id
  fi
done

echo "=== $(date +%T) scenario 1 steps 14 and 15: the albums"
call admin PUT "/albums/$vacation/assets" -d "{\"ids\":[\"$a\"]}"
echo
party=$(call admin POST /albums -d "{\"albumName\":\"Lab party\",\"assetIds\":[\"$c\"]}" | field id)

echo "=== $(date +%T) lab only: remove the test photos, albums and the second user"
call admin DELETE "/albums/$vacation"
call admin DELETE "/albums/$party"
call admin DELETE /assets -d "{\"ids\":[\"$a\",\"$c\"],\"force\":true}"
call admin DELETE "/admin/users/$second_id" -d '{"force":true}' >/dev/null
