#!/usr/bin/env bash
# =====================================================================
#  restore.sh - disaster recovery: rebuild the database from a backup set
#  Sermsook Dental Clinic | IT321 Capstone | Student 202200246
#
#  Physical restore + point-in-time recovery (PITR):
#    1. take a nightly set (local, USB or off-site), check its SHA-256,
#       decrypt it and check the SHA-256 of every file inside;
#    2. off-site only: decrypt the off-site WAL copies into the WAL archive;
#    3. unpack the base backup into the EMPTY data volume;
#    4. tell PostgreSQL to replay the WAL archive up to the latest change
#       (or up to --target-time, e.g. just before an accidental delete).
#  Then start the database: it replays the WAL, opens, and is in service.
#
#  Run with the database STOPPED (see DR plan, runbook):
#    docker compose stop db backup
#    docker compose --profile restore run --rm restore [options]
#    docker compose up -d
#  Options
#    --from local|usb|offsite      where to take the set from (default local)
#    --set NAME|latest             which nightly set (default latest)
#    --target-time 'YYYY-MM-DD HH:MM:SS'   stop replay just BEFORE this time
#    --no-wal                      restore the base backup only (no replay)
#    --wipe                        empty a non-empty data volume first
# =====================================================================
set -uo pipefail

BACKUP_ROOT=${BACKUP_ROOT:-/backups}
USB_DIR=${USB_DIR:-/usb}
OFFSITE_DIR=${OFFSITE_DIR:-/offsite}
PGDATA_DIR=${PGDATA_DIR:-/var/lib/postgresql/data}
WAL_DIR=${WAL_DIR:-/var/lib/postgresql/wal_archive}           # same path inside the db container
DB_WAL_DIR=${DB_WAL_DIR:-/var/lib/postgresql/wal_archive}     # path written into restore_command
KEY_FILE=${KEY_FILE:-/secrets/backup.key}
LOG_DIR=${LOG_DIR:-$BACKUP_ROOT/logs}
export TZ=${TZ:-Asia/Bangkok}
umask 077

FROM=local; SET=latest; TARGET=""; WAL=1; WIPE=0
while [ $# -gt 0 ]; do
  case "$1" in
    --from) FROM=$2; shift 2;;
    --set) SET=$2; shift 2;;
    --target-time) TARGET=$2; shift 2;;
    --no-wal) WAL=0; shift;;
    --wipe) WIPE=1; shift;;
    *) echo "unknown option $1 (see the header of restore.sh)"; exit 2;;
  esac
done

ts()  { date '+%Y-%m-%d %H:%M:%S'; }
ms()  { date +%s%3N; }
ok()  { printf '%s  [ OK ] %s\n' "$(ts)" "$*"; }
log() { printf '%s  %s\n' "$(ts)" "$*"; }
die() { printf '%s  [FAIL] %s\n' "$(ts)" "$*"; exit 1; }
secs(){ awk -v a="$1" -v b="$2" 'BEGIN { printf "%.1f", (b - a) / 1000 }'; }
WORK=""; TEE_PID=""
cleanup() {
  [ -n "$WORK" ] && rm -rf "$WORK"
  if [ -n "$TEE_PID" ]; then exec 1>&- 2>&-; wait "$TEE_PID" 2>/dev/null; fi
}
trap cleanup EXIT
decrypt() { openssl enc -d -aes-256-cbc -pbkdf2 -iter 200000 -md sha256 -pass "file:$KEY_FILE" -in "$1" -out "$2"; }

case "$FROM" in local) SRC="$BACKUP_ROOT/local";; usb) SRC="$USB_DIR";; offsite) SRC="$OFFSITE_DIR";;
  *) echo "--from must be local, usb or offsite"; exit 2;; esac

mkdir -p "$LOG_DIR"
LOG="$LOG_DIR/restore_$(date +%Y%m%d_%H%M%S).log"
exec > >(tee -a "$LOG") 2>&1; TEE_PID=$!
T0=$(ms)
echo "====================================================================================="
echo " Sermsook Dental Clinic - DISASTER RECOVERY RESTORE"
echo " Started: $(ts)   from: $FROM ($SRC)   set: $SET   target: ${TARGET:-latest change in the WAL archive}"
echo "====================================================================================="

# --- 1. checks before touching anything ----------------------------------
[ -s "$KEY_FILE" ] || die "Encryption key not found at $KEY_FILE (copy it from the sealed envelope / password manager)"
[ -f "$PGDATA_DIR/postmaster.pid" ] && die "The database seems to be running ($PGDATA_DIR/postmaster.pid). Run: docker compose stop db backup"
if [ -n "$(ls -A "$PGDATA_DIR" 2>/dev/null)" ]; then
  [ "$WIPE" = 1 ] || die "Data volume $PGDATA_DIR is not empty. Take a fresh backup if possible, then re-run with --wipe."
fi
if [ "$SET" = latest ]; then
  # with --target-time: the newest set taken BEFORE the target (PITR needs a
  # base backup older than the moment we go back to)
  LIMIT="sermsook_99999999_999999"
  [ -n "$TARGET" ] && LIMIT="sermsook_$(date -d "$TARGET" +%Y%m%d_%H%M%S)" || true
  SET=$(ls -1 "$SRC" 2>/dev/null | grep -E '^sermsook_[0-9]{8}_[0-9]{6}\.tar\.enc$' | sort \
        | awk -v l="$LIMIT.tar.enc" '$0 < l' | tail -n 1); SET=${SET%.tar.enc}
fi
[ -n "$SET" ] && [ -f "$SRC/$SET.tar.enc" ] || die "No backup set found in $SRC"
ok "Using set $SET"

# --- 2. verify + decrypt ---------------------------------------------------
(cd "$SRC" && sha256sum -c "$SET.tar.enc.sha256") || die "The stored file fails its SHA-256 check - try another location (--from usb / offsite)"
ok "Encrypted file passes its SHA-256 check"
WORK=$(mktemp -d /tmp/sermsook_restore.XXXXXX)
decrypt "$SRC/$SET.tar.enc" "$WORK/$SET.tar" || die "Decryption failed - wrong key file?"
tar -C "$WORK" -xf "$WORK/$SET.tar" && rm -f "$WORK/$SET.tar" || die "tar extract failed"
(cd "$WORK/$SET" && sha256sum --quiet -c SHA256SUMS) || die "SHA-256 check of the files inside the set FAILED"
ok "Decrypted; SHA256 checksum match for all $(wc -l < "$WORK/$SET/SHA256SUMS") files"
grep -v '^#' "$WORK/$SET/manifest.txt" > "$LOG_DIR/manifest_$SET.txt" \
  && ok "Backup manifest (rows + SHA-256 per table) saved: logs/manifest_$SET.txt"

# --- 3. off-site: bring the WAL copies back --------------------------------
if [ "$FROM" != local ] && [ "$WAL" = 1 ] && [ -d "$OFFSITE_DIR/wal" ]; then
  mkdir -p "$WAL_DIR"; n=0
  for f in "$OFFSITE_DIR"/wal/*.gz.enc; do
    [ -e "$f" ] || continue
    b=$(basename "$f" .enc)
    [ -f "$WAL_DIR/$b" ] && continue
    decrypt "$f" "$WAL_DIR/.$b.part" && mv "$WAL_DIR/.$b.part" "$WAL_DIR/$b" && n=$((n + 1))
  done
  chown -R postgres:postgres "$WAL_DIR" 2>/dev/null
  ok "Off-site WAL: $n file(s) decrypted into the WAL archive (newest: $(ls -1 "$WAL_DIR" | grep -v history | tail -n 1))"
fi

# --- 4. unpack the base backup -------------------------------------------
if [ "$WIPE" = 1 ] && [ -n "$(ls -A "$PGDATA_DIR" 2>/dev/null)" ]; then
  find "$PGDATA_DIR" -mindepth 1 -delete && ok "Old contents of the data volume removed (--wipe)"
fi
mkdir -p "$PGDATA_DIR"
t=$(ms)
tar -C "$PGDATA_DIR" -xzf "$WORK/$SET/base/base.tar.gz" || die "Could not unpack base.tar.gz"
mkdir -p "$PGDATA_DIR/pg_wal"
tar -C "$PGDATA_DIR/pg_wal" -xzf "$WORK/$SET/base/pg_wal.tar.gz" || die "Could not unpack pg_wal.tar.gz"
ok "Base backup unpacked into $PGDATA_DIR ($(du -sh "$PGDATA_DIR" | cut -f1), $(secs "$t" "$(ms)") s)"

# --- 5. recovery settings -------------------------------------------------
AUTO="$PGDATA_DIR/postgresql.auto.conf"
touch "$AUTO"; sed -i -E '/^(restore_command|recovery_target|# sermsook restore)/d' "$AUTO"
{
  echo "# sermsook restore $(ts) from $SET"
  if [ "$WAL" = 1 ]; then
    echo "restore_command = 'gunzip -c $DB_WAL_DIR/%f.gz > %p'"
  else
    echo "restore_command = '/bin/false'"
    echo "recovery_target = 'immediate'"
  fi
  if [ -n "$TARGET" ]; then
    echo "recovery_target_time = '$TARGET $(date +%z | sed 's/\(..\)$/:\1/')'"
    echo "recovery_target_inclusive = off"
  fi
  echo "recovery_target_action = 'promote'"
} >> "$AUTO"
touch "$PGDATA_DIR/recovery.signal"
chown -R postgres:postgres "$PGDATA_DIR"; chmod 700 "$PGDATA_DIR"
ok "Recovery settings written: $(grep -E '^(restore_command|recovery_target)' "$AUTO" | tr '\n' ' ')"

echo "====================================================================================="
echo " RESTORE PREPARED in $(secs "$T0" "$(ms)") s.  Next:"
echo "   docker compose up -d                                   (PostgreSQL replays the WAL, then opens)"
echo "   docker compose logs db --tail 30                       (look for: 'database system is ready')"
echo "   docker compose --profile check run --rm checker        (expect 80 / 80)"
echo "   docker compose run --rm backup nightly                 (fresh backup of the recovered database)"
echo " Log: $LOG"
echo "====================================================================================="
