-- =====================================================================
--  05_roles_privileges.sql - roles, logins and privileges (R5, R6)
--  Sermsook Dental Clinic | IT321 Capstone Stage 3 | Student 202200246
--
--  The 4 roles from my S1 plan (group roles, cannot log in):
--    dentist_role    read/write medical_history and treatments; read patients,
--                    appointments, procedures. Cannot delete; cannot see ID numbers.
--    frontdesk_role  read/write patients (contact data), appointments, payments;
--                    read procedures. NO medical_history, NO treatment notes,
--                    NO X-ray paths. Cannot delete anything.
--    report_role     read-only appointments (no purpose), payments, procedures,
--                    monthly report. No names, no health data.
--    dba_role        owns all tables: schema changes, and the ONLY role that can
--                    delete records. Used only through the separate DBA login.
--  Two technical accounts, used by no person day to day:
--    backup_role     read everything (pg_read_all_data), write nothing; the login
--                    backup_agent also has REPLICATION for pg_basebackup.
--    auditor_role    settings, pg_hba rules, statistics, audit entries without
--                    the stored values. Used by the instructor's check script.
--
--  Logins (one per person: 0 shared logins, R6):
--    dr_kanya -> dentist_role + report_role (the dentist is also the owner)
--    rec_ploy, rec_malee -> frontdesk_role
--    dba_daniil -> dba_role + auditor_role (maintenance only)
--    backup_agent -> backup_role,  chk_instructor -> auditor_role
--
--  Passwords are NOT in this file: they come from .env through psql \getenv.
--  The script can be run again at any time; it resets and re-grants.
--  Run by hand:  docker exec -u postgres sermsook-db psql -v ON_ERROR_STOP=1
--                  -d postgres -f /docker-entrypoint-initdb.d/05_roles_privileges.sql
-- =====================================================================
\set ON_ERROR_STOP on
\connect sermsook

-- ---------------------------------------------------------------------
-- 0. Read the made-up passwords from the environment (.env file)
-- ---------------------------------------------------------------------
\getenv pw_dba_daniil     PW_DBA_DANIIL
\getenv pw_dr_kanya       PW_DR_KANYA
\getenv pw_rec_ploy       PW_REC_PLOY
\getenv pw_rec_malee      PW_REC_MALEE
\getenv pw_backup_agent   PW_BACKUP_AGENT
\getenv pw_chk_instructor PW_CHK_INSTRUCTOR
SELECT (:{?pw_dba_daniil} AND :{?pw_dr_kanya} AND :{?pw_rec_ploy} AND :{?pw_rec_malee}
    AND :{?pw_backup_agent} AND :{?pw_chk_instructor}) AS all_passwords_set \gset
\if :all_passwords_set
\else
  DO $$ BEGIN RAISE EXCEPTION 'A PW_... variable is missing. Copy .env.example to .env first.'; END $$;
\endif

-- ---------------------------------------------------------------------
-- 1. Group roles (NOLOGIN). dba_role was created in 01_database.sql.
-- ---------------------------------------------------------------------
DO $$
DECLARE r text;
BEGIN
  FOREACH r IN ARRAY ARRAY['sermsook_users','dentist_role','frontdesk_role','report_role',
                           'backup_role','auditor_role']
  LOOP
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = r) THEN
      EXECUTE format('CREATE ROLE %I NOLOGIN', r);
    END IF;
  END LOOP;
END $$;
COMMENT ON ROLE sermsook_users IS 'Gate role: only members may connect (pg_hba.conf + CONNECT)';
COMMENT ON ROLE dentist_role   IS 'S1 role: dentist';
COMMENT ON ROLE frontdesk_role IS 'S1 role: front desk / assistant';
COMMENT ON ROLE report_role    IS 'S1 role: owner reports (counts and income)';
COMMENT ON ROLE dba_role       IS 'S1 role: DBA - owns the tables, only role that can delete';
COMMENT ON ROLE backup_role    IS 'Technical: backup job, read-only';
COMMENT ON ROLE auditor_role   IS 'Technical: instructor check script, no clinic data';

-- ---------------------------------------------------------------------
-- 2. Login roles
-- ---------------------------------------------------------------------
DO $$
DECLARE u text;
BEGIN
  FOREACH u IN ARRAY ARRAY['dba_daniil','dr_kanya','rec_ploy','rec_malee','backup_agent','chk_instructor']
  LOOP
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = u) THEN
      EXECUTE format('CREATE ROLE %I LOGIN', u);
    END IF;
  END LOOP;
END $$;

-- Passwords must never reach the server log: statement logging is off for
-- the next lines only (ALTER ROLE ... PASSWORD counts as DDL, and a failed
-- statement would otherwise be logged in full).
SET log_statement = 'none';
SET log_min_error_statement = 'panic';

-- Passwords: 12+ characters (R6), stored as SCRAM-SHA-256, expire at the end
-- of the academic year. CONNECTION LIMIT stops one stolen password being
-- used from many PCs at once.
ALTER ROLE dba_daniil     LOGIN NOSUPERUSER CREATEROLE   NOCREATEDB NOREPLICATION NOBYPASSRLS
  CONNECTION LIMIT 3 VALID UNTIL '2027-06-30 23:59:59+07' PASSWORD :'pw_dba_daniil';
ALTER ROLE dr_kanya       LOGIN NOSUPERUSER NOCREATEROLE NOCREATEDB NOREPLICATION NOBYPASSRLS
  CONNECTION LIMIT 3 VALID UNTIL '2027-06-30 23:59:59+07' PASSWORD :'pw_dr_kanya';
ALTER ROLE rec_ploy       LOGIN NOSUPERUSER NOCREATEROLE NOCREATEDB NOREPLICATION NOBYPASSRLS
  CONNECTION LIMIT 3 VALID UNTIL '2027-06-30 23:59:59+07' PASSWORD :'pw_rec_ploy';
ALTER ROLE rec_malee      LOGIN NOSUPERUSER NOCREATEROLE NOCREATEDB NOREPLICATION NOBYPASSRLS
  CONNECTION LIMIT 3 VALID UNTIL '2027-06-30 23:59:59+07' PASSWORD :'pw_rec_malee';
-- backup_agent: REPLICATION so it can take the nightly physical base backup
-- (pg_basebackup), which together with the WAL archive gives the 15-min RPO (R1).
ALTER ROLE backup_agent   LOGIN NOSUPERUSER NOCREATEROLE NOCREATEDB REPLICATION NOBYPASSRLS
  CONNECTION LIMIT 4 VALID UNTIL '2027-06-30 23:59:59+07' PASSWORD :'pw_backup_agent';
ALTER ROLE chk_instructor LOGIN NOSUPERUSER NOCREATEROLE NOCREATEDB NOREPLICATION NOBYPASSRLS
  CONNECTION LIMIT 5 VALID UNTIL '2027-06-30 23:59:59+07' PASSWORD :'pw_chk_instructor';

RESET log_statement;              -- back to 'ddl': the GRANTs below are logged
RESET log_min_error_statement;

COMMENT ON ROLE dba_daniil     IS 'DBA maintenance login (Daniil, IT321). Not a superuser.';
COMMENT ON ROLE dr_kanya       IS 'Dentist and clinic owner (synthetic person)';
COMMENT ON ROLE rec_ploy       IS 'Front desk (synthetic person)';
COMMENT ON ROLE rec_malee      IS 'Assistant at the front desk (synthetic person)';
COMMENT ON ROLE backup_agent   IS 'Scheduled backup job';
COMMENT ON ROLE chk_instructor IS 'Read-only account for the instructor check script';

ALTER ROLE dr_kanya       SET search_path = clinic, report;
ALTER ROLE rec_ploy       SET search_path = clinic;
ALTER ROLE rec_malee      SET search_path = clinic;
ALTER ROLE dba_daniil     SET search_path = clinic, report, audit;
ALTER ROLE backup_agent   SET default_transaction_read_only = on;
ALTER ROLE chk_instructor SET default_transaction_read_only = on;
ALTER ROLE chk_instructor SET statement_timeout = '30s';

-- ---------------------------------------------------------------------
-- 3. Memberships
-- ---------------------------------------------------------------------
GRANT sermsook_users TO dba_daniil, dr_kanya, rec_ploy, rec_malee, backup_agent, chk_instructor;
GRANT dentist_role   TO dr_kanya;
GRANT report_role    TO dr_kanya;
GRANT frontdesk_role TO rec_ploy, rec_malee;
GRANT dba_role       TO dba_daniil;
GRANT auditor_role   TO dba_daniil, chk_instructor;
GRANT backup_role    TO backup_agent;
GRANT pg_read_all_data TO backup_role;          -- built-in: SELECT on everything
GRANT pg_monitor       TO auditor_role;         -- built-in: settings, statistics, log list

-- ---------------------------------------------------------------------
-- 4. Close everything to PUBLIC, then start from zero for each role
-- ---------------------------------------------------------------------
REVOKE ALL ON DATABASE sermsook FROM PUBLIC;    -- no CONNECT, no TEMP
GRANT  CONNECT ON DATABASE sermsook TO sermsook_users;
REVOKE ALL ON SCHEMA public FROM PUBLIC;
REVOKE ALL ON SCHEMA clinic, report, audit FROM PUBLIC;
REVOKE ALL ON ALL TABLES    IN SCHEMA clinic, report, audit FROM PUBLIC;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA clinic, audit FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA clinic, audit FROM PUBLIC;
ALTER DEFAULT PRIVILEGES FOR ROLE dba_role    REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC;
ALTER DEFAULT PRIVILEGES FOR ROLE audit_owner REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC;

REVOKE ALL ON ALL TABLES    IN SCHEMA clinic, report, audit
  FROM dentist_role, frontdesk_role, report_role, backup_role, auditor_role;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA clinic, audit
  FROM dentist_role, frontdesk_role, report_role, backup_role, auditor_role;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA clinic
  FROM dentist_role, frontdesk_role, report_role, backup_role, auditor_role;
REVOKE ALL ON SCHEMA clinic, report, audit
  FROM dentist_role, frontdesk_role, report_role, backup_role, auditor_role;

-- ---------------------------------------------------------------------
-- 5. dentist_role
-- ---------------------------------------------------------------------
GRANT USAGE ON SCHEMA clinic TO dentist_role;
GRANT SELECT ON clinic.staff, clinic.procedures, clinic.appointments TO dentist_role;
GRANT SELECT (dn, first_name, last_name, dob, sex, phone, address, emergency_contact,
              pdpa_consent_at, registered_at, is_synthetic)
      ON clinic.patients TO dentist_role;                    -- not the ID / passport number
GRANT SELECT, INSERT ON clinic.medical_history TO dentist_role;
GRANT UPDATE (allergies, conditions, medications, updated_by, updated_at)
      ON clinic.medical_history TO dentist_role;
GRANT SELECT, INSERT ON clinic.treatments TO dentist_role;
GRANT UPDATE (procedure_id, tooth_no, notes, xray_file_path) ON clinic.treatments TO dentist_role;
GRANT SELECT ON clinic.v_next_7_days, clinic.v_records_for_review TO dentist_role;
GRANT EXECUTE ON FUNCTION clinic.find_patient(text) TO dentist_role;
-- No DELETE anywhere, no payments.

-- ---------------------------------------------------------------------
-- 6. frontdesk_role
-- ---------------------------------------------------------------------
GRANT USAGE ON SCHEMA clinic TO frontdesk_role;
GRANT SELECT (staff_id, full_name, position) ON clinic.staff TO frontdesk_role;
GRANT SELECT, INSERT ON clinic.patients TO frontdesk_role;
GRANT UPDATE (first_name, last_name, dob, sex, phone, address, id_type, id_number, emergency_contact)
      ON clinic.patients TO frontdesk_role;                  -- not the DN, not the consent time
GRANT SELECT ON clinic.procedures TO frontdesk_role;
GRANT SELECT, INSERT ON clinic.appointments TO frontdesk_role;
GRANT UPDATE (staff_id, appt_time, purpose, status) ON clinic.appointments TO frontdesk_role;
-- Treatments: only what is needed to take payment. No notes, tooth or X-ray path.
GRANT SELECT (treatment_id, appt_id, procedure_id, created_at) ON clinic.treatments TO frontdesk_role;
GRANT SELECT, INSERT ON clinic.payments TO frontdesk_role;
GRANT UPDATE (amount, method, paid_at) ON clinic.payments TO frontdesk_role;
GRANT SELECT ON clinic.v_next_7_days TO frontdesk_role;      -- R10 offline list
GRANT EXECUTE ON FUNCTION clinic.find_patient(text) TO frontdesk_role;
-- Nothing on clinic.medical_history. No DELETE anywhere.

-- ---------------------------------------------------------------------
-- 7. report_role - counts and income only
-- ---------------------------------------------------------------------
GRANT USAGE ON SCHEMA clinic, report TO report_role;
GRANT SELECT (appt_id, dn, staff_id, appt_time, status) ON clinic.appointments TO report_role;
GRANT SELECT ON clinic.payments, clinic.procedures TO report_role;
GRANT SELECT ON report.v_monthly_summary TO report_role;

-- ---------------------------------------------------------------------
-- 8. dba_role - owns the clinic tables (ALL, incl. DELETE). On the audit
--    log: read everything, and delete only entries older than 1 year
--    (the trigger in 04_audit.sql refuses younger ones).
-- ---------------------------------------------------------------------
GRANT USAGE ON SCHEMA audit TO dba_role;
GRANT SELECT, DELETE ON audit.audit_log TO dba_role;

-- ---------------------------------------------------------------------
-- 9. auditor_role - check settings and rules; audit entries WITHOUT the
--    stored old/new values (they contain health data).
-- ---------------------------------------------------------------------
GRANT USAGE ON SCHEMA clinic, report, audit TO auditor_role;   -- object names only
GRANT SELECT (log_id, table_name, action, db_user, changed_at, client_addr, application)
      ON audit.audit_log TO auditor_role;
GRANT SELECT ON pg_catalog.pg_hba_file_rules TO auditor_role;
GRANT EXECUTE ON FUNCTION pg_catalog.pg_hba_file_rules() TO auditor_role;

-- ---------------------------------------------------------------------
-- 10. Summary printed at the end of the run
-- ---------------------------------------------------------------------
SELECT r.rolname AS login,
       string_agg(g.rolname, ', ' ORDER BY g.rolname) FILTER (WHERE g.rolname <> 'sermsook_users') AS roles,
       r.rolconnlimit AS conn_limit,
       r.rolvaliduntil::date AS valid_until
FROM pg_roles r
LEFT JOIN pg_auth_members m ON m.member = r.oid
LEFT JOIN pg_roles g ON g.oid = m.roleid
WHERE r.rolname IN ('dba_daniil','dr_kanya','rec_ploy','rec_malee','backup_agent','chk_instructor')
GROUP BY r.rolname, r.rolconnlimit, r.rolvaliduntil
ORDER BY r.rolname;
