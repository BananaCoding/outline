#!/usr/bin/env bash
#
# Back up the Outline instance that runs on the Dokku server.
# Runs on the Mac. Streams the database dump and the uploaded files
# over SSH into ./tmp/<datetime>/ (or the folder given as $1).
#
# No secrets are read or written: access uses your SSH key and the
# server's own Dokku credentials.
#
# Settings (env vars, all optional):
#   OUTLINE_BACKUP_HOST    SSH host alias          (default: dell-local)
#   OUTLINE_DB_SERVICE     Dokku postgres service  (default: outline-db)
#   OUTLINE_STORAGE_ROOT   Dokku storage root      (default: /var/lib/dokku/data/storage)
#   OUTLINE_STORAGE_NAME   Uploads folder in root  (default: outline-data)
#
# Usage:
#   bin/backup-outline.sh [output-dir]

set -euo pipefail
umask 077

HOST="${OUTLINE_BACKUP_HOST:-dell-local}"
DB_SERVICE="${OUTLINE_DB_SERVICE:-outline-db}"
STORAGE_ROOT="${OUTLINE_STORAGE_ROOT:-/var/lib/dokku/data/storage}"
STORAGE_NAME="${OUTLINE_STORAGE_NAME:-outline-data}"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT_DIR="${1:-$REPO_ROOT/tmp/$(date +%Y%m%d-%H%M%S)}"
DB_FILE="$OUT_DIR/outline-db.dump"
FILES_FILE="$OUT_DIR/outline-files.tar.gz"
SSH=(ssh -o BatchMode=yes -o ConnectTimeout=15 "$HOST")

fail() {
  echo "ERROR: $*" >&2
  exit 1
}

for tool in ssh pg_restore tar shasum; do
  command -v "$tool" >/dev/null || fail "'$tool' is not installed."
done

if [ -e "$OUT_DIR" ]; then
  fail "$OUT_DIR already exists. Pick another folder."
fi

# Remove a half-written backup so it is never mistaken for a good one.
SUCCESS=0
cleanup_on_exit() {
  if [ "$SUCCESS" -ne 1 ]; then
    echo "Backup failed. Removing $OUT_DIR" >&2
    rm -rf -- "$OUT_DIR"
  fi
}
trap cleanup_on_exit EXIT

mkdir -p "$OUT_DIR"
echo "Backing up $HOST -> $OUT_DIR"

echo "1/3 Database ($DB_SERVICE)..."
"${SSH[@]}" "dokku postgres:export $(printf %q "$DB_SERVICE")" >"$DB_FILE"
[ -s "$DB_FILE" ] || fail "Database dump is empty."
TABLES=$(pg_restore --list "$DB_FILE" | grep -c ' TABLE ' || true)
[ "$TABLES" -gt 0 ] || fail "Database dump has no tables."

echo "2/3 Uploaded files ($STORAGE_ROOT/$STORAGE_NAME)..."
"${SSH[@]}" "sudo -n tar -czf - -C $(printf %q "$STORAGE_ROOT") $(printf %q "$STORAGE_NAME")" >"$FILES_FILE" \
  || fail "File archive failed. The SSH user needs passwordless sudo for tar."
FILE_COUNT=$(tar -tzf "$FILES_FILE" | grep -vc '/$' || true)

echo "3/3 Checksums..."
(cd "$OUT_DIR" && shasum -a 256 outline-db.dump outline-files.tar.gz >SHA256SUMS)

SUCCESS=1
echo
echo "Done: $OUT_DIR"
ls -lh "$OUT_DIR"
echo "Tables in dump: $TABLES"
echo "Uploaded files: $FILE_COUNT"
