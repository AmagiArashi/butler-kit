# butler-account.ps1 - keep several Claude logins on this machine and swap the active one in place,
# so running windows continue on another account when the 5h / 7d limit is near. ASCII-only on purpose (PS 5.1, no BOM).
#   -List                 show saved accounts and which one is active
#   -Save                 save the active login into its slot (do this once per account, and it is done before every switch)
# Login <name> open a NEW terminal with a scratch config dir so the user can log in another account once
#   -Import               pick up finished -Login dirs and save them as slots
#   -Switch <label|key>   save the active login back to its slot, then put the target login in place
# Slots live in ~\.claude-accounts\<key>\ (key = first 8 chars of accountUuid, same key butler-usage.ps1 uses):
#   claudeAiOauth.json = the "claudeAiOauth" object of .credentials.json, oauthAccount.json = the "oauthAccount" object of .claude.json.
# Only those two objects are swapped; everything else in both files (MCP logins, settings, history) is left alone.
# Token values are never printed. Before every switch both live files are copied to ~\.claude-accounts\_backup\<time>\ (last 10 kept).
# SpecialLogin <name> open a terminal on ~\.claude-special\<name>\ (its own config dir) so the user logs a PROTECTED
#                         account in there once. That login is never imported as a shared slot; butler-launch.ps1 -Account <name>
#                         starts single windows on it. Shared login and other windows are not touched.
# Remove <label|key> delete a saved slot (never the active one) after a Windows confirm box the user clicks,
#                         and take it out of auto.cfg (exclude / last), protected.cfg, blocked.cfg; drops its usage snapshot.
# Import deletes the _login\<dir> it has dealt with (imported, or the slot was already newer), unless a process still
#   has that dir on its command line (the login terminal is open). Login dirs that never finished (no .credentials.json) and are
#   older than $STALE_H hours are deleted by -Import and -Login. Incomplete / failed imports are kept.
# Login <name> -Protect writes the marker _login\<name>\.butler-protect;
#                         -Import lists the account of THAT login (imported, or the existing one it matched) in protected.cfg.
param([switch]$List, [switch]$Save, [string]$Login, [switch]$Import, [string]$Switch, [string]$SpecialLogin, [string]$Remove, [switch]$Protect)
$ErrorActionPreference = 'Stop'
trap { "error: $($_.Exception.Message)"; exit 1 }
$U8 = New-Object System.Text.UTF8Encoding($false)
$HOMEDIR = $env:USERPROFILE
$PM = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent; . "$PSScriptRoot\butler-config.ps1"   # config folder, account slots
$CRED = $BUTLER.claude_cred
$CONF = $BUTLER.claude_json
$VAULT = $BUTLER.accounts_dir
$ACCDIR = Join-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) 'coordination\live\accounts'   # kit root = two levels above core\tools (a copy can be tested on fake data)
$LOG = Join-Path $ACCDIR 'switch.log'
$STALE_H = 2
foreach ($d in @($VAULT, (Split-Path $LOG))) { if (-not [IO.Directory]::Exists($d)) { [void][IO.Directory]::CreateDirectory($d) } }

function Read-Text($p) {
  for ($i = 0; $i -lt 6; $i++) { try { return [IO.File]::ReadAllText($p, $U8) } catch [IO.IOException] { Start-Sleep -Milliseconds 150 } }
  [IO.File]::ReadAllText($p, $U8)
}
function Write-Atomic($p, $text) {
  $tmp = "$p.pmtmp"; [IO.File]::WriteAllText($tmp, $text, $U8)
  for ($i = 0; $i -lt 8; $i++) {
    try { if ([IO.File]::Exists($p)) { [IO.File]::Replace($tmp, $p, $null) } else { [IO.File]::Move($tmp, $p) }; return } catch { Start-Sleep -Milliseconds 200 }
  }
  [IO.File]::Copy($tmp, $p, $true); [IO.File]::Delete($tmp)
}
# locate the JSON object that follows "name": - returns @{ s = start; n = length } of the {...} text, or $null
function Find-Obj($text, $name) {
  $m = [regex]::Match($text, '"' + [regex]::Escape($name) + '"\s*:\s*\{'); if (-not $m.Success) { return $null }
  $s = $m.Index + $m.Length - 1; $depth = 0; $inStr = $false; $esc = $false
  for ($i = $s; $i -lt $text.Length; $i++) {
    $c = $text[$i]
    if ($inStr) { if ($esc) { $esc = $false } elseif ($c -eq '\') { $esc = $true } elseif ($c -eq '"') { $inStr = $false }; continue }
    if ($c -eq '"') { $inStr = $true } elseif ($c -eq '{') { $depth++ } elseif ($c -eq '}') { $depth--; if ($depth -eq 0) { return @{ s = $s; n = $i - $s + 1 } } }
  }
  $null
}
function Get-Obj($text, $name) { $o = Find-Obj $text $name; if ($o) { $text.Substring($o.s, $o.n) } else { $null } }
function Set-Obj($text, $name, $obj) { $o = Find-Obj $text $name; if (-not $o) { throw "no $name object to replace" }; $text.Substring(0, $o.s) + $obj + $text.Substring($o.s + $o.n) }
function Ident($accObj) {
  $u = [regex]::Match($accObj, '"accountUuid"\s*:\s*"([^"]+)"').Groups[1].Value
  $e = [regex]::Match($accObj, '"emailAddress"\s*:\s*"([^"@]+)@').Groups[1].Value
  if (-not $u) { return $null }
  $k = $u.Substring(0, [math]::Min(8, $u.Length)); @{ key = $k; label = $(if ($e) { $e } else { $k }); uuid = $u }
}
function Active {
  if (-not [IO.File]::Exists($CONF)) { return $null }   # fresh config folder: nobody logged in yet
  $acc = Get-Obj (Read-Text $CONF) 'oauthAccount'; if (-not $acc) { return $null }
  $id = Ident $acc; if ($id) { $id.acc = $acc }; $id
}
function Slots {
  $out = @()
  foreach ($d in [IO.Directory]::GetDirectories($VAULT)) {
    $a = Join-Path $d 'oauthAccount.json'; $c = Join-Path $d 'claudeAiOauth.json'
    if (-not ([IO.File]::Exists($a) -and [IO.File]::Exists($c))) { continue }
    $id = Ident (Read-Text $a); if (-not $id) { continue }
    $out += [pscustomobject]@{ key = $id.key; label = $id.label; dir = $d; saved = [IO.File]::GetLastWriteTime($c) }
  }
  $out
}
function Save-Slot($accObj, $credObj) {
  $id = Ident $accObj; if (-not $id) { throw 'login has no accountUuid' }
  $d = Join-Path $VAULT $id.key; if (-not [IO.Directory]::Exists($d)) { [void][IO.Directory]::CreateDirectory($d) }
  Write-Atomic (Join-Path $d 'oauthAccount.json') $accObj
  Write-Atomic (Join-Path $d 'claudeAiOauth.json') $credObj
  $id
}
function Save-Active {
  $acc = Get-Obj (Read-Text $CONF) 'oauthAccount'; $cred = Get-Obj (Read-Text $CRED) 'claudeAiOauth'
  if (-not $acc -or -not $cred) { throw 'no active Claude login found (oauthAccount / claudeAiOauth missing)' }
  Save-Slot $acc $cred
}
function Note($s) { [IO.File]::AppendAllText($LOG, ("{0} {1}`r`n" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $s), $U8) }
# Chinese UI strings, kept as base64 so this file stays ASCII. To change them: decode, edit, re-encode as
#   [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes(<json text>)) and paste here).
$ZH64 = 'ewoicm1UaXRsZSI6ICLnp7vpmaQgQ2xhdWRlIOW4s+iZnzp7MH0iLAoicm1IZWFkIjogIuimgeW+numAmeWPsOmbu+iFpuenu+mZpCBDbGF1ZGUg5biz6Jmf44CMezB944CN5ZeOPyIsCiJybUFjY3QiOiAi5biz6JmfOnswfSjku6PomZ8gezF9KSIsCiJybVNhdmVkIjogIueZu+WFpeWtmOaqlOaZgumWkzp7MH0iLAoicm1CbG9ja2VkIjogIueLgOaFizrlt7Lmu78sezB9IOaBouW+qSIsCiJybUZyZWUiOiAi54uA5oWLOuWPr+S9v+eUqCIsCiJybVByb3QiOiAi6YCZ5piv54m55q6K5biz6JmfLOenu+mZpOW+jOS5n+acg+W+nueJueauiuW4s+iZn+WQjeWWruaLv+aOiSIsCiJybURvIjogIuaMieOAjOaYr+OAjeacgzoiLAoicm1EbzEiOiAi44O75Yiq5o6J6YCZ5Y+w6Zu76IWm5a2Y55qE6YCZ5YCL5biz6Jmf55m75YWlIiwKInJtRG8yIjogIuODu+W+nuiHquWLleWIh+aPm+OAgeeJueauiuW4s+iZn+OAgeW3sua7v+WQjeWWruS4reaLv+aOieWugyIsCiJybURvMyI6ICLjg7vmjqfliLblj7DlupXpg6jkuI3lho3poa/npLrlroMs5LmL5b6M5LiN6IO95YaN5YiH5o+b6YGO5Y67IiwKInJtS2VlcCI6ICLkuI3lj5flvbHpn786IiwKInJtS2VlcDEiOiAi44O755uu5YmN5L2/55So5Lit55qE5biz6JmfIHswfSDoiIfmiYDmnInplovokZfnmoToppbnqpciLAoicm1LZWVwMiI6ICLjg7tBbnRocm9waWMg56uv55qE55m75YWl5LuN5pyJ5pWIKOimgeWujOWFqOeZu+WHuuiri+WIsCBjbGF1ZGUuYWkg5biz6Jmf6Kit5a6aKSIsCiJybUJhY2siOiAi5LmL5b6M6KaB5YaN55SoOuaOp+WItuWPsOOAjCsg5biz6Jmf44CN6YeN5paw55m75YWl5Yyv5YWl44CC5oyJ44CM5ZCm44CNPSDku4Dpurzpg73kuI3li5XjgIIiCn0K'
$ZH = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($ZH64)) | ConvertFrom-Json
function Ask-User($title, $msg) {   # Yes / No box shown by butler-confirm.ps1 on the desktop; only a person can click it
  $ansF = [IO.Path]::GetTempFileName(); $b64 = { param($s) [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($s)) }
  Start-Process powershell -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', "`"$PSScriptRoot\butler-confirm.ps1`"", '-Out', "`"$ansF`"", '-Title64', (& $b64 $title), '-Text64', (& $b64 $msg)) -Wait
  $ans = ''; try { $ans = ([IO.File]::ReadAllText($ansF)).Trim(); [IO.File]::Delete($ansF) } catch {}
  $ans -eq 'Yes'
}
# a process whose command line names the dir (the -Login terminal runs with CLAUDE_CONFIG_DIR=<dir> on its command line)
function Dir-InUse($d) {
  $full = [IO.Path]::GetFullPath($d).TrimEnd('\')
  try { return @(Get-CimInstance Win32_Process -ErrorAction Stop | Where-Object { $_.ProcessId -ne $PID -and $_.CommandLine -and $_.CommandLine.IndexOf($full, [StringComparison]::OrdinalIgnoreCase) -ge 0 }).Count -gt 0 } catch { return $true }   # unknown = treat as busy
}
function Remove-LoginDir($d, $why) {
  $root = [IO.Path]::GetFullPath((Join-Path $VAULT '_login')).TrimEnd('\') + '\'; $full = [IO.Path]::GetFullPath($d)
  if (-not $full.StartsWith($root, [StringComparison]::OrdinalIgnoreCase) -or $full.Length -le $root.Length) { return "kept $(Split-Path $d -Leaf): not under _login" }
  $leaf = Split-Path $d -Leaf
  if (Dir-InUse $full) { return "kept ${leaf}: its login terminal is still open (close it; the next -Import cleans it)" }
  try { [IO.Directory]::Delete($full, $true); Note "login dir $leaf deleted ($why)"; return "cleaned ${leaf}: $why" } catch { return "kept ${leaf}: could not delete ($($_.Exception.Message))" }
}
function Add-Protected($label) {   # adding a name only restricts its use, so no confirm box
  $f = Join-Path $ACCDIR 'protected.cfg'; $lines = @(); if ([IO.File]::Exists($f)) { $lines = @([IO.File]::ReadAllLines($f, $U8)) }
  if (@($lines | ForEach-Object { ($_ -replace '#.*$', '').Trim() }) -contains $label) { return "protected: $label (already listed)" }
  Write-Atomic $f (((@($lines | Where-Object { $_ -ne '' }) + $label) -join "`r`n") + "`r`n"); Note "protect $label"; "protected: $label"
}
function Clean-StaleLogins {   # never finished (no .credentials.json) and untouched for $STALE_H hours
  $root = Join-Path $VAULT '_login'; if (-not [IO.Directory]::Exists($root)) { return }
  foreach ($d in [IO.Directory]::GetDirectories($root)) {
    if ([IO.File]::Exists((Join-Path $d '.credentials.json'))) { continue }
    $last = [IO.Directory]::GetLastWriteTime($d); foreach ($f in [IO.Directory]::GetFileSystemEntries($d)) { $t = [IO.File]::GetLastWriteTime($f); if ($t -gt $last) { $last = $t } }
    if (((Get-Date) - $last).TotalHours -ge $STALE_H) { Remove-LoginDir $d "unfinished login older than $STALE_H h" }
  }
}

if ($Save) { $id = Save-Active; "saved: $($id.label) ($($id.key))"; Note "save $($id.label)"; exit 0 }

if ($Login) {
  if ($Login -notmatch '^[A-Za-z0-9_-]{1,24}$') { throw 'name: letters, digits, _ or - only' }
  Clean-StaleLogins
  $d = Join-Path $VAULT "_login\$Login"; [void][IO.Directory]::CreateDirectory($d)
  $tag = ''; if ($Protect) { [IO.File]::WriteAllText((Join-Path $d '.butler-protect'), ''); $tag = ' [SPECIAL]' }   # read by -Import
  $cmd = "`$env:CLAUDE_CONFIG_DIR='$d'; `$Host.UI.RawUI.WindowTitle='Claude login: $Login$tag'; Write-Host 'Log in the account for slot [$Login], then type /exit: this window closes by itself.' -ForegroundColor Yellow; claude"
  Start-Process powershell -ArgumentList '-NoProfile', '-Command', $cmd -WorkingDirectory $d   # no -NoExit: the window (and its hold on the folder) ends with claude
  "opened a login window for [$Login]$tag; after logging in and /exit, run: butler-account.ps1 -Import"; exit 0
}

if ($SpecialLogin) {
  if ($SpecialLogin -notmatch '^[A-Za-z0-9_.-]{1,40}$') { throw 'name: letters, digits, _ . or - only' }
  $d = Join-Path $BUTLER.special_root $SpecialLogin; [void][IO.Directory]::CreateDirectory($d)
  $cmd = "`$env:CLAUDE_CONFIG_DIR='$d'; `$Host.UI.RawUI.WindowTitle='Claude special login: $SpecialLogin'; Write-Host 'Log in the PROTECTED account [$SpecialLogin] here (use /login if asked), then type /exit and close this window.' -ForegroundColor Yellow; claude"
  # wt tab with a locked title + red tab: claude rewrites a plain console title, so the window was hard to find
  $enc = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($cmd))
  if (Get-Command wt.exe -ErrorAction SilentlyContinue) {
    Start-Process wt.exe -ArgumentList @('new-tab', '--title', "`"SPECIAL LOGIN $SpecialLogin`"", '--suppressApplicationTitle', '--tabColor', '#d9363e', '--startingDirectory', "`"$d`"", 'powershell', '-NoProfile', '-NoExit', '-EncodedCommand', $enc)
  } else { Start-Process powershell -ArgumentList '-NoProfile', '-NoExit', '-EncodedCommand', $enc -WorkingDirectory $d }
  Note "special-login window opened for $SpecialLogin"
  "opened a login window for special account [$SpecialLogin] (config dir $d)"; exit 0
}

if ($Import) {
  $root = Join-Path $VAULT '_login'; $n = 0
  if ([IO.Directory]::Exists($root)) {
    foreach ($d in [IO.Directory]::GetDirectories($root)) {
      $c = Join-Path $d '.credentials.json'; if (-not [IO.File]::Exists($c)) { "skip $(Split-Path $d -Leaf): not logged in yet"; continue }
      $acc = $null; $wantProt = [IO.File]::Exists((Join-Path $d '.butler-protect'))   # chosen at -Login time for this login only
      foreach ($f in @((Join-Path $d '.claude.json')) + @([IO.Directory]::GetFiles($d, '*.json'))) { if ([IO.File]::Exists($f)) { $acc = Get-Obj (Read-Text $f) 'oauthAccount'; if ($acc) { break } } }
      $cred = Get-Obj (Read-Text $c) 'claudeAiOauth'
      if (-not $acc -or -not $cred) { "skip $(Split-Path $d -Leaf): login data incomplete"; continue }
      $id = Ident $acc; $slot = Join-Path $VAULT "$($id.key)\claudeAiOauth.json"
      if ([IO.File]::Exists($slot) -and [IO.File]::GetLastWriteTimeUtc($slot) -ge [IO.File]::GetLastWriteTimeUtc($c)) { "skip $(Split-Path $d -Leaf): slot $($id.label) is already newer"; if ($wantProt) { Add-Protected $id.label }; Remove-LoginDir $d "slot $($id.label) already had this login"; continue }
      $id = Save-Slot $acc $cred
      # delete the scratch login only after the slot reads back as this account (a failed save keeps it)
      $chk = Join-Path $VAULT "$($id.key)\oauthAccount.json"; $back = $null; if ([IO.File]::Exists($chk)) { $back = Ident (Read-Text $chk) }
      "imported: $($id.label) ($($id.key)) from $(Split-Path $d -Leaf)"; Note "import $($id.label)"; $n++
      if ($wantProt) { Add-Protected $id.label }
      if ($back -and $back.key -eq $id.key -and [IO.File]::Exists((Join-Path $VAULT "$($id.key)\claudeAiOauth.json"))) { Remove-LoginDir $d "imported as $($id.label)" } else { "kept $(Split-Path $d -Leaf): slot did not read back" }
    }
  }
  Clean-StaleLogins
  "$n imported"; exit 0
}

if ($Switch) {
  $slots = @(Slots); $t = @($slots | Where-Object { $_.label -eq $Switch -or $_.key -eq $Switch })
  if ($t.Count -ne 1) { throw "no saved account named '$Switch' (saved: $(($slots | ForEach-Object { $_.label }) -join ', '))" }
  $t = $t[0]; $cur = Active
  if ($cur -and $cur.key -eq $t.key) { "already on $($t.label)"; exit 0 }
  # protected accounts are used only with the user's own approval. No flag skips this: a Windows confirm box
  # has to be clicked by a person (agents must not post clicks). Listed in coordination\live\accounts\protected.cfg.
  $protF = Join-Path $ACCDIR 'protected.cfg'; $prot = @()
  if ([IO.File]::Exists($protF)) { $prot = @([IO.File]::ReadAllLines($protF, $U8) | ForEach-Object { ($_ -replace '#.*$', '').Trim() } | Where-Object { $_ }) }
  if ($prot -contains $t.label -or $prot -contains $t.key) {
    $msg = "Switch the Claude login of ALL windows to the protected account '$($t.label)'?`r`n`r`nThis account is marked special: it is used only when you approve it here."
    if (-not (Ask-User 'butler-account: protected account' $msg)) { Note "switch -> $($t.label) refused: protected account, user said No"; "not switched: $($t.label) is a protected account and the user did not approve"; exit 3 }
    Note "switch -> $($t.label) approved by user (protected account)"
  }
  # 1) keep copies of both live files  2) save the live login back (its token may have been refreshed since)  3) put the target in
  $bk = Join-Path $VAULT ("_backup\" + (Get-Date -Format 'yyyyMMdd-HHmmss')); [void][IO.Directory]::CreateDirectory($bk)
  [IO.File]::Copy($CRED, (Join-Path $bk '.credentials.json'), $true); [IO.File]::Copy($CONF, (Join-Path $bk '.claude.json'), $true)
  $old = @([IO.Directory]::GetDirectories((Join-Path $VAULT '_backup')) | Sort-Object -Descending | Select-Object -Skip 10)
  foreach ($o in $old) { try { [IO.Directory]::Delete($o, $true) } catch {} }
  if ($cur) { [void](Save-Active) }
  $newCred = Read-Text (Join-Path $t.dir 'claudeAiOauth.json'); $newAcc = Read-Text (Join-Path $t.dir 'oauthAccount.json')
  if (-not (Find-Obj ('"x":' + $newCred) 'x') -or -not (Ident $newAcc)) { throw "slot $($t.label) is damaged; live login left unchanged" }
  Write-Atomic $CRED (Set-Obj (Read-Text $CRED) 'claudeAiOauth' $newCred)
  $ok = $false
  for ($i = 0; $i -lt 4 -and -not $ok; $i++) {
    Write-Atomic $CONF (Set-Obj (Read-Text $CONF) 'oauthAccount' $newAcc)
    Start-Sleep -Milliseconds 1500
    $now = Active; $ok = ($now -and $now.key -eq $t.key)   # a running window may write its own copy back; re-apply if so
  }
  $from = $(if ($cur) { $cur.label } else { '?' })
  Note "switch $from -> $($t.label) ok=$ok"
  if ($ok) { "switched: $from -> $($t.label)" } else { "credentials switched to $($t.label), but .claude.json keeps reverting (a running window rewrites it)"; exit 2 }
  exit 0
}

if ($Remove) {
  $slots = @(Slots); $t = @($slots | Where-Object { $_.label -eq $Remove -or $_.key -eq $Remove })
  if ($t.Count -ne 1) { throw "no saved account named '$Remove' (saved: $(($slots | ForEach-Object { $_.label }) -join ', '))" }
  $t = $t[0]
  $cur = Active; if ($cur -and $cur.key -eq $t.key) { Note "remove $($t.label) refused: it is the active login"; "not removed: $($t.label) is the active login; switch to another account first"; exit 4 }
  # Chinese, with the account's facts and what Yes does / does not touch
  $isProt = $false; $pf = Join-Path $ACCDIR 'protected.cfg'
  if ([IO.File]::Exists($pf)) { $pl = @([IO.File]::ReadAllLines($pf, $U8) | ForEach-Object { ($_ -replace '#.*$', '').Trim() }); $isProt = ($pl -contains $t.label -or $pl -contains $t.key) }
  $until = $null; $bf = Join-Path $ACCDIR 'blocked.cfg'
  if ([IO.File]::Exists($bf)) { foreach ($l in [IO.File]::ReadAllLines($bf, $U8)) { $i = $l.IndexOf('='); if ($i -gt 0 -and $l.Substring(0, $i).Trim() -in @($t.key, $t.label)) { $e = $l.Substring($i + 1).Trim() -as [long]; if ($e -and $e -gt [DateTimeOffset]::Now.ToUnixTimeSeconds()) { $until = [DateTimeOffset]::FromUnixTimeSeconds($e).ToLocalTime().ToString('MM-dd HH:mm') } } } }
  $curL = $(if ($cur) { $cur.label } else { '?' })
  $msgL = @(($ZH.rmHead -f $t.label), '', ($ZH.rmAcct -f $t.label, $t.key), ($ZH.rmSaved -f $t.saved.ToString('MM-dd HH:mm')), $(if ($until) { $ZH.rmBlocked -f $until } else { $ZH.rmFree }))
  if ($isProt) { $msgL += $ZH.rmProt }
  $msgL += @('', $ZH.rmDo, $ZH.rmDo1, $ZH.rmDo2, $ZH.rmDo3, '', $ZH.rmKeep, ($ZH.rmKeep1 -f $curL), $ZH.rmKeep2, '', $ZH.rmBack)
  if (-not (Ask-User ($ZH.rmTitle -f $t.label) ($msgL -join "`r`n"))) { Note "remove $($t.label) cancelled: user said No"; "not removed: the user did not confirm"; exit 3 }
  $cur = Active; if ($cur -and $cur.key -eq $t.key) { Note "remove $($t.label) refused: it became the active login"; "not removed: $($t.label) became the active login"; exit 4 }
  $vroot = [IO.Path]::GetFullPath($VAULT).TrimEnd('\') + '\'; $full = [IO.Path]::GetFullPath($t.dir)
  if (-not $full.StartsWith($vroot, [StringComparison]::OrdinalIgnoreCase) -or (Split-Path $full -Leaf) -ne $t.key) { throw "slot path $full does not look like a slot; nothing removed" }
  [IO.Directory]::Delete($full, $true)
  $names = @($t.label, $t.key); $done = @('slot')
  $f = Join-Path $ACCDIR 'auto.cfg'   # exclude= / last= are comma lists of labels or keys
  if ([IO.File]::Exists($f)) {
    $old = [IO.File]::ReadAllLines($f, $U8); $new = @()
    foreach ($l in $old) {
      if ($l -match '^\s*(exclude|last)\s*=(.*)$') { $k = $Matches[1]; $v = @($Matches[2].Split(',') | ForEach-Object { $_.Trim() } | Where-Object { $_ -and $names -notcontains $_ }); if ($v.Count) { $new += "$k=$($v -join ',')" } }
      else { $new += $l }
    }
    if (($new -join "`n") -ne ($old -join "`n")) { Write-Atomic $f (($new -join "`r`n") + "`r`n"); $done += 'auto.cfg' }
  }
  foreach ($n in 'protected.cfg', 'blocked.cfg') {   # protected: one name per line (comments kept); blocked: key=epoch
    $f = Join-Path $ACCDIR $n; if (-not [IO.File]::Exists($f)) { continue }
    $old = [IO.File]::ReadAllLines($f, $U8)
    $new = @($old | Where-Object { $v = ($_ -replace '#.*$', '').Trim(); $i = $v.IndexOf('='); if ($i -gt 0) { $v = $v.Substring(0, $i).Trim() }; -not ($v -and $names -contains $v) })
    if ($new.Count -ne $old.Count) { Write-Atomic $f $(if ($new.Count) { ($new -join "`r`n") + "`r`n" } else { '' }); $done += $n }
  }
  $snap = Join-Path $ACCDIR "claude-$($t.key).json"; if ([IO.File]::Exists($snap)) { [IO.File]::Delete($snap); $done += 'usage snapshot' }
  Note "remove $($t.label) ($($t.key)) [$($done -join ', ')]"
  "removed: $($t.label) ($($t.key)); cleaned: $($done -join ', ')"
  'note: the Anthropic login is still valid; to sign it out completely use the account settings on claude.ai'
  exit 0
}

# default: -List
$cur = Active; $slots = @(Slots)
if ($cur) { "active: $($cur.label) ($($cur.key))" } else { 'active: none' }
if (-not $slots.Count) { 'no saved accounts yet (run -Save)' }
foreach ($s in ($slots | Sort-Object label)) { '{0} {1,-16} {2}  saved {3:MM-dd HH:mm}' -f $(if ($cur -and $cur.key -eq $s.key) { '*' } else { ' ' }), $s.label, $s.key, $s.saved }
