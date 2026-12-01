# SMAART results

**Mission:** a secured, backed-up PostgreSQL database for Sermsook Dental Clinic, so that the records of Thai and
foreign patients can be recovered within 2 hours after a disaster, with medical histories protected.

| # | Target | Actual result | Explanation if missed |
|---|---|---|---|
| M1 | RPO ≤ 15 min | 150 s (disk failure and site loss) | Met (test-server crash drills) |
| M2 | RTO ≤ 2 h, timed in a drill | 20 s incident → confirmed | Met for path A; new-PC path B ≈ 1 h not timed yet |
| M3 | 100% of rows, all 8 tables | 1,709 of 1,709 rows, 8/8 SHA-256 | Met |
| M4 | 4 roles, ≥ 24 permission checks, 100% | 34 of 34 (80 of 80 checks in all) | Met |
| M5 | 30 daily + 12 monthly sets; 3 copies, 1 off-site | 30 + 11 kept, 359 deleted (test); 3 copies, each restore-tested | Met (12th month = this month, inside the dailies) |
| R4 | 0 missed nights in the test period | {{R4_RESULT}} | {{R4_EXPL}} |
| R6 | 100% AES-256; SCRAM, 12+ chars; 0 shared logins | 100%; wrong key refused; all SCRAM 12+; 0 shared | Met |
| R7 | 20 of 20 test changes audited; UPDATE denied | 20 of 20; UPDATE denied | Met |
| R8 | Kept ≥ 5 years; staff cannot delete | 0 DELETE rights for staff (3 of 3 checks) | Met; 5 years to confirm with the clinic |
| R9 | 100% mixed-script cases; 20% foreign | 100%; 50 of 250 = 20% | Met |
| R10 | 7-day list on 5 of 5 days, < 1 min | {{R10_RESULT}} | {{R10_EXPL}} |
| A | ≤ 8 h a week, 48 h in total | about 4–8 h a week, 30–40 h | Met (estimate, no time sheet) |
| A | Clinic approval by 11 Nov | Asked, no answer | **Missed:** plan ready for the dentist's review |
| A | ≥ 2 commits a week | Repository from 1 Dec, {{COMMITS}} commits | **Missed:** dated stage packages before CP4 |
| A | Weekly log every Sunday | Rebuilt on 1 Dec from dated files | **Missed:** not written weekly |
| T | Plan 25 Nov; drill 2 Dec; package 9 Dec | 30 Nov; 30 Nov; {{PACKAGE_DATE}} | Plan **5 days late**; drill on time |
