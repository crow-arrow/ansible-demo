#!/bin/bash
set -euo pipefail

restic=/var/lib/backrest/data/restic
photos_path=/mnt/data/immich
temp_db=deleted-photos-db

usage() {
  cat <<'TEXT'
Find and restore photos that were deleted from Immich. RESTORE.md, scenario 1.
Run it as root on the family cloud host, in the shell of procedure P1.

  deleted-photos.sh find <snapshot ID>   list the photos and albums that Immich no longer has
  deleted-photos.sh restore <directory>  restore the photos listed in deleted-photos.tsv
TEXT
}

die() {
  echo "ERROR: $*" >&2
  exit 1
}

start_temp_db() {
  local image
  image=$(docker inspect --format '{{.Config.Image}}' immich_postgres)
  trap 'docker rm -f -v "$temp_db" >/dev/null 2>&1 || true' EXIT
  docker run -d --name "$temp_db" --network none -e POSTGRES_HOST_AUTH_METHOD=trust \
    -e POSTGRES_USER="$db_user" -e POSTGRES_DB="$db_name" "$image" >/dev/null
  for _ in $(seq 1 90); do
    if grep -q 'PostgreSQL init process complete' < <(docker logs "$temp_db" 2>&1) \
      && docker exec "$temp_db" pg_isready -q -U "$db_user" -d "$db_name"; then
      return 0
    fi
    sleep 2
  done
  die "the temporary database did not start"
}

live_query() {
  docker exec immich_postgres psql -tA -U "$db_user" -d "$db_name" -c "$1"
}

temp_psql() {
  docker exec -i "$temp_db" psql -q -tA -F $'\t' -U "$db_user" -d "$db_name" -v ON_ERROR_STOP=1 "$@"
}

find_deleted() {
  local snapshot=$1 dump dir
  db_user=$(docker exec immich_postgres printenv POSTGRES_USER)
  db_name=$(docker exec immich_postgres printenv POSTGRES_DB)

  dump=$("$restic" ls "$snapshot" "$photos_path/backups" | grep '\.sql\.gz$' | sort | tail -n 1) \
    || die "no database dump in snapshot $snapshot"
  echo "Database dump: $dump"
  start_temp_db
  "$restic" dump "$snapshot" "$dump" | gunzip | temp_psql --single-transaction >/dev/null
  {
    echo 'CREATE TABLE live_asset (id uuid); CREATE TABLE live_album (id uuid);'
    echo 'COPY live_asset FROM STDIN;'
    live_query 'SELECT id FROM asset'
    echo '\.'
    echo 'COPY live_album FROM STDIN;'
    live_query 'SELECT id FROM album WHERE "deletedAt" IS NULL'
    echo '\.'
  } | temp_psql

  dir=$(mktemp -d /var/tmp/restore-photos.XXXXXX)
  echo "$snapshot" > "$dir/snapshot"
  temp_psql > "$dir/deleted-photos.tsv" <<'SQL'
SELECT u.email, a."fileCreatedAt"::date, regexp_replace(a."originalFileName", '\s+', ' ', 'g'), a."originalPath",
       regexp_replace(coalesce(string_agg(DISTINCT al."albumName", ', '), ''), '\s+', ' ', 'g'),
       coalesce(a."deletedAt"::date::text, '')
FROM asset a
JOIN "user" u ON u.id = a."ownerId"
LEFT JOIN album_asset aa ON aa."assetId" = a.id
LEFT JOIN album al ON al.id = aa."albumId"
WHERE a.id NOT IN (SELECT id FROM live_asset)
GROUP BY u.email, a.id
ORDER BY 1, 2;
SQL
  temp_psql > "$dir/deleted-albums.tsv" <<'SQL'
SELECT regexp_replace(al."albumName", '\s+', ' ', 'g'), a."originalFileName", a."fileCreatedAt"::date
FROM album al
JOIN album_asset aa ON aa."albumId" = al.id
JOIN asset a ON a.id = aa."assetId"
WHERE al."deletedAt" IS NULL AND al.id NOT IN (SELECT id FROM live_album)
ORDER BY 1, 3;
SQL

  echo
  echo "Deleted photos: owner, date, name, albums, date when it went to the trash"
  cut -f1-3,5,6 "$dir/deleted-photos.tsv"
  echo
  echo "Deleted albums: album, photo, date"
  cat "$dir/deleted-albums.tsv"
  echo
  echo "Directory: $dir"
}

restore_listed() {
  local dir=$1 snapshot email name path out n
  [[ -f $dir/deleted-photos.tsv && -f $dir/snapshot ]] || die "$dir is not a directory made by 'find'"
  snapshot=$(<"$dir/snapshot")
  while IFS=$'\t' read -r email _ name path _; do
    name=${name##*/}
    mkdir -p "$dir/$email"
    out=$dir/$email/$name
    n=1
    while [[ -e $out ]]; do
      n=$((n + 1))
      out=$dir/$email/$n-$name
    done
    "$restic" dump "$snapshot" "$photos_path${path#/data}" > "$out" </dev/null
    echo "$out"
  done < "$dir/deleted-photos.tsv"
  chown -R "${SUDO_USER:-root}:" "$dir"
}

if [[ $# -ne 2 || ( $1 != find && $1 != restore ) ]]; then
  usage >&2
  exit 2
fi
[[ $(id -u) -eq 0 ]] || die "run as root"
[[ -n ${RESTIC_REPOSITORY:-} ]] || die "no repository is open: do procedure P1 of RESTORE.md in this shell first"
case $1 in
  find) find_deleted "$2" ;;
  restore) restore_listed "$2" ;;
esac
