# Retention policy

Sermsook Dental Clinic database · final version 1.0 · Daniil Rezepin (202200246)
Applied automatically by `backup/backup.sh` (step 11 of every nightly run) at **each of the 3 locations**.

| What | Kept for | Rule | Why |
|---|---|---|---|
| **Daily backup sets** | **30 days** | Every set younger than 30 days is kept | Recover from a mistake noticed up to a month later (S1, R4) |
| **Monthly backup sets** | **12 months** | The first set of each month is kept for 12 months | Year-end checks, problems found late (S1, R4) |
| **WAL archive** (local, 2nd disk) and **off-site WAL** | **7 days** | Files older than 7 days are deleted | Point-in-time recovery to any second of the last 7 days (runbook C) |
| **Audit log** (`audit.audit_log`) | **at least 1 year** | Append-only; rows younger than 1 year cannot be deleted, even by the DBA (trigger) | R7 |
| **Patient and treatment records** | **at least 5 years after the last visit** | Nothing is deleted automatically; staff roles have no DELETE; `v_records_for_review` lists records older than 5 years for a manual decision with the dentist | R8 (5 years: common practice, to be confirmed with the clinic) |
| **Server logs** | about 31 days | One file per day of the month, overwritten the next month | Stage 3; see the note below |
| **Printed 7-day list** | 7 days | Locked drawer, shredded after 7 days | R10, PDPA |
| **Backups of the cloud copy (CP4)** | Kept only for the restore test | `backups/cloud/`, git-ignored, deleted after the CP4 test | Not part of the clinic schedule |

**Tested:** `backup.sh retention-test` (test server, 30 Nov) created 400 dummy nightly sets covering more than a
year and applied the rule: **30 daily + 11 monthly kept, 359 deleted**. The 12th monthly set is the current
month's first set, which is already one of the 30 daily ones, so all 12 months are covered.

**Size:** one set of the test data is about 4.5 MB encrypted, so 30 daily + 12 monthly ≈ 42 sets ≈ 200 MB per
location. At the clinic's real size (S1: under 50 MB of data in year 1) the sets grow to roughly 10× that,
still under 2 GB per location.

**Note after the Exchange activity:** India's CERT-In baseline for small firms asks for logs kept at least
180 days. Server logs here last about 31 days. Raising this is cheap (one log file per month instead of per day)
and is on the review list for the next version.
