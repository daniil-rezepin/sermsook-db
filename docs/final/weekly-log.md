# Weekly progress log

Daniil Rezepin (202200246) · Sermsook Dental Clinic database.
**Honest note:** S1 promised a log every Sunday (hours, done, next, problems). I did not keep it weekly. This log
was rebuilt on 1 December from dated evidence: submissions, PDFs, Docker logs, the drill and CP4 logs, and the
commit history. Hours were not timed; my estimate is **4–8 hours a week**, about **30–40 hours in total**
(S1 budget: 8 h a week, 48 h).

| Week | Done (with evidence) | Problems | Next |
|---|---|---|---|
| **2–8 Nov** (wk 45) | 3 Nov: visited Sermsook Dental Clinic as a patient and asked how records are kept (my appointment card). 4 Nov: S1 *Know your ground* and S2 *Read the local system* submitted (R1–R10, SMAART mission). Asked the clinic contact to approve the data list and requirements | The clinic would not show its system (privacy), so the data list is partly assumed | Build the database |
| **9–15 Nov** (wk 46) | 10 Nov: S3 built: Docker Compose, 8 tables, 4 roles + personal logins, TLS + SCRAM, audit trigger, 1,709 synthetic rows (20% foreign patients), Thai sorting, 7-day list view; check script 80/80 (S3 PDF) | No answer from the clinic about the approval (due 11 Nov) | Backups (S4) |
| **16–22 Nov** (wk 47) | No capstone work recorded in the project files | Other courses | – |
| **23–29 Nov** (wk 48) | No capstone work recorded in the project files | The S1 date for the running backup plan (25 Nov) was missed | – |
| **30 Nov – 6 Dec** (wk 49) | 30 Nov: S4 backup system **on my PC**: nightly set 1,709 → 1,709 rows, off-site restore test 8/8, WAL off-site sync, lock test; crash drills A–C and retention test on the test server. 30 Nov 23:18: **timed DR drill on my PC**: 20 s, 100% (S5). 1 Dec: CP4 procedure + trigger, cloud copy in Aiven (7/7 steps), public repository. 1 Dec: final package started; runbook + helpers; 5 nights of scheduled backups started. {{WEEK49_EXTRA}} | Regional number format in the drill log; Aiven host and an open IPv6 range in screenshots (both fixed); approval still missing | Classmate runbook test; final package |
| **7–9 Dec** (wk 50) | {{WEEK50}} | | Defense (week of 14 Dec) |

**Against the S1 timeline:**

| S1 date | Milestone | Actual |
|---|---|---|
| Wed 4 Nov | S1 + S2 submitted | 4 Nov ✓ |
| Wed 11 Nov | Clinic approves data list and requirements; schema, roles and data loaded | Schema, roles and data 10 Nov ✓; **approval: asked, no answer** ✗ |
| Wed 18 Nov | Permission matrix and security settings tested | 10 Nov ✓ (early) |
| Wed 25 Nov | Backup and recovery running | 30 Nov (5 days late) |
| Wed 2 Dec | Disaster drill: timed restore, RPO, RTO, 100% | 30 Nov ✓ (early) |
| Wed 9 Dec | Package | {{PACKAGE_DATE}} |
