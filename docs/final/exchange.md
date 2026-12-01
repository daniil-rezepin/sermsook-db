# Exchange: data resilience for small organisations, from outside the Global North

Daniil Rezepin (202200246) · two sources, what I learned, what fits the clinic and what does not.

## Source 1 — India: CERT-In, *15 Elemental Cyber Defense Controls for MSMEs* (September 2025)

India's national computer emergency team published a **baseline for micro, small and medium enterprises**:
15 controls with 45 recommendations, meant as a starting point that a small firm can adapt to its own risk and
build on. One of the 15 is *Data Protection, Backup and Recovery*: keep a **regular backup schedule**, **test the
restore periodically**, keep a **minimum business-continuity plan**, and **dispose of old media securely**.
Around it: one named security contact (SPOC), a written incident plan that is tested, logs kept at least
180 days, awareness training at least twice a year, accounts locked after 3–5 failed logins, and a yearly
audit by a CERT-In-empanelled auditor plus a yearly third-party vulnerability assessment. Summaries also mention
daily or weekly encrypted backups kept off-site and reporting incidents to CERT-In within 6 hours.

**What I learned:** a national body writing for very small firms puts *testing the restore* next to *making the
backup*. A backup that was never restored is only a hope. The control list is also short enough for one person
to check.

## Source 2 — Thailand: Taeratanachai & Wiriyakitjar (2025), *Cybersecurity analysis in Thailand* (SME case study)

Two researchers from the University of the Thai Chamber of Commerce studied Thai SMEs, mobile banking and ports.
For SMEs they report that SMEs make up more than a third of Thailand's GDP; that a 2024 report found nearly
**25% of Thai SMEs have no cybersecurity tools or basic protection policies**; that **most rely on basic antivirus
and have no incident response plan**; and that ransomware is the most common threat in the data they cite. The
barriers are **budget** (unclear return on the money), **skills** (no in-house expert) and **awareness** (staff
without training). They recommend low-cost tools backed by government policy, financial incentives, and digital
literacy campaigns. The article does not discuss backups or recovery at all.

**What I learned:** in Thailand the usual problem is not that a good solution is unknown, but that the small
organisation has no money, no IT person and no plan. A local example from my own province shows the cost:
in September 2020 ransomware made **Saraburi Hospital's** patient database unreachable; patients were asked to
bring their own medical records and old medicine packaging, and a doctor wrote that the backups existed but were
not up to date.

## What I can realistically apply at Sermsook Dental Clinic

| Idea | Status at the clinic |
|---|---|
| Regular backup schedule + periodic restore test (CERT-In) | **Done:** nightly set, restore-tested every night; monthly from USB and off-site |
| Minimum continuity plan (CERT-In) | **Done:** paper mode with patients' cards and the printed 7-day list; DR plan |
| One named contact; a tested incident plan (CERT-In) | **Done:** the DBA as contact, the dentist as decision owner; timed drill (20 s) |
| Keep logs at least 180 days (CERT-In) | **To apply:** server logs last about 31 days; keeping 6 months costs only disk space |
| Training at least twice a year (CERT-In) / awareness (Thai study) | **To apply:** one staff restore practice every 3 months with the staff runbook (25 min) |
| Slow down password guessing (CERT-In: lock after 3–5 failures) | **Partly:** PostgreSQL has no lockout, but the network rules and long SCRAM passwords limit guessing; the `auth_delay` module could add a delay |
| Secure disposal of old media (CERT-In) | **To apply:** wipe an old USB disk before it leaves the clinic; shred old 7-day lists (already in the retention policy) |
| No money, no IT person (Thai study) | **Designed for:** free software, everything automatic, staff only double-click, a one-page summary for the owner |
| Backups not up to date (Saraburi) | **Designed for:** changes saved every 5 min, off-site every 10 min, a daily check staff can read |

## What would not work, and why

| Idea | Why not for a one-dentist clinic |
|---|---|
| Yearly audit by a CERT-In-empanelled auditor and a third-party vulnerability assessment | Indian rules, and a paid audit every year is beyond the clinic's budget. Instead: the 80-check self-test after every change and a yearly plan review with the dentist |
| Report incidents within 6 hours (CERT-In) | Indian law. In Thailand the PDPA applies: a personal-data breach goes to the PDPC Office within 72 hours |
| AI-based behaviour detection and central threat-analytics hubs (Thai study) | Needs internet, a subscription and someone to read alerts. For one PC, an unplugged USB disk and a tested restore give more protection per baht |
| Tax credits and government funds (Thai study) | Not something the clinic controls; good policy, but not an action for this plan |
| Multi-factor login everywhere | The database has no built-in MFA; the clinic database is reachable only from the clinic network instead |

## References

- CERT-In (Indian Computer Emergency Response Team), *15 Elemental Cyber Defense Controls for Micro, Small and
  Medium Enterprises (MSMEs)*, 1 September 2025. https://www.cert-in.org.in/PDF/Elemental_Cyber_Defense_Controls_for_MSME.pdf
  (read through the RSM India newsflash of 19 September 2025,
  https://www.rsm.global/india/sites/default/files/media/publications/2026/19-2-26/RSM%20India%20Newsflash_15%20Elemental%20cyber%20defense%20controls%20for%20MSMEs%20by%20CERT-In.pdf)
- Taeratanachai, C., & Wiriyakitjar, R. (2025). Cybersecurity analysis in Thailand: Trends, challenges, and policy
  insights from case studies of SMEs, mobile banking, and port infrastructure. *National Defence Studies Institute
  Journal, 16*(1), 43–61. https://so04.tci-thaijo.org/index.php/ndsijournal/article/download/280751/188635/1209411
- Bangkok Post, *Ransomware attack on Saraburi hospital*, 9 September 2020.
  https://www.bangkokpost.com/thailand/general/1982423/ransomware-attack-on-saraburi-hospital
- Thai PBS World, *Hackers demand 200,000 bitcoin ransom from Saraburi Hospital for medical files*, 2020.
  https://www.thaipbsworld.com/?p=253836
