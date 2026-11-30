-- =====================================================================
--  04_audit.sql - audit_log (table 8 of the S1 plan) and its triggers
--  Sermsook Dental Clinic | IT321 Capstone Stage 3 | 202200246
--
--  R7: 100% of INSERT / UPDATE / DELETE on medical_history and treatments
--  (and also on patients, appointments, payments and staff) are logged:
--  who, when, from where, and the OLD and NEW row values.
--  The log belongs to audit_owner (cannot log in) and is written only by a
--  SECURITY DEFINER trigger. No staff role can change it. Entries are kept
--  at least 1 year: a trigger refuses every UPDATE, and every DELETE of an
--  entry younger than 1 year, even for the superuser.
--  Because old/new values contain health data, only the DBA can read
--  them; the auditor account sees every column except old_row/new_row.
-- =====================================================================
\set ON_ERROR_STOP on
\connect sermsook
SET client_min_messages = warning;   -- hide 'does not exist, skipping' notices on first run

CREATE SCHEMA IF NOT EXISTS audit AUTHORIZATION audit_owner;
COMMENT ON SCHEMA audit IS 'audit_log: append-only, kept at least 1 year';

SET ROLE audit_owner;

CREATE TABLE IF NOT EXISTS audit.audit_log (
  log_id      bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  table_name  text NOT NULL,
  action      text NOT NULL CHECK (action IN ('INSERT','UPDATE','DELETE','TRUNCATE')),
  db_user     text NOT NULL DEFAULT session_user,          -- the real login, even after SET ROLE
  changed_at  timestamptz NOT NULL DEFAULT clock_timestamp(),
  old_row     jsonb,                                       -- NULL for INSERT
  new_row     jsonb,                                       -- NULL for DELETE
  client_addr inet DEFAULT inet_client_addr(),             -- NULL = inside the container
  application text DEFAULT current_setting('application_name', true)
);
CREATE INDEX IF NOT EXISTS audit_log_time_idx  ON audit.audit_log (changed_at);
CREATE INDEX IF NOT EXISTS audit_log_table_idx ON audit.audit_log (table_name, changed_at);

CREATE OR REPLACE FUNCTION audit.log_change() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
BEGIN
  IF TG_OP = 'TRUNCATE' THEN
    INSERT INTO audit.audit_log (table_name, action) VALUES (TG_TABLE_SCHEMA || '.' || TG_TABLE_NAME, TG_OP);
  ELSE
    INSERT INTO audit.audit_log (table_name, action, old_row, new_row)
    VALUES (TG_TABLE_SCHEMA || '.' || TG_TABLE_NAME, TG_OP,
            CASE WHEN TG_OP IN ('UPDATE','DELETE') THEN to_jsonb(OLD) END,
            CASE WHEN TG_OP IN ('INSERT','UPDATE') THEN to_jsonb(NEW) END);
  END IF;
  RETURN NULL;
END $$;

-- Append-only, and nothing younger than 1 year can be removed.
CREATE OR REPLACE FUNCTION audit.protect_log() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    IF OLD.changed_at < now() - interval '1 year' THEN
      RETURN OLD;                                 -- retention review: older than 1 year
    END IF;
  END IF;
  RAISE EXCEPTION 'audit_log is append-only and kept for 1 year (% refused)', TG_OP
    USING ERRCODE = 'insufficient_privilege';
END $$;

DROP TRIGGER IF EXISTS audit_log_protect ON audit.audit_log;
CREATE TRIGGER audit_log_protect
  BEFORE UPDATE OR DELETE ON audit.audit_log
  FOR EACH ROW EXECUTE FUNCTION audit.protect_log();
DROP TRIGGER IF EXISTS audit_log_no_truncate ON audit.audit_log;
CREATE TRIGGER audit_log_no_truncate
  BEFORE TRUNCATE ON audit.audit_log
  FOR EACH STATEMENT EXECUTE FUNCTION audit.protect_log();

REVOKE ALL ON FUNCTION audit.log_change()  FROM PUBLIC;
REVOKE ALL ON FUNCTION audit.protect_log() FROM PUBLIC;

RESET ROLE;

-- Attach the audit trigger to the six tables that hold changing data.
DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['medical_history','treatments','patients','appointments','payments','staff']
  LOOP
    EXECUTE format('DROP TRIGGER IF EXISTS audit_row ON clinic.%I', t);
    EXECUTE format('CREATE TRIGGER audit_row AFTER INSERT OR UPDATE OR DELETE ON clinic.%I
                    FOR EACH ROW EXECUTE FUNCTION audit.log_change()', t);
    EXECUTE format('DROP TRIGGER IF EXISTS audit_truncate ON clinic.%I', t);
    EXECUTE format('CREATE TRIGGER audit_truncate AFTER TRUNCATE ON clinic.%I
                    FOR EACH STATEMENT EXECUTE FUNCTION audit.log_change()', t);
  END LOOP;
END $$;
