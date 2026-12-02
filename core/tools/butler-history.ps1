# butler-history.ps1 - optional local history of the manager's own data (default OFF).
# PowerShell 5.1, ASCII-only. Turn it on with "history=on" in personal\butler.cfg (setup.ps1 -Ask question 7, or setup.ps1 -History on).
#
#   powershell -NoProfile -File core\tools\butler-history.ps1 -Snapshot [-Why "close T-012"]
#   powershell -NoProfile -File core\tools\butler-history.ps1 -List [-File TASK_BOARD.md] [-Max 30]
#   powershell -NoProfile -File core\tools\butler-history.ps1 -Restore TASK_BOARD.md [-At <commit> | -At "2026-12-01 18:00"]
#
# How it works: a SEPARATE git repository in <kit>\.butler-history (git --git-dir=<kit>\.butler-history --work-tree=<kit>).
#   - It is not the kit's own .git: .gitignore lists /.butler-history/, so a git-installed kit stays clean and updates never see it.
#   - Identity, line endings and quoting are passed with -c on every call; the user's global git config is never written.
#   - No remote is ever added and nothing is ever pushed. Everything stays on this computer.
#   - Only manager data is tracked (see $Paths); tmp\, reports\, coordination\live\ and the framework files are not.
#   - Secrets never go in: *token*, *.key, *.pem, *.pfx, .credentials.json, .env are excluded by pattern (none are expected in personal\).
# -Snapshot is silent and exits 0 when history is off or git is missing, so skills can always call it.
# -Restore never deletes: the current file is copied to <file>.before-restore-<time> first, then the old version is written.
[CmdletBinding()]
param(
  [switch]$Snapshot, [string]$Why = '',
  [switch]$List, [string]$File = '', [int]$Max = 30,
  [string]$Restore = '', [string]$At = ''
)
$ErrorActionPreference = 'Continue'
$PM = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
. (Join-Path $PM 'core\tools\butler-config.ps1')
$GD = Join-Path $PM '.butler-history'
$Paths = @('TASK_BOARD.md', 'ACTIVE_WINDOWS.md', 'PENDING_DECISIONS.md', 'VALIDATION_QUEUE.md', 'INBOX.md', 'DONE_ARCHIVE.md',
  'tasks', 'coordination/status', 'coordination/replies', 'personal')
$Skip = @('**/*token*', '**/*.key', '**/*.pem', '**/*.pfx', '**/.credentials.json', '**/.env', '**/*.log', '**/*.pid',
  '**/*.bak-*', '**/*.butler-bak-*', '**/*.before-restore-*') | ForEach-Object { ":(exclude,glob,icase)$_" }
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false) } catch {}

$HistOn = ([string]$BUTLER['history'] -eq 'on')
$GitExe = (Get-Command git.exe -ErrorAction SilentlyContinue | Select-Object -First 1).Source

function Get-HistGitArgs {
  # fixed prefix for every call; hooksPath points at an empty folder so a global hook never runs inside this private repo
  return @('-C', $PM, "--git-dir=$GD", "--work-tree=$PM",
    '-c', 'core.quotepath=false', '-c', 'core.autocrlf=false', '-c', 'core.safecrlf=false',
    '-c', 'user.name=butler-history', '-c', 'user.email=butler-history', '-c', 'commit.gpgsign=false',
    '-c', "core.hooksPath=$GD\no-hooks", '-c', 'init.defaultBranch=main', '-c', 'gc.auto=0')
}
function Invoke-HistGit {
  param([string[]]$GitArgs)
  $all = @(Get-HistGitArgs) + $GitArgs
  $out = & $GitExe @all 2>&1
  return [pscustomobject]@{ Code = $LASTEXITCODE; Text = (@($out | ForEach-Object { [string]$_ }) -join "`n") }
}
function Write-HistMsg([string]$t) { Write-Host "history: $t" }   # Write-Host: functions below return only their exit code / result
function Test-HistRepo { return (Test-Path (Join-Path $GD 'HEAD')) }
function Get-HistRel([string]$p) {
  $full = $(if ([IO.Path]::IsPathRooted($p)) { [IO.Path]::GetFullPath($p) } else { [IO.Path]::GetFullPath((Join-Path $PM $p)) })
  $root = $PM.TrimEnd('\') + '\'
  if (-not $full.StartsWith($root, [StringComparison]::OrdinalIgnoreCase)) { return $null }
  return [pscustomobject]@{ Full = $full; Rel = $full.Substring($root.Length).Replace('\', '/') }
}
function Save-HistSnapshot([string]$reason) {
  if (-not (Test-HistRepo)) {
    $r = Invoke-HistGit @('init', '-q')
    if ($r.Code -ne 0) { Write-HistMsg "init failed: $($r.Text)"; return 1 }
    if (-not (Test-Path "$GD\no-hooks")) { [void](New-Item -ItemType Directory -Path "$GD\no-hooks" -Force) }
  }
  $inc = @($Paths | Where-Object { Test-Path (Join-Path $PM $_) })
  for ($try = 0; $try -lt 2; $try++) {
    $r = Invoke-HistGit @('add', '-u')                                       # changes / deletions of files already tracked (whole tree)
    if ($r.Code -eq 0 -and $inc.Count) { $r = Invoke-HistGit (@('add', '-A', '-f', '--') + $inc + $Skip) }   # -f: the kit's .gitignore hides these
    if ($r.Code -eq 0) { break }
    Start-Sleep -Milliseconds 800                                             # another snapshot may hold index.lock
  }
  if ($r.Code -ne 0) { Write-HistMsg "add failed: $($r.Text)"; return 1 }
  $d = Invoke-HistGit @('diff', '--cached', '--quiet')
  if ($d.Code -eq 0) { Write-HistMsg 'no change'; return 0 }
  $msg = $(if ($reason) { ($reason -replace '[\r\n]+', ' ').Trim() } else { 'snapshot' })   # the commit date is the time
  $c = Invoke-HistGit @('commit', '-q', '-m', $msg)
  if ($c.Code -ne 0) { Write-HistMsg "commit failed: $($c.Text)"; return 1 }
  $h = Invoke-HistGit @('rev-parse', '--short', 'HEAD')
  Write-HistMsg "saved $($h.Text.Trim()) $msg"; return 0
}
function Save-HistBlob([string]$spec, [string]$dest) {
  # binary-safe: read git's stdout as bytes (PowerShell pipes would re-encode text)
  $psi = New-Object System.Diagnostics.ProcessStartInfo
  $psi.FileName = $GitExe
  $psi.Arguments = ((@(Get-HistGitArgs) + @('cat-file', 'blob', $spec)) | ForEach-Object { '"' + ($_ -replace '"', '\"') + '"' }) -join ' '
  $psi.UseShellExecute = $false; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.CreateNoWindow = $true
  $p = [System.Diagnostics.Process]::Start($psi)
  $ms = New-Object System.IO.MemoryStream
  $errTask = $p.StandardError.ReadToEndAsync()
  $p.StandardOutput.BaseStream.CopyTo($ms); $p.WaitForExit()
  if ($p.ExitCode -ne 0) { Write-HistMsg "read failed: $($errTask.Result.Trim())"; return $false }
  $dir = Split-Path $dest -Parent; if (-not (Test-Path $dir)) { [void](New-Item -ItemType Directory -Path $dir -Force) }
  [IO.File]::WriteAllBytes($dest, $ms.ToArray()); return $true
}

# ---------- -Snapshot ----------
if ($Snapshot) {
  if (-not $HistOn -or -not $GitExe) { exit 0 }
  exit (Save-HistSnapshot $Why)
}

# ---------- -List / -Restore need git and an existing history ----------
if (-not $List -and -not $Restore) {
  Write-Output 'usage: butler-history.ps1 -Snapshot [-Why <text>] | -List [-File <path>] [-Max 30] | -Restore <path> [-At <commit or date>]'
  Write-Output ("history is " + $(if ($HistOn) { 'ON' } else { 'OFF (personal\butler.cfg: history=on)' }) + $(if (Test-HistRepo) { "; store: $GD" } else { '; no store yet' }))
  exit 0
}
if (-not $GitExe) { Write-HistMsg 'git is not installed.'; exit 1 }
if (-not (Test-HistRepo)) { Write-HistMsg "no history yet ($GD). Turn it on with history=on in personal\butler.cfg; skills save a version at report / close time."; exit 1 }

if ($List) {
  $la = @('log', "-n$Max", '--date=format:%Y-%m-%d %H:%M', '--format=%h  %ad  %s')
  if ($File) {
    $x = Get-HistRel $File; if (-not $x) { Write-HistMsg "not inside the kit: $File"; exit 1 }
    $la += @('--', $x.Rel)
  }
  $r = Invoke-HistGit $la
  if ($r.Code -ne 0) { Write-HistMsg $r.Text; exit 1 }
  if (-not $r.Text.Trim()) { Write-HistMsg 'no versions found.' } else { Write-Output $r.Text }
  exit 0
}

if ($Restore) {
  $x = Get-HistRel $Restore; if (-not $x) { Write-HistMsg "not inside the kit: $Restore"; exit 1 }
  # resolve to a commit id now: the "before restore" snapshot below moves HEAD to the current (bad) state
  $hd = Invoke-HistGit @('rev-parse', '--verify', '--quiet', 'HEAD^{commit}')
  if ($hd.Code -ne 0 -or -not $hd.Text.Trim()) { Write-HistMsg 'no versions saved yet.'; exit 1 }
  $rev = $hd.Text.Trim()
  if ($At) {
    $v = Invoke-HistGit @('rev-parse', '--verify', '--quiet', "$At^{commit}")
    if ($v.Code -eq 0 -and $v.Text.Trim()) { $rev = $v.Text.Trim() }
    else {
      $dt = [datetime]::MinValue
      if (-not [datetime]::TryParse($At, [ref]$dt)) { Write-HistMsg "-At is neither a commit nor a date: $At"; exit 1 }
      $b = Invoke-HistGit @('rev-list', '-1', ('--before=' + $dt.ToString('yyyy-MM-dd HH:mm:ss')), 'HEAD', '--', $x.Rel)
      if ($b.Code -ne 0 -or -not $b.Text.Trim()) { Write-HistMsg "no version of $($x.Rel) at or before $At"; exit 1 }
      $rev = $b.Text.Trim()
    }
  }
  $e = Invoke-HistGit @('cat-file', '-e', "${rev}:$($x.Rel)")
  if ($e.Code -ne 0) { Write-HistMsg "$($x.Rel) is not in version $rev (see -List -File $($x.Rel))"; exit 1 }
  if ($HistOn) { [void](Save-HistSnapshot "before restore $($x.Rel)") }   # the current state is a version too
  $stamp = (Get-Date).ToString('yyyyMMdd-HHmmss')
  if (Test-Path -LiteralPath $x.Full) {
    $keep = "$($x.Full).before-restore-$stamp"
    Copy-Item -LiteralPath $x.Full -Destination $keep -Force
    Write-HistMsg "current file kept as $keep"
  }
  if (-not (Save-HistBlob "${rev}:$($x.Rel)" $x.Full)) { exit 1 }
  $s = Invoke-HistGit @('log', '-1', '--date=format:%Y-%m-%d %H:%M', '--format=%h %ad %s', $rev)
  Write-HistMsg "restored $($x.Rel) from $($s.Text.Trim())"
  if ($HistOn) { [void](Save-HistSnapshot "restored $($x.Rel) from $($rev.Substring(0, 7))") }   # so a later default restore comes back here
  exit 0
}
