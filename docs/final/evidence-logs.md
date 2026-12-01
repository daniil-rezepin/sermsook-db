# Backup scripts and logs (evidence)

Full logs are in the repository under `docs/logs/`. Below are short extracts: most lines are left out, and
dates, version strings and some words are cut so that lines fit the page. Nothing is added or changed.
The machine is named for each extract (see `docs/logs/README.md`).

## Final backup scripts

| File | What it does | Runs where |
|---|---|---|
| `backup/backup.sh` | `schedule` (19:45 + catch-up + retry), `nightly`, `wal-sync`, `verify`, `retention`, `manifest`, `compare` | `backup` container |
| `backup/restore.sh` | Restore from local, USB or off-site: base backup + WAL replay, or to a point in time | `restore` container |
| `docker-compose.yml` | The services: database, backup scheduler, restore, checker, cloud copy | Docker Desktop |
| `config/postgresql.conf` | `archive_mode = on`, `archive_timeout = 5min`, gzip WAL archive, TLS, SCRAM, logging | Database |
| `drill/drill.ps1` | Timed DR drill and the real-incident restore (`-Real`) with integrity proof | Clinic PC (PowerShell) |
| `tools/check-backup.ps1` + `CHECK-LAST-BACKUP.bat` | One-line staff check of last night's backup | Clinic PC |
| `tools/restore-database.ps1` + `RESTORE-DATABASE.bat` | Staff restore after the dentist's yes | Clinic PC |
| `checks/check_requirements.sh` | 80 checks of the requirements after any change or restore | `checker` container |

## 1. Nightly backup set — clinic set-up on my PC (Docker), 30 Nov 2026 22:55

```
 Set:        sermsook_20261130_225511
 Retention:  daily 30 days + monthly 12 months; WAL archive 7 days
2026-11-30 22:55:11  [ OK ] Connected with TLS: PostgreSQL 16.15 | ssl=true | archive_mode=on
2026-11-30 22:55:11  [ OK ] Printable list written: /offline/next_7_days.html (24 appointments, 0.0 s)
2026-11-30 22:55:11  [ OK ] Manifest: row count + SHA-256 of 8 tables (1709 rows, 0.0 s)
2026-11-30 22:55:11  [ OK ] pg_dump -Fc finished: sermsook.dump, 84K, 0.1 s
2026-11-30 22:55:12  [ OK ] Base backup finished: base.tar.gz 4.2M + pg_wal.tar.gz 20K, 0.6 s
2026-11-30 22:55:12  [ OK ] SHA256SUMS written and checked (8 files)
2026-11-30 22:55:12  [ OK ] Encrypted: sermsook_20261130_225511.tar.enc (4.5M), SHA-256 0a8a3a928f65bc66...
2026-11-30 22:55:12  [ OK ] local:   /backups/local/sermsook_20261130_225511.tar.enc  sha256sum -c: OK
2026-11-30 22:55:14  [ OK ] pg_restore into sermsook_restore_test completed with 0 errors in 1.3 s
2026-11-30 22:55:14  [ OK ] Exact row-count verification: 8 of 8 tables match (1709 rows → 1709 rows) ✓
2026-11-30 22:55:14  [ OK ] Table content SHA-256: 8 of 8 tables identical ✓
2026-11-30 22:55:14  [ OK ] Wrong key: decryption refused ('bad decrypt') ✓
2026-11-30 22:55:14  [ OK ] usb:     /usb/sermsook_20261130_225511.tar.enc  sha256sum -c: OK
2026-11-30 22:55:15  [ OK ] offsite: /offsite/sermsook_20261130_225511.tar.enc  sha256sum -c: OK
2026-11-30 22:55:15  [ OK ] WAL archive: 4 files (2.6M), 0 older than 7 days removed
 RESULT: SUCCESS with 3 warning(s)   set sermsook_20261130_225511
 Backup completed ✓   Restore completed ✓   SHA256 checksum match ✓   Row counts match exactly ✓
```

The 3 warnings are the first-run notice that a new encryption key was created and must go into the sealed
envelope.

## 2. One job at a time — same PC, 2 s later

```
2026-11-30 22:55:13  [FAIL] Another backup is running (lock /backups/state/lock is less than 60 min old)
```

## 3. Off-site copy restore test and off-site WAL copy — same PC

```
2026-11-30 22:55:17  [ OK ] pg_restore into sermsook_restore_test completed with 0 errors in 1.9 s
2026-11-30 22:55:18  [ OK ] Row counts match exactly and content SHA-256 identical for 8 of 8 tables ✓
2026-11-30 22:55:16  wal-sync: 4 new WAL file(s) encrypted to /offsite/wal (4 stored)
```

## 4. Timed DR drill — same PC, 30 Nov 2026 23:18 (S5)

```
23:18:27  INCIDENT  DISASTER: disk failure - the database container and its data volume are destroyed.
23:18:31  DETECT    Health check: sermsook-db = container not found; database answers: no -> incident confirmed
23:18:31  RESTORE   Restore started (runbook A (same PC, data volume lost))
23:18:39  RESTORE   Restore completed: WAL replayed, database open again (0 min 08 s after the restore started)
23:18:47  CONFIRM   Recovery confirmed: 8 of 8 tables identical (exact row counts + SHA-256), checks 80 / 80
23:18:52  SUMMARY   Total recovery time:  0 min 20 s  (incident -> confirmed; limit 60 min: WITHIN LIMIT)
```

## 5. Data loss measured (RPO) — Linux test server, same scripts

```
22:45:32  CRASH: server killed, data volume destroyed; WAL archive (2nd disk) survives
22:45:35  DATA LOSS (RPO measured) = crash 22:45:32 - newest recovered row 22:43:02 = 150 s
22:45:40  Requirement check after restore A:  Checks passed: 80 / 80 (100%)
22:45:44  DATA LOSS (off-site RPO measured) = 150 s
22:45:50  Requirement check after restore B:  Checks passed: 80 / 80 (100%)
```

## 6. Retention test — Linux test server (400 made-up sets, one per day)

```
Retention self-test: 400 nightly sets (one per day), today = 2026-11-30
  keep daily  : 30   (newest 20261130, oldest 20261101)
  keep monthly: 11   (20251201 ... 20261001)
  delete      : 359
```

## 7. Five unattended nights — my PC, 1–5 December 2026

{{NIGHTS_TABLE}}
