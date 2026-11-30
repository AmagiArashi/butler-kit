# butler-update-check.ps1 - look up whether a newer butler-kit version has been released. It only reports; it never downloads or installs.
# Writes <kit root>\coordination\live\update-check.json, which the console reads to show a "new version" counter.
#   git install (the kit folder has .git): git ls-remote --tags origin, using the git login you already have. Nothing else is sent.
#   zip install: one anonymous GET to https://api.github.com/repos/<update_repo>/releases/latest (no token, no personal data;
#                the only header added is a User-Agent naming the tool). Needs the repository to be public.
# Settings (personal\butler.cfg): update_check = on | off (default on), update_repo = owner/name (default: the official repository).
# The console runs this hidden at most once a day; any failure is written to the json as "error" and otherwise ignored.
# Run by hand:  powershell -NoProfile -ExecutionPolicy Bypass -File core\tools\butler-update-check.ps1 [-Print]
# Kept ASCII-only (PowerShell 5.1 reads it with any encoding).
param([switch]$Print)
$ErrorActionPreference = 'Stop'
$PM = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
. "$PSScriptRoot\butler-config.ps1"
$out = Join-Path $PM 'coordination\live\update-check.json'

function Get-KitVersion {
  $f = Join-Path $PM 'VERSION'
  try { if ([IO.File]::Exists($f)) { $v = [IO.File]::ReadAllText($f).Trim(); if ($v) { return $v } } } catch {}
  return '0.0.0'
}
function ConvertTo-Ver([string]$s) {
  $m = [regex]::Match([string]$s, '(\d+)\.(\d+)\.(\d+)')
  if (-not $m.Success) { return $null }
  return [version]::new([int]$m.Groups[1].Value, [int]$m.Groups[2].Value, [int]$m.Groups[3].Value)
}
function Invoke-GitTags {
  $git = (Get-Command git.exe -ErrorAction SilentlyContinue | Select-Object -First 1).Source
  if (-not $git) { throw 'git not found' }
  $psi = New-Object Diagnostics.ProcessStartInfo
  $psi.FileName = $git; $psi.Arguments = "-C `"$PM`" ls-remote --tags --refs origin"
  $psi.UseShellExecute = $false; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.CreateNoWindow = $true
  $psi.EnvironmentVariables['GIT_TERMINAL_PROMPT'] = '0'   # never ask for a password; a check that needs one just fails
  $psi.EnvironmentVariables['GCM_INTERACTIVE'] = 'never'
  $p = [Diagnostics.Process]::Start($psi)
  $so = $p.StandardOutput.ReadToEndAsync(); $se = $p.StandardError.ReadToEndAsync()
  if (-not $p.WaitForExit(30000)) { try { $p.Kill() } catch {}; throw 'git ls-remote timed out' }
  if ($p.ExitCode -ne 0) { throw ('git ls-remote failed: ' + ($se.Result -split "`n" | Select-Object -First 1)) }
  $best = $null; $bestTag = ''
  foreach ($l in ($so.Result -split "`n")) {
    $m = [regex]::Match($l, 'refs/tags/(v?\d+\.\d+\.\d+)\s*$')
    if (-not $m.Success) { continue }
    $v = ConvertTo-Ver $m.Groups[1].Value
    if ($v -and (-not $best -or $v -gt $best)) { $best = $v; $bestTag = $m.Groups[1].Value }
  }
  return @{ tag = $bestTag; notes = '' }
}
function Invoke-ReleaseApi([string]$repo) {
  if ($repo -notmatch '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$') { throw "update_repo is not owner/name: $repo" }
  [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
  $r = Invoke-RestMethod -Uri "$(([string]$BUTLER.update_api).TrimEnd('/'))/repos/$repo/releases/latest" -Headers @{ 'User-Agent' = 'butler-kit-update-check'; 'Accept' = 'application/vnd.github+json' } -TimeoutSec 20 -UseBasicParsing
  $n = [string]$r.body; if ($n.Length -gt 1500) { $n = $n.Substring(0, 1500) + ' ...' }
  return @{ tag = [string]$r.tag_name; notes = $n }
}

$cur = Get-KitVersion
$res = [ordered]@{ checkedAt = [long][DateTimeOffset]::UtcNow.ToUnixTimeSeconds(); current = $cur; latest = ''; newer = $false; source = ''; url = ''; notes = ''; error = '' }
$repo = [string]$BUTLER.update_repo
if ($BUTLER.update_check -eq 'off') {
  $res.source = 'off'
} else {
  try {
    if (Test-Path (Join-Path $PM '.git')) { $res.source = 'git'; $r = Invoke-GitTags } else { $res.source = 'release'; $r = Invoke-ReleaseApi $repo }
    $lv = ConvertTo-Ver $r.tag; $cv = ConvertTo-Ver $cur
    if ($lv) {
      $res.latest = "$lv"; $res.notes = $r.notes
      $res.newer = [bool]($cv -and $lv -gt $cv)
      if ($repo) { $res.url = "https://github.com/$repo/releases/tag/$($r.tag)" }
    }
  } catch { $res.error = [string]$_.Exception.Message }
}
try {
  $dir = Split-Path $out -Parent; if (-not [IO.Directory]::Exists($dir)) { [void][IO.Directory]::CreateDirectory($dir) }
  $tmp = "$out.tmp"; [IO.File]::WriteAllText($tmp, ($res | ConvertTo-Json -Compress), (New-Object Text.UTF8Encoding $false))
  Move-Item -LiteralPath $tmp -Destination $out -Force
} catch {}
if ($Print) { [pscustomobject]$res | Format-List }
