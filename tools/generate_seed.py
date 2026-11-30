#!/usr/bin/env python3
"""Generate sql/03_seed_data.sql: synthetic data for the Sermsook Dental
Clinic database (IT321 capstone, student 202200246).

Privacy rules from my Stage 1 plan:
  * every row has is_synthetic = true;
  * Thai ID numbers get a WRONG check digit on purpose, so they can never
    match a real person; passports use the made-up prefix "ZZ";
  * phone numbers are in the 099-000-xxxx range;
  * 20% of patients are foreigners with passports (Stage 2, R9).
No name, number or medical detail comes from the clinic. The random seed is
fixed, so the output is identical every time.

Usage:  python3 tools/generate_seed.py > sql/03_seed_data.sql
"""
import random
import sys
from datetime import date, datetime, timedelta

random.seed(202200246)
TODAY = date(2026, 12, 1)            # before: past visits; from today: booked
START, END = date(2026, 8, 24), date(2026, 12, 19)
OPEN_MIN, CLOSE_MIN = 9 * 60, 19 * 60 + 30   # S2: open 9:00-19:30
DENTIST = 1

# ------------------------------------------------------------------ word lists
TH_F = ["สมศรี","วิไล","นภา","สุนีย์","มาลัย","จันทร์เพ็ญ","พิมพ์ชนก","ศิริพร","อำไพ","รัตนา",
        "ปราณี","เพ็ญศรี","โสภา","กาญจนา","อรทัย","ธิดา","ณัฐธิดา","ปิยะนุช","เยาวลักษณ์",
        "แสงเดือน","ไพลิน","อัญชลี","นงลักษณ์","บุษบา","เกศินี"]
TH_M = ["สมชาย","ประเสริฐ","กิตติ","ธนา","อรุณ","บุญมี","ชัยวัฒน์","วีระ","ไพโรจน์","เอกชัย",
        "สุรชัย","ณัฐพล","ปิยะพงษ์","วิชัย","อนุชา","ธีรวัฒน์","เกียรติศักดิ์","โชคชัย","สมศักดิ์",
        "มานพ","ศักดิ์ชัย","ภาณุ","ธวัชชัย","ยุทธนา","แดง"]
TH_LAST = ["ศรีสุข","ใจดี","แสงทอง","บุญเรือง","วงศ์ใหญ่","ทองดี","มีสุข","พรหมมา","สุขสวัสดิ์",
           "จันทร์หอม","เกตุแก้ว","รักไทย","ปัญญาดี","ศรีวงศ์","คงมั่น","อินทร์แก้ว","เพชรรัตน์",
           "แก้วมณี","โพธิ์ศรี","ไชยวงศ์","สมบูรณ์","ทองคำ","บุญมา","ศรีทอง","เจริญสุข","ไกรทอง",
           "อ่อนศรี","ชัยมงคล","นาคสวัสดิ์","พึ่งบุญ"]
EN_F = ["Grace","Esther","Ruth","Hannah","Sarah","Lydia","Mary","Joy","Faith","Ji-woo","Mei",
        "Yuki","Priya","Ana","Blessing","Olga","Nadia"]
EN_M = ["Daniel","Samuel","David","Joshua","Michael","Jonathan","Kevin","Peter","Andrew",
        "Min-jun","Wei","Hiroshi","Arjun","Jose","Emmanuel","Ivan","Thura"]
EN_LAST = ["Kim","Lee","Park","Chen","Wang","Tanaka","Sato","Mwangi","Otieno","Okafor","Santos",
           "Reyes","Garcia","Smith","Johnson","Nguyen","Tran","Aung","Sharma","Patel","Mendez",
           "Silva","Petrov","Novak","Müller"]
# Mixed-script names (R9 test data): Thai + Latin in one record
MIXED = [("มายา","Johnson","F"),("ปิยะ","Müller","M"),("Anna","ศรีสุข","F"),
         ("ธนา","Lee","M"),("Somchai","ใจดี","M"),("Nicha","แสงทอง","F")]
PLACES = [("มวกเหล็ก","มวกเหล็ก","สระบุรี",40),("มิตรภาพ","มวกเหล็ก","สระบุรี",14),
          ("ลำสมพุง","มวกเหล็ก","สระบุรี",8),("ซับสนุ่น","มวกเหล็ก","สระบุรี",8),
          ("แก่งคอย","แก่งคอย","สระบุรี",10),("วังม่วง","วังม่วง","สระบุรี",8),
          ("ปากช่อง","ปากช่อง","นครราชสีมา",12)]
REL_TH = ["มารดา","บิดา","คู่สมรส","พี่สาว","พี่ชาย","บุตร"]
REL_EN = ["wife","husband","mother","friend","colleague","brother"]

STAFF = [  # staff_id, full_name, position, license, db login
    (1, "ทพญ. กัญญา ศรีสุข (Dr. Kanya Srisuk)", "dentist", "ท.10421", "dr_kanya"),
    (2, "พลอย แสงทอง (Ploy Saengthong)", "front desk", None, "rec_ploy"),
    (3, "มาลี ใจดี (Malee Jaidee)", "assistant", None, "rec_malee"),
    (4, "สุดา ทองดี (Suda Thongdee)", "assistant", None, None),
]
# procedure_id, Thai, English, price, weight, tooth kind, xray?
PROC = [
 (1,"ตรวจฟันและให้คำปรึกษา","Examination and consultation",300,30,None,False),
 (2,"ตรวจฟันเด็ก","Child examination",200,5,None,False),
 (3,"เอกซเรย์ฟันรายซี่","Periapical X-ray",200,8,"any",True),
 (4,"เอกซเรย์ฟันกัด","Bitewing X-ray",300,3,"molar",True),
 (5,"เอกซเรย์พานอรามิก","Panoramic X-ray",800,3,None,True),
 (6,"ขูดหินปูนและขัดฟัน","Scaling and polishing",800,18,None,False),
 (7,"เกลารากฟัน (ต่อส่วน)","Root planing, per quadrant",1200,2,None,False),
 (8,"อุดฟันสีเหมือนฟัน 1 ด้าน","Composite filling, 1 surface",700,12,"any",False),
 (9,"อุดฟันสีเหมือนฟัน 2 ด้าน","Composite filling, 2 surfaces",1000,6,"any",False),
 (10,"อุดฟันสีเหมือนฟัน 3 ด้าน","Composite filling, 3 surfaces",1300,2,"any",False),
 (11,"ถอนฟัน","Simple extraction",700,6,"any",False),
 (12,"ถอนฟันกราม","Molar extraction",1000,2,"molar",False),
 (13,"ถอนฟันน้ำนม","Baby tooth extraction",400,2,"baby",False),
 (14,"ผ่าฟันคุด","Wisdom tooth surgery",3500,2,"wisdom",False),
 (15,"รักษารากฟันหน้า","Root canal, front tooth",6000,1,"front",False),
 (16,"รักษารากฟันกรามน้อย","Root canal, premolar",7500,1,"premolar",False),
 (17,"รักษารากฟันกราม","Root canal, molar",9000,1,"molar",False),
 (18,"รักษาโพรงประสาทฟันน้ำนม","Pulp treatment, baby tooth",1500,1,"baby",False),
 (19,"เดือยฟัน","Post and core",2500,1,"any",False),
 (20,"ครอบฟันโลหะเคลือบเซรามิก","Crown, porcelain-fused-to-metal",9000,1,"any",False),
 (21,"ครอบฟันเซอร์โคเนีย","Crown, zirconia",14000,1,"any",False),
 (22,"ฟันปลอมถอดได้บางส่วน","Partial denture",6000,1,None,False),
 (23,"ฟันปลอมทั้งปาก","Complete denture (one arch)",12000,1,None,False),
 (24,"ซ่อมฟันปลอม","Denture repair",800,1,None,False),
 (25,"ฟอกสีฟันในคลินิก","In-office whitening",6000,1,None,False),
 (26,"ปรึกษาจัดฟัน","Orthodontic consultation",500,2,None,False),
 (27,"ปรับเครื่องมือจัดฟัน","Braces adjustment",800,5,None,False),
 (28,"รีเทนเนอร์","Retainer",3500,1,None,False),
 (29,"เคลือบหลุมร่องฟัน","Fissure sealant",500,3,"molar",False),
 (30,"เคลือบฟลูออไรด์","Fluoride varnish",400,4,None,False),
]
NOTES = {
 1: ["ตรวจสุขภาพช่องปาก ไม่พบฟันผุใหม่", "Routine check-up, no new caries", "ตรวจฟัน แนะนำขูดหินปูน"],
 2: ["ตรวจฟันเด็ก แนะนำผู้ปกครองเรื่องการแปรงฟัน", "Child check-up, oral hygiene advice to parent"],
 3: ["PA film, periapical area normal", "เอกซเรย์ฟัน ไม่พบรอยโรคปลายราก"],
 4: ["Bitewings taken, early interproximal caries noted", "เอกซเรย์ฟันกัด พบฟันผุระยะเริ่มต้น"],
 5: ["Panoramic for treatment planning", "ถ่ายพานอรามิกเพื่อวางแผนการรักษา"],
 6: ["Full-mouth scaling and polishing", "ขูดหินปูนทั้งปากและขัดฟัน", "Scaling; mild gingivitis"],
 7: ["Root planing one quadrant under LA", "เกลารากฟัน 1 ส่วน ภายใต้ยาชา"],
 8: ["อุดฟันด้วยวัสดุสีเหมือนฟัน", "Caries removed, composite placed"],
 9: ["Two-surface composite, contact checked", "อุดฟัน 2 ด้าน ตรวจจุดสัมผัสแล้ว"],
 10: ["Three-surface composite; review in 6 months", "อุดฟัน 3 ด้าน นัดตรวจ 6 เดือน"],
 11: ["Simple extraction under LA, post-op advice given", "ถอนฟันภายใต้ยาชา ให้คำแนะนำหลังถอน"],
 12: ["Molar extraction, haemostasis achieved", "ถอนฟันกราม เลือดหยุดดี"],
 13: ["Baby tooth extracted, parent informed", "ถอนฟันน้ำนม แจ้งผู้ปกครองแล้ว"],
 14: ["Impacted wisdom tooth removed, sutures; review 7 days", "ผ่าฟันคุด เย็บแผล นัดตัดไหม 7 วัน"],
 15: ["RCT: canal cleaned and dressed", "รักษารากฟัน ล้างคลองรากฟันและใส่ยา"],
 16: ["RCT premolar: 2 canals cleaned", "รักษารากฟันกรามน้อย ล้างคลองราก 2 คลอง"],
 17: ["RCT molar: 3 canals cleaned and dressed", "รักษารากฟันกราม ล้างคลองรากและใส่ยา"],
 18: ["Pulpotomy on baby molar", "รักษาโพรงประสาทฟันน้ำนม"],
 19: ["Fibre post and core placed", "ใส่เดือยฟันและสร้างแกนฟัน"],
 20: ["Crown prep and impression; temp crown fitted", "กรอฟันเตรียมครอบ พิมพ์ปาก ใส่ครอบชั่วคราว"],
 21: ["Zirconia crown cemented, occlusion adjusted", "ยึดครอบฟันเซอร์โคเนีย ปรับการสบฟัน"],
 22: ["Partial denture try-in", "ลองฟันปลอมถอดได้บางส่วน"],
 23: ["Complete denture delivered, care instructions", "ใส่ฟันปลอมทั้งปาก แนะนำการดูแล"],
 24: ["Denture clasp repaired", "ซ่อมตะขอฟันปลอม"],
 25: ["In-office whitening; sensitivity advice", "ฟอกสีฟัน แนะนำเรื่องอาการเสียวฟัน"],
 26: ["Ortho consultation, records taken", "ปรึกษาจัดฟัน เก็บข้อมูลก่อนรักษา"],
 27: ["Archwire changed, next visit 4 weeks", "เปลี่ยนลวดจัดฟัน นัด 4 สัปดาห์"],
 28: ["Retainer delivered, wear at night", "ใส่รีเทนเนอร์ ให้ใส่ตอนกลางคืน"],
 29: ["Sealant on permanent molars", "เคลือบหลุมร่องฟันกรามแท้"],
 30: ["Fluoride varnish applied", "ทาฟลูออไรด์วานิช"],
}
ALLERGY = [("แพ้ยาเพนิซิลลิน (ผื่น)", "Penicillin - rash"), ("แพ้ยาอะม็อกซีซิลลิน", "Amoxicillin"),
           ("แพ้ยาไอบูโพรเฟน", "Ibuprofen / NSAIDs"), ("แพ้ถุงมือยาง", "Latex"),
           ("แพ้ยากลุ่มซัลฟา", "Sulfa drugs")]
CONDITION = [("ความดันโลหิตสูง", "Hypertension", 40), ("เบาหวานชนิดที่ 2", "Type 2 diabetes", 40),
             ("หอบหืด", "Asthma", 0), ("โรคลิ้นหัวใจ", "Heart valve disease", 45),
             ("ภาวะเลือดออกง่าย", "Bleeding disorder", 0), ("ไทรอยด์เป็นพิษ", "Hyperthyroidism", 25)]
MEDICATION = [("วาร์ฟาริน", "Warfarin", 55), ("แอสไพริน", "Aspirin", 45), ("เมทฟอร์มิน", "Metformin", 40),
              ("แอมโลดิปีน", "Amlodipine", 40), ("ยาพ่นซาลบูทามอล", "Salbutamol inhaler", 0),
              ("อะเลนโดรเนต", "Alendronate", 60)]

def wchoice(pairs):
    items, weights = zip(*pairs)
    return random.choices(items, weights=weights)[0]

def q(v):
    if v is None: return "NULL"
    if isinstance(v, bool): return "true" if v else "false"
    if isinstance(v, (int, float)): return str(v)
    return "'" + str(v).replace("'", "''") + "'"

def ts(dt): return dt.strftime("%Y-%m-%d %H:%M:%S") + "+07"

used_phones, used_ids = set(), set()
def phone():
    while True:
        p = "099000" + f"{random.randint(0, 9999):04d}"
        if p not in used_phones:
            used_phones.add(p); return p

def fake_thai_id():
    """13 digits with a deliberately WRONG check digit (cannot be a real ID)."""
    while True:
        d = [random.randint(1, 8)] + [random.randint(0, 9) for _ in range(11)]
        correct = (11 - sum(d[i] * (13 - i) for i in range(12)) % 11) % 10
        wrong = (correct + random.randint(1, 9)) % 10
        n = "".join(map(str, d)) + str(wrong)
        if n not in used_ids:
            used_ids.add(n); return n

def fake_passport():
    while True:
        n = "ZZ" + f"{random.randint(0, 9999999):07d}"
        if n not in used_ids:
            used_ids.add(n); return n

# ------------------------------------------------------------------ patients
N_THAI, N_FOREIGN, N_OLD = 200, 50, 12
people = []
for i in range(N_THAI + N_FOREIGN):
    foreign = i >= N_THAI
    sex = random.choice("FM")
    if foreign:
        fn = random.choice(EN_F if sex == "F" else EN_M); ln = random.choice(EN_LAST)
    elif i < len(MIXED):
        fn, ln, sex = MIXED[i]
    else:
        fn = random.choice(TH_F if sex == "F" else TH_M); ln = random.choice(TH_LAST)
    age = random.choices([random.randint(4, 17), random.randint(18, 39), random.randint(40, 59),
                          random.randint(60, 85)], weights=[12, 38, 30, 20])[0]
    if foreign:
        age = max(age, 18)
    dob = date(TODAY.year - age, random.randint(1, 12), random.randint(1, 28))
    if foreign:
        id_type, id_number = "passport", fake_passport()
        addr = f"{random.randint(1, 250)}/{random.randint(1, 40)} Moo {random.randint(1, 9)}, Mittraphap Rd, Muak Lek, Saraburi"
        emer = f"{random.choice(EN_F + EN_M)} {random.choice(EN_LAST)} ({random.choice(REL_EN)}) {phone()}"
    else:
        if random.random() < 0.85:
            id_type, id_number = "thai_id", fake_thai_id()
        else:
            id_type = id_number = None                      # R9: Thai ID is optional
        t, a, pv = wchoice([((t, a, p), w) for t, a, p, w in PLACES])
        addr = f"{random.randint(1, 300)}/{random.randint(1, 30)} หมู่ {random.randint(1, 12)} ต.{t} อ.{a} จ.{pv}"
        emer = f"{random.choice(TH_F + TH_M)} {random.choice(TH_LAST)} ({random.choice(REL_TH)}) {phone()}"
    people.append(dict(fn=fn, ln=ln, sex=sex, age=age, dob=dob, foreign=foreign, id_type=id_type,
                       id_number=id_number, addr=addr, emer=emer, phone=phone()))

random.shuffle(people)
for k, p in enumerate(people):          # registration dates
    if k < N_OLD:                        # R8: last visit more than 5 years ago
        p["reg"] = datetime(2018, 3, 1) + timedelta(days=random.randint(0, 900), hours=random.randint(9, 18))
    elif k < 228:
        p["reg"] = datetime(2021, 9, 22) + timedelta(days=random.randint(0, 1780), hours=random.randint(9, 18))
    else:                                # new patients during the sample period
        p["reg"] = datetime(2026, 8, 24) + timedelta(days=random.randint(0, 99), hours=random.randint(9, 18))
people.sort(key=lambda p: p["reg"])
for k, p in enumerate(people):
    p["dn"] = 1001 + k                   # short DN, given in order of registration

# ------------------------------------------------------------------ appointments
appts = []
def add_appt(p, t, status, procs):
    lang_th = not p["foreign"]
    main = PROC[procs[0] - 1] if procs else PROC[0]
    purpose = main[1] if lang_th else main[2]
    if random.random() < 0.08:
        purpose += " (ครั้งที่ 2)" if lang_th else " (visit 2)"
    appts.append(dict(dn=p["dn"], t=t, status=status, purpose=purpose, procs=procs, p=p))

def pick_procs(p):
    n = 1 if random.random() < 0.8 else 2
    out = []
    while len(out) < n:
        pid = wchoice([(x[0], x[4]) for x in PROC])
        kind = PROC[pid - 1][5]
        if (kind == "baby" or pid in (2, 29)) and p["age"] > 14: continue
        if pid in (14, 22, 23, 25, 26, 27, 28) and p["age"] < 15: continue
        if pid in (22, 23) and p["age"] < 50: continue
        if pid not in out: out.append(pid)
    return out

old, recent = people[:N_OLD], people[N_OLD:]
for p in old:
    t = p["reg"] + timedelta(days=random.randint(1, 300))
    t = t.replace(hour=random.randint(9, 18), minute=random.choice([0, 15, 30, 45]))
    add_appt(p, t, "done", pick_procs(p))

days = [START + timedelta(days=d) for d in range((END - START).days + 1)]
days = [d for d in days if d.weekday() != 6]          # closed on Sunday
while len(appts) < N_OLD + 440:
    d = random.choice(days)
    m = random.randrange(OPEN_MIN, CLOSE_MIN, 15)
    t = datetime(d.year, d.month, d.day, m // 60, m % 60)
    p = random.choice([x for x in recent if x["reg"] < t])
    if d < TODAY:
        status = random.choices(["done", "no-show", "cancelled"], weights=[84, 8, 8])[0]
    else:
        status = "booked"
    add_appt(p, t, status, pick_procs(p))
appts.sort(key=lambda a: a["t"])
for k, a in enumerate(appts, start=1):
    a["id"] = k
seen = {a["dn"] for a in appts if a["status"] == "done"}

# ------------------------------------------------------------------ treatments, payments
def tooth(kind):
    if kind == "wisdom": return random.choice([18, 28, 38, 48])
    if kind == "front": return random.choice([11, 12, 13, 21, 22, 23, 31, 32, 33, 41, 42, 43])
    if kind == "premolar": return random.choice([14, 15, 24, 25, 34, 35, 44, 45])
    if kind == "molar": return random.choice([16, 17, 26, 27, 36, 37, 46, 47])
    if kind == "baby": return random.choice([54, 55, 64, 65, 74, 75, 84, 85])
    if kind == "any": return random.choice([q_ * 10 + n for q_ in (1, 2, 3, 4) for n in range(1, 8)])
    return None

treats, pays = [], []
for a in appts:
    if a["status"] != "done": continue
    for pid in a["procs"]:
        pr = PROC[pid - 1]
        tn = tooth(pr[5])
        tt = a["t"] + timedelta(minutes=random.randint(15, 50))
        xray = None
        if pr[6]:
            xray = f"D:\\XRay\\{a['dn']}\\{tt:%Y-%m-%d}_{pr[2].split()[0]}{'_' + str(tn) if tn else ''}.jpg"
        treats.append((len(treats) + 1, a["id"], pid, tn, random.choice(NOTES[pid]), xray, ts(tt), True))
        if random.random() < 0.96:
            amount = pr[3] if random.random() > 0.1 else round(pr[3] * 0.9)
            method = random.choices(["qr", "cash", "transfer"], weights=[50, 40, 10])[0]
            pays.append((len(pays) + 1, len(treats), amount, method,
                         ts(tt + timedelta(minutes=random.randint(5, 30))), True))

# ------------------------------------------------------------------ medical history
hist = []
for p in people:
    if p["dn"] not in seen and p["reg"].date() >= date(2026, 11, 15):
        continue                         # newest patients: history taken at first visit
    th = not p["foreign"]
    none = "ปฏิเสธ" if th else "none"
    al = none
    if random.random() < 0.18:
        al = ", ".join(x[0] if th else x[1] for x in random.sample(ALLERGY, random.choice([1, 1, 2])))
    co = [c for c in CONDITION if p["age"] >= c[2]]
    cond = none if random.random() > 0.25 else ", ".join(c[0] if th else c[1] for c in random.sample(co, 1))
    me = [m for m in MEDICATION if p["age"] >= m[2]]
    meds = none if random.random() > 0.22 else ", ".join(m[0] if th else m[1] for m in random.sample(me, 1))
    upd = p["reg"] + timedelta(minutes=random.randint(10, 40))
    hist.append((p["dn"], al, cond, meds, DENTIST, ts(upd), True))

# ------------------------------------------------------------------ output
def rows_sql(table, cols, rows, per=50):
    out = []
    for i in range(0, len(rows), per):
        out.append(f"INSERT INTO clinic.{table} ({', '.join(cols)}) VALUES\n" +
                   ",\n".join("  (" + ", ".join(q(v) for v in r) + ")" for r in rows[i:i + per]) + ";")
    return "\n".join(out)

print("""-- =====================================================================
--  03_seed_data.sql - SYNTHETIC data (generated by tools/generate_seed.py)
--  Sermsook Dental Clinic | IT321 Capstone Stage 3 | 202200246
--  No real patient, name, phone, ID or medical detail is used.
--  Every row: is_synthetic = true. Thai IDs have a wrong check digit,
--  passports start with ZZ, phones are 099-000-xxxx.
--  Loaded BEFORE the audit triggers (04), so the audit log starts empty.
-- =====================================================================
\\set ON_ERROR_STOP on
\\connect sermsook
SET ROLE dba_role;
BEGIN;
""")
print(rows_sql("staff", ["staff_id","full_name","position","license_no","db_username","is_synthetic"],
               [s + (True,) for s in STAFF]))
print(rows_sql("procedures", ["procedure_id","name_th","name_en","price","is_synthetic"],
               [(p[0], p[1], p[2], p[3], True) for p in PROC]))
print(rows_sql("patients", ["dn","first_name","last_name","dob","sex","phone","address","id_type","id_number",
                            "emergency_contact","pdpa_consent_at","registered_at","is_synthetic"],
               [(p["dn"], p["fn"], p["ln"], p["dob"].isoformat(), p["sex"], p["phone"], p["addr"], p["id_type"],
                 p["id_number"], p["emer"], ts(p["reg"]), ts(p["reg"]), True) for p in people]))
print(rows_sql("medical_history", ["dn","allergies","conditions","medications","updated_by","updated_at",
                                   "is_synthetic"], hist))
print(rows_sql("appointments", ["appt_id","dn","staff_id","appt_time","purpose","status","is_synthetic"],
               [(a["id"], a["dn"], DENTIST, ts(a["t"]), a["purpose"], a["status"], True) for a in appts]))
print(rows_sql("treatments", ["treatment_id","appt_id","procedure_id","tooth_no","notes","xray_file_path",
                              "created_at","is_synthetic"], treats))
print(rows_sql("payments", ["payment_id","treatment_id","amount","method","paid_at","is_synthetic"], pays))
print("\n-- Move each identity counter past the rows loaded above")
for t, c in [("staff","staff_id"),("procedures","procedure_id"),("appointments","appt_id"),
             ("treatments","treatment_id"),("payments","payment_id")]:
    print(f"SELECT setval(pg_get_serial_sequence('clinic.{t}', '{c}'), (SELECT max({c}) FROM clinic.{t}));")
print("COMMIT;\nRESET ROLE;")

total = len(STAFF) + len(PROC) + len(people) + len(hist) + len(appts) + len(treats) + len(pays)
print(f"rows: staff={len(STAFF)} procedures={len(PROC)} patients={len(people)} medical_history={len(hist)} "
      f"appointments={len(appts)} treatments={len(treats)} payments={len(pays)} total={total}", file=sys.stderr)
