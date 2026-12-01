# Your clinic records: what is in place and what to do

**For Sermsook Dental Clinic** · from Daniil Rezepin, IT student (APIU), December 2026 · keep this page

## What I built for you

A practice version of a clinic database for patients, medical histories, appointments, treatments and payments,
with **made-up data only**. It shows how the clinic's real records could be protected. Nothing from your real
system was copied.

## What protects the records

| | |
|---|---|
| **A backup every evening at 19:45** | Made by itself, locked with a key (AES-256), checked by restoring it into a test copy every night. |
| **Changes saved every 5 minutes** | If the computer breaks during the day, at most the last few minutes of typing are lost (target 15 min; measured 2.5 min). |
| **Three copies in three places** | The clinic computer, a USB disk that goes home with the dentist, and the clinic's Google Drive. A fire, theft or virus cannot reach all three. |
| **Only the right people see health data** | The front desk cannot see medical histories or treatment notes. Every change to health data is recorded: who, when, before and after. |
| **Back in service fast** | In our test the records were back and checked in **20 seconds** (target: 2 hours). |

## What the staff do

- **Every day:** leave the computer on in the evening (or switch it on next morning). Nothing else.
- **Saturday:** plug in the USB disk. **Monday:** double-click **CHECK-LAST-BACKUP**, then eject the disk and the
  dentist takes it home.
- **If something goes wrong:** paper mode (patients' cards + **PRINT-7-DAY-LIST**), write down the time, call Daniil.
  Do not reinstall or "clean up" anything.
- **Getting the records back:** Daniil does it. If he cannot be reached within 1 hour and the dentist says yes,
  a staff member double-clicks **RESTORE-DATABASE** and follows the staff guide.

## What only the dentist does

- Keeps the **sealed envelope** (backup key and passwords) in the safe, and the USB disk at home.
- Decides on a restore, on paper mode and on treatment that must wait for the records.
- If patient data may have leaked (for example after a virus), decides on telling the PDPC Office **within
  72 hours** (PDPA s.37).

## My recommendations

1. **Back up the X-ray image folder too.** It is not in the database and needs its own copy.
2. **Confirm how long records must be kept.** I used 5 years after the last visit; nothing is deleted automatically.
3. **Practise once every 3 months.** One staff member restores with the staff guide while Daniil watches (25 minutes).
4. **Ask your system supplier where your current backups are and when they were last tested.** In 2020 a hospital
   in Saraburi lost access to its patient records to ransomware, and its backups were not up to date.

**Documents:** Staff guide (3 pages, next to the computer) · Disaster Recovery Plan · github.com/daniil-rezepin/sermsook-db
**Contact:** Daniil Rezepin (number on the printed copy) · Clinic 062-335-1419
