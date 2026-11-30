-- =====================================================================
--  01_database.sql - owner roles and the clinic database
--  Sermsook Dental Clinic | IT321 Capstone Stage 3 | 202200246
--  Runs automatically (as superuser "postgres") the first time the
--  container starts with an empty data volume.
-- =====================================================================
\set ON_ERROR_STOP on

-- Owner roles cannot log in. dba_role is the S1 "DBA role": it owns the
-- clinic tables, so it is the only role that can delete records (R5).
-- audit_owner owns the audit log, kept apart from the DBA (R7).
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'dba_role') THEN
    CREATE ROLE dba_role NOLOGIN;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'audit_owner') THEN
    CREATE ROLE audit_owner NOLOGIN;
  END IF;
END $$;

-- UTF-8 with the Thai ICU collation: Thai and Latin names are stored and
-- sorted correctly (R9). Leading vowels such as เ แ โ ใ ไ sort by their consonant.
SELECT 'CREATE DATABASE sermsook
          OWNER dba_role
          TEMPLATE template0
          ENCODING ''UTF8''
          LOCALE_PROVIDER icu
          ICU_LOCALE ''th-TH''
          LOCALE ''C.UTF-8'''
WHERE NOT EXISTS (SELECT 1 FROM pg_database WHERE datname = 'sermsook')
\gexec

COMMENT ON DATABASE sermsook IS 'Sermsook Dental Clinic (synthetic data, IT321 coursework)';

-- Nobody connects to the maintenance database except the superuser.
REVOKE CONNECT, TEMPORARY ON DATABASE postgres FROM PUBLIC;
