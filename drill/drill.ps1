<#
  drill.ps1 - timed disaster-recovery drill, Sermsook Dental Clinic database
  IT321 Capstone | Student 202200246 | Windows + Docker Desktop | v1.2

  Follows the DR runbook (S4 DR plan, section 3.7) and records every step with
  its time in drill_evidence\<id>\ :
    timeline.log      what happened, in order (the incident note is built from it)
    commands.log      every command, its full output, exit code and duration
    integrity.txt     row count + SHA-256 of all 8 tables: before vs after
    summary.json      key times and results
    restore_*.log, nightly_*.log, manifest_*.txt   copies from backups\logs

  Run in PowerShell, in the sermsook-db folder:
    powershell -ExecutionPolicy Bypass -File drill\drill.ps1 -Scenario disk

  Scenarios
    disk    database container and data volume destroyed (WAL archive survives) -> runbook A
    site    as disk, and the WAL archive is lost too: off-site copy only        -> runbook B
    delete  rows deleted by mistake (the script deletes every payment)          -> runbook C (point in time)

  When the instructor causes the disaster instead of the script:
    1. before the drill:   drill\drill.ps1 -BaselineOnly
    2. after the disaster: drill\drill.ps1 -NoInject -Scenario disk -IncidentTime "14:02" -TimeLimitMinutes 45
       (-TargetTime "2026-12-01 14:01:30" for "delete" if the audit log cannot show the moment)

  Real incident (used by RESTORE-DATABASE.bat, runbook for staff):
    drill\drill.ps1 -Real -NoInject -Scenario disk -IncidentTime "14:02"
    Without a baseline, the restored data is checked against last night's backup set:
    every table must have at least the rows of that set (today's changes come back
    from the WAL archive), and all requirement checks must pass.

  All data is synthetic. The script never deletes anything outside Docker.
  Pure ASCII on purpose (Windows PowerShell 5.1 misreads UTF-8 without BOM).
#>
param(
  [ValidateSet('disk', 'site', 'delete')] [string]$Scenario = 'disk',
  [int]$TimeLimitMinutes = 120,
  [switch]$NoInject,
  [switch]$BaselineOnly,
  [switch]$Real,
  [string]$IncidentTime = '',
  [string]$TargetTime = ''
)

$ErrorActionPreference = 'Continue'
# Invariant culture for every date: with Thai regional settings .NET would write
# Buddhist-era years (2569), which would break the log and the SQL target time.
$Inv = [System.Globalization.CultureInfo]::InvariantCulture
function Fmt([datetime]$D, [string]$F = 'yyyy-MM-dd HH:mm:ss') { return $D.ToString($F, $Inv) }
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch {}
$Project = Split-Path -Parent $PSScriptRoot
Set-Location $Project
if (-not (Test-Path 'docker-compose.yml')) { Write-Host 'Run this from the sermsook-db folder.'; exit 2 }

$Label = $Scenario
if ($BaselineOnly) { $Label = 'baseline' }
if ($Real) { $Label = 'incident_' + $Scenario; $NoInject = $true }
$Id = (Fmt (Get-Date) 'yyyyMMdd_HHmmss') + '_' + $Label
$EvRel = 'drill_evidence\' + $Id
New-Item -ItemType Directory -Force -Path $EvRel | Out-Null
New-Item -ItemType Directory -Force -Path 'backups\drill' | Out-Null
$Ev = (Resolve-Path $EvRel).Path
$Utf8 = New-Object System.Text.UTF8Encoding($false)
$Timeline = Join-Path $Ev 'timeline.log'
$CmdLog = Join-Path $Ev 'commands.log'
$script:N = 1
$T = [ordered]@{}
$R = [ordered]@{ scenario = $Scenario; injected_by_script = (-not $NoInject); time_limit_min = $TimeLimitMinutes; evidence = $EvRel; host = $env:COMPUTERNAME }

function Now { Fmt (Get-Date) }
function Add-Line([string]$Path, [string]$Text) { [System.IO.File]::AppendAllText($Path, $Text + "`r`n", $Utf8) }
function Step([string]$Phase, [string]$Text) {
  $line = '{0}  {1,-9} {2}' -f (Now), $Phase, $Text
  Write-Host $line
  Add-Line $Timeline $line
}
function Mark([string]$Key) { $T[$Key] = Get-Date }

# Run one command line through cmd; its output goes to NN_name.txt and commands.log.
function Run([string]$Cmd, [string]$Name) {
  $file = '{0:D2}_{1}.txt' -f $script:N, $Name
  $script:N++
  $t0 = Get-Date
  Add-Line $CmdLog ('[{0}] > {1}' -f (Now), $Cmd)
  cmd /c "$Cmd > $EvRel\$file 2>&1"
  $rc = $LASTEXITCODE
  $sec = ([math]::Round(((Get-Date) - $t0).TotalSeconds, 1)).ToString('0.0', $Inv)
  $script:LastOut = ''
  if (Test-Path (Join-Path $Ev $file)) { $script:LastOut = [System.IO.File]::ReadAllText((Join-Path $Ev $file), $Utf8) }
  Add-Line $CmdLog $script:LastOut.TrimEnd()
  Add-Line $CmdLog ('[{0}]   exit code {1}, {2} s' -f (Now), $rc, $sec)
  Add-Line $CmdLog ''
  Step 'COMMAND' ('{0}   -> exit {1}, {2} s' -f $Cmd, $rc, $sec)
  return $rc
}

# A backup.sh job; waits once if the scheduler holds the lock at that moment.
function Backup([string]$Job, [string]$Name, [string]$Opts = '') {
  $c = ("docker compose run --rm -T $Opts backup $Job") -replace '\s+', ' '
  $rc = Run $c $Name
  if ($rc -ne 0 -and $script:LastOut -match 'Another backup is running') {
    Step 'INFO' 'The scheduler holds the backup lock - waiting 60 s and trying again'
    Start-Sleep -Seconds 60
    $rc = Run $c ($Name + '_retry')
  }
  return $rc
}

# One SQL statement as the superuser inside the container (no double quotes in $Sql).
function Psql([string]$Sql, [string]$Db = 'sermsook') {
  $r = & docker exec -u postgres sermsook-db psql -X -A -t -d $Db -c $Sql 2>$null
  if ($LASTEXITCODE -ne 0) { return $null }
  return (($r | Out-String).Trim())
}

function Wait-Db([int]$MaxSec) {
  $t0 = Get-Date
  while (((Get-Date) - $t0).TotalSeconds -lt $MaxSec) {
    if ((Psql 'SELECT pg_is_in_recovery()' 'postgres') -eq 'f') { return $true }
    Start-Sleep -Seconds 2
  }
  return $false
}

# Close the current WAL file and wait until the archiver has copied it.
function Switch-Wal {
  $seg = Psql 'SELECT pg_walfile_name(pg_switch_wal())' 'postgres'
  if (-not $seg) { return $false }
  $t0 = Get-Date
  while (((Get-Date) - $t0).TotalSeconds -lt 90) {
    # the archive command writes <seg>.gz.tmp and renames it, so <seg>.gz exists only when complete
    $ok = Psql ("SELECT (pg_stat_file('/var/lib/postgresql/wal_archive/{0}.gz', true)).size IS NOT NULL" -f $seg) 'postgres'
    if ($ok -eq 't') { Step 'INFO' ('WAL file {0} is in the archive' -f $seg); return $true }
    Start-Sleep -Seconds 1
  }
  Step 'WARN' ('WAL file {0} not archived after 90 s' -f $seg)
  return $false
}

function Read-Manifest([string]$Path) {
  $h = [ordered]@{}
  foreach ($l in [System.IO.File]::ReadAllLines((Resolve-Path $Path).Path, $Utf8)) {
    $p = $l.Split('|')
    if ($p.Count -ge 3) { $h[$p[0]] = $p[1] }
  }
  return $h
}

function Save-Summary { [System.IO.File]::WriteAllText((Join-Path $Ev 'summary.json'), ($R | ConvertTo-Json), $Utf8) }

function Fail([string]$Text) {
  Step 'ERROR' $Text
  foreach ($k in $T.Keys) { $R['t_' + $k] = (Fmt ($T[$k]) 'yyyy-MM-dd HH:mm:ss') }
  $R['result'] = 'FAILED: ' + $Text
  Save-Summary
  Write-Host ''; Write-Host "Evidence so far: $EvRel  (send this folder)"
  exit 1
}

function Mmss($a, $b) {
  $s = [int][math]::Round(($b - $a).TotalSeconds)
  return ('{0} min {1:D2} s' -f [math]::Floor($s / 60), ($s % 60))
}

# Before the incident: database in service, fresh backup, baseline of all 8 tables.
function Prepare {
  Step 'PREPARE' 'Before the incident: database in service, backup taken, baseline of all 8 tables recorded'
  $null = Run 'docker compose up -d' 'up'
  if (-not (Wait-Db 300)) { Fail 'database did not start' }
  if ((Backup 'nightly' 'nightly_before') -ne 0) { Fail 'backup before the drill failed' }
  $null = Switch-Wal
  if ($Scenario -eq 'site' -and -not $BaselineOnly) { $null = Backup 'wal-sync' 'wal_sync_before' }
  $rel = "backups/drill/${Id}_before.txt"
  if ((Backup "manifest /$rel" 'manifest_before') -ne 0) { Fail 'baseline failed' }
  Step 'PREPARE' ('Baseline saved: {0}' -f $rel)
  return $rel
}

$Runbook = @{ disk = 'A (same PC, data volume lost)'; site = 'B (off-site copy only)'; delete = 'C (point in time before the mistake)' }[$Scenario]

# ---------------------------------------------------------------- checks
& docker info *> $null
if ($LASTEXITCODE -ne 0) { Write-Host 'Docker Desktop is not running.'; exit 2 }
foreach ($f in '.env', 'secrets\backup.key') { if (-not (Test-Path $f)) { Write-Host "$f is missing."; exit 2 } }

if ($BaselineOnly) {
  Step 'START' 'Baseline before a drill led by someone else'
  $b = Prepare
  Write-Host ''
  Write-Host 'Baseline ready. After the disaster, run for example:'
  Write-Host '  powershell -ExecutionPolicy Bypass -File drill\drill.ps1 -NoInject -Scenario disk -IncidentTime "14:02" -TimeLimitMinutes 45'
  exit 0
}

if ($Real) {
  Step 'START' ('REAL INCIDENT on {0}. Scenario: {1}. Runbook {2}. Target: back within {3} min.' -f $env:COMPUTERNAME, $Scenario, $Runbook, $TimeLimitMinutes)
} else {
  Step 'START' ('Disaster-recovery drill on {0}. Scenario: {1}. Runbook {2}. Time limit {3} min.' -f $env:COMPUTERNAME, $Scenario, $Runbook, $TimeLimitMinutes)
}
$Before = ''

# ---------------------------------------------------------------- 1. before the incident
if ($Real) {
  Step 'PREPARE' 'Real incident: no drill baseline is used; the restored data is checked against the newest backup set'
} elseif ($NoInject) {
  $bf = Get-ChildItem 'backups\drill\*_before.txt' -ErrorAction SilentlyContinue |
        Where-Object { $_.LastWriteTime -gt (Get-Date).AddHours(-24) } | Sort-Object LastWriteTime | Select-Object -Last 1
  if ($bf) {
    $Before = 'backups/drill/' + $bf.Name
    $R['baseline_time'] = (Fmt ($bf.LastWriteTime) 'yyyy-MM-dd HH:mm:ss')
    Step 'PREPARE' ('Using the baseline taken at {0}: {1}' -f $R['baseline_time'], $Before)
    $bev = 'drill_evidence\' + ($bf.Name -replace '_before\.txt$', '')
    if (Test-Path $bev) { Copy-Item -Recurse $bev (Join-Path $Ev 'baseline') }
  } else {
    Step 'PREPARE' 'No baseline from the last 24 h - the restored data will be compared with the backup set manifest'
  }
} else {
  $Before = Prepare
}

# ---------------------------------------------------------------- 2. incident
if ($NoInject) {
  if ($IncidentTime) { $T['incident'] = [datetime]::Parse($IncidentTime, $Inv) } else { $T['incident'] = Get-Date }
  if ($Real) { Step 'INCIDENT' ('Problem started at {0} (time given by the staff member)' -f (Fmt ($T['incident']) 'HH:mm:ss')) }
  else { Step 'INCIDENT' ('Disaster caused by the drill leader at {0} (scenario: {1})' -f (Fmt ($T['incident']) 'HH:mm:ss'), $Scenario) }
} else {
  Mark 'incident'
  switch ($Scenario) {
    'disk' {
      Step 'INCIDENT' 'DISASTER: disk failure - the database container and its data volume are destroyed. The WAL archive (2nd disk) survives.'
      $null = Run 'docker compose kill db' 'kill_db'
      $null = Run 'docker compose rm -f db' 'rm_db'
      $null = Run 'docker volume rm sermsook_pgdata' 'rm_volume'
    }
    'site' {
      Step 'INCIDENT' 'DISASTER: whole site lost - database, data volume and WAL archive destroyed. Only the off-site folder survives.'
      $null = Run 'docker compose kill db' 'kill_db'
      $null = Run 'docker compose rm -sf db backup prepare' 'rm_containers'
      $null = Run 'docker volume rm sermsook_pgdata sermsook_walarchive' 'rm_volumes'
    }
    'delete' {
      Step 'INCIDENT' 'DISASTER: human error - every payment is deleted (DELETE FROM clinic.payments without WHERE).'
      $null = Run 'docker exec -u postgres sermsook-db psql -X -d sermsook -c "DELETE FROM clinic.payments"' 'delete_payments'
    }
  }
}

# ---------------------------------------------------------------- 3. detection
Start-Sleep -Seconds 3
if ($Scenario -eq 'delete') {
  $msg = @()
  if ($Before) {
    $base = Read-Manifest $Before
    foreach ($tb in $base.Keys) {
      if ($tb -like 'audit.*') { continue }
      $now = Psql ('SELECT count(*) FROM {0}' -f $tb)
      if ($null -eq $now) { $now = 'table missing' }
      if ($now -ne $base[$tb]) { $msg += ('{0} {1} -> {2} rows' -f $tb, $base[$tb], $now) }
    }
  } else {
    $msg += ('clinic.payments has {0} rows' -f (Psql 'SELECT count(*) FROM clinic.payments'))
  }
  if ($msg.Count -eq 0) { $msg += 'no row-count change found (data changed, not deleted?)' }
  $R['detected_change'] = ($msg -join '; ')
  Step 'DETECT' ('Front desk reports missing records. Check against the baseline: {0} -> incident confirmed' -f $R['detected_change'])
} else {
  $st = & docker inspect -f '{{.State.Status}}' sermsook-db 2>$null
  if ($LASTEXITCODE -ne 0) { $st = 'container not found' }
  $ok = Psql 'SELECT 1' 'postgres'
  Step 'DETECT' ('Staff cannot open patient records. Health check: sermsook-db = {0}; database answers: {1} -> incident confirmed' -f ($st | Out-String).Trim(), $(if ($ok) { 'yes' } else { 'no' }))
}
Mark 'detected'

# ---------------------------------------------------------------- 4. notification (DR plan 3.8)
Step 'NOTIFY' 'Front desk switches to paper mode: appointment cards + printed 7-day list (offline\next_7_days.html)'
if ($Real) {
  Step 'NOTIFY' 'Dentist-owner (decision owner) approved the restore (YES typed in RESTORE-DATABASE)'
} else {
  Step 'NOTIFY' 'Dentist-owner (decision owner) informed and restore approved (role-played in the drill)'
}
if ($Real) { Step 'NOTIFY' ('Runbook {0} started by {1} on {2}' -f $Runbook, $env:USERNAME, $env:COMPUTERNAME) }
else { Step 'NOTIFY' ('DBA (Daniil Rezepin) starts runbook {0}' -f $Runbook) }
Mark 'notified'

# ---------------------------------------------------------------- 5. restore
Mark 'restore_start'
Step 'RESTORE' ('Restore started (runbook {0})' -f $Runbook)
if ($Scenario -eq 'delete') {
  $tgt = $TargetTime
  if (-not $tgt) {
    $since = "now() - interval '3 hours'"
    if ($R['baseline_time']) { $since = "'" + $R['baseline_time'] + "'" }
    if (-not $NoInject) { $since = "'" + (Fmt ($T['incident'].AddSeconds(-5)) 'yyyy-MM-dd HH:mm:ss') + "'" }
    $tgt = Psql ("SELECT to_char(min(changed_at), 'YYYY-MM-DD HH24:MI:SS.US') FROM audit.audit_log WHERE action IN ('DELETE','TRUNCATE') AND changed_at > {0}" -f $since)
  }
  if (-not $tgt) { Fail 'the audit log does not show when the mistake happened - run again with -TargetTime' }
  $R['target_time'] = $tgt
  Step 'RESTORE' ('First deletion in audit.audit_log: {0} -> restore to the moment just before it' -f $tgt)
  $null = Run ('docker exec -u postgres sermsook-db psql -X -d sermsook -c "COPY (SELECT log_id, changed_at, db_user, table_name, action, new_row FROM audit.audit_log WHERE changed_at >= ''{0}'' AND action IN (''INSERT'',''UPDATE'')) TO STDOUT CSV HEADER"' -f $tgt) 'changes_after_mistake'
  Step 'RESTORE' 'Correct changes made after the mistake saved to CSV (to type in again after the restore)'
  $null = Switch-Wal
  $null = Run 'docker compose stop db backup' 'stop'
  if ((Run ('docker compose --profile restore run --rm -T restore --wipe --target-time "{0}"' -f $tgt) 'restore') -ne 0) { Fail 'restore.sh failed' }
} else {
  $null = Run 'docker compose stop backup' 'stop_backup'
  $null = Run 'docker compose rm -sf db' 'rm_db_container'
  & docker volume inspect sermsook_pgdata *> $null
  if ($LASTEXITCODE -eq 0) { $null = Run 'docker volume rm sermsook_pgdata' 'rm_damaged_volume' }
  $from = 'local'; if ($Scenario -eq 'site') { $from = 'offsite' }
  if ((Run "docker compose --profile restore run --rm -T restore --from $from" 'restore') -ne 0) { Fail 'restore.sh failed' }
}
$null = Run 'docker compose up -d' 'up_after_restore'
if (-not (Wait-Db 900)) { Fail 'database did not open after the restore' }
Mark 'service_back'
Step 'RESTORE' ('Restore completed: WAL replayed, database open again ({0} after the restore started)' -f (Mmss $T['restore_start'] $T['service_back']))
$null = Run 'docker exec -u postgres sermsook-db bash -c "grep -hE ''starting point-in-time|starting archive recovery|restored log file|redo starts|redo done|consistent recovery|recovery stopping|selected new timeline|archive recovery complete|ready to accept'' $(ls -t /var/lib/postgresql/data/log/*.log | head -n 1) | tail -n 40"' 'postgres_recovery_log'
foreach ($p in 'recovery_target_time', 'recovery_target_inclusive', 'recovery_target_action', 'recovery_target') { $null = Psql "ALTER SYSTEM RESET $p" 'postgres' }
$null = Psql 'SELECT pg_reload_conf()' 'postgres'
Step 'RESTORE' 'One-time recovery settings removed from postgresql.auto.conf'

# ---------------------------------------------------------------- 6. verification
$After = "backups/drill/${Id}_after.txt"
if ((Backup "manifest /$After" 'manifest_after') -ne 0) { Fail 'could not read the restored database' }
$rl = Get-ChildItem 'backups\logs\restore_*.log' | Sort-Object LastWriteTime | Select-Object -Last 1
$setName = ''
if ($rl) {
  Copy-Item $rl.FullName $Ev
  $m = Select-String -Path $rl.FullName -Pattern 'Using set (\S+)' | Select-Object -First 1
  if ($m) { $setName = $m.Matches[0].Groups[1].Value }
}
$R['backup_set'] = $setName
if ($Before) {
  $rc = Backup "compare /$Before /$After" 'integrity_before_vs_after' '-e LABEL_A=Before -e LABEL_B=Restored'
} else {
  $rc = Backup "compare /backups/logs/manifest_$setName.txt /$After" 'integrity_backup_vs_after' '-e LABEL_A=Backup_set -e LABEL_B=Restored'
}
$ig = Get-ChildItem (Join-Path $Ev '*_integrity_*.txt') | Select-Object -First 1
if ($ig) { Copy-Item $ig.FullName (Join-Path $Ev 'integrity.txt') }
if ($setName -and $Before) { $null = Backup "compare /backups/logs/manifest_$setName.txt /$After" 'set_manifest_vs_after' '-e LABEL_A=Backup_set -e LABEL_B=Restored' }
$R['integrity_ok'] = ($rc -eq 0)
$R['integrity_rule'] = 'identical to the baseline (rows + SHA-256)'
if (-not $Before) {
  # No baseline (real incident): WAL replay also brings back today's changes, so the
  # restored tables cannot be identical to last night's set. Rule: nothing lost, i.e.
  # every table has at least the rows of the set.
  $R['integrity_rule'] = 'nothing lost: every table has at least the rows of the backup set'
  $setFile = "backups\logs\manifest_$setName.txt"
  if ($setName -and (Test-Path $setFile) -and (Test-Path ($After -replace '/', '\'))) {
    $sm = Read-Manifest $setFile; $am = Read-Manifest $After; $lost = @(); $more = 0
    foreach ($tb in $sm.Keys) {
      $a = 0; if ($am.Contains($tb)) { $a = [int]$am[$tb] }
      $b = [int]$sm[$tb]
      if ($a -lt $b) { $lost += ('{0} {1} -> {2}' -f $tb, $b, $a) } else { $more += ($a - $b) }
    }
    $R['integrity_ok'] = ($lost.Count -eq 0)
    $R['rows_after_backup_set'] = $more
    if ($lost.Count -eq 0) { Step 'VERIFY' ('Nothing lost: all {0} tables have at least the rows of backup set {1}; {2} newer rows came back from the WAL archive' -f $sm.Count, $setName, $more) }
    else { Step 'VERIFY' ('ROWS MISSING compared with backup set {0}: {1}' -f $setName, ($lost -join '; ')) }
  } else {
    $R['integrity_ok'] = $false
    Step 'VERIFY' 'Could not read the backup set manifest: integrity not confirmed'
  }
}
$null = Run 'docker compose --profile check run --rm -T checker' 'checker'
$chk = Select-String -Path (Join-Path $Ev '*_checker.txt') -Pattern 'Checks passed: (\d+) / (\d+)' | Select-Object -First 1
$R['checks'] = 'not read'
$checksOk = $false
if ($chk) {
  $R['checks'] = $chk.Matches[0].Groups[1].Value + ' / ' + $chk.Matches[0].Groups[2].Value
  $checksOk = ($chk.Matches[0].Groups[1].Value -eq $chk.Matches[0].Groups[2].Value)
}
$R['checks_ok'] = $checksOk
Mark 'confirmed'
if ($R['integrity_ok'] -and $checksOk) {
  if ($Before) { Step 'CONFIRM' ('Recovery confirmed: 8 of 8 tables identical (exact row counts + SHA-256), requirement checks {0}' -f $R['checks']) }
  else { Step 'CONFIRM' ('Recovery confirmed: nothing lost since the backup set, requirement checks {0}' -f $R['checks']) }
} else {
  Step 'CONFIRM' ('NOT CONFIRMED: integrity ok = {0}, requirement checks {1} - see integrity.txt and the checker output' -f $R['integrity_ok'], $R['checks'])
}

# ---------------------------------------------------------------- 7. follow-up
$null = Backup 'nightly' 'nightly_after'
Step 'FOLLOWUP' 'New backup set taken of the recovered database'
Step 'FOLLOWUP' 'Front desk back on the system; paper entries from the outage typed in'
Copy-Item "backups\drill\${Id}_*.txt" $Ev -ErrorAction SilentlyContinue
if ($Before) { Copy-Item ($Before -replace '/', '\') $Ev -ErrorAction SilentlyContinue }
if ($setName) { Copy-Item "backups\logs\manifest_$setName.txt" $Ev -ErrorAction SilentlyContinue }
Get-ChildItem 'backups\logs\nightly_*.log' | Where-Object { $_.LastWriteTime -ge $T['incident'].AddMinutes(-15) } | ForEach-Object { Copy-Item $_.FullName $Ev }

# ---------------------------------------------------------------- 8. summary
Mark 'done'
$total = ($T['confirmed'] - $T['incident']).TotalMinutes
$within = $total -le $TimeLimitMinutes
foreach ($k in $T.Keys) { $R['t_' + $k] = (Fmt ($T[$k]) 'yyyy-MM-dd HH:mm:ss') }
$R['restore_duration'] = Mmss $T['restore_start'] $T['service_back']
$R['total_recovery'] = Mmss $T['incident'] $T['confirmed']
$R['within_limit'] = $within
$R['result'] = $(if ($R['integrity_ok'] -and $checksOk -and $within) { 'SUCCESS' } else { 'CHECK' })
Save-Summary

Step 'SUMMARY' ('Incident started:     {0}' -f (Fmt ($T['incident']) 'HH:mm:ss'))
Step 'SUMMARY' ('Detected:             {0}' -f (Fmt ($T['detected']) 'HH:mm:ss'))
Step 'SUMMARY' ('Restore started:      {0}' -f (Fmt ($T['restore_start']) 'HH:mm:ss'))
Step 'SUMMARY' ('Restore completed:    {0}  (database open, {1})' -f (Fmt ($T['service_back']) 'HH:mm:ss'), $R['restore_duration'])
Step 'SUMMARY' ('Recovery confirmed:   {0}  (integrity + checks)' -f (Fmt ($T['confirmed']) 'HH:mm:ss'))
Step 'SUMMARY' ('Total recovery time:  {0}  (incident -> confirmed; limit {1} min: {2})' -f $R['total_recovery'], $TimeLimitMinutes, $(if ($within) { 'WITHIN LIMIT' } else { 'OVER LIMIT' }))
Step 'SUMMARY' ('Result: {0}. Evidence folder: {1}' -f $R['result'], $EvRel)
Write-Host ''
if ($Real) {
  if ($R['result'] -eq 'SUCCESS') {
    Write-Host '  ================================================================' -ForegroundColor Green
    Write-Host '   SUCCESS: the clinic records are back and have been checked.' -ForegroundColor Green
    Write-Host '   1. Tell the dentist.  2. Staff can use the system again.' -ForegroundColor Green
    Write-Host '   3. Type in what was written on paper during the problem.' -ForegroundColor Green
    Write-Host '  ================================================================' -ForegroundColor Green
  } else {
    Write-Host '  ================================================================' -ForegroundColor Red
    Write-Host '   NOT FINISHED: do NOT run this again.' -ForegroundColor Red
    Write-Host '   Take a photo of this screen and call Daniil. Stay on paper.' -ForegroundColor Red
    Write-Host '  ================================================================' -ForegroundColor Red
  }
  Write-Host "  Record of everything that was done: $EvRel"
} else {
  Write-Host "Send me the folder $EvRel (right-click > Send to > Compressed (zipped) folder)."
}
