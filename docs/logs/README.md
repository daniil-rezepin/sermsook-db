# Logs

Copies of real log files from this project. Nothing here contains a password, a key or real patient data
(all data is synthetic). Two different machines made these logs, so each folder says which one.

| Folder | Machine | What it shows |
|---|---|---|
| `docker_2026-11-30_backup/` | My Windows PC, Docker Desktop (the clinic set-up) | One nightly run (dump + base backup, encrypted, copied to USB and off-site, restore test), the scheduler refusing a second run while one is active (lock), WAL sync to off-site, and a restore test from the off-site copy |
| `docker_2026-11-30_drill/` | My Windows PC, Docker Desktop | The timed DR drill (S5): data volume destroyed, restored in 20 s, 1,709 of 1,709 rows, 80/80 checks. `timeline.log` has every step with its time; `summary.json` the results |
| `test_server_2026-11-30/` | A Linux test server used while writing the scripts (same `backup.sh`, PostgreSQL 16, not the clinic PC) | The retention test (30 daily + 11 monthly kept, 359 deleted), a restore test from the USB copy, and drills A (disk), B (site loss) and C (wrong delete, point in time), which measured the RPO of 150 s |
| `docker_2026-12-0X_nightly/` | My Windows PC, Docker Desktop | The five unattended nights, 1–5 December (added when collected) |

The test-server logs are evidence that the scripts work, not of the clinic PC. Every number from the clinic
PC in the reports comes from the `docker_` folders.
