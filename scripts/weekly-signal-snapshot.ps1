# Weekly Staffing Signal pay snapshot (Task Scheduler: SignalSnapshotWeekly, Mondays 06:00).
# Rebuilds api/_lib/signal/data/signal-snapshot.json from the Sunday pipeline and,
# when the checkout is on master, commits ONLY that file and pushes (Vercel redeploys).
# Never commits anything else; stops if other staged changes exist.
# 2026-11-17: fail fast instead of hanging. On 2026-11-16 the push waited ~23 h on a hidden
# "Connect to GitHub" sign-in window (no saved login); Task Scheduler's 1 h limit stopped this
# script but not git, and nobody was told. Now git/GCM may never prompt, a stalled upload aborts
# after 60 s, and every failure emails Andy through notify.ps1 (Ops Alerts -> Airtable email).
$ErrorActionPreference = 'Stop'
$env:GCM_INTERACTIVE = 'never'      # Git Credential Manager: fail instead of opening a sign-in window
$env:GIT_TERMINAL_PROMPT = '0'      # git itself: never ask for a username/password
$notify = 'C:\Users\andyb\OneDrive\Desktop\Email Sequnce Folder\MasterLeadsList\Airtable Set up\Tomorrow Land Set up\Claude Project\Updated Claude Docs\Workstation Docs\tools\notify.ps1'
$repo = 'C:\Users\andyb\dev\staffing-visualization'
$snap = 'api/_lib/signal/data/signal-snapshot.json'
$logDir = Join-Path $repo 'logs'
New-Item -ItemType Directory -Force $logDir | Out-Null
$log = Join-Path $logDir ("signal-snapshot-{0:yyyy-MM-dd}.log" -f (Get-Date))
function Log($m) { "{0:s} {1}" -f (Get-Date), $m | Add-Content -Encoding utf8 $log }

# Runs a native command (python, git), logs its stdout and stderr, returns its exit code.
# Windows PowerShell 5.1 turns redirected native stderr into error records and 'Stop' makes
# the first one terminating; git push writes its normal "To https://..." line to stderr, so
# a successful push was logged as ERROR (2026-10-05). Judge success by exit code only.
# The exit code is reset first so a command that never starts counts as a failure.
# Stderr lines arrive as error records; log their message (a blank line would otherwise
# print as "System.Management.Automation.RemoteException").
function Invoke-Logged([scriptblock]$cmd) {
  $ErrorActionPreference = 'Continue'
  $global:LASTEXITCODE = -1
  & $cmd 2>&1 | ForEach-Object {
    if ($_ -is [System.Management.Automation.ErrorRecord]) { Log $_.Exception.Message } else { Log $_ }
  }
  $LASTEXITCODE
}

try {
  Set-Location $repo
  Log 'export start'
  $rc = Invoke-Logged { python scripts\export_signal_snapshot.py --publish }
  if ($rc -ne 0) { throw "export failed (exit $rc)" }

  $branch = (git rev-parse --abbrev-ref HEAD).Trim()
  if ($branch -ne 'master') { Log "on branch '$branch', not master: snapshot rebuilt locally, not pushed"; exit 0 }

  git diff --quiet -- $snap
  if ($LASTEXITCODE -eq 0) { Log 'snapshot unchanged, nothing to push'; exit 0 }
  $staged = git diff --cached --name-only
  if ($staged) { throw "other staged changes present, refusing to commit: $staged" }

  $null = Invoke-Logged { git add -- $snap }
  $rc = Invoke-Logged { git commit -m ("Weekly pay snapshot {0:yyyy-MM-dd}" -f (Get-Date)) -- $snap }
  if ($rc -ne 0) { throw 'commit failed' }
  $rc = Invoke-Logged { git -c http.lowSpeedLimit=1000 -c http.lowSpeedTime=60 push origin master }
  if ($rc -ne 0) { throw "push failed (exit $rc)" }
  Log 'pushed'
  exit 0
} catch {
  $err = "$_"
  Log "ERROR: $err"
  $hint = if ($err -match 'push failed') {
    "The new numbers were saved on the PC but not uploaded, so the website still shows last week. " +
    "Usually this means the GitHub sign-in saved on the PC is gone. Open a Claude session and say: " +
    "'website upload needs GitHub sign-in'."
  } else { "The website still shows last week's numbers. Open a Claude session and say: 'website weekly update failed'." }
  try {
    & $notify -Subject "Website weekly update failed ($err)" -Source 'site-snapshot' -NoOutlook `
      -Body ("The Monday Staffing Signal website update did not finish.`r`n`r`nReason: $err`r`n`r`n$hint`r`n`r`nLog: $log")
    Log 'alert sent'
  } catch { Log "alert failed: $_" }
  exit 2
}
