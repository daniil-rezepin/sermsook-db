# Decide: whose data problems I want to work on

Daniil Rezepin (202200246) · one-page reflection · *draft: rewrite in your own words before you submit*

**Whose problems.** I want to work on the data of small places that hold important records but have nobody
whose job is to look after them: a one-dentist clinic, a pharmacy, a village health centre, a small school
office. At Sermsook Dental Clinic the records are a patient's allergies, the X-ray history, what was paid and
what is still owed. Losing them does not make the news, but on the day it happens a nurse cannot say whether a
patient is allergic to penicillin. These places do not lack software. What they lack is the time, the money and
one person who knows that a backup only counts after it has been restored. The Thai SME study I read in
Exchange says the same: about a quarter of small firms have no protection at all, and most have no plan for a
bad day.

**What the project taught me about it.** The technical part was the easy part. PostgreSQL, WAL archiving,
encryption and a restore test that runs every night were all things I could look up and test. The hard
questions were human ones. Who decides to start a restore if the database person is not there? What does the
receptionist do in the first 15 minutes? How does the dentist know the backup worked without reading a log?
I measured a restore of 20 seconds, but the real recovery time at a clinic depends on whether someone notices
the problem, finds the right paper and does not panic. That is why the most useful thing I made may be the
staff runbook, not the scripts. It was tested by a classmate who is not a database person, and it changed after
what confused them. I also learned to report what I missed. The clinic never confirmed the plan, the history
of my repository starts late, and I did not keep a weekly log on time. A plan that hides its gaps is the same
kind of risk as a backup that was never tested.

**Where this work belongs.** It belongs close to the people who use the data, not in a server room I never
see. I think my place is between the people who build systems and the small organisations that use them: as the
person who sets up something simple and automatic, writes the instructions in the language of the people who
will follow them, and comes back every three months to practise. That could be inside a company that sells
clinic software in Thailand, at a hospital IT team that supports small district clinics, or in a public
programme like the SME cyber projects in Thailand and India. In all of these, the measure of success is not how
advanced the system is. It is whether a nurse can get the records back on a bad day.

**Why it matters.** The Saraburi Hospital attack in 2020 happened in the same province as this clinic. The
backups were there, but they were not up to date, so patients had to bring their own records and old medicine
packets. Big hospitals can recover from that with national money and many staff. A small clinic cannot. If good
practice reaches only organisations that can pay for it, the people who use small clinics carry the risk. The
tools to change that are free. What is missing is people who will make them simple, test them, and keep showing
up. That is the work I want to do.
