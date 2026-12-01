# Final package: where everything is

Daniil Rezepin (202200246) · IT321 capstone · Sermsook Dental Clinic. All data in this project is made up
(`is_synthetic = true` on every row); all passwords are made up and none is in this repository.

## Final Backup and DR Package

| Required item | File |
|---|---|
| Final backup scripts | `backup/backup.sh` (nightly set, WAL sync, verify, retention), `backup/restore.sh`, `docker-compose.yml` (`backup` service and scheduler), `drill/drill.ps1`, `tools/check-backup.ps1`, `tools/restore-database.ps1`, the three `.bat` files in the project folder |
| Backup logs | `docs/final/evidence-logs.md` (extracts and the scripts list); full logs in `docs/logs/` (see `docs/logs/README.md` for which machine made each log) |
| Backup schedule | `docs/final/backup-schedule.md` |
| Retention policy | `docs/final/retention-policy.md` |
| Final DR plan (10-point checklist) | `docs/final/dr-plan.md`, sections 1–10 match checklist points 1–10 |

## Runbook for non-expert staff

| Required item | File |
|---|---|
| Staff runbook (plain English, step by step, examples) | `docs/final/runbook.md` (printable: `runbook.pdf`) |
| Classmate test: who, what confused them, what changed | `docs/final/runbook-test.md` (test protocol and results) |

## Project Evidence and Reflection Package

| Required item | File |
|---|---|
| Decision log with rejected alternatives | `docs/final/decision-log.md` |
| AI use ledger | `docs/final/ai-use-ledger.md` |
| Weekly progress log | `docs/final/weekly-log.md` |
| One-page summary for the organisation | `docs/final/org-summary.md` |
| Half-page SMAART results (target / actual / explanation) | `docs/final/smaart-results.md` |
| Exchange: two sources from outside the Global North | `docs/final/exchange.md` |
| Decide: one-page reflection | `docs/final/reflection.md` |

## Earlier stages that the final package builds on

| Stage | In the repository |
|---|---|
| S3 build and security | `sql/01`–`05`, `config/`, `checks/check_requirements.sh` (80 checks) |
| S4 backup and DR plan v0.9 | `backup/`, `docker-compose.yml` |
| S5 DR drill | `drill/drill.ps1`, `docs/logs/docker_2026-11-30_drill/` |
| CP4 procedure, trigger, cloud copy | `database/cp4_logic.sql`, `database/cp4_compare.sql`, `cloud/cp4.sh`, `docs/cp4-evidence.md` |

Never in this repository (kept out by `.gitignore`): `.env`, `secrets/` (backup key, certificates),
`backups*/`, `offline/`, `evidence/`, `drill_evidence/` and any `*.dump`.
