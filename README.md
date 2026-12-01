# Sermsook Dental Clinic database (IT321 capstone, Stages 3-5, CP4 and final package)

PostgreSQL 16 in Docker (`postgres:16`, the class image), built to my S1
requirements (R1-R8) and S2 changes (R9, R10). Student ID 202200246.
All names, phone numbers, ID numbers, medical details and passwords are
made up; every data row has `is_synthetic = true`.

## Quick start (Windows PowerShell or Linux shell, from this folder)

```
cp .env.example .env              # PowerShell: Copy-Item .env.example .env
docker compose up -d              # first start: cert, WAL archive, database, roles, data
docker compose ps                 # db should become "healthy" (about 30-60 s)
docker compose --profile check run --rm checker   # expect 80 / 80
```

Backups (Stage 4) - the `backup` service runs by itself every evening at 19:45:

```
docker compose run --rm backup nightly                        # full backup + restore test now
docker compose run --rm -e LOCATION=offsite backup verify latest
docker compose run --rm backup retention-test
```

Logs: `backups/logs/`. Restores: follow the runbook in the DR plan (section 3.7 of
202200246_S4_BackupDR.pdf). Never use `docker compose down -v` during an incident:
it also deletes the WAL archive. The first backup creates `secrets/backup.key`;
copy it to the sealed envelope at once - without it no backup can be opened.

For the clinic staff (double-click in the project folder; the staff guide is
`docs/final/runbook.md`):

| File | What it does |
|---|---|
| `CHECK-LAST-BACKUP.bat` | Says in one line if last night's backup worked (green OK / yellow WARNING / red PROBLEM), and if the USB and off-site copies were checked |
| `RESTORE-DATABASE.bat` | Only after the dentist says yes: puts the records back from the backups and checks that nothing was lost (runs `drill\drill.ps1 -Real`) |
| `PRINT-7-DAY-LIST.bat` | Opens the printable list of the next 7 days of appointments, for paper mode |

Disaster-recovery drill (Stage 5) - one timed script, Windows PowerShell:

```
powershell -ExecutionPolicy Bypass -File drill\drill.ps1 -Scenario disk -TimeLimitMinutes 60
```

Scenarios: `disk` (data volume destroyed, runbook A), `site` (only the off-site copy
survives, runbook B), `delete` (rows deleted by mistake, point-in-time runbook C).
It takes a baseline, causes the disaster, detects it, restores, compares all 8 tables
before/after (exact row counts + SHA-256), runs the 80 checks and takes a new backup.
Everything is written with its time to `drill_evidence\<date_time>_<scenario>\`.
If the instructor causes the disaster: run `drill\drill.ps1 -BaselineOnly` before,
then `drill\drill.ps1 -NoInject -Scenario disk -IncidentTime "14:02"` after.

## CP4: procedure, trigger and the cloud copy

`database/cp4_logic.sql` holds the stored procedure `clinic.record_payment` (takes a
payment and closes the visit: changes `appointments` and `payments`), the trigger
`payments_not_over_price` (a treatment can never be paid more than its price) and a
test script (one CALL with COMMIT, two with ROLLBACK, the trigger on direct changes).
It runs on the clinic database or on an empty one, and gives the same result every time:

```
psql "<connection>" -f database/cp4_logic.sql
```

Cloud copy in Aiven PostgreSQL (free plan). Put the connection details in `.env`
(`AIVEN_HOST`, `AIVEN_PORT`, `AIVEN_PASSWORD`, `AIVEN_ALLOWED_CIDR`) and the CA
certificate in `secrets/certs/aiven-ca.pem` (both ignored by git), then:

```
docker compose --profile cloud run --rm cloud all      # push, compare, security, backup + restore test
docker compose --profile cloudbeaver up -d cloudbeaver # CloudBeaver on http://localhost:8978
```

`cloud/cp4.sh` exports with `pg_dump --no-owner --no-acl`, creates the cloud database with
the Thai ICU collation, imports, compares tables, row counts, keys, routines, triggers and
the SHA-256 of all rows, closes the routines that `--no-acl` leaves open to PUBLIC, tests
the security of the copy (wrong password, TLS with the provider CA, least-privilege
`clinic_app`, client address) and restores a backup of the copy into a separate test
database. Logs (host, port and IP masked) go to `evidence/cp4/`; the evidence is in
`docs/cp4-evidence.md`. `database/cp4_compare.sql` is the comparison query for CloudBeaver.

Superuser shell (inside the container only):

```
docker exec -it -u postgres sermsook-db psql -d sermsook
```

Connect as a clinic account from the clinic/lab network (TLS required):

```
psql "host=<server-ip> port=5432 dbname=sermsook user=chk_instructor sslmode=require"
```

## Final package

Everything for the final submission is in `docs/final/` - start with `docs/final/README.md`, which maps each
required item (DR plan, backup schedule, retention policy, staff runbook and its classmate test, decision log,
AI use ledger, weekly log, organisation summary, SMAART results, Exchange, reflection) to its file. Backup and
drill logs are in `docs/logs/`.

## Files

| Path | What it is |
|---|---|
| `docker-compose.yml` | prepare job, database, backup scheduler, restore / drill / check helpers |
| `.env.example` | port and made-up passwords, 12+ characters (copy to `.env`) |
| `config/postgresql.conf` | TLS, SCRAM, passwordcheck, WAL archiving, logging |
| `config/pg_hba.conf` | localhost / clinic network only, TLS only |
| `sql/01_database.sql` | owner roles, database with Thai ICU collation |
| `sql/02_schema.sql` | 7 clinic tables, 3 views, `find_patient()` |
| `sql/03_seed_data.sql` | 1,709 synthetic rows (from `tools/generate_seed.py`) |
| `sql/04_audit.sql` | `audit.audit_log` (old/new values, kept 1 year) + triggers |
| `sql/05_roles_privileges.sql` | the 4 S1 roles, logins, grants |
| `checks/check_requirements.sh` | automatic test of S0, R1, R5-R10 (80 checks) |
| `backup/backup.sh` | nightly set, restore test, 3 encrypted copies, retention, WAL sync, scheduler |
| `backup/restore.sh` | disaster-recovery restore (base backup + WAL replay, PITR) |
| `checks/drill_writes.sh` | RPO drill: one time-stamped row every 30 s |
| `drill/drill.ps1` | timed DR drill: incident, restore, integrity proof, evidence folder; `-Real` for a real incident |
| `tools/check-backup.ps1` | staff check of the last nightly backup (used by `CHECK-LAST-BACKUP.bat`) |
| `tools/restore-database.ps1` | staff restore after the dentist's yes (used by `RESTORE-DATABASE.bat`) |
| `*.bat` | double-click launchers for the staff (see above) |
| `database/cp4_logic.sql` | CP4: procedure, trigger, transaction tests |
| `database/cp4_compare.sql` | CP4: comparison query for CloudBeaver (local vs cloud) |
| `cloud/cp4.sh` | CP4: cloud copy in Aiven, comparison, security, backup and restore test |
| `docs/cp4-evidence.md` | CP4 evidence: logs, screenshots, answers |
| `docs/final/` | final package: DR plan, runbook, logs of decisions, AI use and weekly progress, reflection |
| `docs/logs/` | backup, restore and drill logs (which machine made each: `docs/logs/README.md`) |
| `.gitignore` | keeps .env, secrets/, certificates and backups out of the repository |
| `.gitattributes` | LF line ends for Linux scripts, CRLF for PowerShell and .bat files |

The scripts in `sql/` run automatically only when the data volume is empty.
To rebuild from zero: `docker compose down -v` then `docker compose up -d`
(this deletes the database, the WAL archive and the certificate; only for the lab).
