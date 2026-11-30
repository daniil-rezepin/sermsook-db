#!/usr/bin/env bash
# =====================================================================
#  backup.sh - nightly backup, verification and copies (R1, R3, R4, R6, R10)
#  Sermsook Dental Clinic | IT321 Capstone | Student 202200246
#
#  Modes
#    nightly      full backup set, restore test into a scratch server,
#                 3 encrypted copies, retention, offline list   (default)
#    wal-sync     encrypt new archived WAL files to the off-site folder
#    verify NAME  decrypt a stored set and restore-test it again
#                 (NAME = set name, or "latest"; source: LOCATION=local|usb|offsite)
#    retention-test   show the retention rule on 400 days of dummy sets
#    manifest FILE    row count + SHA-256 of the 8 tables of the LIVE database
#    compare A B      compare two manifests (before / after a restore)
#    schedule     run forever: nightly at NIGHTLY_AT (+ catch-up after a
#                 power cut), wal-sync every WAL_SYNC_MIN minutes
#
#  One nightly set = sermsook_YYYYMMDD_HHMMSS.tar.enc (AES-256) containing
#    sermsook.dump    logical backup (pg_dump -Fc) - used for the restore test
#    roles.sql        roles and memberships, WITHOUT passwords
#    base/            physical base backup (pg_basebackup) - used for PITR
#    config/          postgresql.conf and pg_hba.conf
#    manifest.txt     row count + SHA-256 of every table, taken in the SAME
#                     snapshot as the dump
#    SHA256SUMS       SHA-256 of every file above
#
#  No password is written in this file. The database password comes from
#  the environment (PGPASSWORD, filled by docker compose from .env), and the
#  encryption key is a separate file (KEY_FILE) that is never copied with
#  the backups.
# =====================================================================
set -uo pipefail

# ---------------------------------------------------------------- settings
DB_HOST=${DB_HOST:-db}
DB_PORT=${DB_PORT:-5432}
DB_NAME=${DB_NAME:-sermsook}
DB_USER=${DB_USER:-backup_agent}
BACKUP_ROOT=${BACKUP_ROOT:-/backups}             # location 1: clinic laptop disk
USB_DIR=${USB_DIR:-/usb}                         # location 2: USB disk
OFFSITE_DIR=${OFFSITE_DIR:-/offsite}             # location 3: cloud-synced folder (off-site)
WAL_DIR=${WAL_DIR:-/var/lib/postgresql/wal_archive}
KEY_FILE=${KEY_FILE:-/secrets/backup.key}
CONFIG_DIR=${CONFIG_DIR:-/project/config}
OFFLINE_DIR=${OFFLINE_DIR:-/offline}             # R10 printable list
NIGHTLY_AT=${NIGHTLY_AT:-19:45}                  # clinic closes 19:30
WAL_SYNC_MIN=${WAL_SYNC_MIN:-10}
KEEP_DAILY_DAYS=${KEEP_DAILY_DAYS:-30}
KEEP_MONTHLY=${KEEP_MONTHLY:-12}
WAL_KEEP_DAYS=${WAL_KEEP_DAYS:-7}
LOOP_SECONDS=${LOOP_SECONDS:-30}
LOCAL_DIR="$BACKUP_ROOT/local"
LOG_DIR="$BACKUP_ROOT/logs"
STATE_DIR="$BACKUP_ROOT/state"
SCRATCH_PORT=5499
SCRATCH_DB=sermsook_restore_test

# the 8 tables of the S1 plan, each with its primary key (for a stable order)
TABLES="clinic.staff:staff_id clinic.patients:dn clinic.medical_history:dn
clinic.procedures:procedure_id clinic.appointments:appt_id clinic.treatments:treatment_id
clinic.payments:payment_id audit.audit_log:log_id"

for d in /usr/lib/postgresql/16/bin; do [ -d "$d" ] && PATH="$d:$PATH"; done
export PATH TZ=${TZ:-Asia/Bangkok}
umask 077                                         # every file we create: owner only

CONN="host=$DB_HOST port=$DB_PORT dbname=$DB_NAME user=$DB_USER sslmode=require connect_timeout=10 application_name=sermsook_backup"
REPL="host=$DB_HOST port=$DB_PORT user=$DB_USER sslmode=require connect_timeout=10 application_name=sermsook_basebackup"
# Same text format on the live server and on the scratch server, so the
# table checksums can be compared byte for byte.
HASH_SETTINGS="SET datestyle = 'ISO, YMD'; SET timezone = 'Asia/Bangkok'; SET extra_float_digits = 1; SET intervalstyle = 'postgres'; SET bytea_output = 'hex';"

# ---------------------------------------------------------------- helpers
ts()   { date '+%Y-%m-%d %H:%M:%S'; }
ms()   { date +%s%3N; }
log()  { printf '%s  %s\n' "$(ts)" "$*"; }
ok()   { printf '%s  [ OK ] %s\n' "$(ts)" "$*"; }
warn() { printf '%s  [WARN] %s\n' "$(ts)" "$*"; WARNINGS=$((WARNINGS + 1)); }
die()  { printf '%s  [FAIL] %s\n' "$(ts)" "$*"; FAILED=1; exit 1; }
secs() { awk -v a="$1" -v b="$2" 'BEGIN { printf "%.1f", (b - a) / 1000 }'; }
human(){ du -h "$1" 2>/dev/null | cut -f1; }
as_pg(){ if command -v gosu >/dev/null; then (cd /tmp && gosu postgres "$@"); else (cd /tmp && runuser -u postgres -- "$@"); fi; }
WARNINGS=0; FAILED=0; WORK=""; SCRATCH=""; TEE_PID=""

# Runs on every exit, also after a failure: stops the scratch server and
# deletes every decrypted (plaintext) file. Set again inside each mode,
# because a ( subshell ) does not inherit the EXIT trap.
cleanup() {
  [ -n "$SCRATCH" ] && [ -d "$SCRATCH" ] && { as_pg pg_ctl -D "$SCRATCH/data" -m immediate stop >/dev/null 2>&1; rm -rf "$SCRATCH"; }
  [ -n "$WORK" ] && [ -d "$WORK" ] && rm -rf "$WORK"     # plaintext never stays on disk
  [ "$LOCK_HELD" = 1 ] && rm -rf "$STATE_DIR/lock"
  if [ -n "$TEE_PID" ]; then exec 1>&- 2>&-; wait "$TEE_PID" 2>/dev/null; fi   # flush the log
}
trap cleanup EXIT
start_log() { exec > >(tee -a "$1") 2>&1; TEE_PID=$!; }
# One run at a time (scheduler + a manual run). mkdir is atomic on every file
# system, also on Windows folders mounted by Docker Desktop (flock may not be).
# A lock older than 60 min is left over from an interrupted run (power cut).
LOCK_HELD=0
take_lock() {
  local lk="$STATE_DIR/lock"
  if ! mkdir "$lk" 2>/dev/null; then
    if [ -n "$(find "$lk" -maxdepth 0 -mmin +60 2>/dev/null)" ]; then
      rm -rf "$lk"; mkdir "$lk" || die "Cannot take the lock $lk"; warn "Old lock removed (an earlier run was interrupted)"
    else die "Another backup is running (lock $lk is less than 60 min old)"; fi
  fi
  LOCK_HELD=1; echo $$ > "$lk/pid"
}

encrypt() { openssl enc -aes-256-cbc -pbkdf2 -iter 200000 -salt -md sha256 -pass "file:$KEY_FILE" -in "$1" -out "$2"; }
decrypt() { openssl enc -d -aes-256-cbc -pbkdf2 -iter 200000 -md sha256 -pass "file:${3:-$KEY_FILE}" -in "$1" -out "$2"; }

ensure_key() {
  if [ ! -s "$KEY_FILE" ]; then
    mkdir -p "$(dirname "$KEY_FILE")"
    openssl rand -base64 48 > "$KEY_FILE" && chmod 600 "$KEY_FILE"
    warn "New encryption key created: $KEY_FILE"
    warn "COPY IT NOW to the sealed envelope and the password manager (DR plan, section 3.6)."
    warn "Without this key no backup can ever be opened."
  fi
}

# table_hashes PSQL-ARGS...  -> lines "table|rows|sha256" for the 8 tables
hash_sql() {
  local t tbl key
  printf '%s\n' "$HASH_SETTINGS"
  for t in $TABLES; do
    tbl=${t%%:*}; key=${t##*:}
    printf "SELECT '%s' || '|' || count(*) || '|' || encode(sha256(convert_to(coalesce(string_agg(x::text, E'\\\\n' ORDER BY x.%s), ''), 'UTF8')), 'hex') FROM %s x;\n" "$tbl" "$key" "$tbl"
  done
}

# Location helpers ------------------------------------------------------
loc_dir() { case "$1" in local) echo "$LOCAL_DIR";; usb) echo "$USB_DIR";; offsite) echo "$OFFSITE_DIR";; esac; }
loc_ok()  { local d; d=$(loc_dir "$1"); mkdir -p "$d" 2>/dev/null && [ -w "$d" ]; }

copy_verified() {   # copy_verified SRC_DIR NAME DEST_DIR -> copies NAME.tar.enc + .sha256, checks SHA-256
  local src=$1 name=$2 dst=$3
  cp "$src/$name.tar.enc" "$dst/.$name.tar.enc.part" && mv "$dst/.$name.tar.enc.part" "$dst/$name.tar.enc" &&
  cp "$src/$name.tar.enc.sha256" "$dst/$name.tar.enc.sha256" &&
  (cd "$dst" && sha256sum --quiet -c "$name.tar.enc.sha256")
}

# retention: keep every set from the last KEEP_DAILY_DAYS days, plus the first
# set of each month for KEEP_MONTHLY months. Prints "keep NAME" / "delete NAME".
retention_plan() {   # retention_plan DIR NOW_EPOCH
  local dir=$1 now=$2 f name d y m age month_idx now_idx
  now_idx=$(( $(date -d "@$now" +%Y) * 12 + 10#$(date -d "@$now" +%m) - 1 ))
  declare -A first_of_month=()
  for f in $(ls -1 "$dir" 2>/dev/null | grep -E '^sermsook_[0-9]{8}_[0-9]{6}\.tar\.enc$' | sort); do
    m=${f:9:6}; [ -z "${first_of_month[$m]:-}" ] && first_of_month[$m]=$f
  done
  for f in $(ls -1 "$dir" 2>/dev/null | grep -E '^sermsook_[0-9]{8}_[0-9]{6}\.tar\.enc$' | sort); do
    name=${f%.tar.enc}; d=${f:9:8}; y=${d:0:4}; m=${d:4:2}
    age=$(( (now - $(date -d "${d:0:4}-${d:4:2}-${d:6:2} ${f:18:2}:${f:20:2}:${f:22:2}" +%s)) / 86400 ))
    month_idx=$(( 10#$y * 12 + 10#$m - 1 ))
    if [ "$age" -lt "$KEEP_DAILY_DAYS" ]; then echo "keep-daily $name"
    elif [ "${first_of_month[$y$m]}" = "$f" ] && [ $((now_idx - month_idx)) -lt "$KEEP_MONTHLY" ]; then echo "keep-monthly $name"
    else echo "delete $name"; fi
  done
}

apply_retention() {   # apply_retention LOCATION
  local dir kept=0 monthly=0 deleted=0 action name
  dir=$(loc_dir "$1")
  while read -r action name; do
    case "$action" in
      keep-daily) kept=$((kept + 1));;
      keep-monthly) monthly=$((monthly + 1));;
      delete) rm -f "$dir/$name.tar.enc" "$dir/$name.tar.enc.sha256"; deleted=$((deleted + 1)); log "   retention: deleted $1/$name";;
    esac
  done < <(retention_plan "$dir" "$(date +%s)")
  ok "Retention on $1: $kept daily + $monthly monthly sets kept, $deleted deleted"
}

# scratch server: a brand-new, empty PostgreSQL 16 instance in a temp folder
scratch_restore() {   # scratch_restore DIR_WITH_SET -> writes $DIR/restored.txt
  local set=$1 t0 t1 errs
  SCRATCH=$(mktemp -d /tmp/sermsook_scratch.XXXXXX)
  chown postgres:postgres "$SCRATCH"; chmod 700 "$SCRATCH"
  t0=$(ms)
  as_pg initdb -D "$SCRATCH/data" -U postgres --auth=trust --encoding=UTF8 --locale=C.UTF-8 >"$SCRATCH/initdb.log" 2>&1 \
    || { cat "$SCRATCH/initdb.log"; die "Scratch server: initdb failed"; }
  as_pg pg_ctl -D "$SCRATCH/data" -w -t 60 -l "$SCRATCH/server.log" \
        -o "-c listen_addresses='' -c unix_socket_directories=$SCRATCH -c port=$SCRATCH_PORT -c timezone=Asia/Bangkok" start >/dev/null \
    || { cat "$SCRATCH/server.log"; die "Scratch server: start failed"; }
  ok "Scratch server started (empty PostgreSQL $(as_pg postgres -V | awk '{print $3}'), socket only, port $SCRATCH_PORT)"
  local SP=(psql -X -q -A -t -h "$SCRATCH" -p $SCRATCH_PORT -U postgres)
  "${SP[@]}" -v ON_ERROR_STOP=1 -d postgres -c "CREATE DATABASE $SCRATCH_DB TEMPLATE template0 ENCODING 'UTF8' LOCALE_PROVIDER icu ICU_LOCALE 'th-TH' LOCALE 'C.UTF-8'" \
    || die "Scratch server: CREATE DATABASE failed"
  ok "Scratch database $SCRATCH_DB created (UTF-8, ICU th-TH)"
  "${SP[@]}" -d postgres -f "$set/roles.sql" >"$SCRATCH/roles.log" 2>&1
  errs=$(grep -c 'ERROR' "$SCRATCH/roles.log"); errs=${errs:-0}
  if [ "$errs" -le 1 ] && { [ "$errs" = 0 ] || grep -q 'role "postgres" already exists' "$SCRATCH/roles.log"; }; then
    ok "Roles restored from roles.sql ($(grep -c '^CREATE ROLE' "$set/roles.sql") roles; passwords are not in backups)"
  else cat "$SCRATCH/roles.log"; die "Scratch server: roles.sql had $errs errors"; fi
  pg_restore -h "$SCRATCH" -p $SCRATCH_PORT -U postgres -d $SCRATCH_DB --exit-on-error "$set/sermsook.dump" >"$SCRATCH/restore.log" 2>&1 \
    || { cat "$SCRATCH/restore.log"; die "pg_restore into $SCRATCH_DB failed"; }
  t1=$(ms)
  ok "pg_restore into $SCRATCH_DB completed with 0 errors in $(secs "$t0" "$t1") s (from empty server to restored data)"
  hash_sql | "${SP[@]}" -v ON_ERROR_STOP=1 -d $SCRATCH_DB > "$set/restored.txt" || die "Could not read the restored tables"
  RESTORE_SECONDS=$(secs "$t0" "$(ms)")
}

compare_manifest() { compare_files "$1/manifest.txt" "$1/restored.txt" "Source rows" "Restored rows"; }

compare_files() {   # compare_files FILE_A FILE_B LABEL_A LABEL_B -> 0 if all 8 tables are equal
  local fa=$1 fb=$2 la=${3:-Before} lb=${4:-After} bad=0 t src dst rs rd hs hd r h
  printf '\n    %-24s %14s %14s   %-6s %-8s %s\n' "Table" "$la" "$lb" "Rows" "SHA-256" "Table content SHA-256 (first 16)"
  printf '    %s\n' "------------------------------------------------------------------------------------------------"
  for t in $TABLES; do
    t=${t%%:*}
    src=$(grep "^$t|" "$fa"); dst=$(grep "^$t|" "$fb")
    rs=$(cut -d'|' -f2 <<<"$src"); rd=$(cut -d'|' -f2 <<<"$dst")
    hs=$(cut -d'|' -f3 <<<"$src"); hd=$(cut -d'|' -f3 <<<"$dst")
    [ -n "$rs" ] && [ "$rs" = "$rd" ] && r="✓" || { r="✗"; bad=1; }
    [ -n "$hs" ] && [ "$hs" = "$hd" ] && h="match" || { h="DIFFER"; bad=1; }
    printf '    %-24s %14s %14s   %-6s %-8s %s\n' "$t" "$rs" "${rd:-missing}" "$r" "$h" "${hs:0:16}"
  done
  TOTAL_SRC=$(awk -F'|' '/^(clinic|audit)\./ {s += $2} END {print s}' "$fa")
  TOTAL_DST=$(awk -F'|' '/^(clinic|audit)\./ {s += $2} END {print s}' "$fb")
  printf '    %-24s %14s %14s\n\n' "TOTAL (8 tables)" "$TOTAL_SRC" "$TOTAL_DST"
  return $bad
}

# =====================================================================
#  nightly
# =====================================================================
run_nightly() {
  local STAMP NAME T0 t s
  STAMP=$(date +%Y%m%d_%H%M%S); NAME="sermsook_$STAMP"
  mkdir -p "$LOCAL_DIR" "$LOG_DIR" "$STATE_DIR"
  LOG="$LOG_DIR/nightly_$STAMP.log"
  trap cleanup EXIT; start_log "$LOG"
  take_lock
  T0=$(ms)

  echo "====================================================================================="
  echo " Sermsook Dental Clinic - nightly backup and restore verification"
  echo " Set:        $NAME"
  echo " Started:    $(ts) ($TZ)"
  echo " Runs on:    $(hostname 2>/dev/null || cat /etc/hostname)   in a Docker container: $([ -f /.dockerenv ] && echo yes || echo no)"
  echo " Source:     $DB_USER@$DB_HOST:$DB_PORT/$DB_NAME (TLS)"
  echo " Locations:  local=$LOCAL_DIR  usb=$USB_DIR  offsite=$OFFSITE_DIR"
  echo " Retention:  daily $KEEP_DAILY_DAYS days + monthly $KEEP_MONTHLY months; WAL archive $WAL_KEEP_DAYS days"
  echo " Tools:      $(pg_dump --version), $(openssl version | cut -d' ' -f1-2)"
  echo "====================================================================================="

  # --- 1. preflight ------------------------------------------------------------
  log "STEP 1  Preflight"
  [ -n "${PGPASSWORD:-}" ] || die "PGPASSWORD is not set (docker compose fills it from .env)"
  ensure_key
  [ "$(stat -c %a "$KEY_FILE")" = 600 ] || warn "Key file permissions are $(stat -c %a "$KEY_FILE"), expected 600"
  s=$(psql "$CONN" -X -A -t -c "SELECT current_setting('server_version') || ' | ssl=' || (SELECT ssl FROM pg_stat_ssl WHERE pid = pg_backend_pid())::text || ' | archive_mode=' || current_setting('archive_mode')" 2>&1) \
    || die "Cannot connect: $s"
  ok "Connected with TLS: PostgreSQL $s"
  WORK=$(mktemp -d /tmp/sermsook_work.XXXXXX); mkdir -p "$WORK/$NAME"; local SET="$WORK/$NAME"

  # --- 2. R10 offline list ------------------------------------------------------
  log "STEP 2  Offline appointment list for the next 7 days (R10)"
  t=$(ms)
  if mkdir -p "$OFFLINE_DIR" 2>/dev/null && export_offline_list; then
    ok "Printable list written: $OFFLINE_DIR/next_7_days.html ($OFFLINE_ROWS appointments, $(secs "$t" "$(ms)") s)"
  else warn "Offline list could not be written"; fi

  # --- 3. consistent snapshot: manifest + logical dump --------------------------
  log "STEP 3  Logical backup (pg_dump) and table manifest from ONE snapshot"
  coproc SNAP { psql "$CONN" -X -q -A -t -v ON_ERROR_STOP=1 2>&1; }
  snap_sql() {
    printf '%s\n\\echo __END__\n' "$1" >&"${SNAP[1]}"
    local line
    while IFS= read -r -t 300 line <&"${SNAP[0]}"; do
      [ "$line" = "__END__" ] && return 0
      printf '%s\n' "$line"
    done
    return 1
  }
  snap_sql "BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY; SELECT pg_export_snapshot();" > "$WORK/snap.txt" || die "Could not open a snapshot: $(cat "$WORK/snap.txt")"
  local SNAPSHOT; SNAPSHOT=$(tail -n 1 "$WORK/snap.txt")
  ok "Snapshot exported: $SNAPSHOT (REPEATABLE READ, read-only)"
  t=$(ms)
  snap_sql "$(hash_sql)" > "$SET/manifest.txt" || die "Manifest query failed: $(cat "$SET/manifest.txt")"
  grep -q '|' "$SET/manifest.txt" || die "Manifest is empty"
  ok "Manifest: row count + SHA-256 of 8 tables ($(awk -F'|' '{s+=$2} END {print s}' "$SET/manifest.txt") rows, $(secs "$t" "$(ms)") s)"
  t=$(ms)
  pg_dump "$CONN" --snapshot="$SNAPSHOT" -Fc -Z 6 -f "$SET/sermsook.dump" || die "pg_dump failed"
  ok "pg_dump -Fc finished: sermsook.dump, $(human "$SET/sermsook.dump"), $(secs "$t" "$(ms)") s"
  printf 'COMMIT;\n\\q\n' >&"${SNAP[1]}"; wait "$SNAP_PID" 2>/dev/null
  pg_dumpall -d "$CONN" -l "$DB_NAME" --roles-only --no-role-passwords -f "$SET/roles.sql" 2>"$WORK/dumpall.err" \
    || die "pg_dumpall --roles-only failed: $(cat "$WORK/dumpall.err")"
  ok "Roles saved without passwords: roles.sql ($(grep -c '^CREATE ROLE' "$SET/roles.sql") roles)"

  # --- 4. physical base backup (PITR with the WAL archive) ---------------------
  log "STEP 4  Physical base backup (pg_basebackup) for point-in-time recovery (R1)"
  t=$(ms)
  pg_basebackup -d "$REPL" -D "$SET/base" -Ft -z -X stream -c fast --manifest-checksums=SHA256 \
                -l "sermsook nightly $STAMP" >"$WORK/basebackup.log" 2>&1 \
    || { cat "$WORK/basebackup.log"; die "pg_basebackup failed"; }
  ok "Base backup finished: base.tar.gz $(human "$SET/base/base.tar.gz") + pg_wal.tar.gz $(human "$SET/base/pg_wal.tar.gz"), $(secs "$t" "$(ms)") s"
  mkdir -p "$SET/config"; cp "$CONFIG_DIR"/postgresql.conf "$CONFIG_DIR"/pg_hba.conf "$SET/config/" 2>/dev/null \
    && ok "Server configuration copied into the set" || warn "Config files not found in $CONFIG_DIR"
  {
    echo "# Sermsook backup set $NAME"
    echo "# created $(ts) $TZ; snapshot $SNAPSHOT; server $DB_HOST:$DB_PORT"
    echo "# table|rows|sha256(rows as text, ordered by primary key)"
  } > "$WORK/header.txt"; cat "$WORK/header.txt" "$SET/manifest.txt" > "$WORK/m" && mv "$WORK/m" "$SET/manifest.txt"

  # --- 5. checksums -------------------------------------------------------------
  log "STEP 5  SHA-256 checksums of every file in the set"
  (cd "$SET" && find . -type f ! -name SHA256SUMS -print0 | sort -z | xargs -0 sha256sum > SHA256SUMS)
  sed 's/^/          /' "$SET/SHA256SUMS"
  (cd "$SET" && sha256sum --quiet -c SHA256SUMS) || die "Checksum self-check failed"
  ok "SHA256SUMS written and checked ($(wc -l < "$SET/SHA256SUMS") files)"

  # --- 6. encrypt ---------------------------------------------------------------
  log "STEP 6  Encrypt the set (AES-256-CBC, PBKDF2 200,000 rounds) (R6)"
  tar -C "$WORK" -cf "$WORK/$NAME.tar" "$NAME" || die "tar failed"
  local TAR_SHA; TAR_SHA=$(sha256sum "$WORK/$NAME.tar" | cut -d' ' -f1)
  encrypt "$WORK/$NAME.tar" "$WORK/$NAME.tar.enc" || die "Encryption failed"
  (cd "$WORK" && sha256sum "$NAME.tar.enc" > "$NAME.tar.enc.sha256")
  ok "Encrypted: $NAME.tar.enc ($(human "$WORK/$NAME.tar.enc")), SHA-256 $(cut -c1-16 "$WORK/$NAME.tar.enc.sha256")..."
  head -c 8 "$WORK/$NAME.tar.enc" | grep -q '^Salted__' && ok "File starts with the OpenSSL 'Salted__' header: no plain data visible"

  # --- 7. copy 1: local ---------------------------------------------------------
  log "STEP 7  Copy 1 of 3: local backup folder"
  copy_verified "$WORK" "$NAME" "$LOCAL_DIR" || die "Local copy failed checksum"
  ok "local:   $LOCAL_DIR/$NAME.tar.enc  sha256sum -c: OK"

  # --- 8. restore test FROM THE STORED COPY -------------------------------------
  log "STEP 8  Restore test: decrypt the stored local copy and restore it into a separate scratch server"
  local V="$WORK/verify"; mkdir -p "$V"
  decrypt "$LOCAL_DIR/$NAME.tar.enc" "$V/$NAME.tar" || die "Decryption of the stored copy failed"
  [ "$(sha256sum "$V/$NAME.tar" | cut -d' ' -f1)" = "$TAR_SHA" ] || die "Decrypted file differs from the original"
  ok "Decrypted copy is identical to the original (SHA-256 of the tar matches)"
  tar -C "$V" -xf "$V/$NAME.tar" || die "tar extract failed"
  (cd "$V/$NAME" && sha256sum -c SHA256SUMS) | sed 's/^/          /'
  (cd "$V/$NAME" && sha256sum --quiet -c SHA256SUMS) || die "SHA-256 check of the restored files FAILED"
  ok "SHA256 checksum match: all $(wc -l < "$V/$NAME/SHA256SUMS") files ✓"
  grep -v '^#' "$V/$NAME/manifest.txt" > "$V/$NAME/manifest.clean" && mv "$V/$NAME/manifest.clean" "$V/$NAME/manifest.txt"
  scratch_restore "$V/$NAME"
  if compare_manifest "$V/$NAME"; then
    ok "Exact row-count verification: 8 of 8 tables match ($TOTAL_SRC rows → $TOTAL_DST rows) ✓"
    ok "Table content SHA-256: 8 of 8 tables identical ✓"
  else
    die "Restored data does NOT match the source"
  fi
  local rs; rs=$(psql -X -A -t -h "$SCRATCH" -p $SCRATCH_PORT -U postgres -d $SCRATCH_DB -c \
     "SELECT count(*) FROM pg_trigger WHERE tgname = 'audit_row'")
  ok "Restored database also has its audit triggers ($rs) and roles; scratch server removed after the test"
  as_pg pg_ctl -D "$SCRATCH/data" -m fast stop >/dev/null 2>&1; rm -rf "$SCRATCH"; SCRATCH=""

  # --- 9. R6: the backup cannot be opened without the key ------------------------
  log "STEP 9  Try to open the backup with a wrong key (must fail) (R6)"
  openssl rand -base64 48 > "$WORK/wrong.key"
  if decrypt "$LOCAL_DIR/$NAME.tar.enc" "$WORK/wrong.tar" "$WORK/wrong.key" 2>/dev/null \
     && [ "$(sha256sum "$WORK/wrong.tar" | cut -d' ' -f1)" = "$TAR_SHA" ]; then
    die "The backup opened with a wrong key!"
  fi
  ok "Wrong key: decryption refused ('bad decrypt') ✓"

  # --- 10. copies 2 and 3 -------------------------------------------------------
  log "STEP 10 Copies 2 and 3: USB disk and off-site folder (every local set missing there is copied)"
  local L n f nm
  for L in usb offsite; do
    if ! loc_ok "$L"; then warn "$L: $(loc_dir "$L") not available - copy skipped (will catch up next run)"; continue; fi
    n=0
    for f in $(ls -1 "$LOCAL_DIR" | grep -E '^sermsook_.*\.tar\.enc$'); do
      nm=${f%.tar.enc}
      if [ ! -f "$(loc_dir "$L")/$f" ]; then
        copy_verified "$LOCAL_DIR" "$nm" "$(loc_dir "$L")" || die "$L copy of $nm failed checksum"; n=$((n + 1))
      fi
    done
    ok "$(printf '%-8s' "$L:") $(loc_dir "$L")/$NAME.tar.enc  sha256sum -c: OK ($n set(s) copied this run)"
  done

  # --- 11. retention ------------------------------------------------------------
  log "STEP 11 Retention: daily $KEEP_DAILY_DAYS days, monthly $KEEP_MONTHLY months (R4)"
  for L in local usb offsite; do loc_ok "$L" && apply_retention "$L"; done
  local before after
  before=$(ls -1 "$WAL_DIR" 2>/dev/null | wc -l)
  find "$WAL_DIR" -maxdepth 1 -type f -name '*.gz' -mtime +"$WAL_KEEP_DAYS" -delete 2>/dev/null
  after=$(ls -1 "$WAL_DIR" 2>/dev/null | wc -l)
  ok "WAL archive: $after files ($(du -sh "$WAL_DIR" 2>/dev/null | cut -f1)), $((before - after)) older than $WAL_KEEP_DAYS days removed"

  # --- 12. listing of the three locations ----------------------------------------
  log "STEP 12 Listing of all three locations (R4)"
  for L in local usb offsite; do
    loc_ok "$L" || continue
    echo "          [$L] $(loc_dir "$L")"
    ls -l "$(loc_dir "$L")" | grep -E 'sermsook_.*\.tar\.enc$' | awk '{printf "            %s %8s  %s\n", $1, $5, $9}'
  done

  date +%s > "$STATE_DIR/last_nightly_ok"; echo "$NAME" > "$STATE_DIR/last_set"
  echo "====================================================================================="
  printf ' RESULT: %s   set %s\n' "$([ "$WARNINGS" = 0 ] && echo 'SUCCESS' || echo "SUCCESS with $WARNINGS warning(s)")" "$NAME"
  printf ' Backup completed ✓   Restore completed ✓   SHA256 checksum match ✓   Row counts match exactly ✓\n'
  printf ' Restore test time %s s   Total run time %s s\n' "$RESTORE_SECONDS" "$(secs "$T0" "$(ms)")"
  echo " Log: $LOG"
  echo "====================================================================================="
}

export_offline_list() {
  local f="$OFFLINE_DIR/next_7_days.html" body
  body=$(psql "$CONN" -X -q -H -P footer=off -P 'tableattr=cellpadding=4' -c "SET datestyle='ISO, YMD';
    SELECT to_char(appt_time, 'Dy DD Mon HH24:MI') AS \"Time\", dn AS \"DN\", patient_name AS \"Name\",
           phone AS \"Phone\", purpose AS \"Purpose\" FROM clinic.v_next_7_days") || return 1
  OFFLINE_ROWS=$(grep -c '<tr valign' <<<"$body")        # data rows only (the header row is a plain <tr>)
  {
    echo '<!DOCTYPE html><html><head><meta charset="utf-8"><title>Appointments - next 7 days</title>'
    echo '<style>body{font-family:Tahoma,Arial,sans-serif;font-size:11px;margin:12mm}table{border-collapse:collapse;width:100%}'
    echo 'th,td{border:1px solid #888;text-align:left}th{background:#eee}@page{size:A4;margin:10mm}</style></head><body>'
    echo "<h3>Sermsook Dental Clinic - appointments $(date '+%a %d %b %Y') to $(date -d '+6 days' '+%a %d %b %Y')</h3>"
    echo "<p>Printed $(ts). Keep in the locked drawer; shred after 7 days (PDPA). Synthetic test data.</p>"
    echo "$body" | sed 's/<table border="1" cellpadding=4>/<table>/'
    echo '</body></html>'
  } > "$f.tmp" && mv "$f.tmp" "$f"
}

# =====================================================================
#  wal-sync: encrypted copies of archived WAL to the off-site folder
# =====================================================================
run_wal_sync() {
  mkdir -p "$LOG_DIR"; trap cleanup EXIT; start_log "$LOG_DIR/wal-sync_$(date +%Y%m%d).log"
  loc_ok offsite || { warn "off-site folder not available - WAL sync skipped"; exit 0; }
  ensure_key
  local dst="$OFFSITE_DIR/wal" n=0 f b
  mkdir -p "$dst"
  for f in "$WAL_DIR"/*.gz; do
    [ -e "$f" ] || continue
    b=$(basename "$f")
    [ -f "$dst/$b.enc" ] && continue
    encrypt "$f" "$dst/.$b.enc.part" && mv "$dst/.$b.enc.part" "$dst/$b.enc" && n=$((n + 1)) || warn "could not encrypt $b"
  done
  find "$dst" -maxdepth 1 -name '*.enc' -mtime +"$WAL_KEEP_DAYS" -delete
  log "wal-sync: $n new WAL file(s) encrypted to $dst ($(ls -1 "$dst" | wc -l) stored); newest: $(ls -1 "$dst" | tail -n 1)"
}

# =====================================================================
#  verify NAME: decrypt a stored set and restore-test it (monthly test)
# =====================================================================
run_verify() {
  local want=${1:-latest} src NAME
  src=$(loc_dir "${LOCATION:-local}")
  if [ "$want" = latest ]; then NAME=$(ls -1 "$src" | grep -E '^sermsook_.*\.tar\.enc$' | sort | tail -n 1); NAME=${NAME%.tar.enc}
  else NAME=$want; fi
  [ -n "$NAME" ] && [ -f "$src/$NAME.tar.enc" ] || die "Set '$want' not found in $src"
  mkdir -p "$LOG_DIR"; LOG="$LOG_DIR/verify_${NAME}_from_${LOCATION:-local}_$(date +%Y%m%d_%H%M%S).log"
  trap cleanup EXIT; start_log "$LOG"
  echo "===================================================================================="
  echo " Restore test of stored set $NAME from ${LOCATION:-local} ($src), $(ts)"
  echo "===================================================================================="
  (cd "$src" && sha256sum -c "$NAME.tar.enc.sha256") || die "Stored file fails its SHA-256 check"
  ok "Stored encrypted file passes SHA-256"
  WORK=$(mktemp -d /tmp/sermsook_work.XXXXXX)
  decrypt "$src/$NAME.tar.enc" "$WORK/$NAME.tar" || die "Decryption failed (wrong key?)"
  tar -C "$WORK" -xf "$WORK/$NAME.tar" || die "tar extract failed"
  (cd "$WORK/$NAME" && sha256sum --quiet -c SHA256SUMS) || die "SHA-256 check of files FAILED"
  ok "SHA256 checksum match: all $(wc -l < "$WORK/$NAME/SHA256SUMS") files ✓"
  grep -v '^#' "$WORK/$NAME/manifest.txt" > "$WORK/m" && mv "$WORK/m" "$WORK/$NAME/manifest.txt"
  scratch_restore "$WORK/$NAME"
  compare_manifest "$WORK/$NAME" || die "Restored data does NOT match the manifest"
  ok "Row counts match exactly and content SHA-256 identical for 8 of 8 tables ✓ (restore $RESTORE_SECONDS s)"
}

# =====================================================================
#  manifest FILE: row count + SHA-256 of the 8 tables of the live database,
#  read in one consistent snapshot (same format as manifest.txt in a set)
# =====================================================================
run_manifest() {
  local out=${1:?usage: backup.sh manifest FILE}
  mkdir -p "$(dirname "$out")"
  { echo "BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY;"; hash_sql; echo "COMMIT;"; } \
    | psql "$CONN" -X -q -A -t -v ON_ERROR_STOP=1 > "$out.tmp" 2>&1 \
    || { cat "$out.tmp"; rm -f "$out.tmp"; die "Could not read the live database"; }
  mv "$out.tmp" "$out"
  echo "Manifest of the live database, $(ts): $out"
  awk -F'|' '{ printf "    %-24s %8s rows   SHA-256 %s\n", $1, $2, $3 }' "$out"
  echo "    TOTAL                    $(awk -F'|' '{s += $2} END {print s}' "$out") rows in 8 tables"
}

# compare A B: are two manifests identical? (exit 0 = yes)
run_compare() {
  local a=${1:?usage: backup.sh compare FILE_A FILE_B} b=${2:?usage: backup.sh compare FILE_A FILE_B}
  [ -f "$a" ] || die "$a not found"; [ -f "$b" ] || die "$b not found"
  echo "Integrity check, $(ts)"
  echo "  A (before): $a"
  echo "  B (after):  $b"
  if compare_files "$a" "$b" "${LABEL_A:-Before}" "${LABEL_B:-After}"; then
    echo "  Exact row counts: 8 of 8 tables match ($TOTAL_SRC rows -> $TOTAL_DST rows) ✓"
    echo "  Table content SHA-256: 8 of 8 tables identical ✓"
    echo "  RESULT: 100% of the data recovered ✓"
  else
    echo "  RESULT: DIFFERENCES FOUND ✗"; return 1
  fi
}

# =====================================================================
#  retention-test: the rule on 400 days of dummy file names
# =====================================================================
run_retention_test() {
  local d now i plan
  d=$(mktemp -d); now=$(date -d "$(date +%Y-%m-%d) 21:00" +%s)
  for i in $(seq 0 399); do
    : > "$d/sermsook_$(date -d "@$((now - i * 86400 - 75 * 60))" +%Y%m%d_%H%M%S).tar.enc"
  done
  plan=$(retention_plan "$d" "$now")
  echo "Retention self-test: 400 nightly sets (one per day), today = $(date -d "@$now" '+%Y-%m-%d')"
  echo "  keep daily  : $(grep -c '^keep-daily' <<<"$plan")   (newest $(grep '^keep-daily' <<<"$plan" | tail -n 1 | cut -c21-28), oldest $(grep '^keep-daily' <<<"$plan" | head -n 1 | cut -c21-28))"
  echo "  keep monthly: $(grep -c '^keep-monthly' <<<"$plan")   ($(grep '^keep-monthly' <<<"$plan" | cut -c23-30 | tr '\n' ' '))"
  echo "  delete      : $(grep -c '^delete' <<<"$plan")"
  rm -rf "$d"
}

# =====================================================================
#  schedule: runs forever inside the backup container
# =====================================================================
run_schedule() {
  mkdir -p "$STATE_DIR" "$LOG_DIR"
  local w=0                                     # the database may still be starting
  until psql "$CONN" -X -q -A -t -c 'SELECT 1' >/dev/null 2>&1 || [ $w -ge 600 ]; do sleep 5; w=$((w + 5)); done
  log "Scheduler started: nightly at $NIGHTLY_AT, WAL sync every $WAL_SYNC_MIN min, catch-up if the last good backup is over 26 h old"
  local last_sync=0 last_ok today now hhmm next_try=0 due late
  while true; do
    now=$(date +%s); today=$(date +%Y%m%d); hhmm=$(date +%H:%M)
    last_ok=$(cat "$STATE_DIR/last_nightly_ok" 2>/dev/null || echo 0)
    late=$([ $((now - last_ok)) -gt $((26 * 3600)) ] && echo 1 || echo 0)
    due=0
    { [[ "$hhmm" > "$NIGHTLY_AT" || "$hhmm" == "$NIGHTLY_AT" ]] && [ "$(date -d "@$last_ok" +%Y%m%d)" != "$today" ]; } && due=1
    [ "$late" = 1 ] && due=1                      # laptop was off at backup time: catch up now
    if [ "$due" = 1 ] && [ "$now" -ge "$next_try" ]; then
      log "Starting nightly backup$([ "$late" = 1 ] && echo ' (catch-up: no good backup in the last 26 h)')"
      if ( run_nightly ) >/dev/null 2>&1; then log "Nightly backup OK ($(cat "$STATE_DIR/last_set"))"
      else log "Nightly backup FAILED - see $LOG_DIR; next try in 30 min"; next_try=$((now + 1800)); fi
    fi
    if [ $((now - last_sync)) -ge $((WAL_SYNC_MIN * 60)) ]; then
      ( run_wal_sync ); last_sync=$now
    fi
    sleep "$LOOP_SECONDS"
  done
}

case "${1:-nightly}" in
  nightly)        run_nightly ;;
  wal-sync)       run_wal_sync ;;
  verify)         run_verify "${2:-latest}" ;;
  retention-test) run_retention_test ;;
  schedule)       run_schedule ;;
  manifest)       run_manifest "${2:-}" ;;
  compare)        run_compare "${2:-}" "${3:-}" ;;
  *) echo "usage: backup.sh [nightly|wal-sync|verify [NAME|latest]|retention-test|schedule|manifest FILE|compare A B]"; exit 2 ;;
esac
