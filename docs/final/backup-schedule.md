# Backup schedule

Sermsook Dental Clinic database · final version 1.0 · Daniil Rezepin (202200246)
Everything below runs by itself in the `backup` container (`backup/backup.sh schedule`), started with
`docker compose up -d`. Times are Asia/Bangkok. The clinic is open 9:00–19:30.

| What | Type | When | Where it goes | Requirement |
|---|---|---|---|---|
| **Nightly backup set** | Full: logical (`pg_dump -Fc`, one snapshot) **and** physical (`pg_basebackup`), plus a manifest of rows + SHA-256 for all 8 tables | Every day at **19:45** (after closing). If the PC was off, a catch-up run starts as soon as it is back and no good set is younger than 26 h. A failed run is retried after 30 min. | Copy 1 local folder; copy 3 off-site folder; copy 2 USB disk when plugged in (every missing set is copied). All AES-256 encrypted | R1, R4, R6 |
| **Restore test** | Full restore of the new set into a separate scratch server; rows + SHA-256 of all 8 tables compared | Every nightly run | Temporary, deleted after the test | R3 |
| **WAL archive** | Continuous: every change, as WAL files (gzip) | Each finished WAL file; a file is closed at least every **5 min** while data changes (`archive_timeout`) | Second disk (`walarchive` volume) | R1 |
| **Off-site WAL copy** | Continuous, encrypted copy of the WAL archive | Every **10 min** | Off-site folder `/wal`, AES-256 | R1 |
| **7-day appointment list** | Printable page with the next 7 days (time, DN, name, phone, purpose) | Every nightly run (0.0 s for 24 appointments) | `offline/next_7_days.html` on the clinic PC | R10 |
| **USB disk** | Copy 2 (offline most of the time) | Plugged in Saturday before 19:45, unplugged Monday | Dentist's home in between | R4, ransomware |
| **Monthly verify** | Restore test of the newest set **from the USB disk and from the off-site copy** | First Monday of the month (DBA) | Temporary | R3, R4 |
| **Weekly review** | Read the week's nightly and WAL-sync logs (7 × SUCCESS); run `CHECK-LAST-BACKUP` | Every Monday (front desk) and Sunday (DBA) | Weekly log | R4 |

**Why 19:45:** after the last patient (19:30), so the set holds the whole day, and before the PC is switched off.
**Why this meets RPO 15 min:** the nightly set is the starting point; the WAL archive adds every later change
(≤ 5 min behind on the same PC); the off-site WAL copy is ≤ 10 min behind that, so even if the whole clinic is
lost, at most 5 + 10 = 15 min of entries are lost. Measured: 150 s (disk failure) and 2 min 30 s (site loss).

**One lock for all jobs:** the scheduler and any manual run share one lock (a directory, which also works on
Windows bind mounts); a second job is refused, and the scheduler waits up to 10 min for the database after a
restart.

Commands for the DBA (in the `sermsook-db` folder):

```
docker compose run --rm backup nightly                      # a backup set now
docker compose run --rm -e LOCATION=offsite backup verify latest   # restore-test the off-site copy
docker compose run --rm -e LOCATION=usb backup verify latest       # restore-test the USB copy
docker compose run --rm backup wal-sync                     # off-site WAL copy now
```
