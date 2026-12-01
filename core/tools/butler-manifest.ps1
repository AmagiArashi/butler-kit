# butler-manifest.ps1 - which framework files differ from the release you installed (= your own edits, which a zip update
# would overwrite). The list of framework files and their SHA256 ships inside each release: core\framework-files.txt
# ("<sha256>  <relative path>", one per line; the file itself is not listed).
#   -Check (default)       compare the install with core\framework-files.txt; prints JSON {ok, changed[], missing[], note}
#   -Write -Root <dir>     maintainers: write <dir>\core\framework-files.txt from the files under <dir>
#                          (run on an unpacked release zip; see docs\reference\release.md)
# Personal and runtime folders are never part of it (personal\, coordination\, tasks\, reports\, tmp\, ...).
# ASCII only.
param([switch]$Check, [switch]$Write, [string]$Root = '')
$ErrorActionPreference = 'Stop'
if (-not $Root) { $Root = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent }
$Root = [IO.Path]::GetFullPath($Root).TrimEnd('\')
$ManF = Join-Path $Root 'core\framework-files.txt'
$skipDirs = @('personal', 'coordination', 'tasks', 'reports', 'tmp', 'logs_drop', '.claude', '.git')
$skipFiles = @('TASK_BOARD.md', 'ACTIVE_WINDOWS.md', 'PENDING_DECISIONS.md', 'VALIDATION_QUEUE.md', 'INBOX.md', 'DONE_ARCHIVE.md')
function Rel($full) { $full.Substring($Root.Length + 1).Replace('\', '/') }
function Hash($f) { (Get-FileHash -LiteralPath $f -Algorithm SHA256).Hash.ToLower() }

if ($Write) {
  $lines = New-Object System.Collections.Generic.List[string]
  foreach ($f in (Get-ChildItem -LiteralPath $Root -Recurse -File -Force | Sort-Object FullName)) {
    $r = Rel $f.FullName; $top = ($r -split '/')[0]
    if ($skipDirs -contains $top -or $skipFiles -contains $r -or $r -eq 'core/framework-files.txt') { continue }
    if ($f.Extension -in '.exe', '.log', '.pid') { continue }
    $lines.Add("$(Hash $f.FullName)  $r")
  }
  [IO.File]::WriteAllText($ManF, (($lines -join "`n") + "`n"), (New-Object Text.UTF8Encoding($false)))
  "wrote $($lines.Count) entries to $ManF"
  exit 0
}

$out = [ordered]@{ ok = $true; changed = @(); missing = @(); note = '' }
if (-not [IO.File]::Exists($ManF)) {
  $out.ok = $false; $out.note = 'no core\framework-files.txt (installs older than v0.1.7 cannot tell)'
} else {
  foreach ($l in [IO.File]::ReadAllLines($ManF)) {
    if ($l -notmatch '^([0-9a-f]{64})  (.+)$') { continue }
    $h = $Matches[1]; $r = $Matches[2]; $f = Join-Path $Root ($r.Replace('/', '\'))
    if (-not [IO.File]::Exists($f)) { $out.missing += $r; continue }
    if ((Hash $f) -ne $h) { $out.changed += $r }
  }
}
$out | ConvertTo-Json -Compress
