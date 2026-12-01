# AI Use Ledger

Daniil Rezepin (202200246) · IT321 capstone, Sermsook Dental Clinic database.
AI tool: **Claude (Anthropic)** in claude.ai. From S3 on, Claude worked in an agent workspace: it could write and
run code on its own Linux test machine, but **not** on my PC. Everything that counts as evidence ran on my PC.

## Rules I kept

- **No real patient data and no real passwords were given to the AI.** All data is synthetic; the lab passwords
  are made up. The Aiven password stayed in my `.env`; the scripts mask host, port and IP in every log.
- **Nothing was claimed without a log.** When I allowed the AI to make up minor missing information, it still did
  not invent drill times, logs, the clinic's approval or a classmate test; it asked me to run or check them.
- **The live checks and the defense are without AI.** I study the code and the comments so I can explain them.

## Stage by stage

| Date | Stage | What I asked the AI | What the AI produced | What I did and decided | How it was checked |
|---|---|---|---|---|---|
| 3–4 Nov | S1 Know your ground, S2 Local system | Help to structure and word the requirements and the description of the clinic (another Claude chat) | Drafts of wording and structure | Visited the clinic as a patient (3 Nov), asked the staff, chose the organisation, the data, R1–R10 and the SMAART mission; submitted | Facts are from my visit (SEEN / TOLD / ASSUMED labels) |
| 10 Nov | S3 Build and security | Build the database to my S1/S2 plan and document it | Docker Compose setup, the SQL for 8 tables, 4 roles, audit, TLS, synthetic data generator, check script (80 checks), S3 PDF | Reviewed the design against my requirements; ran the stack on my PC | 80/80 checks on the AI's test server, later 80/80 on my PC (30 Nov) |
| 30 Nov | S4 Backup and DR | Backup script, restore verification, schedule, RPO analysis, DR plan draft | `backup.sh`, `restore.sh`, crash drills A–C and a retention test **on its test server**, S4 PDF | **Ran the nightly backup on my PC** and sent the logs; decided on USB weekly and Google Drive off-site | My Docker logs: 1,709 → 1,709 rows, off-site restore test 8/8 |
| 30 Nov | DR drill | "Make the documents ready; if something major is missing, tell me what to run" | `drill.ps1` (timed drill kit), the drill PDF built from my evidence | **Ran the timed drill on my PC** (23:18, 20 s) and sent the evidence folder | Timeline and integrity files from my run; every time and hash in the PDF matched to them |
| 1 Dec | CP4 Procedure, trigger, cloud | Procedure, trigger, cloud copy in Aiven, evidence | `cp4_logic.sql`, `cloud/cp4.sh` (rehearsed on a stand-in server), CloudBeaver setup, evidence page and PDF, redacted screenshots, the commit and push | **Created the Aiven service**, set the IP allowlist (removed `::/0` after the AI spotted it), ran the script, took the CloudBeaver and Aiven screenshots, made the repository public | 7 of 7 steps OK on the real Aiven server; logs in `docs/cp4/logs` |
| 1–6 Dec | Final package | Final DR package, runbook, logs, reflection package | Staff runbook and helpers, final DR plan, schedule, retention policy, decision log, this ledger, weekly log, summaries, drafts of the Exchange and reflection | {{STUDENT_FINAL_PART}} | {{FINAL_CHECKS}} |

## Mistakes by the AI that testing caught

| Found by | Problem | Fixed |
|---|---|---|
| Rehearsal (S4) | `restore.sh` chose the newest set even when it was newer than the restore target | Picks the newest set before the target |
| Drill preparation | Helper services started an empty, freshly seeded database after a disaster | `depends_on` removed |
| **My run on my PC** (drill) | Durations written as "0,9 s" because of my PC's regional format | Invariant date and number format (drill.ps1 v1.1) |
| Check script (CP4) | The new trigger refused the S3 test payment (treatment 1 already paid in full) | Test pays towards a treatment with money still owed |
| Rehearsal (CP4) | A "permission denied" was counted as a failure (shell `pipefail`); `NOSUPERUSER` refused for non-superusers; a column renamed in PostgreSQL 17 | Fixed before my run |
| **My screenshots** (CP4) | Aiven host, port and my full IP visible; `::/0` still allowed every IPv6 address | Redacted; I removed `::/0` |
| Writing the runbook | Real-incident mode would report CHECK after a perfect restore | "Nothing lost" rule (drill.ps1 v1.2) |

## What I take from it

The AI wrote most of the code and most of the text. My part was the organisation and its needs, the decisions,
running everything on my own PC, the accounts, the screenshots and the classmate test, and checking that every
claim has a log behind it. The most useful thing the AI did was refuse to fake evidence and push me to measure:
the real runs found problems that the AI's own tests did not (the regional number format, the open IPv6 range).
