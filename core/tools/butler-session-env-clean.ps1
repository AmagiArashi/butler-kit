# butler-session-env-clean.ps1 - remove exact duplicate lines from <claude config folder>\session-env\<sid>\sessionstart-hook-*.sh
# Why: the Codex plugin appends the same 3 export lines at every SessionStart (start, resume, compact, fork). At a few hundred
#   lines Bash stops working in that window. Claude Code runs these files ahead of every Bash command.
# Run by the console every 5 min (UsageSnap in butler-live-ui.ps1).   -DryRun = report only.   -Root / -BackupDir = for tests.
# Safety:
#   - it only ever REMOVES lines, and only a line identical to a later one (the last copy stays, so the last value still wins)
#   - a file is touched only when EVERY line is a plain  export NAME='literal'  line; anything else -> skipped, reported
#   - a file written in the last -QuietSec seconds is left for the next round (a hook may be appending)
#   - swap = File.Replace (atomic; the old file itself becomes the backup). If a hook appended in between, the backup is longer
#     than what was read, and the added tail is appended to the new file.
#   - values are never printed or logged: only session id, file name and line counts (tmp\session-env-backup\butler-session-env-clean.log)
# Limit: a window that already failed may need a restart to read the cleaned file.
# ASCII only (PS 5.1, no BOM).
param([string]$Root = '', [string]$BackupDir = '', [int]$QuietSec = 60, [int]$KeepDays = 14, [switch]$DryRun)
$ErrorActionPreference = 'Stop'
$PM = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent; . "$PSScriptRoot\butler-config.ps1"; $pmTmp = Join-Path $PM 'tmp'
if (-not $Root) { $Root = Join-Path $BUTLER.claude_config_dir 'session-env' }
if (-not $BackupDir) { $BackupDir = Join-Path $pmTmp 'session-env-backup' }
$log = Join-Path $BackupDir 'butler-session-env-clean.log'
$enc = New-Object Text.UTF8Encoding $false, $true   # throws on invalid UTF-8 -> file skipped
$ok = '^export [A-Za-z_][A-Za-z0-9_]*=(?:''[^'']*''|"''"|\\'')*$'
if (-not (Test-Path -LiteralPath $Root)) { exit 0 }
function Write-Note([string]$t) {
  Write-Output $t
  if (-not $DryRun) { [void][IO.Directory]::CreateDirectory($BackupDir); [IO.File]::AppendAllText($log, (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + ' ' + $t + "`r`n") }
}
foreach ($f in @(Get-ChildItem -LiteralPath $Root -Directory | Where-Object { $_.Name -match '^[0-9a-f-]{36}$' } | ForEach-Object { Get-ChildItem -LiteralPath $_.FullName -File -Filter 'sessionstart-hook-*.sh' })) {
  $id = $f.Directory.Name + '/' + $f.Name; $tmpf = $f.FullName + '.butlertmp'
  try {
    if (([DateTime]::UtcNow - $f.LastWriteTimeUtc).TotalSeconds -lt $QuietSec) { continue }
    $bytes = [IO.File]::ReadAllBytes($f.FullName); $text = $enc.GetString($bytes)
    if (-not $text.EndsWith("`n")) { continue }
    $lines = $text.Substring(0, $text.Length - 1).Split("`n")
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::Ordinal)
    $keep = New-Object 'System.Collections.Generic.List[string]'
    for ($i = $lines.Length - 1; $i -ge 0; $i--) { if ($seen.Add($lines[$i])) { $keep.Insert(0, $lines[$i]) } }
    if ($keep.Count -eq $lines.Length) { continue }
    if (@($lines | Where-Object { $_ -cnotmatch $ok }).Count) { if ($DryRun) { Write-Note "skip $id (not only plain export lines)" }; continue }
    if ($DryRun) { Write-Note "would clean $id $($lines.Length) -> $($keep.Count)"; continue }
    [void][IO.Directory]::CreateDirectory($BackupDir)
    $bak = Join-Path $BackupDir ($f.Directory.Name + '_' + $f.BaseName + '.' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.bak')
    [IO.File]::WriteAllBytes($tmpf, $enc.GetBytes(($keep -join "`n") + "`n"))
    [IO.File]::Replace($tmpf, $f.FullName, $bak, $true)
    [IO.File]::SetLastWriteTimeUtc($bak, [DateTime]::UtcNow)
    $old = [IO.File]::ReadAllBytes($bak)
    if ($old.Length -gt $bytes.Length) {
      $fs = [IO.File]::Open($f.FullName, 'Append', 'Write', 'ReadWrite'); try { $fs.Write($old, $bytes.Length, $old.Length - $bytes.Length) } finally { $fs.Dispose() }
    }
    Write-Note "cleaned $id $($lines.Length) -> $($keep.Count)"
  } catch { Write-Note "failed $id ($($_.Exception.GetType().Name))" }
  finally { if ([IO.File]::Exists($tmpf)) { [IO.File]::Delete($tmpf) } }
}
if (-not $DryRun -and (Test-Path -LiteralPath $BackupDir)) {
  Get-ChildItem -LiteralPath $BackupDir -File -Filter '*_sessionstart-hook-*.bak' | Where-Object { $_.LastWriteTimeUtc -lt [DateTime]::UtcNow.AddDays(-$KeepDays) } | Remove-Item -Force -Confirm:$false
}
