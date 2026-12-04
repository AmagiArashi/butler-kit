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
#   -Login default  first login into the normal Codex folder (no copying; the console's "+ Codex" entry uses it).
#   -Check <name> prints "logged in: yes" or "logged in: no ..." for one account (the console's "login done, check" button).
#   -Info [-Json]  name, e-mail, plan, last used, windows using it, per account (the console's account popup).
#   -Rename <old> -To <new>  renames an extra account's folder. Rename / Remove refuse while an open window uses the account.
#   -Remove <name> -Force  removes it anyway (the console's "force remove") and prints "forced while in use: <tasks>" so the
#   caller can tell those windows. Rename has no -Force.
# E-mail: Codex has no command that shows it, so -Info / -List read ONLY the e-mail claim of the id_token in that folder's auth.json
# (decoded locally; no token is printed, stored or sent anywhere). Windows using an account: butler-launch.ps1 -CodexAccount writes
# coordination\live\accounts\codex-windows.cfg (task=account); a task counts while a claude.exe started with --name <task> runs.
param([switch]$List, [string]$Login = '', [string]$Remove = '', [string]$Check = '', [switch]$Info, [string]$Rename = '', [string]$To = '',
      [switch]$Json, [switch]$Yes, [switch]$NoWindow, [switch]$Force)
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
function Get-Email([string]$dir) {
  try {
    $a = [IO.File]::ReadAllText((Join-Path $dir 'auth.json')) | ConvertFrom-Json
    $t = [string]$a.tokens.id_token; if (-not $t) { if ($a.OPENAI_API_KEY) { return '(API key)' }; return '' }
    $p = $t.Split('.')[1].Replace('-', '+').Replace('_', '/'); while ($p.Length % 4) { $p += '=' }
    $c = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($p)) | ConvertFrom-Json
    return [string]$c.email
  } catch { return '' }
}
function Get-Plan([string]$dir) {   # plan_type of the newest rate_limits record (from usage records, not the login file)
  $ss = Join-Path $dir 'sessions'; if (-not (Test-Path $ss)) { return '' }
  foreach ($f in @(Get-ChildItem $ss -Recurse -Filter *.jsonl -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 3)) {
    $fs = $null; $txt = ''
    try { $fs = [IO.File]::Open($f.FullName, 'Open', 'Read', 'ReadWrite, Delete'); $take = [math]::Min($fs.Length, 400000); [void]$fs.Seek(-$take, 'End'); $buf = New-Object byte[] $take; $n = $fs.Read($buf, 0, $take); $txt = [Text.Encoding]::UTF8.GetString($buf, 0, $n) } catch {} finally { if ($fs) { $fs.Dispose() } }
    $m = [regex]::Matches($txt, '"plan_type":"([^"]+)"'); if ($m.Count) { return $m[$m.Count - 1].Groups[1].Value }
  }
  ''
}
function Get-LastUsed([string]$dir) {
  $ss = Join-Path $dir 'sessions'; if (-not (Test-Path $ss)) { return '' }
  $f = Get-ChildItem $ss -Recurse -Filter *.jsonl -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
  if ($f) { $f.LastWriteTime.ToString('yyyy-MM-dd HH:mm') } else { '' }
}
$CwFile = Join-Path $PM 'coordination\live\accounts\codex-windows.cfg'
function Get-UsingTasks([string]$name) {
  if (-not (Test-Path $CwFile)) { return @() }
  $tasks = @(); foreach ($l in [IO.File]::ReadAllLines($CwFile)) { $i = $l.IndexOf('='); if ($i -gt 0 -and $l.Substring($i + 1).Trim() -eq $name) { $tasks += $l.Substring(0, $i).Trim() } }
  if (-not $tasks.Count) { return @() }
  $cmds = @(Get-CimInstance Win32_Process -Filter "Name='claude.exe'" -ErrorAction SilentlyContinue | ForEach-Object { [string]$_.CommandLine })
  @($tasks | Where-Object { $t = $_; @($cmds | Where-Object { $_ -match ('--name\s+"?' + [regex]::Escape($t) + '("|\s|$)') }).Count -gt 0 })
}
function Stop-IfInUse([string]$name, [string]$what) {
  $u = @(Get-UsingTasks $name); if ($u.Count) { Write-Output "in use: $($u -join ',') - close those windows before you $what '$name'"; exit 4 }
}

if ($Login -eq 'default') {   # first Codex login on this computer: the normal Codex folder (the console's "+ Codex" entry)
  $dir = (Get-CodexHomes | Where-Object { $_.name -eq 'default' }).dir
  if (-not (Get-CodexCmd)) { Bad 'codex command not found: install Codex CLI first' }
  $cmd = "`$env:CODEX_HOME='$dir'; Write-Host 'Log in to Codex (a browser opens)'; codex login; Write-Host ''; codex login status; Write-Host 'Done. You can close this window.'"
  Start-Process powershell -ArgumentList '-NoProfile', '-NoExit', '-Command', $cmd
  Write-Output "a login window was opened: finish the browser login, then check with -Check default"
  exit 0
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

if ($Info) {
  $rows = foreach ($h in (Get-CodexHomes)) {
    [pscustomobject]@{ name = $h.name; email = (Get-Email $h.dir); plan = (Get-Plan $h.dir); last = (Get-LastUsed $h.dir); usedBy = (@(Get-UsingTasks $h.name) -join ','); loggedIn = (Test-Path (Join-Path $h.dir 'auth.json')); dir = $h.dir }
  }
  if ($Json) { ConvertTo-Json @($rows) -Depth 3 } else { $rows | Format-Table name, email, plan, last, usedBy -AutoSize | Out-String -Width 200 }
  exit 0
}

if ($Rename) {
  Test-Name $Rename; if (-not $To) { Bad 'use -Rename <old> -To <new>' }; Test-Name $To
  $src = Join-Path $slots $Rename; $dst = Join-Path $slots $To
  if (-not (Test-Path $src)) { Bad "no Codex account '$Rename' in $slots" }
  if (Test-Path $dst) { Bad "an account named '$To' already exists" }
  Stop-IfInUse $Rename 'rename'
  Rename-Item -LiteralPath $src -NewName $To
  # saved usage figures follow the new name
  $acc = Join-Path $PM 'coordination\live\accounts'; $old = Join-Path $acc "codex-$Rename.json"
  if (Test-Path $old) { try { $o = [IO.File]::ReadAllText($old) | ConvertFrom-Json; $o.key = $To; $o.label = $To; [IO.File]::WriteAllText((Join-Path $acc "codex-$To.json"), ($o | ConvertTo-Json -Compress), (New-Object Text.UTF8Encoding($false))); Remove-Item -LiteralPath $old } catch {} }
  Write-Output "renamed: $Rename -> $To"
  exit 0
}

if ($Remove) {
  Test-Name $Remove
  $dir = Join-Path $slots $Remove
  if (-not (Test-Path $dir)) { Bad "no Codex account '$Remove' in $slots" }
  $forcedFrom = @()
  if ($Force) { $forcedFrom = @(Get-UsingTasks $Remove) } else { Stop-IfInUse $Remove 'remove' }
  if (-not $Yes) {
    $a = Read-Host "Move Codex account '$Remove' ($dir) to the Recycle Bin? Type the name to confirm"
    if ($a -ne $Remove) { Write-Output 'cancelled'; exit 3 }
  }
  Add-Type -AssemblyName Microsoft.VisualBasic
  [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($dir, 'OnlyErrorDialogs', 'SendToRecycleBin')
  $snap = Join-Path $PM "coordination\live\accounts\codex-$Remove.json"; if (Test-Path $snap) { Remove-Item -LiteralPath $snap }   # its saved usage cell goes too
  Write-Output "moved to the Recycle Bin: $dir"
  if ($forcedFrom.Count) { Write-Output "forced while in use: $($forcedFrom -join ',')" }
  exit 0
}

# -List (default)
'{0,-14} {1,-10} {2,-30} {3,-17} {4}' -f 'account', 'logged in', 'e-mail', 'last used', 'folder'
foreach ($h in (Get-CodexHomes)) {
  $last = Get-LastUsed $h.dir; if (-not $last) { $last = '-' }
  '{0,-14} {1,-10} {2,-30} {3,-17} {4}' -f $h.name, (Test-Login $h.dir), (Get-Email $h.dir), $last, $h.dir
}
"(use one in a window: butler-launch.ps1 ... -CodexAccount <account>; add one: -Login <name>)"
