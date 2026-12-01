# Disaster Recovery Plan

**Sermsook Dental Clinic database** · Version 1.0 (final) · December 2026
Owner: Daniil Rezepin (DBA and DR coordinator) · Decision owner: the dentist (clinic owner)
Replaces draft 0.9 (S4, 30 Nov 2026). All data in this project is synthetic; all passwords are made up.

| # | Ten-point checklist item | Section |
|---|---|---|
| 1 | Systems and data included in scope | 1 |
| 2 | RPO and RTO stated as measurable numbers | 2 |
| 3 | RPO and RTO justified using organisational requirements | 3 |
| 4 | Backup type, schedule and retention support the target RPO | 4 (+ *Backup schedule*, *Retention policy*) |
| 5 | Two backup locations, including one off-site location | 5 |
| 6 | Backup protection controls and encryption | 6 |
| 7 | Tested restore procedure with measured recovery time | 7 |
| 8 | Roles, responsibilities and contacts | 8 |
| 9 | At least three disaster scenarios and response actions | 9 (six scenarios) |
| 10 | Testing and review schedule | 10 |

---

## 1. Scope: systems and data

| In scope | Why |
|---|---|
| Database `sermsook` (PostgreSQL 16 in Docker on the clinic PC): the 8 tables patients, medical_history, staff, appointments, treatments, procedures, payments, audit_log; views, functions, the procedure `record_payment` and the triggers | All clinic records, including health data (PDPA s.26) |
| WAL archive (2nd disk) and the encrypted off-site WAL copies | Needed for the 15-minute RPO |
| Project folder: `docker-compose.yml`, `config/`, `sql/`, `backup/`, `drill/`, `tools/`, `checks/` | Rebuilds the server; public repository github.com/daniil-rezepin/sermsook-db, and a copy on the USB disk |
| Secrets: `.env` (passwords) and `secrets/backup.key` | Never in a backup or the repository; sealed envelope + DBA password manager (section 6) |

**Out of scope:** X-ray image files (saved by the X-ray software; only their path is in the database). They need
their own folder backup, which I recommend to the clinic. Also out of scope: the clinic's current computer system
(not shown to me, S2), and the paper appointment cards that patients keep. The cloud copy in Aiven (CP4) is a
tested extra, not one of the scheduled backup locations (section 5).

## 2. Recovery targets (measurable)

| Target | Number (S1 mission) | Measured |
|---|---|---|
| **RPO**: maximum data loss | **15 minutes** of entries made during opening hours | 150 s lost after a disk failure; 2 min 30 s after losing the whole site (crash drills A and B, test server, 30 Nov) |
| **RTO**: maximum time out of service | **2 hours** from the failure until staff can use the database | **20 s** from incident to confirmed recovery, restore 8 s (timed drill on the clinic setup in Docker, 30 Nov); new-PC path B ≈ 1 h (estimate, not yet timed) |
| **Completeness** | **100%** of rows in all 8 tables, SHA-256 of every table identical | 1,709 of 1,709 rows, 8 of 8 tables identical (Docker drill); 8 of 8 in every nightly restore test |

## 3. Why these targets fit the clinic

**RPO 15 minutes.** The most important records are written during treatment: medical history (allergies, blood
thinners) and treatment notes. The dentist sees about one patient every 30–40 minutes, so 15 minutes means that
at most the last patient's notes are typed in again, from memory and the paper card. A smaller RPO would need a
second server replicating all the time; a one-dentist clinic with no IT staff cannot buy or run that. WAL
archiving gives 5 minutes on the same PC for free.

**RTO 2 hours.** The clinic can keep working on paper for a short time: patients hold their own appointment cards,
and the printed 7-day list (R10) shows who is coming. But without the database the dentist cannot read medical
histories, so risky treatment must wait. Two hours is about half a working session (open 9:00–19:30). A 2-hour
restore needs no standby hardware: only the nightly sets, the WAL archive and a written runbook.

**Limits taken into account:** small budget (no second server, free cloud storage), no IT person (backups, restore
tests and catch-up after power cuts run by themselves; staff only double-click), power and internet cuts
(catch-up run; off-site copies queue and upload later), PDPA (every copy encrypted; health data never leaves the
PC unencrypted). A local reminder of why this matters: in September 2020 a ransomware attack made Saraburi
Hospital's patient database inaccessible, and its backups were not up to date (*Exchange* section).

## 4. How the backups support the RPO

Each nightly set holds a physical base backup. The WAL archive records every change after it, and PostgreSQL
closes a WAL file at least every 5 minutes while data changes. Restoring the base backup and replaying the archive
brings the database back to the last archived change (≤ 5 min), or to any chosen second of the last 7 days. The
encrypted WAL copy goes off-site every 10 minutes, so even if the whole site is lost, at most 5 + 10 = 15 minutes
are lost. The logical dump in the same set is restore-tested every night and is the fallback if a physical
restore is ever impossible. Full timetable: *Backup schedule*. Keep periods: *Retention policy*
(30 daily + 12 monthly sets, 7 days of WAL, tested with 400 dummy sets).

| Disaster | What survives | Restore from | Worst-case RPO | Measured | vs 15 min |
|---|---|---|---|---|---|
| Disk failure, crash, corrupted database | WAL archive on the 2nd disk | Latest set + WAL replay | 5 min | 150 s (drill A) | Exceeded |
| Accidental delete or wrong update | Everything | Set before the mistake + WAL to just before it | 0 for the deleted data | 356 of 356 rows back (drill C) | Exceeded |
| Flood, fire or theft | Off-site folder only | Off-site set + off-site WAL | 5 + 10 = 15 min | 2 min 30 s (drill B) | Met |
| Ransomware on the clinic PC | Off-site (cloud version history); USB if unplugged | Off-site set + WAL before the attack | 15 min; 7 days if the cloud copy is also hit | – | Met / at risk |
| WAL archiving silently stops | Nightly sets only | Latest nightly set | 24 h | – | Not met: guarded by the R1 check and the weekly log review |

## 5. Where the backups are stored

| Copy | Location | When | Protects against |
|---|---|---|---|
| **1 Local** | Clinic PC, `backups/local` (and the WAL archive on a 2nd internal disk) | Nightly | Corrupted database, accidental delete, failed update |
| **2 USB disk** | Plugged in Saturday before 19:45, unplugged Monday; the dentist keeps it at home in between | Weekly (all missing sets are copied) | Ransomware (offline most of the time), PC theft |
| **3 Off-site** | Folder synced to the clinic's cloud account (Google Drive for desktop), away from the clinic | Nightly sets + WAL every 10 min | Flood, fire, theft of everything in the clinic |
| *Extra: cloud database copy (CP4)* | *Aiven for PostgreSQL 18.7, Singapore; TLS with the provider CA, IP allowlist, least-privilege app account* | *Manual (`cloud/cp4.sh`)* | *Read-only look-ups during a long outage; not a backup (no history, not scheduled)* |

All three copies were restore-tested: local and off-site on the clinic setup in Docker (30 Nov, 8 of 8 tables),
USB on the test server (30 Nov, 8 of 8). For real patient data, the Singapore cloud copy would be a cross-border
transfer under PDPA s.28 and needs the dentist's decision first; the project only ever sent synthetic data.

## 6. How the backups are protected

| Control | How |
|---|---|
| **Encryption** | Every set and every off-site WAL file: AES-256-CBC, key derived with PBKDF2 (200,000 rounds). Tested every night: a wrong key is refused; the file starts with `Salted__`, so no plain text is visible (R6) |
| **Integrity** | SHA-256 of every encrypted file, checked after every copy; SHA256SUMS of every file inside the set, checked before every restore |
| **No passwords in scripts or the repository** | The backup password reaches only the backup container (from `.env`). Roles are backed up without passwords. `.gitignore` keeps `.env`, keys, certificates and backups out of the public repository; `.env.example` has empty values |
| **Least privilege** | `backup_agent`: read-only sessions, no DELETE, not a superuser; REPLICATION only for `pg_basebackup`, only over TLS from private addresses |
| **Permissions** | umask 077: every backup file 600, every folder 700; the key file 600 |
| **The key** | Printed in a sealed envelope in the clinic safe (dentist) and in the DBA's password manager. Never stored with the backups. Lost key = no backup can be opened |
| **Plain text** | Decrypted files exist only in a temporary folder during a run and are deleted on exit, also after a failure |
| **Offline copy** | The USB disk is unplugged 5 days a week, so ransomware on the PC cannot reach it |

## 7. Restore procedure (tested, with measured recovery time)

Two versions of the same procedure exist:

- **For clinic staff:** the *Staff runbook* (plain language). Staff double-click **RESTORE-DATABASE**, answer two
  questions, and the script does runbook A and all checks. Tested by a classmate on
  {{RUNBOOK_TEST_DATE}} ({{RUNBOOK_TEST_RESULT}}).
- **For the DBA or a technician:** runbooks A–D below. Run in PowerShell in the `sermsook-db` folder.
  Never use `docker compose down -v` during an incident: it would also delete the WAL archive.

**A. Database lost on the same PC** (disk failure, corruption). **Tested on the clinic setup in Docker, 30 Nov:
incident 23:18:27 → database open 23:18:39 (restore 8 s) → recovery confirmed 23:18:47: 20 s in total;
1,709 of 1,709 rows, 8 of 8 tables identical, 80 of 80 checks.**

```
powershell -ExecutionPolicy Bypass -File drill\drill.ps1 -Real -Scenario disk -IncidentTime "HH:mm"
```

The script does the steps below and writes every step with its time to `drill_evidence\`. By hand:

```
docker compose stop backup
docker compose rm -sf db; docker volume rm sermsook_pgdata          # remove ONLY the broken data volume
docker compose --profile restore run --rm -T restore --from local   # newest set, SHA-256 checks, WAL replay settings
docker compose up -d                                                # WAL replay, then the database opens
docker compose run --rm -T backup manifest /backups/drill/after.txt # rows + SHA-256 of all 8 tables
docker compose --profile check run --rm -T checker                  # must end with 80 / 80
docker compose run --rm -T backup nightly                           # new set of the recovered database
```

**B. New PC after flood, fire, theft or ransomware** (only off-site survives). Tested on the test server (3.2 s
restore + replay); full time on a new PC ≈ 1 h (estimate: Docker Desktop 20 min, project + key 10, cloud sync
10, restore 5, checks 15).

```
# 1. Install Docker Desktop and Google Drive for desktop; sign in to the clinic account; wait for sermsook-offsite
# 2. git clone https://github.com/daniil-rezepin/sermsook-db   (or copy the project folder from the USB disk)
# 3. From the sealed envelope / password manager: put back .env and secrets\backup.key; set OFFSITE_DIR in .env
docker compose --profile restore run --rm -T restore --from offsite
docker compose up -d; docker compose --profile check run --rm -T checker; docker compose run --rm -T backup nightly
```

**C. Accidental delete or wrong update: back to just before it.** Tested on the test server (2.4 s; 356 of 356
deleted rows back). The drill script automates it (`drill.ps1 -Scenario delete`): it finds the moment of the
mistake in the audit log, saves later correct changes to CSV, closes the WAL file and waits until it is archived,
restores with `--wipe --target-time "<time>"`, removes the one-time recovery settings, and checks.

**D. Fallback: logical restore.** If a physical restore is impossible (for example after a PostgreSQL upgrade),
restore `sermsook.dump` with `roles.sql` into an empty server with `pg_restore`, then run
`sql/05_roles_privileges.sql` again to set the passwords. Every nightly run already does this into a scratch
server and checks all 8 tables, so this path is tested every day.

## 8. Roles, responsibilities and contacts

| Role | Who | Responsibilities | Contact |
|---|---|---|---|
| Decision owner | Dentist (clinic owner) | Declares a disaster; approves a restore and any data re-entry; keeps the sealed key envelope; decides on PDPA notification | Clinic 062-335-1419; mobile on the printed copy |
| DR coordinator / DBA | Daniil Rezepin | Runs restores (runbooks A–D); reads the backup logs weekly; monthly verify; keeps this plan up to date | Phone and LINE on the printed copy |
| Front desk | Staff on duty | First response: paper mode (cards + printed 7-day list), calls the DBA, notes the time; USB disk on Saturday/Monday; `CHECK-LAST-BACKUP` on Monday; staff runbook | Clinic phone |
| Backup technician | Named by the clinic (e.g. the shop that services the PC) | Runs runbook A or B if the DBA cannot be reached within 1 hour; has a copy of this plan | On the printed copy |
| External | Cloud account recovery; police (theft); PDPC Office | A personal-data breach (e.g. ransomware) is reported to the PDPC Office within 72 hours (PDPA s.37) | – |

Personal phone numbers are written only on the printed copy kept at the clinic, not in this coursework document.
**Open point:** the clinic contact (Sermsuk T.) was asked to approve the data list and requirements (S1, due
11 Nov) but has not answered yet; the plan is ready for the dentist's review.

## 9. Disaster scenarios and response actions

| Scenario | Sign | First response (first 15 minutes) | Recover with | RPO / RTO |
|---|---|---|---|---|
| Server hardware / disk failure | PC will not start, disk errors, database will not open | Front desk: paper mode, note the time, call the DBA. Do not reinstall anything. DBA: check whether the 2nd disk (WAL archive) is readable | A (same PC, new disk) or B (other PC) | ≤ 5 min / 20 s measured (A) – ≈ 1 h (B) |
| Ransomware / malware | Files renamed, ransom note, PC very slow | Pull the network cable and Wi-Fi at once; do NOT plug in the USB disk; do not pay. Dentist: PDPA notification decision (72 h) | B on a clean or reinstalled PC, using off-site versions from before the attack or the USB | 15 min (7 days if the cloud copy was hit) / ≈ 1–2 h |
| Power outage | PC off | Paper mode. When power returns: nothing to do; the database recovers itself and the scheduler runs any missed backup | Automatic; checker after 10 min | 0 / length of the outage |
| Accidental deletion or wrong update | Records missing; the audit log shows a DELETE | Stop entering data in that part; note the time; call the DBA. Do not fix by hand | C (point in time) | 0 for the deleted data / ≈ 30 min |
| Flood, fire or theft | Clinic or PC lost | Safety first. Paper mode (patients' cards). Dentist calls the DBA; police report for theft | B on a new PC from off-site | ≤ 15 min / ≈ 1 h after a PC is available |
| Backups stop working | `CHECK-LAST-BACKUP` shows PROBLEM, or the weekly review finds no SUCCESS | DBA fixes the cause the same day (disk full, key missing, Docker stopped), then runs a nightly by hand | `docker compose run --rm backup nightly` | Risk only: RPO grows until fixed |

## 10. Testing, review and update schedule

| When | Test or review | Who | Done when |
|---|---|---|---|
| Every night | Automatic restore test of the new set into a scratch server (rows + SHA-256) | Backup scheduler | `RESULT: SUCCESS` in the log |
| Every Monday | `CHECK-LAST-BACKUP`; USB disk unplugged and taken home | Front desk | Green OK |
| Every Sunday | Read the week's nightly and WAL-sync logs (7 × SUCCESS); run the check script | DBA | Noted in the weekly log |
| Monthly (1st Monday) | `verify latest` from USB and from off-site; check the key envelope is sealed and readable | DBA + dentist | Both verify logs 8 / 8 |
| Every 3 months | Timed drill (A or C) with `drill.ps1`; one staff member practises `RESTORE-DATABASE` with the staff runbook; review this plan with the dentist | DBA + dentist + staff | New drill evidence folder; plan version updated |
| By Jan 2027 | **Timed drill of path B on a second PC** (still an estimate) | DBA | RTO of path B measured |
| Every 30 June | New passwords (they expire 30 Jun 2027) and a new encryption key; keep the old key until its last monthly set expires | DBA | Plan and envelope updated |
| After any change | New PC, new disk, schema change or real incident: run a drill and update this plan | DBA | Version table updated |

| Version | Date | Change |
|---|---|---|
| 0.9 | 30 Nov 2026 | First draft (S4): scope, targets, runbooks A–D tested on the test server (drills A–C), six scenarios |
| 1.0 | {{FINAL_DATE}} | Timed drill on the clinic setup in Docker (20 s, 100%); drill runbook automated (`drill.ps1`) with the improvements found in the drill; staff runbook with double-click helpers, tested by a classmate; cloud copy (CP4) added as an extra; 5 nights of scheduled backups ({{NIGHTS_RESULT}}); open points: clinic approval, path-B drill, server logs 31 → 180 days |
