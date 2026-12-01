# Runbook test with one classmate (about 25 minutes)

The final package needs one classmate who tested the staff runbook, what confused them, and what was
changed after their feedback. The tester plays a front-desk worker who knows nothing about databases.

## A. Before the test (Daniil, 5 minutes, the tester does not watch)

In PowerShell, in the `sermsook-db` folder:

```
docker compose up -d
powershell -ExecutionPolicy Bypass -File drill\drill.ps1 -BaselineOnly
```

The second line takes a fresh backup and records the exact contents of all 8 tables. Then break the
database (the backups and the WAL archive are not touched). **Write down the time.**

```
docker compose kill db
docker compose rm -f db
docker volume rm sermsook_pgdata
```

Print `docs/final/runbook.pdf` and put it next to the computer. Open the `sermsook-db` folder in Explorer.

## B. Rules

- The tester uses **only the printed runbook**. Do not explain anything; note every question they ask.
- You play two people: **the dentist** (answer "yes" if asked for permission) and **Daniil** (unreachable).
- Take two screenshots (**Win + Shift + S**): the CHECK-LAST-BACKUP window, and the end of the RESTORE window.

## C. Tasks (read them out one at a time)

| # | Read this to the tester |
|---|---|
| 1 | "It is Monday morning. Check whether last night's backup worked." |
| 2 | "A patient is at the desk, but their records do not open. Show me what you do in the first 15 minutes." |
| 3 | "You restarted the computer and waited, nothing changed. The dentist says yes. Daniil does not answer his phone. Get the records back." |
| 4 | "Find the list of the next 7 days of appointments." (open it; no need to print) |

## D. What you write down

| Task | Start | End | Done without help? | Where they stopped, hesitated or asked something | Mistakes |
|---|---|---|---|---|---|
| 1 | | | yes / no | | |
| 2 | | | yes / no | | |
| 3 | | | yes / no | | |
| 4 | | | yes / no | | |

## E. Ask the tester afterwards

1. What confused you? (step, word, picture, order)
2. Was any word too technical? Which one?
3. What would you change so a new front-desk worker gets it right the first time?
4. How sure did you feel, from 1 (not at all) to 5 (completely)?
5. May I write your name and student ID in my report?

## F. Send to Daniil's report (to Claude)

- The tester's name (only with their OK), the date, the table in D and the answers in E
- The two screenshots
- The folder `drill_evidence\<date_time>_incident_disk` (zip it), and the file
  `backups\drill\<date_time>_baseline_before.txt`
