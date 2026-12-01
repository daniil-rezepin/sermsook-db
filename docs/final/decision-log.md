# Decision log

Sermsook Dental Clinic database · Daniil Rezepin (202200246) · decisions from S1 to the final package, oldest first.
"Rejected" lists the alternatives I considered and why they lost.

| # | When | Decision | Rejected alternatives and why |
|---|---|---|---|
| 1 | S1, 4 Nov | **PostgreSQL in Docker on the clinic PC** | *MySQL*: also possible, but my course labs used PostgreSQL in Docker, and PostgreSQL's WAL archiving gives point-in-time recovery with built-in tools; *SQLite / MS Access*: no roles, no TLS, no WAL archiving, so R1, R5 and R6 impossible; *a cloud-only database*: the clinic's internet can fail, and every query would leave the clinic with health data in it |
| 2 | S1, 4 Nov | **RPO 15 min, RTO 2 h** | *RPO near 0 with a streaming replica*: needs a second always-on server and someone to run it, which a one-dentist clinic does not have; *nightly dumps only (RPO 24 h)*: a whole day of medical notes lost after a disk failure |
| 3 | S2, 4 Nov | **`id_type` + `id_number` instead of a required 13-digit Thai ID (R9)** | *Thai ID as the patient key*: the clinic serves foreigners without a Thai ID (I was registered in English myself); the short DN stays the key, as at the clinic today |
| 4 | S2, 4 Nov | **Printable 7-day appointment list every evening (R10)**, not a replacement for the paper card | *Only the restore*: up to 2 h with no idea who is coming; *replacing the paper card*: it works without power, and S2 says the design must not make it worse |
| 5 | S3, 10 Nov | **Database collation ICU th-TH** | *The default (C / libc) order*: Thai names sort by character code, so names starting with a leading vowel (เ, ไ) land in the wrong place in every alphabetical list |
| 6 | S3, 10 Nov | **4 group roles that cannot log in + one personal login per person** | *Shared logins*: the audit log could not say who did what, and one leaked password would open everything (R6: 0 shared logins) |
| 7 | S3, 10 Nov | **Audit trail with a trigger into an append-only `audit_log`** | *pgaudit*: an extra library to install and load into the server, and it logs statements, not old and new values of the rows (R7 needs both) |
| 8 | S3, 10 Nov | **TLS + SCRAM even on the clinic network; `pg_hba.conf` only for private addresses** | *Plain connections inside the clinic*: health data would cross the Wi-Fi in clear text |
| 9 | S4, 30 Nov | **Nightly set = `pg_dump` + `pg_basebackup` + WAL archiving, all in one script** | *pg_dump only*: RPO 24 h; *pgBackRest or Barman*: strong tools, but another program to install, configure and learn, for a 50 MB database; *file copies of the data folder*: inconsistent while the server runs |
| 10 | S4, 30 Nov | **OpenSSL AES-256-CBC with a PBKDF2 key** | *GPG or age*: extra tools and key files to manage, while OpenSSL is already in the postgres image; *7-Zip with a password*: Windows-only and hard to automate in the container |
| 11 | S4, 30 Nov | **Off-site copy = a Google Drive synced folder, plus encrypted WAL every 10 min** | *An object-storage bucket (S3, B2)*: another account and API keys to manage, usually with a payment card; *USB rotation only*: a fire or theft takes the PC and the disk if both are in the clinic; *no off-site WAL*: losing the site would lose up to 24 h |
| 12 | S4, 30 Nov | **USB disk plugged in weekly, not every night** | *Always plugged in*: ransomware on the PC would encrypt it too |
| 13 | S4, 30 Nov | **SHA-256 per table instead of MD5 (S1 said MD5)** | *MD5*: the course asks for SHA-256, and it is the stronger hash |
| 14 | S4, 30 Nov | **A directory as the backup lock** | *flock*: may not work on Windows bind mounts, so two jobs could run at once |
| 15 | Drill, 30 Nov | **The whole runbook as one timed script (`drill.ps1`)** that logs every step | *Typing the commands by hand and writing times down*: slow under stress and the times are guesses; the script also produced the incident note and restore log |
| 16 | Drill, 30 Nov | **Helper services no longer start the database (`depends_on` removed)** | *Keep it*: after a disaster, `docker compose run` of a helper started a fresh, empty seeded database on the empty volume, and the restore would be refused or staff could work in a fake database |
| 17 | Drill, 30 Nov | **Integrity proof = rows + SHA-256 of all 8 tables before and after** | *Row counts only*: a changed value would not show; *spot checks*: not 100% |
| 18 | CP4, 1 Dec | **Trigger: a treatment can never be paid more than its price** | *Another audit trigger*: the clinic already has one; *a trigger blocking overlapping appointments*: S2 says the design must not block overlapping bookings, because the clinic's flexible queue works |
| 19 | CP4, 1 Dec | **Procedure `record_payment` with SECURITY INVOKER** (the caller's rights) | *SECURITY DEFINER*: the front desk would get the owner's rights inside it, which is harder to explain and to audit |
| 20 | CP4, 1 Dec | **Cloud copy in its own database `sermsook` with ICU th-TH and the Bangkok time zone** | *Import into Aiven's `defaultdb`*: rehearsal showed Thai names sorted by character code |
| 21 | CP4, 1 Dec | **REVOKE EXECUTE from PUBLIC again after the import** | *Trust the dump*: `--no-acl` also drops REVOKEs, so 5 routines, including the patient search that runs with its owner's rights, were open to every account |
| 22 | CP4, 1 Dec | **Public repository with a clean history; `.env.example` with empty values** | *The private repo from S1*: the course requires a link that opens without asking for access; *keeping the made-up lab passwords in `.env.example`*: they are the real logins of the lab database, and a password in the history costs marks |
| 23 | Final, 1 Dec | **Staff double-click three helpers (CHECK, RESTORE, PRINT)** instead of typing commands | *A runbook with PowerShell commands*: one typo can delete the wrong volume; non-technical staff should not type commands |
| 24 | Final, 1 Dec | **Real-incident mode checks "nothing lost" against last night's set** | *Exact match with the set*: the WAL replay also brings back today's changes, so a perfect restore would be reported as CHECK and scare staff |
| 25 | Final, 1 Dec | **5 real nights of scheduled backups before submitting** | *Submit with the one day of logs*: R4 ("0 missed nights") and R10 ("5 of 5 test days") would only be partly measured |
