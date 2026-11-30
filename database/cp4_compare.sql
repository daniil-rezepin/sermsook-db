-- =====================================================================
--  database/cp4_compare.sql - run in CloudBeaver on BOTH connections
--  (local and Aiven) and compare the two result grids.
--  Sermsook Dental Clinic | IT321 CP4 | 202200246
-- =====================================================================
SELECT 'rows: clinic.staff'           AS item, count(*)::text AS value FROM clinic.staff
UNION ALL SELECT 'rows: clinic.patients',        count(*)::text FROM clinic.patients
UNION ALL SELECT 'rows: clinic.medical_history', count(*)::text FROM clinic.medical_history
UNION ALL SELECT 'rows: clinic.procedures',      count(*)::text FROM clinic.procedures
UNION ALL SELECT 'rows: clinic.appointments',    count(*)::text FROM clinic.appointments
UNION ALL SELECT 'rows: clinic.treatments',      count(*)::text FROM clinic.treatments
UNION ALL SELECT 'rows: clinic.payments',        count(*)::text FROM clinic.payments
UNION ALL SELECT 'rows: audit.audit_log',        count(*)::text FROM audit.audit_log
UNION ALL SELECT 'primary keys', count(*)::text FROM pg_constraint
           WHERE contype = 'p' AND connamespace::regnamespace::text IN ('clinic','audit')
UNION ALL SELECT 'foreign keys', count(*)::text FROM pg_constraint
           WHERE contype = 'f' AND connamespace::regnamespace::text IN ('clinic','audit')
UNION ALL SELECT 'procedure record_payment',
           (SELECT count(*)::text FROM pg_proc WHERE proname = 'record_payment' AND prokind = 'p')
UNION ALL SELECT 'trigger payments_not_over_price',
           (SELECT count(*)::text FROM pg_trigger WHERE tgname = 'payments_not_over_price')
UNION ALL SELECT 'total paid (THB)', sum(amount)::text FROM clinic.payments
UNION ALL SELECT 'server', current_setting('server_version') || ', ' || current_user;
