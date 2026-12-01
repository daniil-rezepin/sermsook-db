# restore-database.ps1 - guided restore for clinic staff (runbook A, same computer).
# Started by RESTORE-DATABASE.bat. Asks two questions, then runs drill\drill.ps1 -Real,
# which restores last night's backup, replays the changes made since then, checks all
# 8 tables and runs the 80 requirement checks. Everything is written to drill_evidence\.
# Sermsook Dental Clinic | IT321 Capstone | 202200246
Set-Location (Split-Path -Parent $PSScriptRoot)
Write-Host ''
Write-Host '  GET THE CLINIC RECORDS BACK FROM THE BACKUP' -ForegroundColor Cyan
Write-Host '  -------------------------------------------'
Write-Host '  Use this only when ALL three are true:'
Write-Host '   1. Restarting the computer did not help (wait 5 minutes after the restart).'
Write-Host '   2. The dentist has said yes.'
Write-Host '   3. Daniil cannot come or be reached within 1 hour.'
Write-Host ''
$ok = Read-Host '  Has the dentist said yes? Type YES and press Enter'
if ($ok -ne 'YES') { Write-Host '  Stopped. Nothing was changed.'; exit 1 }
$t = Read-Host '  At what time did the problem start? Type it like 14:05 and press Enter'
if ($t -notmatch '^\d{1,2}:\d{2}$') {
  $t = (Get-Date).ToString('HH:mm', [System.Globalization.CultureInfo]::InvariantCulture)
  Write-Host "  Not a time I can read, so I use now: $t"
}
Write-Host ''
Write-Host '  Working. This takes about 1 to 3 minutes. Do not close this window.' -ForegroundColor Cyan
Write-Host ''
& (Join-Path (Get-Location) 'drill\drill.ps1') -Real -Scenario disk -IncidentTime $t -TimeLimitMinutes 120
