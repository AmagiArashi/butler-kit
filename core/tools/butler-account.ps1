# butler-account.ps1 - keep several Claude logins on this machine and swap the active one in place,
# so running windows continue on another account when the 5h / 7d limit is near. ASCII-only on purpose (PS 5.1, no BOM).
#   -List                 show saved accounts and which one is active
#   -Save                 save the active login into its slot (do this once per account, and it is done before every switch)
# Login <name> open a NEW terminal with a scratch config dir so the user can log in another account once
#   -Import               pick up finished -Login dirs and save them as slots
#   -Switch <label|key>   save the active login back to its slot, then put the target login in place
#   -ApproveMoves         pre-write .claude.json approvedAccountMoves for every pair of non-protected slots (also run by
#                         -Switch and -Sync), so windows do not stop at "This session belongs to another account"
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
# 12-01 fix (a switch put back an expired login, every window had to log in again in the browser):
#   * Whose login sits in .credentials.json is recorded in coordination\live\accounts\live-owner.cfg (key / label / at / how) by
#     -Switch and -Sync. The oauthAccount in .claude.json is NOT trusted for that: running windows write their own remembered
#     copy back (it named another account for hours while a different login was in use; no /login, no switch). The owner changes
#     only on a switch, or when a /login typed in a window is found in the transcripts (then the window's account is adopted).
#   * -Sync (run by the console every 5 min): puts the owner's oauthAccount back into .claude.json when a window reverted it,
#     and saves the live login into the OWNER's slot whenever it changed (windows refresh it; a slot only saved when switching
#     away went stale and its refresh token was dead by the time it was put back).
#   * -Switch checks the login it put in place with one tiny request (claude -p, haiku, no hooks, no tools, no session file).
#     "not logged in / expired" => the files saved just before are put back, the account is listed in relogin.cfg (the console stops
#     picking it, -Switch refuses it with exit 6 until it is imported again) and the exit code is 5. A usage-limit answer counts
#     as a working login; an answer that cannot be read is logged as check=unknown and the switch stands.
#   * account-alert.txt (epoch|text): something the user must see (the shared login became a protected account without the
#     switch.log line "approved by user"; a switch failed the check). The console shows it in red once per change.
#   * -Switch / -Sync / -Save take ~\.claude-accounts\_lock so only one of them touches the live login at a time.
#     -Switch does not go ahead without the lock: exit 8 (a running -Sync could otherwise save the new login into the old slot).
#   BUTLER_ACCT_PROBE=ok|auth|limit|skip overrides the check (fake-data tests only).
# -Import leaves a login alone while its terminal is still open ("wait <dir>: login terminal still open"): the open terminal keeps
#   refreshing the same token, so the copy saved in the slot would stop working later. Login dirs are taken oldest-first so the
#   newest login of an account ends up in its slot. -Import -Dir <name> looks at that one login dir only (console relogin flow).
# Claude Code asks in every open window before a session goes on under another account. For the regular accounts this script writes the
#   approvals (approvedAccountMoves in .claude.json) beforehand, so a switch does not stop the windows. Protected accounts are never
#   written; their question stays with the user. Off: approve_moves=off in personal\butler.cfg.
#   * approvals cover every regular account x every organization seen for a regular account (Move-Ids), and are completed again right
#     after the login check of a switch, when the organization the login really has is known.
#   * oauthAccount of the live account: the copy with the newer profileFetchedAt wins (Best-Acc). A window that writes ANOTHER account
#     back is still undone; a window that writes the SAME account's old organization back does not reach the slot.
#   * -Switch and -Sync check every open window's own session-owner against the live login (Check-Windows): gaps and windows that
#     were stopped by the account question are logged and shown as an alert.
#   * accounts\orgs.cfg (key=organizationUuid) = the organization of each saved login.
param([switch]$List, [switch]$Save, [string]$Login, [switch]$Import, [string]$Switch, [string]$SpecialLogin, [string]$Remove, [switch]$Protect, [switch]$Sync, [string]$Dir, [switch]$ApproveMoves)
$ErrorActionPreference = 'Stop'
trap { "error: $($_.Exception.Message)"; exit 1 }
$U8 = New-Object System.Text.UTF8Encoding($false)
$HOMEDIR = $env:USERPROFILE
$PM = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent; . "$PSScriptRoot\butler-config.ps1"   # config folder, account slots
$CRED = $BUTLER.claude_cred
$CONF = $BUTLER.claude_json
$CREDF = $CRED; $CONFF = $CONF   # names no local variable shadows ($cred / $conf below hide $CRED / $CONF: PowerShell ignores case)
$MOVESON = ([string]$BUTLER.approve_moves -ne 'off')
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
    # [NullString]::Value, not $null: PowerShell passes $null to a string parameter as "", Replace then threw "path is not of a legal form"
    # on every try and each write fell back to Copy after 1.6 s (12-01 fix: a switch with its login check writes several files)
    try { if ([IO.File]::Exists($p)) { [IO.File]::Replace($tmp, $p, [NullString]::Value) } else { [IO.File]::Move($tmp, $p) }; return } catch { Start-Sleep -Milliseconds 200 }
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
function Save-Active {   # 12-01 fix: saves into the OWNER's slot (Live-Owner), not the account .claude.json happens to name
  param($lo = $(Live-Owner))
  if (-not $lo.id) { throw 'no active Claude login found (oauthAccount missing)' }
  $cred = Get-Obj (Read-Text $CRED) 'claudeAiOauth'; if (-not $cred) { throw 'no active Claude login found (claudeAiOauth missing)' }
  $acc = Best-Acc $lo.id.key $(if ($lo.conf) { $lo.conf.acc }) $cred   # not always the slot copy: that one can be out of date
  if (-not $acc) { throw "owner $($lo.id.label) has no slot and .claude.json names another account; nothing saved" }
  Save-Slot $acc $cred
}
function Take-Lock($tries) {   # one butler-account at a time touches the live login (switch / sync / save); released when the process ends
  for ($i = 0; $i -lt $tries; $i++) { try { return [IO.File]::Open((Join-Path $VAULT '_lock'), [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None) } catch { Start-Sleep -Milliseconds 200 } }
  $null
}
function Note($s) { [IO.File]::AppendAllText($LOG, ("{0} {1}`r`n" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $s), $U8) }
# ---- 12-01 fix: owner of the live login, re-login list, alerts, login check (see header) ----
$OWNERF = Join-Path $ACCDIR 'live-owner.cfg'; $RELOGF = Join-Path $ACCDIR 'relogin.cfg'; $ALERTF = Join-Path $ACCDIR 'account-alert.txt'
function Now-Epoch { [DateTimeOffset]::Now.ToUnixTimeSeconds() }
function Read-Kv($p) { $h = @{}; if ([IO.File]::Exists($p)) { foreach ($l in [IO.File]::ReadAllLines($p, $U8)) { $i = $l.IndexOf('='); if ($i -gt 0) { $h[$l.Substring(0, $i).Trim()] = $l.Substring($i + 1).Trim() } } }; $h }
function Read-Owner { $h = Read-Kv $OWNERF; if (-not $h.key) { return $null }; @{ key = $h.key; label = $(if ($h.label) { $h.label } else { $h.key }); at = [long]($h.at -as [long]); how = $h.how } }
function Write-Owner($id, $how) { Write-Atomic $OWNERF ("key=$($id.key)`r`nlabel=$($id.label)`r`nat=$(Now-Epoch)`r`nhow=$how`r`n") }
function Slot-Acc($key) { $p = Join-Path (Join-Path $VAULT $key) 'oauthAccount.json'; if ([IO.File]::Exists($p)) { Read-Text $p } else { $null } }
function Protected-List { $f = Join-Path $ACCDIR 'protected.cfg'; if (-not [IO.File]::Exists($f)) { return @() }; @([IO.File]::ReadAllLines($f, $U8) | ForEach-Object { ($_ -replace '#.*$', '').Trim() } | Where-Object { $_ }) }
function Is-Protected($id) { $p = Protected-List; ($p -contains $id.label -or $p -contains $id.key) }
# After the shared login changes, a running window asks "This session belongs to another account"
#   and waits for a person. Its "Continue, and don't ask again for A -> B" answer is stored in .claude.json approvedAccountMoves
#   as "login:<accountUuid>:<organizationUuid>>login:<accountUuid>:<organizationUuid>": true, once per DIRECTED pair. Pre-write
#   every pair of the non-protected slots so an automatic switch never stops there. Protected accounts are left out (they stay a
#   question for the user). Only uuids are used, no token. approve_moves=off in butler.cfg: nothing is written. Returns the number of pairs added (0 = nothing written).
# only the two uuids and the fetch time are ever taken out of these objects; nothing else of a credential object is used
function Get-Field($obj, $name) { [regex]::Match("$obj", '"' + $name + '"\s*:\s*"([^"]+)"').Groups[1].Value }
function Get-Fetched($accObj) { [long]([regex]::Match("$accObj", '"profileFetchedAt"\s*:\s*(\d+)').Groups[1].Value -as [long]) }
function Cred-Org($credObj, $key) { if ((Get-Field $credObj 'accountUuid').StartsWith($key)) { Get-Field $credObj 'organizationUuid' } else { '' } }   # '' = older login files without the ids
# the oauthAccount to keep for account $key: its slot copy or the one in .claude.json, if that one names the same account.
# Newer profileFetchedAt wins (Claude Code stamps it when it asks the server); a tie goes to the copy whose organization is the login's own.
function Best-Acc($key, $confAcc, $credObj) {
  $sa = Slot-Acc $key; $ci = $(if ($confAcc) { Ident $confAcc }); if (-not $ci -or $ci.key -ne $key) { return $sa }
  if (-not $sa) { return $confAcc }
  $ft = (Get-Fetched $confAcc) - (Get-Fetched $sa); if ($ft -gt 0) { return $confAcc }; if ($ft -lt 0) { return $sa }
  $co = Cred-Org $credObj $key; if ($co -and (Get-Field $confAcc 'organizationUuid') -eq $co) { return $confAcc }
  $sa
}
function Slot-Cred($key) { $p = Join-Path (Join-Path $VAULT $key) 'claudeAiOauth.json'; if ([IO.File]::Exists($p)) { Read-Text $p } else { $null } }
function Read-Tail($p, $max) {
  $fs = [IO.File]::Open($p, [IO.FileMode]::Open, [IO.FileAccess]::Read, ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
  try { $take = [int][math]::Min($fs.Length, $max); $buf = New-Object byte[] $take; [void]$fs.Seek(-$take, [IO.SeekOrigin]::End); $n = $fs.Read($buf, 0, $take); $U8.GetString($buf, 0, $n) } finally { $fs.Dispose() }
}
# epoch of the last request Claude Code refused with "This session belongs to another account, so nothing was sent" (0 = none)
function Last-Refused($txt) {
  $r = 0
  foreach ($m in [regex]::Matches($txt, '(?m)^[^\r\n]*"apiError"\s*:\s*"stored_login_refused"[^\r\n]*')) { $ts = Get-Field $m.Value 'timestamp'; if ($ts) { $r = [math]::Max($r, [DateTimeOffset]::Parse($ts).ToUnixTimeSeconds()) } }
  $r
}
# open windows of the shared login: @{ name; sid; uuid; org; asked } - uuid / org = the last session-owner line of the transcript (the account
# the session belongs to), asked = epoch of the last "belongs to another account, nothing was sent" refusal in its tail (0 = none)
function Open-Windows {
  $dir = $BUTLER.claude_sessions; $root = Join-Path $BUTLER.claude_config_dir 'projects'; $out = @()
  if (-not [IO.Directory]::Exists($dir) -or -not [IO.Directory]::Exists($root)) { return $out }
  $pdirs = [IO.Directory]::GetDirectories($root)
  foreach ($f in [IO.Directory]::GetFiles($dir, '*.json')) {
    try {
      $st = Read-Text $f; $sid = Get-Field $st 'sessionId'; $wp = [regex]::Match($st, '"pid"\s*:\s*(\d+)').Groups[1].Value -as [int]
      if (-not $sid -or -not $wp -or -not (Get-Process -Id $wp -ErrorAction SilentlyContinue)) { continue }
      $tf = $null; foreach ($pd in $pdirs) { $c1 = Join-Path $pd "$sid.jsonl"; if ([IO.File]::Exists($c1)) { $tf = $c1; break } }
      if (-not $tf) { continue }
      $fs = [IO.File]::Open($tf, [IO.FileMode]::Open, [IO.FileAccess]::Read, ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
      try {
        $take = [int][math]::Min($fs.Length, 3000000); $buf = New-Object byte[] $take
        [void]$fs.Seek(-$take, [IO.SeekOrigin]::End); $n = $fs.Read($buf, 0, $take); $txt = $U8.GetString($buf, 0, $n)
        $own = @([regex]::Matches($txt, '(?m)^\{"type":"session-owner"[^\r\n]*'))
        if (-not $own.Count) { [void]$fs.Seek(0, [IO.SeekOrigin]::Begin); $n = $fs.Read($buf, 0, [math]::Min($take, 200KB)); $own = @([regex]::Matches($U8.GetString($buf, 0, $n), '(?m)^\{"type":"session-owner"[^\r\n]*')) }
      } finally { $fs.Dispose() }
      if (-not $own.Count) { continue }
      $ol = $own[$own.Count - 1].Value
      $asked = Last-Refused $txt
      # sub-agents are refused in their own files (the window's main file can have no refusal line while the question is on screen)
      $sd = Join-Path (Join-Path (Split-Path $tf) $sid) 'subagents'; $ow = Read-Owner; $t0 = [DateTimeOffset]::FromUnixTimeSeconds($(if ($ow) { $ow.at - 10 } else { Now-Epoch })).UtcDateTime
      if ([IO.Directory]::Exists($sd)) { foreach ($sf in [IO.Directory]::GetFiles($sd, '*.jsonl')) { if ([IO.File]::GetLastWriteTimeUtc($sf) -ge $t0) { $asked = [math]::Max($asked, (Last-Refused (Read-Tail $sf 1000000))) } } }
      $nm = Get-Field $st 'name'; $out += @{ name = $(if ($nm) { $nm } else { $sid.Substring(0, 8) }); sid = $sid; uuid = (Get-Field $ol 'accountUuid'); org = (Get-Field $ol 'organizationUuid'); asked = $asked }
    } catch {}
  }
  $out
}
# uuids of the live login: the account plus every organization its two files give (normally one)
function Live-Ids {
  $lc = Get-Obj (Read-Text $CREDF) 'claudeAiOauth'; $la = Get-Obj (Read-Text $CONFF) 'oauthAccount'; $ow = Read-Owner
  $k = $(if ($ow) { $ow.key } elseif ($la) { (Ident $la).key } else { return $null }); $orgs = @(); $u = ''
  foreach ($x in @($lc, $la)) { $xu = Get-Field $x 'accountUuid'; if ($xu -and $xu.StartsWith($k)) { $u = $xu; $xo = Get-Field $x 'organizationUuid'; if ($xo -and $orgs -notcontains $xo) { $orgs += $xo } } }
  @{ key = $k; uuid = $u; orgs = $orgs }
}
# "login:<account>:<organization>" of every regular (non-protected) slot x every organization known for a regular account: slot files,
# the live login, owners of open windows ($wins), and what approvedAccountMoves already names (= history). An account that is moved
# between known organizations is therefore covered before the move is seen. Organizations of protected accounts are never spread.
function Move-Ids($wins) {
  $reg = @{}; $own = @{}; $prot = @{}
  $see = { param($obj) $xu = Get-Field $obj 'accountUuid'; $xo = Get-Field $obj 'organizationUuid'; if ($xu -and $xo -and $own.ContainsKey($xu)) { $own[$xu][$xo] = 1 } }
  foreach ($s in @(Slots)) {
    $a = Slot-Acc $s.key; $c1 = Slot-Cred $s.key; $u = Get-Field $a 'accountUuid'; if (-not $u) { continue }
    if (Is-Protected $s) { foreach ($x in @($a, $c1)) { $xo = Get-Field $x 'organizationUuid'; if ($xo) { $prot[$xo] = 1 } }; continue }
    $own[$u] = @{}; & $see $a; & $see $c1
  }
  $ct = Read-Text $CONFF; & $see (Get-Obj $ct 'oauthAccount'); & $see (Get-Obj (Read-Text $CREDF) 'claudeAiOauth')
  foreach ($w in @($wins)) { if ($w -and $w.org -and $own.ContainsKey($w.uuid)) { $own[$w.uuid][$w.org] = 1 } }
  foreach ($m in [regex]::Matches("$(Get-Obj $ct 'approvedAccountMoves')", 'login:([^:>"]+):([^:>"]+)')) { $xu = $m.Groups[1].Value; if ($own.ContainsKey($xu)) { $own[$xu][$m.Groups[2].Value] = 1 } }
  foreach ($u in $own.Keys) { foreach ($o in $own[$u].Keys) { if (-not $prot.ContainsKey($o)) { $reg[$o] = 1 } } }
  foreach ($u in ($own.Keys | Sort-Object)) { foreach ($o in (@($own[$u].Keys) + @($reg.Keys) | Sort-Object -Unique)) { "login:${u}:$o" } }
}
function Approve-Moves($wins) {
  if (-not $MOVESON) { return 0 }
  $ids = @(Move-Ids $wins); if ($ids.Count -lt 2) { return 0 }
  for ($try = 0; $try -lt 5; $try++) {   # windows write this file too: start over when it changed while the new text was being made
  $text = Read-Text $CONFF; $was = $text; $f = Find-Obj $text 'approvedAccountMoves'
  $body = $(if ($f) { $text.Substring($f.s, $f.n) } else { '{}' })
  $have = New-Object 'Collections.Generic.HashSet[string]'; foreach ($m in [regex]::Matches($body, '"(login:[^"]+)"\s*:')) { [void]$have.Add($m.Groups[1].Value) }
  $add = @(foreach ($x in $ids) { foreach ($y in $ids) { if ($x -ne $y -and -not $have.Contains("$x>$y")) { "$x>$y" } } })
  if (-not $add.Count) { return 0 }
  $lines = ($add | ForEach-Object { '    "' + $_ + '": true' }) -join ",`n"
  $inner = $body.Substring(1, $body.Length - 2).TrimEnd()
  $nb = $(if ($inner.Trim()) { "{$inner,`n$lines`n  }" } else { "{`n$lines`n  }" })
  [void]($nb | ConvertFrom-Json)   # throws on a malformed object, before anything is written (the whole file cannot be checked this way: it holds keys that differ only in case)
  if ($f) { $text = $text.Substring(0, $f.s) + $nb + $text.Substring($f.s + $f.n) }
  else {
    $i = $text.IndexOf('{'); if ($i -lt 0) { throw '.claude.json has no JSON object' }
    $text = $text.Substring(0, $i + 1) + "`n  `"approvedAccountMoves`": $nb," + $text.Substring($i + 1)
  }
  if ($try -lt 4 -and (Read-Text $CONFF) -cne $was) { continue }
  Write-Atomic $CONFF $text; break
  }
  Note "approve-moves: added $($add.Count) account pair(s) to .claude.json approvedAccountMoves"
  $add.Count
}
# Would any open window be asked now? Reads .claude.json back (a running window may have written its own copy over ours). Returns text
# lines; each finding is logged and alerted once. Protected accounts are skipped on both sides: that question is meant to appear.
function Check-Windows($wins) {
  if (-not $MOVESON) { return }   # the question is expected then
  $live = Live-Ids; if (-not $live -or -not $live.uuid -or -not $live.orgs.Count) { return }
  $regular = @(Slots | Where-Object { -not (Is-Protected $_) } | ForEach-Object { $_.key }); if ($regular -notcontains $live.key) { return }
  $prot = @(Slots | Where-Object { Is-Protected $_ } | ForEach-Object { $_.key })
  $mv = "$(Get-Obj (Read-Text $CONFF) 'approvedAccountMoves')"; $ow = Read-Owner; $since = $(if ($ow) { $ow.at - 10 } else { 0 })   # -10: the credentials are swapped just before the owner is recorded
  $nf = Join-Path $ACCDIR 'moves-seen.note'; $seen = Read-Kv $nf; $keep = @{}; $bad = @(); $msgs = @()
  if ($ow) { foreach ($sk in $seen.Keys) { if ($sk -like "asked-*-$($ow.at)") { $keep[$sk] = 1 } } }   # once per window and switch: the refusal line may scroll out of the part that is read
  foreach ($w in @($wins)) {
    if (-not $w -or -not $w.uuid -or $prot -contains $w.uuid.Substring(0, [math]::Min(8, $w.uuid.Length))) { continue }
    foreach ($o in $live.orgs) {
      if ($w.uuid -eq $live.uuid -and $w.org -eq $o) { continue }
      if ($mv.Contains("`"login:$($w.uuid):$($w.org)>login:$($live.uuid):$o`"")) { continue }
      $id = "gap-$($w.sid)-$($live.key)-$o"; $keep[$id] = 1; $msgs += "$($w.name) has no approval for the live login"
      if (-not $seen.ContainsKey($id)) { $bad += "$($w.name): no approval for $($w.uuid.Substring(0, 8))@$($w.org) -> $($live.key)@$o" }
    }
    if ($w.asked -and $since -and $w.asked -ge $since) {
      $id = "asked-$($w.sid)-$($ow.at)"; $keep[$id] = 1
      if (-not $seen.ContainsKey($id)) { $bad += "$($w.name) was stopped by the account question at $([DateTimeOffset]::FromUnixTimeSeconds($w.asked).ToLocalTime().ToString('MM-dd HH:mm:ss'))"; $msgs += "$($w.name) was asked" }
    }
  }
  if ($bad.Count) { Alert "account question in open windows: $($bad -join '; ')" }
  if ((@($keep.Keys | Sort-Object) -join ',') -ne (@($seen.Keys | Sort-Object) -join ',')) { Write-Atomic $nf ((@($keep.Keys | Sort-Object | ForEach-Object { "$_=1" }) -join "`r`n") + "`r`n") }
  $msgs
}
# accounts\orgs.cfg: key=organizationUuid of every saved login. The login's own ids first (that is what requests run as), else its oauthAccount
function Write-Orgs {
  $l = @(foreach ($s in @(Slots | Sort-Object key)) { $o = Cred-Org (Slot-Cred $s.key) $s.key; if (-not $o) { $o = Get-Field (Slot-Acc $s.key) 'organizationUuid' }; if ($o) { "$($s.key)=$o" } })
  $p = Join-Path $ACCDIR 'orgs.cfg'; $new = ($l -join "`r`n") + "`r`n"; if (-not [IO.File]::Exists($p) -or (Read-Text $p) -ne $new) { Write-Atomic $p $new }
}
# keep the live account's slot copy of oauthAccount current. Returns a text when its organization changed
function Save-LiveAcc($key, $label) {
  $old = Slot-Acc $key; $acc = Best-Acc $key (Get-Obj (Read-Text $CONFF) 'oauthAccount') (Get-Obj (Read-Text $CREDF) 'claudeAiOauth')
  if (-not $old -or -not $acc -or $old -eq $acc) { return }
  Write-Atomic (Join-Path (Join-Path $VAULT $key) 'oauthAccount.json') $acc
  $oo = Get-Field $old 'organizationUuid'; $no = Get-Field $acc 'organizationUuid'
  if ($oo -ne $no) { Note "organization of $label changed: $oo -> $no"; "organization of $label updated" }
}
# all of it, in order; every step on its own so one failure never stops a switch or a sync
function Settle-Moves($key, $label) {
  try { Save-LiveAcc $key $label } catch { "save-acc failed: $($_.Exception.Message)" }
  $wins = @(); try { $wins = @(Open-Windows) } catch {}
  try { $n = Approve-Moves $wins; if ($n) { "$n account pair(s) pre-approved" } } catch { Note "approve-moves failed: $($_.Exception.Message)"; "approve-moves failed: $($_.Exception.Message)" }
  try { Check-Windows $wins } catch { "check-windows failed: $($_.Exception.Message)" }
  try { Write-Orgs } catch { "write-orgs failed: $($_.Exception.Message)" }
}
function Alert($text) { Write-Atomic $ALERTF ("$(Now-Epoch)|$text"); Note "ALERT $text" }
function Set-Relogin($key, $on) {
  $h = Read-Kv $RELOGF; if ($on) { $h[$key] = "$(Now-Epoch)" } elseif ($h.ContainsKey($key)) { $h.Remove($key) } else { return }
  Write-Atomic $RELOGF $(if ($h.Count) { (($h.Keys | ForEach-Object { "$_=$($h[$_])" }) -join "`r`n") + "`r`n" } else { '' })
}
# the protected account reached the shared login: fine only if switch.log has the user's approval for it after $since
function Approved-Since($label, $since) {
  try { foreach ($l in [IO.File]::ReadAllLines($LOG, $U8)) { if ($l -match '^(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d) switch -> (.+) approved by user' -and $Matches[2].Trim() -eq $label) { $e = [DateTimeOffset]::new([datetime]::ParseExact($Matches[1], 'yyyy-MM-dd HH:mm:ss', [Globalization.CultureInfo]::InvariantCulture)).ToUnixTimeSeconds(); if ($e -ge $since - 60) { return $true } } } } catch {}
  $false
}
# a /login typed in a window of this config folder since $since: transcripts record it as a local_command line
function UserLogin-Since($since) {
  $root = Join-Path $BUTLER.claude_config_dir 'projects'; if (-not [IO.Directory]::Exists($root)) { return $null }
  $t0 = [DateTimeOffset]::FromUnixTimeSeconds($since).UtcDateTime; $best = $null
  foreach ($f in [IO.Directory]::GetFiles($root, '*.jsonl', [IO.SearchOption]::AllDirectories)) {
    try {
      if ([IO.File]::GetLastWriteTimeUtc($f) -lt $t0) { continue }
      $fs = [IO.File]::Open($f, [IO.FileMode]::Open, [IO.FileAccess]::Read, ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
      try { $take = [math]::Min($fs.Length, 3000000); [void]$fs.Seek(-$take, [IO.SeekOrigin]::End); $buf = New-Object byte[] $take; $n = $fs.Read($buf, 0, $take); $txt = $U8.GetString($buf, 0, $n) } finally { $fs.Dispose() }
      foreach ($line in $txt.Split("`n")) {
        if ($line.IndexOf('"local_command"') -lt 0 -or $line.IndexOf('<command-name>/login</command-name>') -lt 0) { continue }
        $ts = [regex]::Match($line, '"timestamp"\s*:\s*"([^"]+)"').Groups[1].Value; if (-not $ts) { continue }
        $e = [DateTimeOffset]::Parse($ts).ToUnixTimeSeconds(); if ($e -ge $since -and (-not $best -or $e -gt $best)) { $best = $e }
      }
    } catch {}
  }
  $best
}
# who the live login belongs to: the recorded owner, unless a /login typed after it says otherwise (then the account the window
# wrote into .claude.json is the one it logged in). Returns @{ id; conf; how } - id = $null when nothing is known at all.
function Live-Owner {
  $conf = Active; $own = Read-Owner
  if (-not $own) { if ($conf) { return @{ id = $conf; conf = $conf; how = 'init' } }; return @{ id = $null; conf = $null; how = 'none' } }
  $oid = @{ key = $own.key; label = $own.label; at = $own.at }
  if (-not $conf -or $conf.key -eq $own.key) { return @{ id = $oid; conf = $conf; how = 'owner' } }
  $lg = UserLogin-Since $own.at
  if ($lg) { return @{ id = $conf; conf = $conf; how = 'user-login'; at = $lg } }
  @{ id = $oid; conf = $conf; how = 'conf-reverted' }
}
# one tiny request on the login now in place. ok | limit (refused for usage = login works) | auth (must log in again) | unknown
$script:ProbeReset = ''   # (review #3/#4): the reset text the check was refused with, passed on to the console ("check-reset:")
function Test-Login {
  $ov = "$env:BUTLER_ACCT_PROBE"; if ($ov) { $pp = $ov.Split('|'); if ($pp.Count -gt 1) { $script:ProbeReset = $pp[1] }; return $pp[0] }
  $exe = Find-ClaudeExe; if (-not $exe -or -not [IO.File]::Exists($exe)) { return 'unknown' }
  $wd = Join-Path $env:TEMP 'butler-account-probe'; [void][IO.Directory]::CreateDirectory($wd)
  $cargs = '-p "Reply with the single word: ok" --restricted --strict-mcp-config --no-session-persistence --model haiku --max-turns 1'
  $psi = New-Object Diagnostics.ProcessStartInfo; $psi.WorkingDirectory = $wd
  if ($exe -like '*.cmd') { $psi.FileName = $env:ComSpec; $psi.Arguments = "/d /s /c `"`"$exe`" $cargs`"" } else { $psi.FileName = $exe; $psi.Arguments = $cargs }
  $psi.UseShellExecute = $false; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.CreateNoWindow = $true
  # always the shared login of THIS install's config folder, whatever the caller runs under
  if ($BUTLER.claude_default) { [void]$psi.EnvironmentVariables.Remove('CLAUDE_CONFIG_DIR') } else { $psi.EnvironmentVariables['CLAUDE_CONFIG_DIR'] = $BUTLER.claude_config_dir }
  try {
    $p = [Diagnostics.Process]::Start($psi); $so = $p.StandardOutput.ReadToEndAsync(); $se = $p.StandardError.ReadToEndAsync()
    if (-not $p.WaitForExit(90000)) { try { $p.Kill() } catch {}; return 'unknown' }
    $txt = "$($so.Result)`n$($se.Result)"
  } catch { return 'unknown' }
  if ($txt -match '(?i)usage limit|hit your .*limit|rate limit|limit reached|resets? (at|in)|spend(ing)? limit|out of (extra )?usage') { return 'limit' }
    $rm = [regex]::Match($txt, '(?i)(resets?|continue automatically at|at)\s+[^\r\n()]{1,40}'); if ($rm.Success) { $script:ProbeReset = $rm.Value.Trim() }
  if ($txt -match '(?i)not logged in|/login|log ?in again|authenticat|unauthori[sz]ed|\b401\b|\b403\b|oauth|token.*(expired|revoked|invalid)|invalid.*(token|credential|grant)') { return 'auth' }
  if ($p.ExitCode -eq 0) { return 'ok' }
  'unknown'
}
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

if ($ApproveMoves) { $lk = Take-Lock 50; if (-not $lk) { 'approve-moves: busy (a switch is running)'; exit 8 }; if (-not $MOVESON) { 'approve-moves: off in personal\butler.cfg'; exit 0 }; $n = Approve-Moves (Open-Windows); Write-Orgs; "approve-moves: $n pair(s) added"; exit 0 }

if ($Save) { $lk = Take-Lock 50; $id = Save-Active; "saved: $($id.label) ($($id.key))"; Note "save $($id.label)"; exit 0 }

if ($Sync) {
  $lk = Take-Lock 50; if (-not $lk) { 'sync: busy (a switch is running)'; exit 0 }
  $lo = Live-Owner; if (-not $lo.id) { 'sync: no Claude login'; exit 0 }
  $id = $lo.id; $out = @()
  if ($lo.how -eq 'init') {
    Write-Owner $id 'init'; $out += "owner set to $($id.label) (from .claude.json)"
    if ((Is-Protected $id) -and -not (Approved-Since $id.label 0)) { Alert "shared login is the protected account $($id.label) and switch.log has no approval for it" }
  }
  if ($lo.how -eq 'user-login') {
    $when = [DateTimeOffset]::FromUnixTimeSeconds($lo.at).ToLocalTime().ToString('MM-dd HH:mm:ss')
    Write-Owner $id 'user-login'; Set-Relogin $id.key $false; Note "adopt $($id.label): /login typed in a window at $when"; $out += "adopted $($id.label) (/login at $when)"
    if ((Is-Protected $id) -and -not (Approved-Since $id.label ($lo.at - 600))) { Alert "shared login became the protected account $($id.label) by a /login typed in a window at $when (no approval in switch.log)" }
  }
  if ($lo.how -eq 'conf-reverted') {
    $acc = Slot-Acc $id.key
    if ($acc) { Write-Atomic $CONF (Set-Obj (Read-Text $CONF) 'oauthAccount' $acc) }
    # note it once per reverted name per hour (a window that keeps rewriting would fill the log every 5 min)
    $nf = Join-Path $ACCDIR 'live-owner.note'; $nk = Read-Kv $nf; $last = [long]($nk[$lo.conf.label] -as [long])
    if ((Now-Epoch) - $last -gt 3600) { Note "conf said $($lo.conf.label) but the live login is $($id.label) (a running window rewrote .claude.json); put $($id.label) back"; $nk[$lo.conf.label] = "$(Now-Epoch)"; Write-Atomic $nf ((($nk.Keys | ForEach-Object { "$_=$($nk[$_])" }) -join "`r`n") + "`r`n") }
    $out += ".claude.json said $($lo.conf.label); put $($id.label) back"
  }
  # keep the owner's slot as fresh as the live login (windows refresh it; an old copy is dead once the refresh token rotated)
  $live = $null; if ([IO.File]::Exists($CRED)) { $live = Get-Obj (Read-Text $CRED) 'claudeAiOauth' }; $sp = Join-Path (Join-Path $VAULT $id.key) 'claudeAiOauth.json'   # not $cred: names ignore case, $cred IS $CRED
  $acc = Slot-Acc $id.key; if (-not $acc -and $lo.conf -and $lo.conf.key -eq $id.key) { $acc = $lo.conf.acc }
  if ($live -and $acc) {
    $old = ''; if ([IO.File]::Exists($sp)) { $old = Read-Text $sp }
    if ($old -ne $live) { [void](Save-Slot $acc $live); Note "sync: live login saved into slot $($id.label)"; $out += "slot $($id.label) updated" }
  }
  $out += @(Settle-Moves $id.key $id.label)   # also covers a newly imported slot
  "sync: owner $($id.label)$(if ($out.Count) { '; ' + ($out -join '; ') })"; exit 0
}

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
    $dirs = @([IO.Directory]::GetDirectories($root))
    if ($Dir) { $dirs = @($dirs | Where-Object { (Split-Path $_ -Leaf) -eq $Dir }); if (-not $dirs.Count) { "skip ${Dir}: no such login dir" } }
    # oldest login first: a later login of the same account then overwrites the slot
    $dirs = @($dirs | Sort-Object { $cf = Join-Path $_ '.credentials.json'; if ([IO.File]::Exists($cf)) { [IO.File]::GetLastWriteTimeUtc($cf).Ticks } else { 0 } })
    $srcT = @{}   # key -> write time of the login imported for it in this run (the slot file itself is newer than any of them)
    foreach ($d in $dirs) {
      $c = Join-Path $d '.credentials.json'; if (-not [IO.File]::Exists($c)) { "skip $(Split-Path $d -Leaf): not logged in yet"; continue }
      if (Dir-InUse $d) { "wait $(Split-Path $d -Leaf): login terminal still open (type /exit in it first)"; continue }
      $acc = $null; $wantProt = [IO.File]::Exists((Join-Path $d '.butler-protect'))   # chosen at -Login time for this login only
      foreach ($f in @((Join-Path $d '.claude.json')) + @([IO.Directory]::GetFiles($d, '*.json'))) { if ([IO.File]::Exists($f)) { $acc = Get-Obj (Read-Text $f) 'oauthAccount'; if ($acc) { break } } }
      $cred = Get-Obj (Read-Text $c) 'claudeAiOauth'
      if (-not $acc -or -not $cred) { "skip $(Split-Path $d -Leaf): login data incomplete"; continue }
      $id = Ident $acc; $slot = Join-Path $VAULT "$($id.key)\claudeAiOauth.json"
      $cT = [IO.File]::GetLastWriteTimeUtc($c)
      $older = $(if ($srcT.ContainsKey($id.key)) { $srcT[$id.key] -ge $cT } else { [IO.File]::Exists($slot) -and [IO.File]::GetLastWriteTimeUtc($slot) -ge $cT })
      if ($older) { "skip $(Split-Path $d -Leaf): slot $($id.label) is already newer"; if ($wantProt) { Add-Protected $id.label }; Remove-LoginDir $d "slot $($id.label) already had this login"; continue }
      $id = Save-Slot $acc $cred; Set-Relogin $id.key $false   # 12-01 fix: a fresh login clears "needs login again"
      $srcT[$id.key] = $cT
      # delete the scratch login only after the slot reads back as this account (a failed save keeps it)
      $chk = Join-Path $VAULT "$($id.key)\oauthAccount.json"; $back = $null; if ([IO.File]::Exists($chk)) { $back = Ident (Read-Text $chk) }
      "imported: $($id.label) ($($id.key)) from $(Split-Path $d -Leaf)"; Note "import $($id.label)"; $n++
      if ($wantProt) { Add-Protected $id.label }
      if ($back -and $back.key -eq $id.key -and [IO.File]::Exists((Join-Path $VAULT "$($id.key)\claudeAiOauth.json"))) { Remove-LoginDir $d "imported as $($id.label)" } else { "kept $(Split-Path $d -Leaf): slot did not read back" }
    }
  }
  Clean-StaleLogins
  try { Write-Orgs } catch {}
  "$n imported"; exit 0
}

if ($Switch) {
  $slots = @(Slots); $t = @($slots | Where-Object { $_.label -eq $Switch -or $_.key -eq $Switch })
  if ($t.Count -ne 1) { throw "no saved account named '$Switch' (saved: $(($slots | ForEach-Object { $_.label }) -join ', '))" }
  $t = $t[0]
  # 12-01 fix: a slot whose login failed the check (or is known to hold another account's login) is not put back until it is logged in again
  if ((Read-Kv $RELOGF).ContainsKey($t.key)) { Note "switch -> $($t.label) refused: listed in relogin.cfg (log it in again with + account)"; "not switched: the saved login of $($t.label) must be logged in again first (+ account)"; exit 6 }
  # never go ahead without the lock (audit #6): a -Sync still running would read owner = old account and then save the
  # NEW credentials into the old account's slot. The console retries a limit-driven switch 2 min later.
  $lk = Take-Lock 50
  if (-not $lk) { Note "switch -> $($t.label) not done: another butler-account (sync) still holds the lock"; "not switched: another butler-account is still running (sync); try again shortly"; exit 8 }
  # 12-01 fix: the live login's owner, not the oauthAccount a running window may have written back into .claude.json
  $lo = Live-Owner; $cur = $lo.id
  if ($lo.how -eq 'conf-reverted') { Note "conf said $($lo.conf.label) but the live login is $($cur.label) (a running window rewrote .claude.json)" }
  if ($lo.how -eq 'user-login') { Note "adopt $($cur.label): /login typed in a window at $([DateTimeOffset]::FromUnixTimeSeconds($lo.at).ToLocalTime().ToString('MM-dd HH:mm:ss'))" }
  if ($cur -and $cur.key -eq $t.key) {
    if ($lo.how -ne 'owner') { Write-Owner $cur $lo.how; $a0 = Slot-Acc $cur.key; if ($a0) { Write-Atomic $CONF (Set-Obj (Read-Text $CONF) 'oauthAccount' $a0) } }
    "already on $($t.label)"; exit 0
  }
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
  # pre-answer "This session belongs to another account" for every pair before the windows see the new login
  try { [void](Approve-Moves (Open-Windows)) } catch { Note "approve-moves failed before switch: $($_.Exception.Message)" }
  $prevAcc = $null; $prevCred = Get-Obj (Read-Text $CRED) 'claudeAiOauth'
  if ($cur) { [void](Save-Active $lo); $prevAcc = Slot-Acc $cur.key }
  $newCred = Read-Text (Join-Path $t.dir 'claudeAiOauth.json'); $newAcc = Read-Text (Join-Path $t.dir 'oauthAccount.json')
  if (-not (Find-Obj ('"x":' + $newCred) 'x') -or -not (Ident $newAcc)) { throw "slot $($t.label) is damaged; live login left unchanged" }
  Write-Atomic $CRED (Set-Obj (Read-Text $CRED) 'claudeAiOauth' $newCred)
  Write-Owner @{ key = $t.key; label = $t.label } 'switch'   # the credentials are the target's from here on, whatever .claude.json says
  $ok = $false
  for ($i = 0; $i -lt 4 -and -not $ok; $i++) {
    Write-Atomic $CONF (Set-Obj (Read-Text $CONF) 'oauthAccount' $newAcc)
    Start-Sleep -Milliseconds 1500
    $now = Active; $ok = ($now -and $now.key -eq $t.key)   # a running window may write its own copy back; re-apply if so
  }
  $from = $(if ($cur) { $cur.label } else { '?' })
  # 12-01 fix: check that the login put in place still works before anything runs on it
  $chk = Test-Login
  if ($chk -eq 'auth') {
    $back = $false
    if ($cur -and $prevCred -and $prevAcc) {
      Write-Atomic $CRED (Set-Obj (Read-Text $CRED) 'claudeAiOauth' $prevCred); Write-Atomic $CONF (Set-Obj (Read-Text $CONF) 'oauthAccount' $prevAcc)
      Write-Owner $cur 'restored'; $back = $true
    }
    Set-Relogin $t.key $true
    Note "switch $from -> $($t.label) FAILED check=auth: the saved login of $($t.label) no longer works (log it in again: + account); $(if ($back) { "restored $from" } else { 'nothing to restore' })"
    Alert "switch to $($t.label) failed: its saved login no longer works (log it in again with + account). $(if ($back) { "Restored $from." } else { '' })"
    "not switched: the saved login of $($t.label) no longer works (log it in again); $(if ($back) { "restored $from" } else { 'nothing to restore' })"; exit 5
  }
  Set-Relogin $t.key $false
  # the login check made Claude Code refresh the login, so its real organization is known now; complete the approvals at once
  foreach ($x in @(Settle-Moves $t.key $t.label)) { "moves: $x" }
  Note "switch $from -> $($t.label) ok=$ok check=$chk"
  if ($script:ProbeReset) { "check-reset: $($script:ProbeReset)" }
  if ($ok) { "switched: $from -> $($t.label) (login check: $chk)" } else { "credentials switched to $($t.label), but .claude.json keeps reverting (a running window rewrites it)"; exit 2 }
  exit 0
}

if ($Remove) {
  $slots = @(Slots); $t = @($slots | Where-Object { $_.label -eq $Remove -or $_.key -eq $Remove })
  if ($t.Count -ne 1) { throw "no saved account named '$Remove' (saved: $(($slots | ForEach-Object { $_.label }) -join ', '))" }
  $t = $t[0]
  $cur = (Live-Owner).id; if ($cur -and $cur.key -eq $t.key) { Note "remove $($t.label) refused: it is the active login"; "not removed: $($t.label) is the active login; switch to another account first"; exit 4 }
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
  $cur = (Live-Owner).id; if ($cur -and $cur.key -eq $t.key) { Note "remove $($t.label) refused: it became the active login"; "not removed: $($t.label) became the active login"; exit 4 }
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
  foreach ($n in 'protected.cfg', 'blocked.cfg', 'relogin.cfg') {   # protected: one name per line (comments kept); blocked / relogin: key=epoch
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
$lo = Live-Owner; $cur = $lo.id; $slots = @(Slots); $rl = Read-Kv $RELOGF
if ($cur) { "active: $($cur.label) ($($cur.key))$(if ($lo.how -eq 'conf-reverted') { "   [.claude.json says $($lo.conf.label): rewritten by a running window]" } elseif ($lo.how -eq 'user-login') { '   [/login typed in a window; -Sync adopts it]' })" } else { 'active: none' }
foreach ($k in $rl.Keys) { $sl = @($slots | Where-Object { $_.key -eq $k })[0]; "needs login again: $(if ($sl) { $sl.label } else { $k }) ($k): the saved login cannot be used; log it in again with + account" }
if (-not $slots.Count) { 'no saved accounts yet (run -Save)' }
foreach ($s in ($slots | Sort-Object label)) { '{0} {1,-16} {2}  saved {3:MM-dd HH:mm}' -f $(if ($cur -and $cur.key -eq $s.key) { '*' } else { ' ' }), $s.label, $s.key, $s.saved }
