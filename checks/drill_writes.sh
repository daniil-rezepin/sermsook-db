#!/usr/bin/env bash
# =====================================================================
#  drill_writes.sh - "a working day" for the RPO drill (R1)
#  Sermsook Dental Clinic | IT321 Capstone | Student 202200246
#
#  Every INTERVAL seconds, the front-desk account books one synthetic
#  appointment whose purpose is the exact time it was written:
#      purpose = 'DRILL 2026-12-01 10:15:30'
#  After the crash and the restore, the newest DRILL row that came back
#  shows exactly how much was lost:  data loss = crash time - newest row.
#
#  Run:  docker compose --profile drill run --rm drill [MINUTES] [INTERVAL]
#  (defaults: 10 minutes, every 30 seconds). Then crash the server.
# =====================================================================
set -u
MINUTES=${1:-10}; INTERVAL=${2:-30}
DB_HOST=${DB_HOST:-127.0.0.1}; DB_PORT=${DB_PORT:-5432}
if [ -z "${PW_REC_PLOY:-}" ] && [ -f ./.env ]; then set -a; . <(tr -d '\r' < ./.env); set +a; fi
: "${PW_REC_PLOY:?PW_REC_PLOY not set}"
CONN="host=$DB_HOST port=$DB_PORT dbname=sermsook user=rec_ploy sslmode=require connect_timeout=5 application_name=rpo_drill"
end=$(( $(date +%s) + MINUTES * 60 )); n=0
echo "RPO drill writer: one row every ${INTERVAL}s for ${MINUTES} min, as rec_ploy (front desk)"
while [ "$(date +%s)" -lt "$end" ]; do
  now=$(date '+%Y-%m-%d %H:%M:%S')
  id=$(PGPASSWORD="$PW_REC_PLOY" psql "$CONN" -X -q -A -t -c \
       "INSERT INTO clinic.appointments (dn, staff_id, appt_time, purpose, status, is_synthetic)
        VALUES (1001, 1, now() + interval '30 days', 'DRILL $now', 'booked', true) RETURNING appt_id" 2>&1)
  n=$((n + 1)); echo "$now  row $n written (appt_id $id)"
  sleep "$INTERVAL"
done
echo "Done: $n rows. Now crash the server (DR runbook, drill step 3)."
