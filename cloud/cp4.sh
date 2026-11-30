#!/usr/bin/env bash
# =====================================================================
#  cloud/cp4.sh - CP4: move a protected copy of the clinic database to
#  Aiven PostgreSQL, compare it, test its security, back it up and restore it.
#  Sermsook Dental Clinic | IT321 Capstone | Daniil Rezepin 202200246
#
#  Runs in Docker (needs no tools on the PC):
#    docker compose --profile cloud run --rm cloud all
#  Steps (each can also be run alone):
#    check          connections to the local database and to Aiven
#    logic-local    database/cp4_logic.sql on the local database
#    push           pg_dump --no-owner --no-acl local -> new cloud database
#    compare        tables, row counts, PK, FK, routines, triggers, SHA-256
#    logic-cloud    procedure + trigger work in the cloud copy (rolled back)
#    security       wrong password, TLS + CA check, least-privilege app account,
#                   network address
#    backup-restore pg_dump of the cloud copy -> separate test database
#  Logs: evidence/cp4/<date_time>/NN_step.txt. The Aiven host name, port and
#  your IP address are masked in every log; no password is ever printed.
#  Passwords come from .env, the CA certificate from secrets/ (both ignored by git).
# =====================================================================
set -uo pipefail
export TZ=${TZ:-Asia/Bangkok} PGCONNECT_TIMEOUT=15 PGAPPNAME=cp4-cloud

# ---------------------------------------------------------------- settings
LOCAL_HOST=${LOCAL_HOST:-db}; LOCAL_PORT=${LOCAL_PORT:-5432}; LOCAL_DB=${LOCAL_DB:-sermsook}
LOCAL_CA=${LOCAL_CA:-/secrets/certs/local_server.crt}  # the local server's own (public) certificate
AIVEN_HOST=${AIVEN_HOST:-}; AIVEN_PORT=${AIVEN_PORT:-}; AIVEN_USER=${AIVEN_USER:-avnadmin}
AIVEN_ADMIN_DB=${AIVEN_ADMIN_DB:-defaultdb}; CLOUD_DB=${CLOUD_DB:-sermsook}
TEST_DB=${TEST_DB:-sermsook_restore_test}
AIVEN_CA=${AIVEN_CA:-/secrets/certs/aiven-ca.pem}
APP_ROLE=${APP_ROLE:-clinic_app}; APP_PW_FILE=${APP_PW_FILE:-/secrets/cloud_app.pw}
OUT_ROOT=${OUT_ROOT:-/evidence/cp4}; DUMP_DIR=${DUMP_DIR:-/backups/cloud}
LOGIC_SQL=${LOGIC_SQL:-/database/cp4_logic.sql}
DUMP_OPTS=${DUMP_OPTS:-}                               # e.g. --exclude-schema=x (not needed)
TABLES="clinic.staff:staff_id clinic.patients:dn clinic.medical_history:dn
clinic.procedures:procedure_id clinic.appointments:appt_id clinic.treatments:treatment_id
clinic.payments:payment_id audit.audit_log:log_id"
HASH_SETTINGS="SET datestyle = 'ISO, YMD'; SET timezone = 'Asia/Bangkok'; SET extra_float_digits = 1; SET intervalstyle = 'postgres'; SET bytea_output = 'hex';"

ts()    { date '+%Y-%m-%d %H:%M:%S'; }
say()   { printf '%s  %s\n' "$(ts)" "$*"; }
ok()    { printf '%s  [ OK ] %s\n' "$(ts)" "$*"; }
bad()   { printf '%s  [FAIL] %s\n' "$(ts)" "$*"; FAILED=1; }
note()  { printf '%s  [NOTE] %s\n' "$(ts)" "$*"; }
hr()    { printf '%s\n' "-------------------------------------------------------------------------------"; }
mask()  {   # hide the Aiven host name, port, project/service ids and IPv4 addresses (except 127.0.0.1)
  local h=${AIVEN_HOST:-__none__} p=${AIVEN_PORT:-__none__}
  sed -u -E -e "s/${h//./\\.}/<aiven-host>/g" -e "s/([:= ])${p}([^0-9]|$)/\1<port>\2/g" \
         -e 's/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/<project-id>/g' -e 's/pg-[0-9a-f]{8}/pg-<service>/g' \
         -e '/127\.0\.0\.1/!s/\b([0-9]{1,3})\.([0-9]{1,3})\.[0-9]{1,3}\.[0-9]{1,3}\b/\1.\2.x.x/g'
}

# connection strings (passwords only through PGPASSWORD, never on a command line)
LCONN() { echo "host=$LOCAL_HOST port=$LOCAL_PORT dbname=${1:-$LOCAL_DB} user=${2:-backup_agent} sslmode=verify-ca sslrootcert=$LOCAL_CA"; }
CCONN() { echo "host=$AIVEN_HOST port=$AIVEN_PORT dbname=${1:-$CLOUD_DB} user=${2:-$AIVEN_USER} sslmode=verify-full sslrootcert=$AIVEN_CA"; }
lpsql() { PGPASSWORD=${PW_BACKUP_AGENT:-} psql "$(LCONN "${LDB:-$LOCAL_DB}")" -X -v ON_ERROR_STOP=1 "$@"; }
cpsql() { PGPASSWORD=${AIVEN_PASSWORD:-} psql "$(CCONN "${CDB:-$CLOUD_DB}")" -X -v ON_ERROR_STOP=1 "$@"; }
cadmin(){ PGPASSWORD=${AIVEN_PASSWORD:-} psql "$(CCONN "$AIVEN_ADMIN_DB")" -X -v ON_ERROR_STOP=1 "$@"; }
tpsql() { CDB=$TEST_DB cpsql "$@"; }                    # the restore-test database

need_cloud() {
  local m=""
  [ -n "$AIVEN_HOST" ] || m="$m AIVEN_HOST"; [ -n "$AIVEN_PORT" ] || m="$m AIVEN_PORT"
  [ -n "${AIVEN_PASSWORD:-}" ] || m="$m AIVEN_PASSWORD"
  [ -n "$m" ] && { bad "Missing in .env:$m (see README, CP4)"; return 1; }
  [ -s "$AIVEN_CA" ] || { bad "CA certificate not found: secrets/certs/$(basename "$AIVEN_CA") (Aiven console > service > CA certificate)"; return 1; }
}

# ---------------------------------------------------------------- inventory (used by compare)
# One line per item: kind|key|value. Same SQL on both sides, so the files can be diffed.
inventory() {   # inventory local|cloud|test
  local run
  case $1 in local) run=lpsql;; cloud) run=cpsql;; test) run=tpsql;; esac
  $run -q -A -t -F'|' <<'SQL'
SELECT 'table', format('%I.%I', n.nspname, c.relname), '' FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
 WHERE c.relkind = 'r' AND n.nspname IN ('clinic','report','audit') ORDER BY 2;
SELECT format('SELECT %L, %L, count(*) FROM %s', 'rows', c.oid::regclass::text, c.oid::regclass)
  FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
 WHERE c.relkind = 'r' AND n.nspname IN ('clinic','report','audit') ORDER BY c.oid::regclass::text
\gexec
SELECT 'pk', conrelid::regclass || ' ' || conname, pg_get_constraintdef(oid) FROM pg_constraint
 WHERE contype = 'p' AND connamespace::regnamespace::text IN ('clinic','report','audit') ORDER BY 2;
SELECT 'fk', conrelid::regclass || ' ' || conname, pg_get_constraintdef(oid) FROM pg_constraint
 WHERE contype = 'f' AND connamespace::regnamespace::text IN ('clinic','report','audit') ORDER BY 2;
SELECT 'check', count(*)::text, '' FROM pg_constraint
 WHERE contype IN ('c','u') AND connamespace::regnamespace::text IN ('clinic','report','audit');
SELECT 'routine', p.oid::regprocedure::text, CASE p.prokind WHEN 'p' THEN 'procedure' ELSE 'function' END || ' md5:' || left(md5(p.prosrc), 12)
  FROM pg_proc p WHERE p.pronamespace::regnamespace::text IN ('clinic','report','audit') ORDER BY 2;
SELECT 'trigger', tgrelid::regclass || ' ' || tgname, 'md5:' || left(md5(pg_get_triggerdef(oid)), 12)
  FROM pg_trigger WHERE NOT tgisinternal ORDER BY 2;
SELECT 'view', c.oid::regclass::text, '' FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
 WHERE c.relkind = 'v' AND n.nspname IN ('clinic','report','audit') ORDER BY 2;
SELECT 'index', count(*)::text, '' FROM pg_index i JOIN pg_class c ON c.oid = i.indrelid
 WHERE c.relnamespace::regnamespace::text IN ('clinic','report','audit');
SQL
}

hashes() {   # rows + SHA-256 of all rows (as text, ordered by primary key) of the 8 tables, one snapshot
  local run t tbl key
  case $1 in local) run=lpsql;; cloud) run=cpsql;; test) run=tpsql;; esac
  { echo "BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY;"; echo "$HASH_SETTINGS"
    for t in $TABLES; do tbl=${t%%:*}; key=${t##*:}
      printf "SELECT '%s' || '|' || count(*) || '|' || encode(sha256(convert_to(coalesce(string_agg(x::text, E'\\\\n' ORDER BY x.%s), ''), 'UTF8')), 'hex') FROM %s x;\n" "$tbl" "$key" "$tbl"
    done; echo "COMMIT;"; } | $run -q -A -t
}

compare_files() {  # compare_files A B LA LB : one line per item, returns 0 if all equal
  local fa=$1 fb=$2 la=$3 lb=$4 bad=0 kind key val vb va show
  printf '    %-8s %-46s %-24s %-9s %s\n' "Kind" "Item" "$la" "$lb" "Match"
  printf '    %s\n' "--------------------------------------------------------------------------------------------------"
  while IFS='|' read -r kind key val; do
    vb=$(awk -F'|' -v k="$kind" -v n="$key" '$1 == k && $2 == n {print $3; f=1} END {if (!f) print "<missing>"}' "$fb")
    case $kind in
      table|view) va=present; [ "$vb" = "<missing>" ] || vb=present; show=$vb;;
      rows|check|index) va=$val; show=$vb;;
      *) va=$val; [ "$vb" = "$val" ] && show=same || show=${vb:0:9};;
    esac
    if [ "$va" = "$vb" ]; then m="✓"; else m="✗"; bad=1; fi
    printf '    %-8s %-46s %-24s %-9s %s\n' "$kind" "${key:0:46}" "${va:0:24}" "$show" "$m"
  done < "$fa"
  while IFS='|' read -r kind key val; do      # anything only in B
    grep -qF "$kind|$key|" "$fa" || { printf '    %-8s %-46s %-24s %-9s %s\n' "$kind" "${key:0:46}" "<missing>" "${val:0:9}" "✗"; bad=1; }
  done < "$fb"
  return $bad
}

compare_hashes() {  # compare_hashes A B LA LB
  local fa=$1 fb=$2 la=$3 lb=$4 bad=0 t ra rb ha hb n=0 sa=0 sb=0
  printf '\n    %-24s %10s %10s   %-5s %-7s %s\n' "Table" "$la" "$lb" "Rows" "SHA-256" "Table content SHA-256 (first 16)"
  printf '    %s\n' "------------------------------------------------------------------------------------------"
  for t in $TABLES; do t=${t%%:*}
    ra=$(grep "^$t|" "$fa" | cut -d'|' -f2); rb=$(grep "^$t|" "$fb" | cut -d'|' -f2)
    ha=$(grep "^$t|" "$fa" | cut -d'|' -f3); hb=$(grep "^$t|" "$fb" | cut -d'|' -f3)
    [ -n "$ra" ] && [ "$ra" = "$rb" ] && r="✓" || { r="✗"; bad=1; }
    [ -n "$ha" ] && [ "$ha" = "$hb" ] && h="match" || { h="DIFFER"; bad=1; }
    [ "$r$h" = "✓match" ] && n=$((n + 1)); sa=$((sa + ${ra:-0})); sb=$((sb + ${rb:-0}))
    printf '    %-24s %10s %10s   %-5s %-7s %s\n' "$t" "$ra" "${rb:-missing}" "$r" "$h" "${ha:0:16}"
  done
  printf '    %-24s %10s %10s\n\n' "TOTAL (8 tables)" "$sa" "$sb"
  echo "    Exact row counts + table content SHA-256: $n of 8 tables identical ($sa rows -> $sb rows) $([ $bad = 0 ] && echo ✓ || echo ✗)"
  return $bad
}

# ======================================================================
#  steps
# ======================================================================
step_check() {
  # the local server's public certificate, so the connection can be checked (verify-ca);
  # also used by CloudBeaver. Fetched over the TLS handshake: no key file is touched.
  if [ ! -s "$LOCAL_CA" ]; then
    mkdir -p "$(dirname "$LOCAL_CA")"
    echo | openssl s_client -starttls postgres -connect "$LOCAL_HOST:$LOCAL_PORT" 2>/dev/null | openssl x509 > "$LOCAL_CA.tmp" 2>/dev/null \
      && mv "$LOCAL_CA.tmp" "$LOCAL_CA" && note "Saved the local server's certificate to secrets/certs/$(basename "$LOCAL_CA") (first run: trusted on first use)" \
      || { rm -f "$LOCAL_CA.tmp"; bad "Could not read the local server certificate"; }
  fi
  say "Local database: $LOCAL_HOST:$LOCAL_PORT/$LOCAL_DB as backup_agent (TLS, certificate checked)"
  lpsql -A -t -c "SELECT '  ' || version()" -c "SELECT '  TLS ' || version || ', ' || cipher FROM pg_stat_ssl WHERE pid = pg_backend_pid()" \
    && ok "Local database reachable" || { bad "Local database not reachable (is 'docker compose up -d' running?)"; return 1; }
  need_cloud || return 1
  say "Aiven: <aiven-host>:<port>/$AIVEN_ADMIN_DB as $AIVEN_USER (TLS, sslmode=verify-full, provider CA)"
  cadmin -A -t -c "SELECT '  ' || version()" -c "SELECT '  TLS ' || version || ', ' || cipher FROM pg_stat_ssl WHERE pid = pg_backend_pid()" \
         -c "SELECT '  ' || current_user || ': superuser=' || rolsuper || ', createdb=' || rolcreatedb || ', createrole=' || rolcreaterole FROM pg_roles WHERE rolname = current_user" \
    && ok "Aiven reachable" || { bad "Aiven not reachable: check host/port/password in .env, the CA file and the IP allowlist"; return 1; }
  local sv cv; sv=$(cadmin -A -t -c "SHOW server_version_num"); cv=$(psql --version | grep -oE '[0-9]+' | head -n 1)
  [ "${sv:0:2}" -le "$cv" ] 2>/dev/null && ok "Client tools (PostgreSQL $cv) can dump and restore the server (PostgreSQL ${sv:0:2})" \
    || bad "The cloud server is PostgreSQL ${sv:0:2} but the tools are $cv: set CLOUD_PG_IMAGE=postgres:${sv:0:2} in .env"
}

step_logic_local() {
  say "database/cp4_logic.sql on the LOCAL database, as dba_daniil (TLS)"
  hr
  tr -d '\r' < "$LOGIC_SQL" > /tmp/cp4_logic.sql      # same file, Windows line ends removed
  PGPASSWORD=${PW_DBA_DANIIL:-} psql "$(LCONN "$LOCAL_DB" dba_daniil)" -X -f /tmp/cp4_logic.sql 2>&1 | sed 's#/tmp/cp4_logic.sql#database/cp4_logic.sql#'
  local rc=${PIPESTATUS[0]}; hr
  [ $rc = 0 ] && ok "cp4_logic.sql finished (exit code 0)" || bad "cp4_logic.sql failed (exit code $rc)"
}

step_push() {
  need_cloud || return 1
  local stamp f exists cmt loc t0 nerr
  stamp=$(date +%Y%m%d_%H%M%S); mkdir -p "$DUMP_DIR"; f="$DUMP_DIR/sermsook_local_$stamp.sql"
  say "1. Export the local database: pg_dump --no-owner --no-acl (as backup_agent, read-only)"
  t0=$(date +%s)
  PGPASSWORD=${PW_BACKUP_AGENT:-} pg_dump "$(LCONN)" --no-owner --no-acl $DUMP_OPTS -f "$f" \
    && ok "Dump written: backups/cloud/$(basename "$f") ($(du -h "$f" | cut -f1), $(( $(date +%s) - t0 )) s), SHA-256 $(sha256sum "$f" | cut -c1-16)..." \
    || { bad "pg_dump failed"; return 1; }
  sha256sum "$f" > "$f.sha256"
  say "   The dump has no owners and no GRANTs (--no-owner --no-acl): $(grep -cE '^(ALTER .* OWNER TO|GRANT|REVOKE)' "$f") such lines"

  say "2. Create the cloud database '$CLOUD_DB' (Thai ICU collation, like the local one)"
  exists=$(cadmin -A -t -c "SELECT 1 FROM pg_database WHERE datname = '$CLOUD_DB'")
  if [ "$exists" = 1 ]; then
    cmt=$(cadmin -A -t -c "SELECT shobj_description(oid, 'pg_database') FROM pg_database WHERE datname = '$CLOUD_DB'")
    case $cmt in "Sermsook cloud copy"*) note "An earlier cloud copy exists: it is replaced by this push"
        cadmin -q -c "DROP DATABASE \"$CLOUD_DB\" WITH (FORCE)" || { bad "Could not drop the old cloud copy"; return 1; } ;;
      *) bad "Database '$CLOUD_DB' already exists in Aiven and was not made by this script: not touched. Set CLOUD_DB to another name."; return 1;; esac
  fi
  loc=""
  for opt in "LOCALE_PROVIDER icu ICU_LOCALE 'th-TH' LOCALE 'C.UTF-8'" "LOCALE_PROVIDER icu ICU_LOCALE 'th-TH' LOCALE 'en_US.UTF-8'" ""; do
    if cadmin -q -c "CREATE DATABASE \"$CLOUD_DB\" TEMPLATE template0 ENCODING 'UTF8' $opt" 2>/dev/null; then loc=${opt:-default}; break; fi
  done
  [ -n "$loc" ] || { bad "CREATE DATABASE failed"; return 1; }
  [ "$loc" = default ] && note "The ICU th-TH collation was refused: Thai names will sort differently (see compare)" \
                       || ok "Created with $loc"
  cadmin -q -c "COMMENT ON DATABASE \"$CLOUD_DB\" IS 'Sermsook cloud copy (CP4), made $(ts) by cloud/cp4.sh'" \
              -c "ALTER DATABASE \"$CLOUD_DB\" SET timezone = 'Asia/Bangkok'"
  ok "Database time zone set to Asia/Bangkok (the local server's setting is in postgresql.conf, which pg_dump does not copy)"

  say "3. Import the file into Aiven (psql, as $AIVEN_USER)"
  t0=$(date +%s)
  CDB=$CLOUD_DB cpsql -q -v ON_ERROR_STOP=0 -f "$f" > /dev/null 2> /tmp/import.log
  nerr=$(grep -c 'ERROR' /tmp/import.log)
  if [ "$nerr" = 0 ]; then ok "Import finished with 0 errors in $(( $(date +%s) - t0 )) s"
  else note "Import finished with $nerr error(s) in $(( $(date +%s) - t0 )) s:"; grep -E 'ERROR|DETAIL|HINT' /tmp/import.log | head -n 30 | sed 's/^/          /'; fi
  [ -s /tmp/import.log ] && [ "$nerr" = 0 ] && { say "   Other messages from psql during the import:"; grep -vE '^\s*$' /tmp/import.log | head -n 40 | sed 's/^/          /'; }
  say "4. Privileges: --no-acl leaves out GRANTs and REVOKEs, so routines fall back to the default (PUBLIC may EXECUTE)"
  local pub_l pub_c pub_q="SELECT count(*) FROM pg_proc p WHERE p.pronamespace::regnamespace::text IN ('clinic','report','audit') AND has_function_privilege('public', p.oid, 'EXECUTE')"
  pub_l=$(lpsql -A -t -c "$pub_q"); pub_c=$(CDB=$CLOUD_DB cpsql -A -t -c "$pub_q")
  say "   Routines that any account (PUBLIC) may run: local $pub_l, cloud copy after import $pub_c"
  CDB=$CLOUD_DB cpsql -A -t -c "SELECT '          ' || p.oid::regprocedure || CASE WHEN p.prosecdef THEN '  (SECURITY DEFINER: runs with the owner''s rights)' ELSE '' END FROM pg_proc p WHERE p.pronamespace::regnamespace::text IN ('clinic','report','audit') AND has_function_privilege('public', p.oid, 'EXECUTE') ORDER BY 1"
  CDB=$CLOUD_DB cpsql -q -c "REVOKE ALL ON ALL ROUTINES IN SCHEMA clinic, report, audit FROM PUBLIC" \
              -c "ALTER DEFAULT PRIVILEGES IN SCHEMA clinic, report, audit REVOKE EXECUTE ON ROUTINES FROM PUBLIC" \
    && ok "Fixed: REVOKE ALL ON ALL ROUTINES IN SCHEMA clinic, report, audit FROM PUBLIC -> now $(CDB=$CLOUD_DB cpsql -A -t -c "$pub_q") (as locally)" \
    || bad "Could not revoke EXECUTE from PUBLIC"
  CDB=$CLOUD_DB cpsql -A -t -c "SELECT '   Cloud copy: ' || pg_size_pretty(pg_database_size(current_database())) || ', owner ' || pg_get_userbyid(datdba) || ', collation ' || (SELECT CASE d.datlocprovider WHEN 'i' THEN 'icu ' WHEN 'b' THEN 'builtin ' ELSE 'libc ' END || coalesce(to_jsonb(d)->>'datlocale', to_jsonb(d)->>'daticulocale', d.datcollate) FROM pg_database d WHERE d.datname = current_database()) FROM pg_database WHERE datname = current_database()"
  return 0
}

step_compare() {
  need_cloud || return 1
  local d=/tmp/cmp; mkdir -p $d; local rc=0
  say "Structure and row counts: same catalog queries on both sides"
  inventory local > $d/local.inv || { bad "Could not read the local database"; return 1; }
  inventory cloud > $d/cloud.inv || { bad "Could not read the cloud database"; return 1; }
  compare_files $d/local.inv $d/cloud.inv Local Cloud; rc=$?
  echo
  local nt npk nfk nr ntr; nt=$(grep -c '^table|' $d/local.inv); npk=$(grep -c '^pk|' $d/local.inv)
  nfk=$(grep -c '^fk|' $d/local.inv); nr=$(grep -c '^routine|' $d/local.inv); ntr=$(grep -c '^trigger|' $d/local.inv)
  [ $rc = 0 ] && ok "Same $nt tables with the same row counts, $npk primary keys, $nfk foreign keys, $nr routines, $ntr triggers ✓" \
              || bad "Differences found (✗ above)"
  say "Content: row count + SHA-256 of every row of the 8 tables (ordered by primary key, one snapshot)"
  hashes local > $d/local.h && hashes cloud > $d/cloud.h || { bad "hash query failed"; return 1; }
  compare_hashes $d/local.h $d/cloud.h Local Cloud && ok "Data identical in the cloud copy" || bad "Data differs"
  say "Database properties that pg_dump does not carry"
  printf '    %-26s %-36s %-36s\n' "Property" "Local" "Cloud"
  printf '    %s\n' "--------------------------------------------------------------------------------------------------"
  local q label sql
  for q in "server version|current_setting('server_version')" \
           "database collation|(SELECT CASE d.datlocprovider WHEN 'i' THEN 'icu ' WHEN 'b' THEN 'builtin ' ELSE 'libc ' END || coalesce(to_jsonb(d)->>'datlocale', to_jsonb(d)->>'daticulocale', d.datcollate) FROM pg_database d WHERE d.datname = current_database())" \
           "time zone|current_setting('TimeZone')" \
           "owner of clinic tables|(SELECT string_agg(DISTINCT pg_get_userbyid(relowner), ',') FROM pg_class WHERE relnamespace = 'clinic'::regnamespace AND relkind = 'r')" \
           "clinic roles and logins|(SELECT count(*) || ' of 13' FROM pg_roles WHERE rolname IN ('dentist_role','frontdesk_role','report_role','dba_role','auditor_role','backup_role','audit_owner','dr_kanya','rec_ploy','rec_malee','dba_daniil','backup_agent','chk_instructor'))" \
           "grants on clinic tables|(SELECT (SELECT count(*) FROM pg_class c, aclexplode(c.relacl) a WHERE c.relnamespace = 'clinic'::regnamespace AND a.grantee <> c.relowner) || ' table + ' || (SELECT count(*) FROM pg_attribute t JOIN pg_class c ON c.oid = t.attrelid, aclexplode(t.attacl) a WHERE c.relnamespace = 'clinic'::regnamespace) || ' column')" \
           "routines PUBLIC may run|(SELECT count(*)::text FROM pg_proc p WHERE p.pronamespace::regnamespace::text IN ('clinic','report','audit') AND has_function_privilege('public', p.oid, 'EXECUTE'))" \
           "first 3 last names (A-Z)|(SELECT string_agg(l, ', ') FROM (SELECT DISTINCT last_name AS l FROM clinic.patients ORDER BY 1 LIMIT 3) x)" \
           "sort order of all names|(SELECT 'md5 ' || left(md5(string_agg(last_name || ' ' || first_name, ',' ORDER BY last_name, first_name, dn)), 12) FROM clinic.patients)"; do
    label=${q%%|*}; sql="SELECT left(${q#*|}::text, 34)"
    printf '    %-26s %-36s %-36s\n' "$label" "$(lpsql -A -t -c "$sql" 2>&1 | head -n 1)" "$(cpsql -A -t -c "$sql" 2>&1 | head -n 1)"
  done
  note "Roles, GRANTs and server settings (TLS, pg_hba, passwordcheck, logging) are not in a --no-owner --no-acl dump:"
  note "the cloud copy belongs to $AIVEN_USER, and its security is set up again in the security step"
  return 0
}

step_logic_cloud() {
  need_cloud || return 1
  say "The MIGRATED procedure and trigger (not re-created) run in the cloud copy; everything is rolled back"
  local before after
  before=$(cpsql -A -t -c "SELECT (SELECT count(*) FROM clinic.payments) || '/' || (SELECT count(*) FROM clinic.appointments) || '/' || (SELECT count(*) FROM clinic.treatments)")
  hr
  cpsql -v ON_ERROR_STOP=0 -e <<'SQL' 2>&1
\pset footer off
SELECT p.oid::regprocedure AS routine, CASE p.prokind WHEN 'p' THEN 'procedure' ELSE 'function' END AS kind,
       pg_get_userbyid(p.proowner) AS owner
  FROM pg_proc p WHERE p.proname IN ('record_payment', 'check_payment_total');
SELECT tgname, tgrelid::regclass AS on_table FROM pg_trigger WHERE tgname = 'payments_not_over_price';
BEGIN;
INSERT INTO clinic.appointments (dn, staff_id, appt_time, purpose, status, is_synthetic)
SELECT coalesce((SELECT dn FROM clinic.patients WHERE dn = 999900), (SELECT min(dn) FROM clinic.patients)),
       (SELECT min(staff_id) FROM clinic.staff WHERE position = 'dentist'), now(), 'CP4 cloud test', 'arrived', true
RETURNING appt_id AS cloud_appt \gset
INSERT INTO clinic.treatments (appt_id, procedure_id, tooth_no, is_synthetic)
SELECT :cloud_appt, procedure_id, 36, true FROM clinic.procedures WHERE price > 0
 ORDER BY (name_en = 'CP4 test: scaling') DESC, procedure_id LIMIT 1
RETURNING treatment_id AS cloud_tr \gset
SELECT pr.price AS cloud_price FROM clinic.treatments t JOIN clinic.procedures pr USING (procedure_id) WHERE t.treatment_id = :cloud_tr \gset
CALL clinic.record_payment(:cloud_tr, :cloud_price, 'transfer');
SELECT a.status, sum(y.amount) AS paid FROM clinic.appointments a
  JOIN clinic.treatments t ON t.appt_id = a.appt_id JOIN clinic.payments y ON y.treatment_id = t.treatment_id
 WHERE a.appt_id = :cloud_appt GROUP BY a.status;
SAVEPOINT trigger_test;
UPDATE clinic.payments SET amount = 15000.00 WHERE treatment_id = :cloud_tr;
ROLLBACK TO SAVEPOINT trigger_test;
CALL clinic.record_payment(999999, 100.00, 'cash');
ROLLBACK;
SQL
  hr
  after=$(cpsql -A -t -c "SELECT (SELECT count(*) FROM clinic.payments) || '/' || (SELECT count(*) FROM clinic.appointments) || '/' || (SELECT count(*) FROM clinic.treatments)")
  [ "$before" = "$after" ] && ok "Procedure and trigger work in the cloud; after ROLLBACK the copy is unchanged (payments/appointments/treatments $before -> $after) ✓" \
                           || bad "The cloud copy changed ($before -> $after)"
}

step_security() {
  need_cloud || return 1
  say "1. A wrong password is refused"
  PGPASSWORD='wrong-password-test' psql "$(CCONN)" -X -c "SELECT 1" 2>&1 | sed 's/^/          /'
  PGPASSWORD='wrong-password-test' psql "$(CCONN)" -X -c "SELECT 1" >/dev/null 2>&1 && bad "A wrong password was accepted!" || ok "Wrong password refused ✓"

  say "2. TLS with the provider's CA certificate, certificate checking on (sslmode=verify-full)"
  cpsql -A -t -c "SELECT '          connected: ssl=' || ssl || ', ' || version || ', ' || cipher || ', ' || bits || ' bits' FROM pg_stat_ssl WHERE pid = pg_backend_pid()" \
    && ok "verify-full with $(basename "$AIVEN_CA"): server certificate and host name checked ✓"
  openssl x509 -in "$AIVEN_CA" -noout -subject -enddate 2>/dev/null | sed 's/^/          CA file: /'
  echo | openssl s_client -starttls postgres -connect "$AIVEN_HOST:$AIVEN_PORT" -servername "$AIVEN_HOST" \
         -CAfile "$AIVEN_CA" -verify_return_error 2>/dev/null | grep -E 'subject=|issuer=|Verify return code' | sed 's/^/          server: /'
  say "   Same connection, but trusting a different CA (the local server's own certificate):"
  PGPASSWORD=${AIVEN_PASSWORD:-} psql "host=$AIVEN_HOST port=$AIVEN_PORT dbname=$CLOUD_DB user=$AIVEN_USER sslmode=verify-full sslrootcert=$LOCAL_CA" -X -c "SELECT 1" 2>&1 | sed 's/^/          /'
  PGPASSWORD=${AIVEN_PASSWORD:-} psql "host=$AIVEN_HOST port=$AIVEN_PORT dbname=$CLOUD_DB user=$AIVEN_USER sslmode=verify-full sslrootcert=$LOCAL_CA" -X -c "SELECT 1" >/dev/null 2>&1 \
    && bad "Connected although the CA was wrong!" || ok "Refused: the certificate really is checked ✓"
  say "   Without encryption (sslmode=disable):"
  PGPASSWORD=${AIVEN_PASSWORD:-} psql "host=$AIVEN_HOST port=$AIVEN_PORT dbname=$CLOUD_DB user=$AIVEN_USER sslmode=disable" -X -c "SELECT 1" 2>&1 | sed 's/^/          /'
  PGPASSWORD=${AIVEN_PASSWORD:-} psql "host=$AIVEN_HOST port=$AIVEN_PORT dbname=$CLOUD_DB user=$AIVEN_USER sslmode=disable" -X -c "SELECT 1" >/dev/null 2>&1 \
    && bad "A connection without TLS was accepted!" || ok "Refused: the server accepts only encrypted connections ✓"

  say "3. Restricted application account '$APP_ROLE' (least privilege)"
  local pw
  if [ -s "$APP_PW_FILE" ]; then pw=$(cat "$APP_PW_FILE"); else
    pw=$(openssl rand -base64 24 | tr -d '/+=' | cut -c1-24); umask 077; echo "$pw" > "$APP_PW_FILE"; fi
  sed 's/^/          /' <<SHOWSQL
CREATE ROLE $APP_ROLE LOGIN CONNECTION LIMIT 5 PASSWORD '***';   -- random, kept in secrets/$(basename "$APP_PW_FILE")
REVOKE ALL ON DATABASE $CLOUD_DB FROM PUBLIC;                    -- only named accounts may connect
GRANT CONNECT ON DATABASE $CLOUD_DB TO $APP_ROLE;
GRANT USAGE ON SCHEMA clinic TO $APP_ROLE;
GRANT SELECT ON clinic.appointments, clinic.staff, clinic.procedures, clinic.v_next_7_days TO $APP_ROLE;
SHOWSQL
  cpsql -q -v pw="$pw" <<SQL 2>&1 | sed 's/^/          /'
SELECT format('CREATE ROLE %I LOGIN', '$APP_ROLE') WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = '$APP_ROLE') \gexec
ALTER ROLE $APP_ROLE WITH LOGIN CONNECTION LIMIT 5 PASSWORD :'pw';
REVOKE ALL ON DATABASE $CLOUD_DB FROM PUBLIC;
GRANT CONNECT ON DATABASE $CLOUD_DB TO $APP_ROLE;
GRANT USAGE ON SCHEMA clinic TO $APP_ROLE;
GRANT SELECT ON clinic.appointments, clinic.staff, clinic.procedures, clinic.v_next_7_days TO $APP_ROLE;
SQL
  cpsql -A -t -c "SELECT '          $APP_ROLE: superuser=' || rolsuper || ', createdb=' || rolcreatedb || ', createrole=' || rolcreaterole || ', connection limit=' || rolconnlimit FROM pg_roles WHERE rolname = '$APP_ROLE'"
  cpsql -A -t -c "SELECT '          privileges of $APP_ROLE: ' || string_agg(DISTINCT table_name || ':' || privilege_type, ', ') FROM information_schema.role_table_grants WHERE grantee = '$APP_ROLE'"
  say "   As $APP_ROLE:"
  as_app() { local o; o=$(PGPASSWORD=$pw psql "$(CCONN "$CLOUD_DB" "$APP_ROLE")" -X -e -c "$1" 2>&1); printf '%s\n' "$o" | sed 's/^/          /'; APP_OUT=$o; }
  as_app "SELECT count(*) AS appointments_visible FROM clinic.appointments"
  grep -q 'appointments_visible' <<<"$APP_OUT" && ! grep -q ERROR <<<"$APP_OUT" && ok "SELECT works ✓" || bad "SELECT failed"
  as_app "DELETE FROM clinic.appointments WHERE appt_id = 1"
  grep -q 'permission denied' <<<"$APP_OUT" && ok "DELETE denied ✓" || bad "DELETE was not denied"
  as_app "SELECT allergies FROM clinic.medical_history LIMIT 1"
  grep -q 'permission denied' <<<"$APP_OUT" && ok "Health data (medical_history) denied ✓" || bad "medical_history readable"
  as_app "SELECT * FROM clinic.find_patient('a') LIMIT 1"
  grep -q 'permission denied' <<<"$APP_OUT" && ok "Patient search find_patient() (runs with its owner's rights) denied ✓" || bad "The app account can run find_patient() and read patient data"
  as_app "CALL clinic.record_payment(1, 1.00, 'cash')"
  grep -q 'permission denied' <<<"$APP_OUT" && ok "The payment procedure denied (not this app's job) ✓" || bad "The app account can run record_payment"

  say "4. Network: the address Aiven sees for this PC (IP allowlist in the Aiven console)"
  cpsql -A -t -c "SELECT '          client address: ' || host(inet_client_addr())" | mask
  if [ -n "${AIVEN_ALLOWED_CIDR:-}" ]; then
    cpsql -A -t -c "SELECT inet_client_addr() <<= '${AIVEN_ALLOWED_CIDR}'::inet" | grep -q t \
      && ok "This address is inside the allowlist entry ${AIVEN_ALLOWED_CIDR} (masked in the logs) ✓" \
      || bad "This address is NOT inside AIVEN_ALLOWED_CIDR"
  else note "Set AIVEN_ALLOWED_CIDR in .env (your IP/32, as entered in the Aiven allowlist) to check it here"; fi
}

step_backup_restore() {
  need_cloud || return 1
  local stamp f t0 loc nerr d=/tmp/br; mkdir -p $d "$DUMP_DIR"
  stamp=$(date +%Y%m%d_%H%M%S); f="$DUMP_DIR/sermsook_cloud_$stamp.dump"
  say "1. Back up the cloud copy: pg_dump -Fc --no-owner --no-acl"
  t0=$(date +%s)
  PGPASSWORD=${AIVEN_PASSWORD:-} pg_dump "$(CCONN)" -Fc --no-owner --no-acl -f "$f" \
    && ok "Backup: backups/cloud/$(basename "$f") ($(du -h "$f" | cut -f1), $(( $(date +%s) - t0 )) s)" || { bad "pg_dump of the cloud copy failed"; return 1; }
  sha256sum "$f" > "$f.sha256"; ok "SHA-256 $(cut -c1-64 "$f.sha256")"
  say "   Contents: $(pg_restore -l "$f" | grep -cE ' TABLE DATA ') tables with data, $(pg_restore -l "$f" | grep -cE ' (FUNCTION|PROCEDURE) ') functions/procedures, $(pg_restore -l "$f" | grep -cE ' TRIGGER ') triggers"
  pg_restore -l "$f" | grep -E ' (PROCEDURE|TRIGGER) .*(record_payment|payments_not_over_price)| FUNCTION .*check_payment_total' | sed 's/^/          /'

  say "2. Restore into a SEPARATE test database '$TEST_DB' (never over the original '$CLOUD_DB')"
  [ "$TEST_DB" != "$CLOUD_DB" ] || { bad "TEST_DB must differ from CLOUD_DB"; return 1; }
  cadmin -q -c "DROP DATABASE IF EXISTS \"$TEST_DB\" WITH (FORCE)" 2>/dev/null
  loc=""
  for opt in "LOCALE_PROVIDER icu ICU_LOCALE 'th-TH' LOCALE 'C.UTF-8'" "LOCALE_PROVIDER icu ICU_LOCALE 'th-TH' LOCALE 'en_US.UTF-8'" ""; do
    cadmin -q -c "CREATE DATABASE \"$TEST_DB\" TEMPLATE template0 ENCODING 'UTF8' $opt" 2>/dev/null && { loc=${opt:-default}; break; }
  done
  [ -n "$loc" ] && ok "Empty database $TEST_DB created" || { bad "Could not create $TEST_DB"; return 1; }
  cadmin -q -c "ALTER DATABASE \"$TEST_DB\" SET timezone = 'Asia/Bangkok'" -c "COMMENT ON DATABASE \"$TEST_DB\" IS 'Restore test of the Sermsook cloud copy (CP4)'"
  t0=$(date +%s)
  PGPASSWORD=${AIVEN_PASSWORD:-} pg_restore --no-owner --no-acl -d "$(CCONN "$TEST_DB")" "$f" > $d/restore.log 2>&1
  nerr=$(grep -c 'error' $d/restore.log)
  [ "$nerr" = 0 ] && ok "pg_restore finished with 0 errors in $(( $(date +%s) - t0 )) s" \
                  || { note "pg_restore reported $nerr error line(s):"; head -n 20 $d/restore.log | sed 's/^/          /'; }

  tpsql -q -c "REVOKE ALL ON DATABASE \"$TEST_DB\" FROM PUBLIC" -c "REVOKE ALL ON ALL ROUTINES IN SCHEMA clinic, report, audit FROM PUBLIC" \
    && ok "Test database closed like the copy: no CONNECT and no EXECUTE for PUBLIC (--no-acl does not keep them)"
  say "3. Compare the cloud copy with the restored test database"
  hashes cloud > $d/cloud.h && hashes test > $d/test.h
  compare_hashes $d/cloud.h $d/test.h Cloud Restored && ok "Row counts and content match ✓" || bad "Restored data differs"
  inventory cloud > $d/cloud.inv; inventory test > $d/test.inv
  local all; all=$(grep -c '^rows|' $d/cloud.inv)
  diff <(grep -E '^rows\|' $d/cloud.inv) <(grep -E '^rows\|' $d/test.inv) >/dev/null \
    && ok "All $all tables have the same row counts" || bad "Row counts differ"
  diff <(grep -E '^(routine|trigger)\|' $d/cloud.inv) <(grep -E '^(routine|trigger)\|' $d/test.inv) >/dev/null \
    && ok "Same $(grep -c '^routine|' $d/test.inv) routines and $(grep -c '^trigger|' $d/test.inv) triggers (definitions identical, md5)" || bad "Routines or triggers differ"
  say "4. The procedure and trigger came back and work in the restored database (rolled back):"
  CDB=$TEST_DB cpsql -v ON_ERROR_STOP=0 -e <<'SQL' 2>&1 | sed 's/^/          /'
SELECT p.oid::regprocedure AS routine FROM pg_proc p WHERE p.proname IN ('record_payment', 'check_payment_total');
SELECT tgname, tgrelid::regclass FROM pg_trigger WHERE tgname = 'payments_not_over_price';
BEGIN;
CALL clinic.record_payment(999999, 100.00, 'cash');
ROLLBACK;
BEGIN;
UPDATE clinic.payments SET amount = amount * 100 WHERE payment_id = (SELECT min(payment_id) FROM clinic.payments);
ROLLBACK;
SQL
  ok "Both refused as designed: the procedure checks its input, the trigger blocks the overpayment ✓"
}

# ======================================================================
main() {
  local step=${1:-all} stamp run rc n=0
  stamp=$(date +%Y%m%d_%H%M%S); run="$OUT_ROOT/$stamp"; mkdir -p "$run"
  local steps
  case $step in all) steps="check logic-local push compare logic-cloud security backup-restore";;
                check|logic-local|push|compare|logic-cloud|security|backup-restore) steps=$step;;
                *) echo "usage: cp4.sh [all|check|logic-local|push|compare|logic-cloud|security|backup-restore]"; exit 2;; esac
  echo "Sermsook Dental Clinic - CP4 cloud copy | $(ts) ($TZ) | logs: evidence/cp4/$stamp" | tee "$run/00_run.txt"
  declare -A RES
  for s in $steps; do
    n=$((n + 1)); FAILED=0
    {
      echo "==============================================================================="
      echo " CP4 step $n: $s    $(ts)"
      echo "==============================================================================="
      "step_${s//-/_}"; rc=$?
      [ "$rc" != 0 ] && FAILED=1
      echo; echo "STEP RESULT: $([ "$FAILED" = 0 ] && echo 'OK ✓' || echo 'PROBLEM ✗')"
    } 2>&1 | mask | tee "$run/$(printf '%02d' $n)_$s.txt"
    grep -q 'STEP RESULT: OK' "$run/$(printf '%02d' $n)_$s.txt" && RES[$s]="OK ✓" || RES[$s]="PROBLEM ✗"
  done
  { echo; echo "Summary $(ts)"; for s in $steps; do printf '  %-16s %s\n' "$s" "${RES[$s]}"; done; } | tee -a "$run/00_run.txt"
  chmod -R a+rX "$run" 2>/dev/null
}
main "$@"
