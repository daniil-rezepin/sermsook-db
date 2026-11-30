# CP4 evidence: procedure, trigger and the cloud copy

**Sermsook Dental Clinic database** · Daniil Rezepin · Student ID 202200246 · IT321 · 1 December 2026
Track: 🐘 **PostgreSQL → Aiven for PostgreSQL** (local PostgreSQL 16.15 in Docker, cloud PostgreSQL 18.7).
All data is synthetic. Passwords, connection strings, `.env` and certificates are not in this repository
(`.gitignore`); in every log and screenshot the Aiven host name, port, project id and my IP address are masked.

| Requirement | Where | Result |
|---|---|---|
| Stored procedure with checks, 2 tables, CALL | [`database/cp4_logic.sql`](../database/cp4_logic.sql), section 1 | `clinic.record_payment` ✓ |
| TCL: one COMMIT run, one failing ROLLBACK run with proof | section 1 | 1 COMMIT, 2 ROLLBACK runs, "unchanged ✓" |
| Trigger firing on real changes (before, action, result) | section 2 | `payments_not_over_price` ✓ |
| One SQL file, runs on an empty database | section 3 | same result on every run ✓ |
| Cloud copy with CloudBeaver, compared | section 4 | 8/8 tables, 1,745 rows, SHA-256 identical ✓ |
| Procedure and trigger exist and work in the cloud | section 4.3 | ✓ (rolled back) |
| Security: wrong password, TLS + CA, least privilege, network | section 5 | ✓ |
| Backup of the cloud copy restored into a separate test database | section 6 | 8/8 tables match, procedure + trigger back ✓ |
| Three answers | section 7 | |

Full logs of the run on 1 Dec 2026, 00:15–00:16: [`docs/cp4/logs/`](cp4/logs/) (made by [`cloud/cp4.sh`](../cloud/cp4.sh)).

```
Summary 2026-12-01 00:16:25
  check            OK ✓
  logic-local      OK ✓
  push             OK ✓
  compare          OK ✓
  logic-cloud      OK ✓
  security         OK ✓
  backup-restore   OK ✓
```

---

## 1. Stored procedure with a transaction

`clinic.record_payment(treatment, amount, method)` is the front desk's checkout: the patient pays and the
visit is closed. It **checks its parameters** (amount > 0, method is cash/qr/transfer, the treatment exists,
the appointment is not cancelled or a no-show) with `RAISE EXCEPTION`, and **changes two tables**:
`clinic.appointments` (status → `done`) and `clinic.payments` (new row). It has no COMMIT inside, so the
caller's transaction decides: everything is kept, or nothing.

```sql
CREATE OR REPLACE PROCEDURE clinic.record_payment(
  p_treatment_id integer,
  p_amount       numeric,
  p_method       text)
LANGUAGE plpgsql AS $$
DECLARE
  v_appt_id    integer;
  v_status     text;
  v_synthetic  boolean;
  v_payment_id integer;
BEGIN
  -- 1. Check the inputs
  IF p_amount IS NULL OR p_amount <= 0 THEN
    RAISE EXCEPTION 'amount must be more than 0 THB (got %)', p_amount;
  END IF;
  IF p_method IS NULL OR p_method NOT IN ('cash', 'qr', 'transfer') THEN
    RAISE EXCEPTION 'method must be cash, qr or transfer (got %)', p_method;
  END IF;

  SELECT t.appt_id, a.status, a.is_synthetic
    INTO v_appt_id, v_status, v_synthetic
    FROM clinic.treatments t
    JOIN clinic.appointments a ON a.appt_id = t.appt_id
   WHERE t.treatment_id = p_treatment_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'treatment % not found', p_treatment_id;
  END IF;
  IF v_status IN ('cancelled', 'no-show') THEN
    RAISE EXCEPTION 'appointment % is %, no payment can be taken', v_appt_id, v_status;
  END IF;

  -- 2. Table 1: the visit is finished
  UPDATE clinic.appointments
     SET status = 'done'
   WHERE appt_id = v_appt_id AND status <> 'done';

  -- 3. Table 2: the payment (the trigger checks it is not more than the price)
  INSERT INTO clinic.payments (treatment_id, amount, method, is_synthetic)
  VALUES (p_treatment_id, p_amount, p_method, v_synthetic)
  RETURNING payment_id INTO v_payment_id;

  RAISE NOTICE 'payment % recorded: % THB by %; appointment % is done',
               v_payment_id, p_amount, p_method, v_appt_id;
END $$;
```

**✅ Run that ends with COMMIT — the data changes** (visit A: arrived → done, paid 0 → 1,500 THB):

```
=== Test 1: CALL ... COMMIT -> the data changes ===
Before:
 visit | treatment | status  |  price  | paid | payments 
-------+-----------+---------+---------+------+----------
 A     |       375 | arrived | 1500.00 |    0 |        0

BEGIN;
BEGIN
CALL clinic.record_payment(375, 1500.00, 'qr');
psql:database/cp4_logic.sql:272: NOTICE:  payment 358 recorded: 1500.00 THB by qr; appointment 454 is done
CALL
COMMIT;
COMMIT
After (visit A: arrived -> done, paid 0.00 -> 1500.00):
 visit | treatment | status |  price  |  paid   | payments 
-------+-----------+--------+---------+---------+----------
 A     |       375 | done   | 1500.00 | 1500.00 |        1
```

**❌ Run that fails on purpose and ends with ROLLBACK — nothing changed** (wrong treatment number):

```
=== Test 2: CALL with a wrong treatment number ... ROLLBACK -> nothing changes ===
BEGIN;
BEGIN
CALL clinic.record_payment(999999, 100.00, 'cash');
psql:database/cp4_logic.sql:286: ERROR:  treatment 999999 not found
CONTEXT:  PL/pgSQL function record_payment(integer,numeric,text) line 22 at RAISE
ROLLBACK;
ROLLBACK
 payments_before | payments_after | total_before | total_after |   result    
-----------------+----------------+--------------+-------------+-------------
             357 |            357 |    338490.00 |   338490.00 | unchanged ✓
```

**❌ Second failing run: the procedure had already changed table 1 when the trigger refused table 2.**
The ROLLBACK undoes the status change too: all or nothing.

```
=== Test 3: CALL with 15000 instead of 1500 ... ROLLBACK -> nothing changes ===
The procedure first sets visit B to done, then the trigger refuses the payment;
the ROLLBACK also undoes the status change (all or nothing).
Before:
 visit | treatment | status  |  price  | paid | payments 
-------+-----------+---------+---------+------+----------
 B     |       376 | arrived | 1500.00 |    0 |        0

BEGIN;
BEGIN
CALL clinic.record_payment(376, 15000.00, 'cash');
psql:database/cp4_logic.sql:306: ERROR:  payment refused: treatment 376 costs 1500.00 THB and 0.00 THB is already paid, so 15000.00 THB is too much
HINT:  At most 1500.00 THB can still be paid for this treatment.
CONTEXT:  PL/pgSQL function check_payment_total() line 23 at RAISE
SQL statement "INSERT INTO clinic.payments (treatment_id, amount, method, is_synthetic)
  VALUES (p_treatment_id, p_amount, p_method, v_synthetic)
  RETURNING payment_id"
PL/pgSQL function record_payment(integer,numeric,text) line 34 at SQL statement
ROLLBACK;
ROLLBACK
After (still arrived, still 0.00 paid):
 visit | treatment | status  |  price  | paid | payments 
-------+-----------+---------+---------+------+----------
 B     |       376 | arrived | 1500.00 |    0 |        0

 payments_after | total_after | done_visits_after |   result    
----------------+-------------+-------------------+-------------
            357 |   338490.00 |               314 | unchanged ✓
```

## 2. Trigger

`payments_not_over_price` (BEFORE INSERT OR UPDATE OF amount, treatment_id ON clinic.payments, FOR EACH ROW)
runs `clinic.check_payment_total()`: a treatment can never be paid more than its price, whoever changes the
table and however (the procedure, an app, CloudBeaver). It blocks a typo such as 15000 for 1500.

```sql
CREATE OR REPLACE FUNCTION clinic.check_payment_total() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  v_price numeric(10,2);    -- price of the procedure done in this treatment
  v_paid  numeric(10,2);    -- paid so far by the OTHER payments of this treatment
BEGIN
  -- One payment at a time per treatment, so two desks cannot overpay together.
  PERFORM pg_advisory_xact_lock(NEW.treatment_id);

  SELECT p.price INTO v_price
    FROM clinic.treatments t
    JOIN clinic.procedures p ON p.procedure_id = t.procedure_id
   WHERE t.treatment_id = NEW.treatment_id;
  IF NOT FOUND THEN
    RETURN NEW;             -- unknown treatment: the foreign key refuses the row
  END IF;

  SELECT coalesce(sum(amount), 0) INTO v_paid
    FROM clinic.payments
   WHERE treatment_id = NEW.treatment_id
     AND payment_id IS DISTINCT FROM NEW.payment_id;   -- UPDATE: leave out the old amount

  IF v_paid + NEW.amount > v_price THEN
    RAISE EXCEPTION 'payment refused: treatment % costs % THB and % THB is already paid, so % THB is too much',
                    NEW.treatment_id, v_price, v_paid, NEW.amount
      USING ERRCODE = 'check_violation',
            HINT = format('At most %s THB can still be paid for this treatment.', v_price - v_paid);
  END IF;
  RETURN NEW;               -- BEFORE trigger: returning NEW lets the row in
END $$;

DROP TRIGGER IF EXISTS payments_not_over_price ON clinic.payments;
CREATE TRIGGER payments_not_over_price
  BEFORE INSERT OR UPDATE OF amount, treatment_id ON clinic.payments
  FOR EACH ROW EXECUTE FUNCTION clinic.check_payment_total();
```

**Firing on real changes — the row before, the action, the result:**

```
=== Test 4: the trigger on direct changes (row before, action, result) ===
4a. Visit A is paid in full. Someone edits its payment to 15000:
 payment_id | treatment_id | amount  | method 
------------+--------------+---------+--------
        358 |          375 | 1500.00 | qr

UPDATE clinic.payments SET amount = 15000.00 WHERE payment_id = 358;
psql:database/cp4_logic.sql:327: ERROR:  payment refused: treatment 375 costs 1500.00 THB and 0.00 THB is already paid, so 15000.00 THB is too much
HINT:  At most 1500.00 THB can still be paid for this treatment.
CONTEXT:  PL/pgSQL function check_payment_total() line 23 at RAISE
Result: refused, the row is unchanged:
 payment_id | treatment_id | amount  | method 
------------+--------------+---------+--------
        358 |          375 | 1500.00 | qr


4b. Visit B (price 1500, nothing paid): a first payment of 1000 is allowed:
INSERT INTO clinic.payments (treatment_id, amount, method, is_synthetic) VALUES (376, 1000.00, 'cash', true);
INSERT 0 1
 visit | treatment | status  |  price  |  paid   | payments 
-------+-----------+---------+---------+---------+----------
 B     |       376 | arrived | 1500.00 | 1000.00 |        1

4c. A second payment of 600 would make 1600 > 1500:
INSERT INTO clinic.payments (treatment_id, amount, method, is_synthetic) VALUES (376, 600.00, 'cash', true);
psql:database/cp4_logic.sql:341: ERROR:  payment refused: treatment 376 costs 1500.00 THB and 1000.00 THB is already paid, so 600.00 THB is too much
HINT:  At most 500.00 THB can still be paid for this treatment.
CONTEXT:  PL/pgSQL function check_payment_total() line 23 at RAISE
Result: refused, still 1000.00 paid in 1 payment:
 visit | treatment | status  |  price  |  paid   | payments 
-------+-----------+---------+---------+---------+----------
 B     |       376 | arrived | 1500.00 | 1000.00 |        1
```

The clinic's audit trigger from Stage 3 (`audit.log_change`, [`sql/04_audit.sql`](../sql/04_audit.sql))
records who changed what and when. Only the committed changes of this run are in it:

```
=== Audit trail of this run (existing audit trigger, sql/04_audit.sql) ===
 log_id |    at    |  db_user   |     table_name      | action |              change               
--------+----------+------------+---------------------+--------+-----------------------------------
     37 | 00:15:52 | dba_daniil | clinic.appointments | UPDATE | CP4 test visit A: arrived -> done
     38 | 00:15:52 | dba_daniil | clinic.payments     | INSERT | treatment 375: 1500.00 THB qr
     40 | 00:15:52 | dba_daniil | clinic.payments     | INSERT | treatment 376: 1000.00 THB cash

Refused and rolled-back changes left no entry: only what was committed is logged.
```

While building the trigger it also caught a real problem: the Stage 3 check script took a test payment of
300 THB for treatment 1, which was already paid in full. The test now pays towards a treatment with money
still owed ([`checks/check_requirements.sh`](../checks/check_requirements.sh)); the check script passes 80/80.

## 3. The SQL file

[`database/cp4_logic.sql`](../database/cp4_logic.sql) holds the procedure, the trigger function and trigger, and
the test script. Run it with `psql "<connection>" -f database/cp4_logic.sql`. On an **empty database** it first
creates the 6 clinic tables it needs (same definitions as `sql/02_schema.sql`; on the real database this changes
nothing), then creates its own synthetic test patient and two new visits on every run, so **every run gives the
same result** (tested twice on an empty database and on the clinic database). The output above is from the run
on the local database as `dba_daniil` over TLS.

## 4. Cloud copy (Aiven for PostgreSQL)

### 4.1 Both databases in CloudBeaver

CloudBeaver runs in Docker (`docker compose --profile cloudbeaver up -d cloudbeaver`, only on `localhost:8978`).
Two connections: **local** (`db:5432`, user `dba_daniil`, `sslmode=verify-ca`) and **cloud** (Aiven,
user `avnadmin`, `sslmode=verify-full` with the Aiven CA).

![Both connections in CloudBeaver](cp4/img/01_both_connections.png)

[`database/cp4_compare.sql`](../database/cp4_compare.sql) run on both connections gives the same 14 values
(local left, cloud right; only the server line differs: 16.15 dba_daniil / 18.7 avnadmin):

| Local (`db`) | Cloud (Aiven) |
|---|---|
| ![Compare query on the local database](cp4/img/02_local_compare.png) | ![Compare query on the cloud database](cp4/img/03_cloud_compare.png) |

### 4.2 Move and compare

Export with `pg_dump --no-owner --no-acl` (as the read-only `backup_agent`), new cloud database `sermsook`
with the Thai ICU collation, import with `psql` as `avnadmin`: **0 errors in 5 s**. Then the same catalog queries
on both sides:

```
    Kind     Item                                           Local                    Cloud     Match
    --------------------------------------------------------------------------------------------------
    table    audit.audit_log                                present                  present   ✓
    table    clinic.appointments                            present                  present   ✓
    table    clinic.medical_history                         present                  present   ✓
    table    clinic.patients                                present                  present   ✓
    table    clinic.payments                                present                  present   ✓
    table    clinic.procedures                              present                  present   ✓
    table    clinic.staff                                   present                  present   ✓
    table    clinic.treatments                              present                  present   ✓
    rows     audit.audit_log                                28                       28        ✓
    rows     clinic.appointments                            454                      454       ✓
    rows     clinic.medical_history                         244                      244       ✓
    rows     clinic.patients                                251                      251       ✓
    rows     clinic.payments                                358                      358       ✓
    rows     clinic.procedures                              31                       31        ✓
    rows     clinic.staff                                   4                        4         ✓
    rows     clinic.treatments                              375                      375       ✓
    pk       audit.audit_log audit_log_pkey                 PRIMARY KEY (log_id)     same      ✓
    pk       clinic.appointments appointments_pkey          PRIMARY KEY (appt_id)    same      ✓
    pk       clinic.medical_history medical_history_pkey    PRIMARY KEY (dn)         same      ✓
    pk       clinic.patients patients_pkey                  PRIMARY KEY (dn)         same      ✓
    pk       clinic.payments payments_pkey                  PRIMARY KEY (payment_id) same      ✓
    pk       clinic.procedures procedures_pkey              PRIMARY KEY (procedure_i same      ✓
    pk       clinic.staff staff_pkey                        PRIMARY KEY (staff_id)   same      ✓
    pk       clinic.treatments treatments_pkey              PRIMARY KEY (treatment_i same      ✓
    fk       clinic.appointments appointments_dn_fkey       FOREIGN KEY (dn) REFEREN same      ✓
    fk       clinic.appointments appointments_staff_id_fkey FOREIGN KEY (staff_id) R same      ✓
    fk       clinic.medical_history medical_history_dn_fkey FOREIGN KEY (dn) REFEREN same      ✓
    fk       clinic.medical_history medical_history_updated FOREIGN KEY (updated_by) same      ✓
    fk       clinic.payments payments_treatment_id_fkey     FOREIGN KEY (treatment_i same      ✓
    fk       clinic.treatments treatments_appt_id_fkey      FOREIGN KEY (appt_id) RE same      ✓
    fk       clinic.treatments treatments_procedure_id_fkey FOREIGN KEY (procedure_i same      ✓
    check    20                                                                                ✓
    routine  audit.log_change()                             function md5:0fda0ca737f same      ✓
    routine  audit.protect_log()                            function md5:afb47133834 same      ✓
    routine  clinic.check_payment_total()                   function md5:489184e678d same      ✓
    routine  clinic.find_patient(text)                      function md5:8b44f5f2bee same      ✓
    routine  clinic.record_payment(integer,numeric,text)    procedure md5:3902ed5b94 same      ✓
    trigger  audit.audit_log audit_log_no_truncate          md5:906c9f13eceb         same      ✓
    trigger  audit.audit_log audit_log_protect              md5:12f9f663eb73         same      ✓
    trigger  clinic.appointments audit_row                  md5:0a46c4824b81         same      ✓
    trigger  clinic.appointments audit_truncate             md5:bc181b6d9ccd         same      ✓
    trigger  clinic.medical_history audit_row               md5:7a84772e675c         same      ✓
    trigger  clinic.medical_history audit_truncate          md5:f20e7a397934         same      ✓
    trigger  clinic.patients audit_row                      md5:7e5971cc3869         same      ✓
    trigger  clinic.patients audit_truncate                 md5:c4f47ba8d376         same      ✓
    trigger  clinic.payments audit_row                      md5:af335315b8b6         same      ✓
    trigger  clinic.payments audit_truncate                 md5:95d8ab1c0ded         same      ✓
    trigger  clinic.payments payments_not_over_price        md5:9997976100df         same      ✓
    trigger  clinic.staff audit_row                         md5:8b784d7c536e         same      ✓
    trigger  clinic.staff audit_truncate                    md5:e97f7c7e3180         same      ✓
    trigger  clinic.treatments audit_row                    md5:b57c1e85b490         same      ✓
    trigger  clinic.treatments audit_truncate               md5:e890966fa2f9         same      ✓
    view     clinic.v_next_7_days                           present                  present   ✓
    view     clinic.v_records_for_review                    present                  present   ✓
    view     report.v_monthly_summary                       present                  present   ✓
    index    19
```

Content: exact row count and SHA-256 of every row of the 8 tables (ordered by primary key):

```
    Table                         Local      Cloud   Rows  SHA-256 Table content SHA-256 (first 16)
    ------------------------------------------------------------------------------------------
    clinic.staff                      4          4   ✓   match   445c7bb7a69a2acc
    clinic.patients                 251        251   ✓   match   777f266e87994677
    clinic.medical_history          244        244   ✓   match   c51ffe1587f4205c
    clinic.procedures                31         31   ✓   match   5e5cf383f2f70f09
    clinic.appointments             454        454   ✓   match   fcb80422213f30c2
    clinic.treatments               375        375   ✓   match   002ede7aaf29f162
    clinic.payments                 358        358   ✓   match   89a45308e269af68
    audit.audit_log                  28         28   ✓   match   5eced50c5782836e
    TOTAL (8 tables)               1745       1745

    Exact row counts + table content SHA-256: 8 of 8 tables identical (1745 rows -> 1745 rows) ✓
2026-12-01 00:16:02  [ OK ] Data identical in the cloud copy
```

### 4.3 The procedure and trigger in the cloud copy

The migrated objects (not re-created) were run in the cloud inside a transaction that was rolled back, so the
copy stayed identical:

```
BEGIN;
BEGIN
INSERT INTO clinic.appointments (dn, staff_id, appt_time, purpose, status, is_synthetic)
SELECT coalesce((SELECT dn FROM clinic.patients WHERE dn = 999900), (SELECT min(dn) FROM clinic.patients)),
       (SELECT min(staff_id) FROM clinic.staff WHERE position = 'dentist'), now(), 'CP4 cloud test', 'arrived', true
RETURNING appt_id AS cloud_appt 
INSERT 0 1
INSERT INTO clinic.treatments (appt_id, procedure_id, tooth_no, is_synthetic)
SELECT 456, procedure_id, 36, true FROM clinic.procedures WHERE price > 0
 ORDER BY (name_en = 'CP4 test: scaling') DESC, procedure_id LIMIT 1
RETURNING treatment_id AS cloud_tr 
INSERT 0 1
SELECT pr.price AS cloud_price FROM clinic.treatments t JOIN clinic.procedures pr USING (procedure_id) WHERE t.treatment_id = 377 
CALL clinic.record_payment(377, 1500.00, 'transfer');
NOTICE:  payment 362 recorded: 1500.00 THB by transfer; appointment 456 is done
CALL
SELECT a.status, sum(y.amount) AS paid FROM clinic.appointments a
  JOIN clinic.treatments t ON t.appt_id = a.appt_id JOIN clinic.payments y ON y.treatment_id = t.treatment_id
 WHERE a.appt_id = 456 GROUP BY a.status;
 status |  paid   
--------+---------
 done   | 1500.00

SAVEPOINT trigger_test;
SAVEPOINT
UPDATE clinic.payments SET amount = 15000.00 WHERE treatment_id = 377;
ERROR:  payment refused: treatment 377 costs 1500.00 THB and 0.00 THB is already paid, so 15000.00 THB is too much
HINT:  At most 1500.00 THB can still be paid for this treatment.
CONTEXT:  PL/pgSQL function clinic.check_payment_total() line 23 at RAISE
ROLLBACK TO SAVEPOINT trigger_test;
ROLLBACK
CALL clinic.record_payment(999999, 100.00, 'cash');
ERROR:  treatment 999999 not found
CONTEXT:  PL/pgSQL function clinic.record_payment(integer,numeric,text) line 22 at RAISE
ROLLBACK;
ROLLBACK
-------------------------------------------------------------------------------
2026-12-01 00:16:06  [ OK ] Procedure and trigger work in the cloud; after ROLLBACK the copy is unchanged (payments/appointments/treatments 358/454/375 -> 358/454/375) ✓
```

## 5. Security of the cloud copy

**🔐 A wrong password is refused**

```
1. A wrong password is refused
          psql: error: connection to server at "<aiven-host>" (178.128.x.x), port <port> failed: FATAL:  password authentication failed for user "avnadmin"
2026-12-01 00:16:07  [ OK ] Wrong password refused ✓
2026-12-01 00:16:07
```

**🔒 TLS with the provider's CA certificate, certificate checking on** (`sslmode=verify-full`: the client checks
that the server certificate is signed by the Aiven project CA and matches the host name). A wrong CA and a
connection without TLS are both refused:

```
2. TLS with the provider's CA certificate, certificate checking on (sslmode=verify-full)
          connected: ssl=true, TLSv1.3, TLS_AES_256_GCM_SHA384, 256 bits
2026-12-01 00:16:07  [ OK ] verify-full with aiven-ca.pem: server certificate and host name checked ✓
          CA file: subject=CN=<project-id> Project CA
          CA file: notAfter=Nov 27 16:57:37 2036 GMT
          server: subject=ST=service, O=<project-id>, CN=pg-<service>-1
          server: issuer=CN=<project-id> Project CA
          server: Verify return code: 0 (ok)
2026-12-01 00:16:07     Same connection, but trusting a different CA (the local server's own certificate):
          psql: error: connection to server at "<aiven-host>" (178.128.x.x), port <port> failed: SSL error: certificate verify failed
2026-12-01 00:16:08  [ OK ] Refused: the certificate really is checked ✓
2026-12-01 00:16:08     Without encryption (sslmode=disable):
          psql: error: connection to server at "<aiven-host>" (178.128.x.x), port <port> failed: FATAL:  no pg_hba.conf entry for host "223.206.x.x", user "avnadmin", database "sermsook", no encryption
2026-12-01 00:16:08  [ OK ] Refused: the server accepts only encrypted connections ✓
2026-12-01 00:16:08
```

![CloudBeaver: sslmode=verify-full and sslrootcert=/certs/aiven-ca.pem](cp4/img/04_cloud_driver_properties.png)

**👤 Restricted application account (least privilege)**: `clinic_app` may connect and read the appointment
list, nothing else. Its random password is kept only in `secrets/` (git-ignored).

```
3. Restricted application account 'clinic_app' (least privilege)
          CREATE ROLE clinic_app LOGIN CONNECTION LIMIT 5 PASSWORD '***';   -- random, kept in secrets/cloud_app.pw
          REVOKE ALL ON DATABASE sermsook FROM PUBLIC;                    -- only named accounts may connect
          GRANT CONNECT ON DATABASE sermsook TO clinic_app;
          GRANT USAGE ON SCHEMA clinic TO clinic_app;
          GRANT SELECT ON clinic.appointments, clinic.staff, clinic.procedures, clinic.v_next_7_days TO clinic_app;
          clinic_app: superuser=false, createdb=false, createrole=false, connection limit=5
          privileges of clinic_app: appointments:SELECT, procedures:SELECT, staff:SELECT, v_next_7_days:SELECT
2026-12-01 00:16:09     As clinic_app:
          SELECT count(*) AS appointments_visible FROM clinic.appointments
           appointments_visible 
          ----------------------
                            454
          (1 row)
2026-12-01 00:16:09  [ OK ] SELECT works ✓
          DELETE FROM clinic.appointments WHERE appt_id = 1
          ERROR:  permission denied for table appointments
2026-12-01 00:16:10  [ OK ] DELETE denied ✓
          SELECT allergies FROM clinic.medical_history LIMIT 1
          ERROR:  permission denied for table medical_history
2026-12-01 00:16:10  [ OK ] Health data (medical_history) denied ✓
          SELECT * FROM clinic.find_patient('a') LIMIT 1
          ERROR:  permission denied for function find_patient
2026-12-01 00:16:10  [ OK ] Patient search find_patient() (runs with its owner's rights) denied ✓
          CALL clinic.record_payment(1, 1.00, 'cash')
          ERROR:  permission denied for procedure record_payment
2026-12-01 00:16:11  [ OK ] The payment procedure denied (not this app's job) ✓
2026-12-01 00:16:11
```

**🌐 Network access restricted to my own address**: in the Aiven console only my address (`/32`) is in the
allowlist (IP filtering is available on this plan). The address Aiven sees for my PC is inside that entry:

```
4. Network: the address Aiven sees for this PC (IP allowlist in the Aiven console)
          client address: 223.206.x.x
2026-12-01 00:16:11  [ OK ] This address is inside the allowlist entry 223.206.x.x/32 (masked in the logs) ✓
```

![Aiven: cloud and network settings, the IP allowlist has only my address](cp4/img/06_aiven_ip_allowlist.png)

![Aiven: allowed inbound IP addresses, one /32 entry](cp4/img/06b_aiven_ip_allowlist_dialog.png)

The service runs on DigitalOcean in Singapore (`sgp`), deployment model "Public internet", so the allowlist is
what keeps every other address out. (Aiven creates a service with `0.0.0.0/0` and `::/0`; I removed both. Aiven
showed "Your service is open to all IP ranges" until the IPv6 entry `::/0` was deleted too.)

![Aiven service: connection information (host and port masked)](cp4/img/05_aiven_overview.png)

## 6. Backup and restore of the cloud copy

`pg_dump -Fc` of the cloud database, restored with `pg_restore` into a **separate** test database
`sermsook_restore_test` (never over the original), then compared:

```
1. Back up the cloud copy: pg_dump -Fc --no-owner --no-acl
2026-12-01 00:16:15  [ OK ] Backup: backups/cloud/sermsook_cloud_20261201_001611.dump (72K, 4 s)
2026-12-01 00:16:15  [ OK ] SHA-256 b1686ad7ad89d9c1fbb3f9e7dd3d1871f756d81bdff9353cb9545142aec6787c
2026-12-01 00:16:15     Contents: 8 tables with data, 5 functions/procedures, 15 triggers
          252; 1255 16502 FUNCTION clinic check_payment_total() avnadmin
          254; 1255 16504 PROCEDURE clinic record_payment(integer, numeric, text) avnadmin
          4459; 2620 16685 TRIGGER clinic payments payments_not_over_price avnadmin
2026-12-01 00:16:15  2. Restore into a SEPARATE test database 'sermsook_restore_test' (never over the original 'sermsook')
2026-12-01 00:16:16  [ OK ] Empty database sermsook_restore_test created
2026-12-01 00:16:21  [ OK ] pg_restore finished with 0 errors in 5 s
2026-12-01 00:16:21  [ OK ] Test database closed like the copy: no CONNECT and no EXECUTE for PUBLIC (--no-acl does not keep them)
2026-12-01 00:16:21  3. Compare the cloud copy with the restored test database

    Table                         Cloud   Restored   Rows  SHA-256 Table content SHA-256 (first 16)
    ------------------------------------------------------------------------------------------
    clinic.staff                      4          4   ✓   match   445c7bb7a69a2acc
    clinic.patients                 251        251   ✓   match   777f266e87994677
    clinic.medical_history          244        244   ✓   match   c51ffe1587f4205c
    clinic.procedures                31         31   ✓   match   5e5cf383f2f70f09
    clinic.appointments             454        454   ✓   match   fcb80422213f30c2
    clinic.treatments               375        375   ✓   match   002ede7aaf29f162
    clinic.payments                 358        358   ✓   match   89a45308e269af68
    audit.audit_log                  28         28   ✓   match   5eced50c5782836e
    TOTAL (8 tables)               1745       1745

    Exact row counts + table content SHA-256: 8 of 8 tables identical (1745 rows -> 1745 rows) ✓
2026-12-01 00:16:23  [ OK ] Row counts and content match ✓
2026-12-01 00:16:25  [ OK ] All 8 tables have the same row counts
2026-12-01 00:16:25  [ OK ] Same 5 routines and 15 triggers (definitions identical, md5)
2026-12-01 00:16:25  4. The procedure and trigger came back and work in the restored database (rolled back):
          SELECT p.oid::regprocedure AS routine FROM pg_proc p WHERE p.proname IN ('record_payment', 'check_payment_total');
                             routine                   
          ---------------------------------------------
           clinic.check_payment_total()
           clinic.record_payment(integer,numeric,text)
          (2 rows)
          
          SELECT tgname, tgrelid::regclass FROM pg_trigger WHERE tgname = 'payments_not_over_price';
                   tgname          |     tgrelid     
          -------------------------+-----------------
           payments_not_over_price | clinic.payments
          (1 row)
          
          BEGIN;
          BEGIN
          CALL clinic.record_payment(999999, 100.00, 'cash');
          ERROR:  treatment 999999 not found
          CONTEXT:  PL/pgSQL function clinic.record_payment(integer,numeric,text) line 22 at RAISE
          ROLLBACK;
          ROLLBACK
          BEGIN;
          BEGIN
          UPDATE clinic.payments SET amount = amount * 100 WHERE payment_id = (SELECT min(payment_id) FROM clinic.payments);
          ERROR:  payment refused: treatment 1 costs 800.00 THB and 0.00 THB is already paid, so 80000.00 THB is too much
          HINT:  At most 800.00 THB can still be paid for this treatment.
          CONTEXT:  PL/pgSQL function clinic.check_payment_total() line 23 at RAISE
          ROLLBACK;
          ROLLBACK
2026-12-01 00:16:25  [ OK ] Both refused as designed: the procedure checks its input, the trigger blocks the overpayment ✓
```

## 7. Answers

**Why should an application not connect with the administrator account?**
`avnadmin` can do everything in the service: read the health records, drop tables, create databases and roles.
An application keeps its password in a config file on a server, so if the app has a bug (for example SQL
injection) or the password leaks, an attacker gets all of that. With `clinic_app` a leak only exposes what that
app needs, the appointment list: in my test it could not DELETE, could not read `medical_history`, and could not
run `find_patient` or the payment procedure. A separate account also shows in the audit log which program made
a change, and its password can be changed without touching the admin account.

**If your local database is switched off, can people still use the cloud copy? Why?**
Partly. The cloud copy is a separate PostgreSQL server at Aiven, so it keeps running when the clinic PC is off,
and someone with an account and an allowed IP address can still connect and read it. But it is a copy made with
`pg_dump` at 00:15 on 1 December, not a live replica: nothing typed at the clinic after that is in it, and
anything typed in the cloud would not come back to the clinic database. The clinic's own accounts (dentist,
front desk) do not exist there either, only `avnadmin` and the read-only `clinic_app`, and only from my address.
So it is useful for looking things up or for restoring after a disaster, but it cannot replace the clinic
database for daily work unless we set up replication and the staff accounts.

**What did not move across cleanly, and how did you find out?**
The tables, rows, keys, procedure and trigger moved exactly: the import had 0 errors and the compare step showed
8 of 8 tables with identical SHA-256 and identical routine and trigger definitions. What did not move:
1. **Owners, roles and permissions** — `--no-owner --no-acl` leave them out on purpose. Everything belongs to
   `avnadmin`; the 13 clinic roles and logins and the 67 grants (19 table + 48 column) are missing. Found in the
   compare step (property table below).
2. **The REVOKEs disappeared too.** After the import, 5 functions could be run by every account (PUBLIC),
   including `find_patient`, which runs with its owner's rights and returns patient names and phone numbers.
   Found by the privilege check in the push step (local 0, cloud 5); fixed with
   `REVOKE ALL ON ALL ROUTINES … FROM PUBLIC`, and proven by the `clinic_app` test (permission denied).
3. **Database settings** — the Thai ICU collation and the time zone belong to the database and server, not to the
   dump. In a rehearsal on a test server, importing into a default database sorted Thai names by character code
   (ไกรทอง last instead of near the top). So the script creates the cloud database with ICU `th-TH` and the
   Bangkok time zone; the compare step shows the same sort order on both sides.
4. **Server settings** — our TLS certificate, `pg_hba.conf` rules, `passwordcheck`, logging and WAL archiving stay
   on the clinic server. Aiven has its own (project CA, SSL only, IP allowlist, its own backups).
5. **Version** — local 16.15, cloud 18.7. The dump moved up without errors; the tools are PostgreSQL 18 because
   `pg_dump` must not be older than the server it dumps.

```
4. Privileges: --no-acl leaves out GRANTs and REVOKEs, so routines fall back to the default (PUBLIC may EXECUTE)
2026-12-01 00:15:58     Routines that any account (PUBLIC) may run: local 0, cloud copy after import 5
          audit.log_change()  (SECURITY DEFINER: runs with the owner's rights)
          audit.protect_log()
          clinic.check_payment_total()
          clinic.find_patient(text)  (SECURITY DEFINER: runs with the owner's rights)
          clinic.record_payment(integer,numeric,text)
2026-12-01 00:15:59  [ OK ] Fixed: REVOKE ALL ON ALL ROUTINES IN SCHEMA clinic, report, audit FROM PUBLIC -> now 0 (as locally)
   Cloud copy: 9118 kB, owner avnadmin, collation icu th-TH
```

```
Database properties that pg_dump does not carry
    Property                   Local                                Cloud                               
    --------------------------------------------------------------------------------------------------
    server version             16.15 (Debian 16.15-1.pgdg13+2)      18.7                                
    database collation         icu th-TH                            icu th-TH                           
    time zone                  Asia/Bangkok                         Asia/Bangkok                        
    owner of clinic tables     dba_role                             avnadmin                            
    clinic roles and logins    13 of 13                             0 of 13                             
    grants on clinic tables    19 table + 48 column                 0 table + 0 column                  
    routines PUBLIC may run    0                                    0                                   
    first 3 last names (A-Z)   เกตุแก้ว, แก้วมณี, ไกรทอง เกตุแก้ว, แก้วมณี, ไกรทอง
    sort order of all names    md5 d7b03a788a96                     md5 d7b03a788a96                    
2026-12-01 00:16:05  [NOTE] Roles, GRANTs and server settings (TLS, pg_hba, passwordcheck, logging) are not in a --no-owner --no-acl dump:
2026-12-01 00:16:05  [NOTE] the cloud copy belongs to avnadmin, and its security is set up again in the security step
```

---

### Files
| File | What it is |
|---|---|
| [`database/cp4_logic.sql`](../database/cp4_logic.sql) | procedure, trigger, test script |
| [`database/cp4_compare.sql`](../database/cp4_compare.sql) | comparison query run in CloudBeaver on both connections |
| [`cloud/cp4.sh`](../cloud/cp4.sh) | export, import, compare, security tests, backup and restore test (runs in Docker) |
| [`docs/cp4/logs/`](cp4/logs/) | the 8 log files of the run (masked) |
| [`docs/cp4/img/`](cp4/img/) | screenshots (host, port, project and IP masked) |
