# SMAART results

**Mission (S1/S2):** set up, secure and back up a PostgreSQL database for Sermsook Dental Clinic so that they can
recover the records of their Thai and foreign patients within 2 hours after a disaster, and protect medical
histories and treatment notes.

| # | Target | Actual result | Explanation (if missed) |
|---|---|---|---|
| M1 | RPO = 15 min | 150 s (disk failure), 2 min 30 s (site loss) | Target exceeded (test-server crash drills) |
| M2 | RTO = 2 h, timed in a drill | 20 s incident → confirmed (restore 8 s) | Exceeded for path A on my PC; new-PC path B ≈ 1 h is still an estimate |
| M3 | 100% of rows in all 8 tables | 1,709 of 1,709 rows, 8/8 SHA-256 identical | Met (Docker drill; also 8/8 every night) |
| M4 | 4 roles, ≥ 24 permission checks, 100% pass | 4 roles, 34 of 34 (80 of 80 checks in all) | Exceeded |
| M5 | Daily 30 days, monthly 12 months | 30 daily + 11 monthly kept, 359 deleted (400-set test) | Met; month 12 is the current month's set inside the 30 dailies |
| M5 | 3 copies, 1 off-site | 3 copies, each restore-tested 8/8 (+ Aiven copy) | Met |
| R4 | 0 missed nights in the test period | {{R4_RESULT}} | {{R4_EXPL}} |
| R6 | 100% of backups AES-256; passwords 12+ SCRAM; 0 shared logins | 100% encrypted, wrong key refused; all logins SCRAM, 12+; 0 shared | Met |
| R7 | 20 of 20 test changes in audit_log; UPDATE denied | 20 of 20; UPDATE denied | Met |
| R8 | Records kept ≥ 5 years; staff cannot delete | 0 DELETE rights for staff; review list only (3 of 3) | Met; 5 years still to confirm with the clinic |
| R9 | 100% mixed-script cases; 20% foreign patients | 100%; 50 of 250 = 20% | Met |
| R10 | 7-day list on 5 of 5 test days, < 1 min | {{R10_RESULT}} | {{R10_EXPL}} |
| A | 8 h a week, 48 h in total | about 4–8 h a week, 30–40 h (estimate) | Within budget; none of the S1 cuts was needed |
| A | Clinic approval by 11 Nov | Asked, no answer | **Missed**: the plan is ready for the dentist's review |
| A | ≥ 2 commits a week | 1 repository, created 1 Dec ({{COMMITS}} commits) | **Missed**: work was kept as dated stage packages; the repo started at CP4 |
| A | Weekly log every Sunday | Rebuilt on 1 Dec from dated evidence | **Missed**: not written weekly |
| T | Drill by 2 Dec; package by 9 Dec | Drill 30 Nov; package {{PACKAGE_DATE}} | Backup plan 5 days late (30 Nov, not 25 Nov) |
