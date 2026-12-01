# check-backup.ps1 - "Did last night's backup work?" in plain words, for clinic staff.
# Started by CHECK-LAST-BACKUP.bat. Reads backups\logs, changes nothing.
# Sermsook Dental Clinic | IT321 Capstone | 202200246
$ErrorActionPreference = 'SilentlyContinue'
$Inv = [System.Globalization.CultureInfo]::InvariantCulture
Set-Location (Split-Path -Parent $PSScriptRoot)
Write-Host ''
Write-Host '  LAST BACKUP OF THE CLINIC DATABASE' -ForegroundColor Cyan
Write-Host '  ----------------------------------'
$logs = Get-ChildItem 'backups\logs\nightly_*.log' | Sort-Object LastWriteTime -Descending
$last = $null
foreach ($l in $logs) {
  $t = [System.IO.File]::ReadAllText($l.FullName)
  if ($t -match 'RESULT:') { $last = $l; $text = $t; break }
}
if (-not $last) {
  Write-Host '  PROBLEM: no finished backup was found on this computer.' -ForegroundColor Red
  Write-Host '  Tell Daniil today. Patients can still be seen as normal.'
  exit 1
}
$when = $last.LastWriteTime.ToString('dddd d MMMM yyyy, HH:mm', $Inv)
$hours = [math]::Round(((Get-Date) - $last.LastWriteTime).TotalHours, 0)
if ($text -match 'RESULT:\s+SUCCESS') {
  if ($hours -le 30) {
    Write-Host "  OK: the last backup worked ($when)." -ForegroundColor Green
  } else {
    Write-Host "  WARNING: the last good backup is $hours hours old ($when)." -ForegroundColor Yellow
    Write-Host '  Leave the computer and Docker Desktop on tonight, and tell Daniil.'
  }
} else {
  Write-Host "  PROBLEM: the last backup did NOT work ($when)." -ForegroundColor Red
  Write-Host '  Tell Daniil today. Patients can still be seen as normal.'
}
if ($text -match 'usb:\s+\S+\s+sha256sum -c: OK') { Write-Host '  USB disk: the backup was copied to it and checked.' }
else { Write-Host '  USB disk: was not plugged in that night (normal from Monday to Friday).' }
if ($text -match 'offsite:\s+\S+\s+sha256sum -c: OK') { Write-Host '  Off-site copy (cloud folder): copied and checked.' }
else { Write-Host '  Off-site copy: NOT made that night. Tell Daniil.' -ForegroundColor Yellow }
Write-Host ''
Write-Host "  (Details: $($last.FullName))"
exit 0
