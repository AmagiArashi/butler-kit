# codex-account.ps1 - more than one Codex login on one machine.
# Each extra login is its own CODEX_HOME folder under codex_slots_dir (default %USERPROFILE%\.codex-slots\<name>\); the normal
# Codex folder is the login called 'default'. A window uses another login with: butler-launch.ps1 ... -CodexAccount <name>
# (claude gets CODEX_HOME, and the codex mcp-server it starts inherits it). The console and butler-usage.ps1 show every login.
#   powershell -NoProfile -ExecutionPolicy Bypass -File addons\codex\codex-account.ps1 -List
#   powershell -NoProfile -ExecutionPolicy Bypass -File addons\codex\codex-account.ps1 -Login work2      # opens a login window
#   powershell -NoProfile -ExecutionPolicy Bypass -File addons\codex\codex-account.ps1 -Remove work2     # to the Recycle Bin, asks first
# -Login copies config.toml, AGENTS.md and skills from the default folder (never auth.json or history). The browser login is
# always done by a person. "codex login status" does not show which account it is, so pick names you will recognise.
# Removing moves the folder to the Recycle Bin (it can be restored). Exit codes: 0 ok, 1 bad input, 3 cancelled.
# Keep this file ASCII-only (PS 5.1 reads .ps1 in system codepage without BOM).
#   -Check <name> prints "logged in: yes" or "logged in: no ..." for one account (the console's "login done, check" button).
param([switch]$List, [string]$Login = '', [string]$Remove = '', [string]$Check = '', [switch]$Yes, [switch]$NoWindow)
$PM = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
. "$PM\core\tools\butler-config.ps1"
$slots = $BUTLER.codex_slots_dir
function Bad([string]$m) { Write-Error $m; exit 1 }
function Test-Name([string]$n) { if ($n -notmatch '^[A-Za-z0-9_.-]{1,40}$' -or $n -eq 'default') { Bad "bad account name '$n': use letters, digits, _ . - (max 40), not 'default'" } }
function Get-CodexCmd { $c = Get-Command codex -ErrorAction SilentlyContinue | Select-Object -First 1; if ($c) { return $c.Source }; return $null }
function Test-Login([string]$dir) {
  if (-not (Test-Path (Join-Path $dir 'auth.json'))) { return 'no' }
  $cx = Get-CodexCmd; if (-not $cx) { return 'auth file only (codex not found)' }
  $old = $env:CODEX_HOME; $env:CODEX_HOME = $dir
  try { & $cx login status *> $null; $ok = ($LASTEXITCODE -eq 0) } finally { if ($null -eq $old) { Remove-Item Env:CODEX_HOME -ErrorAction SilentlyContinue } else { $env:CODEX_HOME = $old } }
  if ($ok) { 'yes' } else { 'no (run -Login again)' }
}

if ($Login) {
  Test-Name $Login
  $dir = Join-Path $slots $Login; $src = (Get-CodexHomes | Where-Object { $_.name -eq 'default' }).dir
  [void][IO.Directory]::CreateDirectory($dir)
  foreach ($f in 'config.toml', 'AGENTS.md') { $s = Join-Path $src $f; if ((Test-Path $s) -and -not (Test-Path (Join-Path $dir $f))) { Copy-Item $s $dir } }
  $sk = Join-Path $src 'skills'; if ((Test-Path $sk) -and -not (Test-Path (Join-Path $dir 'skills'))) { Copy-Item $sk $dir -Recurse }
  Write-Output "Codex account '$Login' folder: $dir"
  if ($NoWindow) { Write-Output "NoWindow: folder prepared, login not started"; exit 0 }
  if (-not (Get-CodexCmd)) { Bad 'codex command not found: install Codex CLI first' }
  $cmd = "`$env:CODEX_HOME='$dir'; Write-Host 'Log in to the Codex account for: $Login (a browser opens)'; codex login; Write-Host ''; codex login status; Write-Host 'Done. You can close this window.'"
  Start-Process powershell -ArgumentList '-NoProfile', '-NoExit', '-Command', $cmd
  Write-Output "a login window was opened: finish the browser login with the account you want for '$Login', then check with -List"
  exit 0
}

if ($Check) {
  $h = Get-CodexHomes | Where-Object { $_.name -eq $Check } | Select-Object -First 1
  if (-not $h) { Write-Output "logged in: no (no account '$Check')"; exit 0 }
  Write-Output "logged in: $(Test-Login $h.dir)"
  exit 0
}

if ($Remove) {
  Test-Name $Remove
  $dir = Join-Path $slots $Remove
  if (-not (Test-Path $dir)) { Bad "no Codex account '$Remove' in $slots" }
  if (-not $Yes) {
    $a = Read-Host "Move Codex account '$Remove' ($dir) to the Recycle Bin? Type the name to confirm"
    if ($a -ne $Remove) { Write-Output 'cancelled'; exit 3 }
  }
  Add-Type -AssemblyName Microsoft.VisualBasic
  [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($dir, 'OnlyErrorDialogs', 'SendToRecycleBin')
  Write-Output "moved to the Recycle Bin: $dir"
  exit 0
}

# -List (default)
'{0,-14} {1,-10} {2,-17} {3}' -f 'account', 'logged in', 'last used', 'folder'
foreach ($h in (Get-CodexHomes)) {
  $last = '-'; $ss = Join-Path $h.dir 'sessions'
  if (Test-Path $ss) { $f = Get-ChildItem $ss -Recurse -Filter *.jsonl -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1; if ($f) { $last = $f.LastWriteTime.ToString('yyyy-MM-dd HH:mm') } }
  '{0,-14} {1,-10} {2,-17} {3}' -f $h.name, (Test-Login $h.dir), $last, $h.dir
}
"(use one in a window: butler-launch.ps1 ... -CodexAccount <account>; add one: -Login <name>)"
