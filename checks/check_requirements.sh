#!/usr/bin/env bash
# =====================================================================
#  check_requirements.sh - automatic test of my requirements (S1 + S2)
#  Sermsook Dental Clinic | IT321 Capstone Stage 3 | Student 202200246
#
#  Tested now: course scope (S0), R1 (WAL archiving part), R5, R6, R7,
#  R8, R9, R10 (view part). R2, R3, R4 and the rest of R1/R10 belong to
#  the backup stage and the drill; this script prints them as DEFERRED.
#
#  Every check connects over the network WITH TLS as the account the
#  requirement is about, and either reads a setting or TRIES the action.
#  Write tests run inside BEGIN ... ROLLBACK, so clinic data does not change.
#  Lasting effect: R7 makes 20 real changes (10 edits, each one reverted),
#  so each run adds 20 entries to the audit log, as R7 requires.
#
#  Run with Docker (nothing to install):
#     docker compose --profile check run --rm checker
#  Run from any Linux/WSL machine with psql 16:
#     set -a; . ./.env; set +a
#     DB_HOST=<server-ip> DB_PORT=<port> bash checks/check_requirements.sh
# =====================================================================
set -u

DB_HOST=${DB_HOST:-127.0.0.1}
DB_PORT=${DB_PORT:-${HOST_PORT:-5432}}
DB_NAME=${DB_NAME:-sermsook}

if [ -z "${PW_REC_PLOY:-}" ]; then          # load passwords from .env if needed
  for f in ./.env "$(dirname "$0")/../.env"; do
    if [ -f "$f" ]; then set -a; . <(tr -d '\r' < "$f"); set +a; break; fi
  done
fi
: "${PW_REC_PLOY:?Passwords not found. Load .env first (see header).}"

PASS=0; FAIL=0; REQ_OK=0; REQ_TOTAL=0; R_FAILED=0; RESULTS=(); CUR_REQ=""

conn() { echo "host=$DB_HOST port=$DB_PORT dbname=$DB_NAME user=$1 sslmode=${2:-require} connect_timeout=8 application_name=it321_check"; }
pw() {
  case "$1" in
    dba_daniil) echo "$PW_DBA_DANIIL";;  dr_kanya) echo "$PW_DR_KANYA";;
    rec_ploy) echo "$PW_REC_PLOY";;      rec_malee) echo "$PW_REC_MALEE";;
    backup_agent) echo "$PW_BACKUP_AGENT";; chk_instructor) echo "$PW_CHK_INSTRUCTOR";;
    postgres) echo "${POSTGRES_PASSWORD:-x}";;
  esac
}
q() { PGPASSWORD="$(pw "$1")" psql "$(conn "$1")" -X -q -A -t -v ON_ERROR_STOP=1 -c "$2" 2>&1 | tr -d '\r'; }
pass() { PASS=$((PASS+1)); printf '   [PASS] %s\n' "$1"; }
fail() { FAIL=$((FAIL+1)); R_FAILED=1; printf '   [FAIL] %s\n          got: %s\n' "$1" "$(echo "$2" | head -c 300)"; }
# expect_value "description" LOGIN "SQL" "expected output"
expect_value() { local o; o=$(q "$2" "$3"); if [ "$o" = "$4" ]; then pass "$1"; else fail "$1" "$o"; fi; }
# expect_error "description" LOGIN "SQL" "regex the error must match"
expect_error() { local o; o=$(q "$2" "$3"); if echo "$o" | grep -qiE "$4"; then pass "$1"; else fail "$1" "$o"; fi; }
# allow / deny as a GROUP role (SET ROLE drops the login's other roles)
allow() {  # passes only if every statement ran and the last line is 'ok'
  local o; o=$(q "$2" "BEGIN; SET ROLE $3; $4; SELECT 'ok'; ROLLBACK;")
  if [ "$(echo "$o" | tail -n 1)" = "ok" ] && ! echo "$o" | grep -q "ERROR"; then pass "$1"; else fail "$1" "$o"; fi
}
deny()  { expect_error "$1" "$2" "BEGIN; SET ROLE $3; $4; ROLLBACK;" "permission denied"; }
expect_no_login() {  # "description" LOGIN PASSWORD SSLMODE "regex"
  local o; o=$(PGPASSWORD="$3" psql "$(conn "$2" "$4")" -X -q -A -t -c "SELECT 'connected'" 2>&1)
  if [ "$o" != "connected" ] && echo "$o" | grep -qiE "$5"; then pass "$1"; else fail "$1" "$o"; fi
}
finish_req() {
  if [ -n "$CUR_REQ" ]; then
    if [ "$R_FAILED" = 0 ]; then REQ_OK=$((REQ_OK+1)); RESULTS+=("$CUR_REQ:PASS"); else RESULTS+=("$CUR_REQ:FAIL"); fi
  fi
  CUR_REQ=""
}
req() { finish_req; CUR_REQ="$1"; R_FAILED=0; REQ_TOTAL=$((REQ_TOTAL+1)); printf '\n%s  %s\n' "$1" "$2"; }
deferred() { finish_req; printf '\n%s  %s\n   [DEFERRED] %s\n' "$1" "$2" "$3"; }

echo "====================================================================="
echo " Sermsook Dental Clinic - requirement check   $(date '+%Y-%m-%d %H:%M %Z')"
echo " Target: $DB_HOST:$DB_PORT/$DB_NAME (TLS required)"
echo "====================================================================="

# ---------------------------------------------------------------------
req S0 "Course scope: PostgreSQL 16, 4-8 tables, 200-2,000 synthetic rows, view + routine"
expect_value "Server is PostgreSQL 16" chk_instructor "SELECT current_setting('server_version_num')::int / 10000" "16"
expect_value "Database is UTF-8 with ICU locale th-TH" chk_instructor \
  "SELECT pg_encoding_to_char(encoding) || ' ' || datlocprovider::text || ' ' || daticulocale FROM pg_database WHERE datname = current_database()" "UTF8 i th-TH"
expect_value "Thai sorting is correct ('เกม' sorts before 'ขา')" chk_instructor "SELECT 'เกม' < 'ขา'" "t"
expect_value "Time zone is Asia/Bangkok" chk_instructor "SHOW TimeZone" "Asia/Bangkok"
expect_value "8 tables (S1 plan), each with a primary key" chk_instructor \
  "SELECT count(*) || ' ' || bool_and(EXISTS (SELECT 1 FROM pg_constraint c WHERE c.conrelid = t.oid AND c.contype = 'p'))
     FROM pg_class t JOIN pg_namespace n ON n.oid = t.relnamespace
    WHERE n.nspname IN ('clinic','audit') AND t.relkind = 'r'" "8 true"
expect_value "At least one view and one routine" chk_instructor \
  "SELECT (SELECT count(*) FROM pg_views WHERE schemaname IN ('clinic','report')) >= 1
      AND (SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace WHERE n.nspname = 'clinic') >= 1" "t"
expect_value "Data tables hold 200-2,000 rows in total" backup_agent \
  "SELECT (SELECT count(*) FROM clinic.staff) + (SELECT count(*) FROM clinic.patients) + (SELECT count(*) FROM clinic.medical_history)
        + (SELECT count(*) FROM clinic.procedures) + (SELECT count(*) FROM clinic.appointments)
        + (SELECT count(*) FROM clinic.treatments) + (SELECT count(*) FROM clinic.payments) BETWEEN 200 AND 2000" "t"
expect_value "Every data row is marked is_synthetic = true" backup_agent \
  "SELECT (SELECT count(*) FROM clinic.staff WHERE NOT is_synthetic) + (SELECT count(*) FROM clinic.patients WHERE NOT is_synthetic)
        + (SELECT count(*) FROM clinic.medical_history WHERE NOT is_synthetic) + (SELECT count(*) FROM clinic.procedures WHERE NOT is_synthetic)
        + (SELECT count(*) FROM clinic.appointments WHERE NOT is_synthetic) + (SELECT count(*) FROM clinic.treatments WHERE NOT is_synthetic)
        + (SELECT count(*) FROM clinic.payments WHERE NOT is_synthetic)" "0"

# ---------------------------------------------------------------------
req R1 "RPO 15 min - part tested now: WAL archiving every 5 minutes to a second volume"
expect_value "archive_mode is on and wal_level is replica" chk_instructor \
  "SELECT current_setting('archive_mode') || ' ' || current_setting('wal_level')" "on replica"
expect_value "A WAL file is archived at least every 5 minutes (archive_timeout <= 300 s)" chk_instructor \
  "SELECT setting::int BETWEEN 1 AND 300 FROM pg_settings WHERE name = 'archive_timeout'" "t"
expect_value "WAL files go to the separate wal_archive volume" chk_instructor \
  "SELECT current_setting('archive_command') LIKE '%/var/lib/postgresql/wal_archive/%'" "t"
expect_value "The archiver has 0 failures" chk_instructor "SELECT failed_count FROM pg_stat_archiver" "0"
echo "   [INFO] Base backups, WAL replay and the measured RPO: backup/backup.sh logs and the DR drill."

deferred R2 "RTO 2 hours" "Timed in the DR drill with backup/restore.sh (backups/logs/restore_*.log)."
finish_req
printf '\nR3  Restore is complete (100%% of rows in 8 tables)\n'
echo "   [DEFERRED] Proved by every nightly restore test (row count + SHA-256). Baseline now (rows, MD5):"
for t in clinic.staff:staff_id clinic.patients:dn clinic.medical_history:dn clinic.procedures:procedure_id \
         clinic.appointments:appt_id clinic.treatments:treatment_id clinic.payments:payment_id audit.audit_log:log_id; do
  tbl=${t%%:*}; key=${t##*:}
  printf '          %-24s %s\n' "$tbl" "$(q backup_agent "SELECT count(*) || '  ' || coalesce(md5(string_agg(x::text, '|' ORDER BY x.$key)), '-') FROM $tbl x")"
done
deferred R4 "Nightly backups, 30 days + 12 months, 3 copies" "See backups/logs/nightly_*.log (3 locations listed)."

# ---------------------------------------------------------------------
req R5 "Least privilege: 4 roles, permission matrix (32 actions)"
expect_value "The 4 S1 roles exist and cannot log in" chk_instructor \
  "SELECT count(*) FROM pg_roles WHERE rolname IN ('dentist_role','frontdesk_role','report_role','dba_role') AND NOT rolcanlogin" "4"
K=dr_kanya; P=rec_ploy; A=dba_daniil
allow "dentist   read medical history"             $K dentist_role "SELECT * FROM clinic.medical_history LIMIT 1"
allow "dentist   update medical history"           $K dentist_role "UPDATE clinic.medical_history SET allergies = allergies WHERE dn = (SELECT min(dn) FROM clinic.medical_history)"
allow "dentist   read treatment notes"             $K dentist_role "SELECT notes, xray_file_path FROM clinic.treatments LIMIT 1"
allow "dentist   add a treatment"                  $K dentist_role "INSERT INTO clinic.treatments (appt_id, procedure_id, notes) VALUES ((SELECT max(appt_id) FROM clinic.appointments WHERE status = 'done'), 1, 'check')"
allow "dentist   read patients"                    $K dentist_role "SELECT dn, first_name, phone FROM clinic.patients LIMIT 1"
allow "dentist   read appointments"                $K dentist_role "SELECT * FROM clinic.appointments LIMIT 1"
deny  "dentist   read ID / passport numbers"       $K dentist_role "SELECT id_number FROM clinic.patients LIMIT 1"
deny  "dentist   delete a patient"                 $K dentist_role "DELETE FROM clinic.patients WHERE dn = 1001"
deny  "dentist   delete a treatment"               $K dentist_role "DELETE FROM clinic.treatments WHERE treatment_id = 1"
deny  "dentist   read payments"                    $K dentist_role "SELECT * FROM clinic.payments LIMIT 1"
deny  "dentist   change the audit log"             $K dentist_role "UPDATE audit.audit_log SET action = 'x'"
deny  "frontdesk read medical history"             $P frontdesk_role "SELECT * FROM clinic.medical_history LIMIT 1"
deny  "frontdesk read treatment notes"             $P frontdesk_role "SELECT notes FROM clinic.treatments LIMIT 1"
deny  "frontdesk read X-ray file paths"            $P frontdesk_role "SELECT xray_file_path FROM clinic.treatments LIMIT 1"
allow "frontdesk read treatments to take payment"  $P frontdesk_role "SELECT treatment_id, procedure_id FROM clinic.treatments LIMIT 1"
allow "frontdesk register a patient"               $P frontdesk_role "INSERT INTO clinic.patients (dn, first_name, last_name, phone, pdpa_consent_at) VALUES (999901, 'Test', 'Patient', '0990009999', now())"
allow "frontdesk update a patient's phone"         $P frontdesk_role "UPDATE clinic.patients SET phone = phone WHERE dn = 1001"
allow "frontdesk book an appointment"              $P frontdesk_role "INSERT INTO clinic.appointments (dn, staff_id, appt_time, purpose) VALUES (1001, 1, now() + interval '1 day', 'check')"
allow "frontdesk change an appointment status"     $P frontdesk_role "UPDATE clinic.appointments SET status = status WHERE appt_id = 1"
# a treatment with at least 300 THB still to pay (CP4 trigger: never more than the price)
allow "frontdesk take a payment"                   $P frontdesk_role "INSERT INTO clinic.payments (treatment_id, amount, method) SELECT t.treatment_id, 300, 'qr' FROM clinic.treatments t JOIN clinic.procedures p USING (procedure_id) WHERE p.price - coalesce((SELECT sum(y.amount) FROM clinic.payments y WHERE y.treatment_id = t.treatment_id), 0) >= 300 ORDER BY t.treatment_id LIMIT 1"
deny  "frontdesk delete an appointment"            $P frontdesk_role "DELETE FROM clinic.appointments WHERE appt_id = 1"
deny  "frontdesk delete a payment"                 $P frontdesk_role "DELETE FROM clinic.payments WHERE payment_id = 1"
deny  "frontdesk delete a patient"                 $P frontdesk_role "DELETE FROM clinic.patients WHERE dn = 1001"
allow "report    read income (payments)"           $K report_role "SELECT sum(amount) FROM clinic.payments"
allow "report    count appointments"               $K report_role "SELECT count(*), count(DISTINCT dn) FROM clinic.appointments"
allow "report    read the monthly summary"         $K report_role "SELECT * FROM report.v_monthly_summary"
deny  "report    read patients"                    $K report_role "SELECT * FROM clinic.patients LIMIT 1"
deny  "report    read medical history"             $K report_role "SELECT * FROM clinic.medical_history LIMIT 1"
deny  "report    read appointment purpose"         $K report_role "SELECT purpose FROM clinic.appointments LIMIT 1"
deny  "report    change a payment"                 $K report_role "UPDATE clinic.payments SET amount = 1 WHERE payment_id = 1"
allow "dba       delete a payment (only DBA may)"  $A dba_role "DELETE FROM clinic.payments WHERE payment_id = 1"
allow "dba       change the schema"                $A dba_role "ALTER TABLE clinic.procedures ADD COLUMN tmp_check int"
expect_value "No role except dba_role holds DELETE on any clinic table" chk_instructor \
  "SELECT count(*) FROM pg_roles r CROSS JOIN pg_tables t
    WHERE t.schemaname = 'clinic' AND NOT r.rolsuper AND r.rolname <> 'dba_role' AND r.rolname NOT LIKE 'pg\\_%'
      AND NOT pg_has_role(r.oid, 'dba_role', 'USAGE')
      AND has_table_privilege(r.oid, format('%I.%I', t.schemaname, t.tablename)::regclass, 'DELETE')" "0"

# ---------------------------------------------------------------------
req R6 "Protect data in transit, passwords, network range, 0 shared logins"
expect_value "Passwords stored as SCRAM-SHA-256" chk_instructor "SHOW password_encryption" "scram-sha-256"
expect_value "pg_hba.conf: /etc/postgresql/pg_hba.conf, no errors, no trust/md5/password/ident" chk_instructor \
  "SELECT current_setting('hba_file') = '/etc/postgresql/pg_hba.conf'
      AND count(*) FILTER (WHERE error IS NOT NULL) = 0
      AND count(*) FILTER (WHERE auth_method IN ('trust','password','md5','ident')) = 0 FROM pg_hba_file_rules" "t"
expect_value "Network logins accepted only from localhost or private (clinic) ranges" chk_instructor \
  "SELECT count(*) FROM pg_hba_file_rules
    WHERE type LIKE 'host%' AND auth_method <> 'reject'
      AND CASE WHEN address ~ '^[0-9a-fA-F:.]+$' AND coalesce(netmask, '') NOT IN ('0.0.0.0', '::')
               THEN NOT (address::inet <<= ANY (ARRAY['127.0.0.0/8','::1/128','10.0.0.0/8','172.16.0.0/12','192.168.0.0/16']::inet[]))
               ELSE true END" "0"
expect_value "Only TLS (hostssl) rules accept; plain host rules reject" chk_instructor \
  "SELECT count(*) FROM pg_hba_file_rules WHERE type = 'host' AND auth_method <> 'reject'" "0"
expect_value "TLS is on and this session is encrypted" chk_instructor \
  "SELECT current_setting('ssl') = 'on' AND (SELECT ssl FROM pg_stat_ssl WHERE pid = pg_backend_pid())" "t"
expect_no_login "A connection without TLS is refused" rec_ploy "$(pw rec_ploy)" disable "no pg_hba.conf entry|no encryption|rejects connection"
expect_no_login "Superuser 'postgres' cannot log in over the network" postgres "$(pw postgres)" require "rejects connection|password authentication failed"
expect_no_login "A wrong password is refused" rec_ploy "wrong-Password-12" require "password authentication failed"
short=""
for v in PW_DBA_DANIIL PW_DR_KANYA PW_REC_PLOY PW_REC_MALEE PW_BACKUP_AGENT PW_CHK_INSTRUCTOR; do
  val=${!v}; [ "${#val}" -lt 12 ] && short="$short $v"
done
if [ -z "$short" ]; then pass "Every account password has 12+ characters"; else fail "Every account password has 12+ characters" "too short:$short"; fi
expect_error "The server refuses a weak password (passwordcheck)" dba_daniil \
  "BEGIN; ALTER ROLE dba_daniil PASSWORD 'abc1'; ROLLBACK;" "password is too short"
expect_value "0 shared logins: each clinic login belongs to exactly one staff member" backup_agent \
  "SELECT count(*) FROM pg_roles r WHERE r.rolcanlogin
      AND r.rolname NOT IN ('postgres','dba_daniil','backup_agent','chk_instructor')
      AND (SELECT count(*) FROM clinic.staff s WHERE s.db_username = r.rolname) <> 1" "0"
expect_value "No login is a superuser except 'postgres'" chk_instructor \
  "SELECT count(*) FROM pg_roles WHERE rolsuper AND rolname <> 'postgres'" "0"
echo "   [INFO] AES-256 backups and the wrong-key test: every nightly run (backup/backup.sh, step 9)."

# ---------------------------------------------------------------------
req R7 "Audit trail: 100% of changes logged with old and new values; log cannot be changed"
expect_value "Audit triggers on medical_history and treatments (and 4 more tables)" chk_instructor \
  "SELECT string_agg(c.relname, ',' ORDER BY c.relname) FROM pg_trigger g JOIN pg_class c ON c.oid = g.tgrelid
    WHERE g.tgname = 'audit_row' AND g.tgenabled = 'O'" "appointments,medical_history,patients,payments,staff,treatments"
before=$(q chk_instructor "SELECT coalesce(max(log_id), 0) FROM audit.audit_log")
for i in 1 2 3; do   # dentist: 3 edits of medical history, each reverted = 6 changes
  q dr_kanya "UPDATE clinic.medical_history SET medications = medications || ' [check]' WHERE dn = (SELECT min(dn) + $i FROM clinic.medical_history);
              UPDATE clinic.medical_history SET medications = left(medications, -8) WHERE dn = (SELECT min(dn) + $i FROM clinic.medical_history);" >/dev/null
done
for i in 1 2; do     # dentist: 2 edits of treatment notes, each reverted = 4 changes
  q dr_kanya "UPDATE clinic.treatments SET notes = notes || ' [check]' WHERE treatment_id = $i;
              UPDATE clinic.treatments SET notes = left(notes, -8) WHERE treatment_id = $i;" >/dev/null
done
for i in 1 2 3; do   # front desk (Ploy): 3 address edits, each reverted = 6 changes
  q rec_ploy "UPDATE clinic.patients SET address = address || ' [check]' WHERE dn = 1000 + $i;
              UPDATE clinic.patients SET address = left(address, -8) WHERE dn = 1000 + $i;" >/dev/null
done
for i in 1 2; do     # assistant (Malee): 2 appointment edits, each reverted = 4 changes
  q rec_malee "UPDATE clinic.appointments SET purpose = purpose || ' [check]' WHERE appt_id = $i;
               UPDATE clinic.appointments SET purpose = left(purpose, -8) WHERE appt_id = $i;" >/dev/null
done
expect_value "20 test changes by 3 logins: 20 of 20 in audit_log with who, when, old and new values" dba_daniil \
  "SELECT count(*) || ' by ' || count(DISTINCT db_user) FROM audit.audit_log
    WHERE log_id > ${before:-0} AND action = 'UPDATE' AND old_row IS NOT NULL AND new_row IS NOT NULL
      AND db_user IN ('dr_kanya','rec_ploy','rec_malee') AND changed_at > now() - interval '5 minutes'" "20 by 3"
expect_value "The 10 edits were reverted (old value of edit = new value of revert)" dba_daniil \
  "SELECT count(*) FROM (SELECT row_number() OVER (ORDER BY log_id) AS n, old_row,
                                lead(new_row) OVER (ORDER BY log_id) AS reverted
                           FROM audit.audit_log WHERE log_id > ${before:-0}) x
    WHERE x.n % 2 = 1 AND x.old_row = x.reverted" "10"
expect_error "A staff role cannot UPDATE the log" rec_ploy "UPDATE audit.audit_log SET action = 'x'" "permission denied"
expect_error "Entries younger than 1 year cannot be deleted, even by the DBA" dba_daniil \
  "BEGIN; DELETE FROM audit.audit_log WHERE log_id > ${before:-0}; ROLLBACK;" "kept for 1 year"
expect_error "The auditor account cannot read the stored (health) values" chk_instructor \
  "SELECT old_row FROM audit.audit_log LIMIT 1" "permission denied"
expect_value "Server log: connections, disconnections and DDL; files kept ~31 days" chk_instructor \
  "SELECT current_setting('logging_collector') || current_setting('log_connections') || current_setting('log_disconnections')
       || current_setting('log_statement') || ' ' || current_setting('log_filename')" "onononddl postgresql-%d.log"

# ---------------------------------------------------------------------
req R8 "Retention: staff cannot delete; records over 5 years listed for manual review"
expect_value "Staff roles hold 0 DELETE privileges" chk_instructor \
  "SELECT count(*) FROM unnest(ARRAY['dentist_role','frontdesk_role','report_role','dr_kanya','rec_ploy','rec_malee']) r
    CROSS JOIN pg_tables t WHERE t.schemaname = 'clinic'
      AND has_table_privilege(r, format('%I.%I', t.schemaname, t.tablename), 'DELETE')" "0"
expect_value "Review list shows only records with no visit for 5+ years" dr_kanya \
  "SELECT count(*) > 0 AND bool_and(coalesce(last_visit, registered_on) < current_date - interval '5 years') FROM clinic.v_records_for_review" "t"
expect_value "Those old records are still in the database (nothing deleted automatically)" backup_agent \
  "SELECT count(*) > 0 FROM clinic.patients WHERE registered_at < now() - interval '5 years'" "t"

# ---------------------------------------------------------------------
req R9 "Thai and foreign patients: names in any script, Thai ID or passport, search"
expect_value "id_type + id_number columns; no national_id column; ID is optional" backup_agent \
  "SELECT (SELECT count(*) FROM information_schema.columns WHERE table_schema = 'clinic' AND table_name = 'patients' AND column_name IN ('id_type','id_number')) = 2
      AND (SELECT count(*) FROM information_schema.columns WHERE table_schema = 'clinic' AND column_name = 'national_id') = 0
      AND (SELECT count(*) FROM clinic.patients WHERE id_type IS NULL) > 0" "t"
expect_value "At least 20% of synthetic patients are foreigners with passports" backup_agent \
  "SELECT 100 * count(*) FILTER (WHERE id_type = 'passport') >= 20 * count(*) FROM clinic.patients" "t"
expect_value "0 synthetic Thai IDs have a valid check digit (none can be real)" backup_agent \
  "SELECT count(*) FROM clinic.patients p WHERE id_type = 'thai_id'
      AND (11 - (SELECT sum(substr(p.id_number, i, 1)::int * (14 - i)) FROM generate_series(1, 12) i) % 11) % 10
          = substr(p.id_number, 13, 1)::int" "0"
expect_value "All synthetic phone numbers are in the 099-000-xxxx range" backup_agent \
  "SELECT count(*) FROM clinic.patients WHERE phone NOT LIKE '099000%'" "0"
T1="INSERT INTO clinic.patients (dn, first_name, last_name, phone, id_type, id_number, pdpa_consent_at)"
expect_value "Test: Thai-only name + Thai ID is saved and found by name and ID" rec_ploy \
  "BEGIN; $T1 VALUES (990001, 'ทดสอบ', 'ระบบไทย', '0990009991', 'thai_id', '1100700000001', now());
   SELECT (SELECT count(*) FROM clinic.find_patient('ระบบไทย') WHERE dn = 990001) + (SELECT count(*) FROM clinic.find_patient('1100700000001') WHERE dn = 990001); ROLLBACK;" "2"
expect_value "Test: English-only name + passport is saved and found by name and passport" rec_ploy \
  "BEGIN; $T1 VALUES (990002, 'Test', 'Englishname', '0990009992', 'passport', 'ZZ7654321', now());
   SELECT (SELECT count(*) FROM clinic.find_patient('englishname') WHERE dn = 990002) + (SELECT count(*) FROM clinic.find_patient('zz 7654321') WHERE dn = 990002); ROLLBACK;" "2"
expect_value "Test: mixed Thai/Latin name without any ID is saved and found" rec_ploy \
  "BEGIN; $T1 VALUES (990003, 'มายา', 'Mixedname', '0990009993', NULL, NULL, now());
   SELECT (SELECT count(*) FROM clinic.find_patient('มายา Mixed') WHERE dn = 990003) + (SELECT count(*) FROM clinic.find_patient('990003') WHERE dn = 990003); ROLLBACK;" "2"
ph=$(q backup_agent "SELECT phone FROM clinic.patients WHERE dn = 1100")
expect_value "Existing patient found by DN and by phone number" rec_ploy \
  "SELECT (SELECT count(*) FROM clinic.find_patient('1100') WHERE dn = 1100) + (SELECT count(*) FROM clinic.find_patient('${ph:0:3}-${ph:3:3}-${ph:6}') WHERE dn = 1100)" "2"
t0=$(date +%s%N); q rec_ploy "SELECT count(*) FROM clinic.find_patient('ศรี')" >/dev/null; t1=$(date +%s%N)
ms=$(( (t1 - t0) / 1000000 ))
if [ "$ms" -lt 1000 ]; then pass "Search by name answers in under 1 second (${ms} ms incl. login)"; else fail "Search under 1 second" "${ms} ms"; fi

# ---------------------------------------------------------------------
req R10 "Offline appointment list - part tested now: the 7-day list view"
expect_value "View has exactly: time, DN, name, phone, purpose" chk_instructor \
  "SELECT string_agg(attname, ',' ORDER BY attnum) FROM pg_attribute WHERE attrelid = 'clinic.v_next_7_days'::regclass AND attnum > 0" \
  "appt_time,dn,patient_name,phone,purpose"
expect_value "Front desk can read it; it holds only the next 7 days" rec_ploy \
  "SELECT coalesce(bool_and(appt_time >= current_date AND appt_time < current_date + 7), true) FROM clinic.v_next_7_days" "t"
deny "Report role cannot read the list (it has names and phones)" dr_kanya report_role "SELECT * FROM clinic.v_next_7_days"
echo "   [INFO] Printable list: written every evening by the backup job to offline/next_7_days.html."

finish_req
TOTAL=$((PASS + FAIL))
echo
echo "====================================================================="
printf ' Checks passed: %d / %d (%d%%)\n' "$PASS" "$TOTAL" $(( TOTAL > 0 ? 100 * PASS / TOTAL : 0 ))
printf ' Requirement groups fully passed: %d / %d   (%s)\n' "$REQ_OK" "$REQ_TOTAL" "${RESULTS[*]}"
echo " Not tested by this script (see backup logs and drill): R2, R3, R4"
echo "====================================================================="
[ "$FAIL" = 0 ]
