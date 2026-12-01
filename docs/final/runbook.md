# Clinic records: backups and getting them back

**A guide for the staff of Sermsook Dental Clinic** · version 1.0 (draft for testing) · 1 December 2026
Written by Daniil Rezepin (the person who looks after the clinic database). Keep one printed copy next to the
clinic computer and one with this plan's sealed envelope.

---

## The three rules

1. **Never delete, reinstall or "clean up" anything on the clinic computer** without the dentist's OK.
2. **If something is wrong: switch to paper, write down the time, call Daniil.**
3. **Keep the USB disk and the sealed envelope away from the computer.** The USB disk goes home with the
   dentist from Monday to Saturday. The envelope stays in the clinic safe.

## Words used in this guide

| Word | What it means here |
|---|---|
| Clinic database | Where the computer keeps patients, appointments, treatments and payments. |
| Backup | A copy of the clinic database, made by the computer every evening at 19:45. |
| Restore | Getting the records back from a backup after something went wrong. |
| Docker Desktop | The program that runs the clinic database. Its icon is a small **whale** near the clock. |
| USB disk | The small disk marked **SERMSOOK BACKUP**. It holds a weekly copy of the backups. |
| Off-site copy | A copy in the clinic's Google Drive, so the records survive even if the clinic burns down. |
| Sealed envelope | Holds the key that opens the backups and the passwords. Only the dentist opens it. |
| The sermsook-db folder | The folder with the clinic database. There is a shortcut to it on the desktop. |

---

## Every day: nothing to do

The backup runs by itself every evening at **19:45**. You do not have to do anything, but:

- **Leave the computer on** when you go home, or switch it on the next morning. If it was off at 19:45,
  the backup runs as soon as the computer is back on.
- **Do not quit Docker Desktop.** The whale icon near the clock must be there.

## Every week: the USB disk

| When | What to do |
|---|---|
| **Saturday, before closing** | Plug the USB disk **SERMSOOK BACKUP** into the computer. Leave it there. |
| **Monday morning** | Check that the backup worked (next section). Then click the USB icon near the clock, choose **Eject**, unplug the disk and give it to the dentist, who keeps it at home. |

Why: a disk that is always plugged in can be damaged by the same virus or the same fire as the computer.

## How to check that the backup worked (1 minute)

1. Open the **sermsook-db** folder (shortcut on the desktop).
2. Double-click **CHECK-LAST-BACKUP**.
3. A window opens. Read the coloured line:

```
  LAST BACKUP OF THE CLINIC DATABASE
  ----------------------------------
  OK: the last backup worked (Monday 30 November 2026, 22:55).
  USB disk: the backup was copied to it and checked.
  Off-site copy (cloud folder): copied and checked.
```
*(example)*

| You see | What to do |
|---|---|
| Green **OK** | Nothing. Press any key to close the window. |
| Yellow **WARNING** | The computer was probably off. Leave it on tonight and tell Daniil. |
| Red **PROBLEM** | Tell Daniil **today**. It is not an emergency: patients can be seen as normal. |

---

## When something goes wrong: the first 15 minutes

**Always first:** stay calm, write down **the time** and **what you saw**, then follow the line that fits.

| What you see | What you do |
|---|---|
| Patient records do not open, or the computer does not start | 1. Switch to **paper mode** (below). 2. Restart the computer once and wait 5 minutes. 3. Still not working: call **Daniil**. Do not reinstall anything. |
| Strange file names, a message asking for money, the computer is very slow | **This may be a virus (ransomware).** 1. Pull out the **network cable** and switch off **Wi-Fi** at once. 2. **Do NOT plug in the USB disk.** 3. Do not pay anything. 4. Call **Daniil** and tell the **dentist**. 5. Paper mode. |
| Records were deleted or changed by mistake | 1. Stop typing in that part of the program. 2. Write down the time and what happened. 3. Call **Daniil**. Do not try to fix it yourself: he can bring back the records exactly as they were a minute before the mistake. |
| Power cut | Paper mode. When the power is back, switch the computer on: everything starts by itself, and a missed backup runs by itself. |
| Fire, flood or theft | **Safety first.** Paper mode. The dentist calls Daniil, and the police if something was stolen. The records are safe in the off-site copy. |

### Paper mode

- Patients have their own **appointment cards**. Ask for them.
- Use the **printed list of the next 7 days** in the front-desk drawer. To print a new one: double-click
  **PRINT-7-DAY-LIST** in the sermsook-db folder and press **Ctrl + P**. It is made fresh every evening.
- Write every new appointment, payment and treatment note on paper, **with the time**. They are typed in
  when the system is back.
- Health information (allergies, medicines) is not on the list. **The dentist decides** whether risky
  treatment waits until the records are back.

---

## Getting the records back (restore)

**Normally Daniil does this.** Do it yourself **only when all three are true**:

- ✅ restarting the computer did not help (you waited 5 minutes),
- ✅ the dentist has said yes,
- ✅ Daniil cannot come or be reached within 1 hour.

This is for the case where **the computer still works, but the clinic database is broken**.
After a virus, fire, flood or theft, a new computer is needed: call Daniil or the backup technician
(contacts at the end), and give them the sealed envelope.

### Steps

1. Check that **Docker Desktop** is running: the whale icon near the clock is there and still (not moving).
   If it is not there, open **Docker Desktop** from the Start menu and wait until the whale stops moving.
2. Open the **sermsook-db** folder and double-click **RESTORE-DATABASE**.
3. The window asks: *Has the dentist said yes?* Type **YES** (capital letters) and press **Enter**.
4. The window asks: *At what time did the problem start?* Type the time you wrote down, like **14:05**,
   and press **Enter**.
5. **Wait. Do not close the window.** It takes about 1 to 3 minutes. Many lines appear; that is normal.
6. At the end you see one of two boxes:

```
  ================================================================
   SUCCESS: the clinic records are back and have been checked.
   1. Tell the dentist.  2. Staff can use the system again.
   3. Type in what was written on paper during the problem.
  ================================================================
```

```
  ================================================================
   NOT FINISHED: do NOT run this again.
   Take a photo of this screen and call Daniil. Stay on paper.
  ================================================================
```

Just above the box, the window also shows the times, for example (from the clinic's own drill on 30 Nov):

```
SUMMARY   Restore started:      23:18:31
SUMMARY   Restore completed:    23:18:39  (database open, 0 min 08 s)
SUMMARY   Recovery confirmed:   23:18:47  (integrity + checks)
SUMMARY   Total recovery time:  0 min 20 s
```

7. **SUCCESS:** tell the dentist, then type in the paper notes (newest last).
   **NOT FINISHED:** stop, photo of the screen, call Daniil. Stay on paper.

What the computer checked for you: the backup was not damaged, nothing that was in last night's backup is
missing, and 80 tests of the database (passwords, who may see health data, and so on) all passed.

---

## Where things are

| Thing | Where |
|---|---|
| This guide | Printed, next to the clinic computer; second copy with the sealed envelope |
| Sealed envelope (backup key and passwords) | Clinic safe. Only the dentist opens it |
| USB disk SERMSOOK BACKUP | Dentist's home, except Saturday evening to Monday morning |
| Printed 7-day list | Front-desk drawer (locked). Shred lists older than 7 days |
| Off-site copy | The clinic's Google Drive, folder *sermsook-offsite* |
| Technical plan (for Daniil and a technician) | *Disaster Recovery Plan*, runbooks A to D |

## Who to call

| Who | Does what | Phone |
|---|---|---|
| Daniil Rezepin | Looks after the database; does restores | written on the printed copy |
| Dentist (clinic owner) | Decides: restore yes/no, paper mode, telling patients | written on the printed copy |
| Backup technician | Restores on a new computer if Daniil cannot | written on the printed copy |
| Clinic | | 062-335-1419 |

*Personal phone numbers are written only on the printed copy at the clinic.*
