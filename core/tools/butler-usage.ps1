# butler-usage.ps1 - one-shot AI usage report for the manager ("check usage" from the phone) and scripts.
# Read-only. ASCII-only on purpose (PowerShell 5.1 reads a BOM-less .ps1 in the system code page).
#   powershell -NoProfile -ExecutionPolicy Bypass -File core\tools\butler-usage.ps1          # table
#   powershell -NoProfile -ExecutionPolicy Bypass -File core\tools\butler-usage.ps1 -Json    # for other tools
# Each provider is one function returning rows: provider, account, w5 (5h used %), r5 (reset epoch), w7, r7, plan, asOf (epoch), note.
# To add a provider (Gemini, ...): write Get-<Name>Usage returning the same row shape and add it to $Providers.
# Accounts (, switching logins): every run saves the current login's figures to
#   coordination\live\accounts\<provider>-<key>.json and prints the last saved figures of the other accounts too.
#   Claude key = first 8 chars of accountUuid in ~\.claude.json (label = e-mail local part). Codex key = login folder name
#   ('default' or a codex_slots_dir sub-folder; auth.json is never read). Rename a row by adding 'provider,key,label' to personal\usage-accounts.csv.
# Limits: numbers only refresh while that account is actually used on this machine; "asOf" tells how old they are.
param([switch]$Json)
$PM = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent; $LIVE = "$PM\coordination\live"
. "$PSScriptRoot\butler-config.ps1"   # config folder, account slots
. "$PSScriptRoot\butler-codex-health.ps1"
$U8 = New-Object System.Text.UTF8Encoding($false)
function NowEpoch { [long][DateTimeOffset]::UtcNow.ToUnixTimeSeconds() }
function Row($provider, $account, $w5, $r5, $w7, $r7, $plan, $asOf, $note) {
  [pscustomobject]@{ provider = $provider; account = $account; w5 = $w5; r5 = $r5; w7 = $w7; r7 = $r7; plan = $plan; asOf = $asOf; note = $note }
}

# Claude: the status line script writes coordination\live\<sid>.usage every 30 s; all windows of one login share the same limits,
# so the freshest file that carries rl_5h is the account's figure. Second account = second config dir (CLAUDE_CONFIG_DIR): not separable here yet.
# windows started on a protected account's own login (coordination\live\accounts\special-windows.cfg, task=label)
# report THAT account's quota in their .usage files. They are kept out of the shared-login figure and saved under their own account.
$SpWin = @{}
try { $swp = "$PM\coordination\live\accounts\special-windows.cfg"; if ([IO.File]::Exists($swp)) { foreach ($l in [IO.File]::ReadAllLines($swp)) { $i = $l.IndexOf('='); if ($i -gt 0) { $SpWin[$l.Substring(0, $i).Trim()] = $l.Substring($i + 1).Trim() } } } } catch {}
$SpFiles = @{}   # label -> list of kv
function Get-ClaudeUsage {
  $best = $null; $all = @()
  # after an in-place account switch an idle window still reports the previous account. Skip files whose 7d reset
  # matches the saved snapshot of an account other than the active login (and differs from the active account's own).
  $foreign = @(); $id0 = Get-ClaudeIdentity
  if ($id0) {
    # both the 5h and the 7d reset must match: resets are rounded to the hour, so one of them alone can coincide between accounts
    foreach ($s in (Load-Snaps | Where-Object { $_.provider -eq 'claude' -and $_.r7 -and $_.r5 -and "$($_.key)" -ne $id0.key })) { $foreign += , @([long]$s.r5, [long]$s.r7) }
  }
  foreach ($f in [IO.Directory]::GetFiles($LIVE, '*.usage')) {
    $kv = @{}; foreach ($l in [IO.File]::ReadAllLines($f, $U8)) { $i = $l.IndexOf('='); if ($i -gt 0) { $kv[$l.Substring(0, $i)] = $l.Substring($i + 1) } }
    if (-not $kv.rl_5h -and -not $kv.rl_7d) { continue }
    # tell a protected single-window login by the window's own config dir (cfg=, written by butler-statusline.sh), not by task:
    #   a resumed window can come back as a branched session named without its T id (task=<manager>), while the old session's file of
    #   the same task still holds a reading taken on the shared login (it would be saved under the wrong account).
    #   No cfg= : written before v0.4.1; for a task listed in special-windows.cfg it is unclear whose figure it is -> skipped.
    if (-not $kv.ContainsKey('cfg') -and $SpWin["$($kv.task)"]) { continue }
    $spl = Butler-SpecialOf "$($kv.cfg)"; if ($spl) { if (-not $SpFiles[$spl]) { $SpFiles[$spl] = New-Object System.Collections.ArrayList }; [void]$SpFiles[$spl].Add($kv); continue }
    $r7f = $kv.rl_7d_reset -as [long]; $r5f = $kv.rl_5h_reset -as [long]; $isF = $false
    if ($r7f -and $r5f) { foreach ($fr in $foreign) { if ([math]::Abs($fr[0] - $r5f) -le 120 -and [math]::Abs($fr[1] - $r7f) -le 120) { $isF = $true; break } } }
    if ($isF) { continue }
    # among files updated in the last 10 min, one that carries a 5h figure beats one that lost it (an account was saved as "5h none" at 100%)
    $at = $kv.updated_at -as [long]; $has5 = [bool]("$($kv.rl_5h)" -ne '' -and $at -ge ([DateTimeOffset]::Now.ToUnixTimeSeconds() - 600))
    if (-not $best -or ($has5 -and -not $best.has5) -or ($has5 -eq $best.has5 -and $at -gt $best.at)) { $best = @{ at = $at; kv = $kv; has5 = $has5 } }
    $all += , $kv
  }
  if (-not $best) { return (Row 'claude' 'current login' $null 0 $null 0 '' 0 'no status-line data yet') }
  $k = $best.kv
  # an idle window keeps re-reporting the reading of its last request; within one window (same reset time) usage only grows,
  # so take the largest figure among files that share the chosen file's reset time
  $w5 = $k.rl_5h -as [double]; $w7 = $k.rl_7d -as [double]; $b5 = $k.rl_5h_reset -as [long]; $b7 = $k.rl_7d_reset -as [long]
  foreach ($o in $all) {
    $o5 = $o.rl_5h_reset -as [long]; $o7 = $o.rl_7d_reset -as [long]
    if ($b5 -and $o5 -and [math]::Abs($b5 - $o5) -le 120 -and "$($o.rl_5h)" -ne '' -and ($null -eq $w5 -or ($o.rl_5h -as [double]) -gt $w5)) { $w5 = $o.rl_5h -as [double] }
    if ($b7 -and $o7 -and [math]::Abs($b7 - $o7) -le 120 -and "$($o.rl_7d)" -ne '' -and ($null -eq $w7 -or ($o.rl_7d -as [double]) -gt $w7)) { $w7 = $o.rl_7d -as [double] }
  }
  Row 'claude' 'current login' $w5 $b5 $w7 $b7 '' $best.at ''
}

# Codex: the newest rollout files under <CODEX_HOME>\sessions carry "rate_limits" on token_count events (auth.json is never read).
# One row per Codex login folder (Get-CodexHomes: 'default' + each codex_slots_dir sub-folder); the folder name is the account.
function Get-CodexUsage {
  foreach ($h in (Get-CodexHomes)) {
    $r = Get-CodexHomeUsage (Join-Path $h.dir 'sessions')
    if ($h.name -ne 'default' -and -not $r.asOf -and -not [IO.Directory]::Exists((Join-Path $h.dir 'sessions'))) { $r.note = 'not used yet' }
    $r.account = $h.name; $r
  }
}
function Get-CodexHomeUsage([string]$root) {
  if (-not [IO.Directory]::Exists($root)) { return (Row 'codex' 'current login' $null 0 $null 0 '' 0 'no sessions folder') }
  $files = @([IO.Directory]::GetFiles($root, '*.jsonl', [IO.SearchOption]::AllDirectories) | ForEach-Object { [IO.FileInfo]$_ } | Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 6)
  foreach ($fi in $files) {
    $txt = ''; $fs = $null
    try {
      $fs = [IO.File]::Open($fi.FullName, [IO.FileMode]::Open, [IO.FileAccess]::Read, ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
      $take = [math]::Min($fs.Length, 400000); [void]$fs.Seek(-$take, [IO.SeekOrigin]::End)
      $buf = New-Object byte[] $take; $n = $fs.Read($buf, 0, $take); $txt = [Text.Encoding]::UTF8.GetString($buf, 0, $n)
    } catch {} finally { if ($fs) { $fs.Dispose() } }
    $lines = $txt -split "`n"
    for ($i = $lines.Count - 1; $i -ge 1; $i--) {
      $l = $lines[$i]; if ($l.IndexOf('"primary":{"used_percent"') -lt 0) { continue }
      try {
        $j = $l | ConvertFrom-Json; $rl = $j.payload.rate_limits; if (-not $rl -or -not $rl.primary) { continue }
        $ts = 0; try { $ts = [DateTimeOffset]::Parse($j.timestamp).ToUnixTimeSeconds() } catch {}
        $w7 = $null; $r7 = 0; if ($rl.secondary) { $w7 = [double]$rl.secondary.used_percent; $r7 = [long]$rl.secondary.resets_at }
        $note = ''; if ($rl.rate_limit_reached_type) { $note = "limit reached: $($rl.rate_limit_reached_type)" }
        return (Row 'codex' 'current login' ([double]$rl.primary.used_percent) ([long]$rl.primary.resets_at) $w7 $r7 ([string]$rl.plan_type) $ts $note)
      } catch { continue }
    }
  }
  Row 'codex' 'current login' $null 0 $null 0 '' 0 'no rate_limits found in recent sessions'
}

function Get-ClaudeIdentity {
  # 12-01 fix: the recorded owner of the live login (butler-account.ps1 -Switch / -Sync) first; .claude.json can be rewritten by a
  # running window, and figures saved under the name it shows end up on the wrong account
  try {
    $of = "$LIVE\accounts\live-owner.cfg"
    if ([IO.File]::Exists($of)) { $ot = [IO.File]::ReadAllText($of); $k = [regex]::Match($ot, '(?m)^key=(\S+)').Groups[1].Value; $lb = [regex]::Match($ot, '(?m)^label=(\S+)').Groups[1].Value; if ($k) { return @{ key = $k; label = $(if ($lb) { $lb } else { $k }) } } }
  } catch {}
  try {
    $raw = [IO.File]::ReadAllText($BUTLER.claude_json)
    $m = [regex]::Match($raw, '"oauthAccount"\s*:\s*\{[^}]*\}'); if (-not $m.Success) { return $null }
    $u = [regex]::Match($m.Value, '"accountUuid"\s*:\s*"([^"]+)"').Groups[1].Value
    $e = [regex]::Match($m.Value, '"emailAddress"\s*:\s*"([^"@]+)@').Groups[1].Value
    if (-not $u) { return $null }
    @{ key = $u.Substring(0, [math]::Min(8, $u.Length)); label = $(if ($e) { $e } else { $u.Substring(0, 8) }) }
  } catch { $null }
}
$ACC = "$LIVE\accounts"; if (-not [IO.Directory]::Exists($ACC)) { [void][IO.Directory]::CreateDirectory($ACC) }
$Labels = @{}; $lblCsv = Join-Path $PM 'personal\usage-accounts.csv'
if (Test-Path $lblCsv) { foreach ($r in (Import-Csv $lblCsv -Encoding UTF8)) { if ($r.provider -and $r.key -and $r.label) { $Labels["$($r.provider)-$($r.key)"] = $r.label } } }
function Save-Snap($row, $key, $label) {
  $o = [ordered]@{ provider = $row.provider; key = $key; label = $label; w5 = $row.w5; r5 = $row.r5; w7 = $row.w7; r7 = $row.r7; plan = $row.plan; asOf = $row.asOf }
  [IO.File]::WriteAllText("$ACC\$($row.provider)-$key.json", ($o | ConvertTo-Json -Compress), $U8)
}
function Load-Snaps { $out = @(); foreach ($f in [IO.Directory]::GetFiles($ACC, '*.json')) { try { $out += ([IO.File]::ReadAllText($f, $U8) | ConvertFrom-Json) } catch {} }; $out }

$Providers = @('Get-ClaudeUsage'); if ([string]$BUTLER.show_codex -eq 'on') { $Providers += 'Get-CodexUsage' }   # Codex is an addon
$rows = @(); foreach ($p in $Providers) { try { $rows += @(& $p) } catch { $rows += (Row ($p -replace '^Get-|Usage$', '').ToLower() '?' $null 0 $null 0 '' 0 "error: $($_.Exception.Message)") } }

# attribute the live rows to an account, save them, then add the other saved accounts
$curKeys = @{}; $SavedRow = @{}
foreach ($r in $rows) {
  $key = ''; $label = ''
  if ($r.provider -eq 'claude') {
    $id = Get-ClaudeIdentity
    if ($id) {
      $key = $id.key; $label = $id.label
      # a figure older than the last credentials write may belong to the previous login: show it, do not save it
      $cred = $BUTLER.claude_cred; $fresh = $true
      if ($r.asOf -and (Test-Path $cred)) { $ct = [long]([DateTimeOffset](Get-Item $cred).LastWriteTimeUtc).ToUnixTimeSeconds(); if ($r.asOf -lt $ct) { $fresh = $false; $r.note = ($r.note + ' older than last login/token write, not saved').Trim() } }
      if (-not $r.asOf) { $fresh = $false }
    }
  } elseif ($r.provider -eq 'codex') {
    # key = login folder name; every folder is readable at once, so each row is "current" and is saved when it has figures
    $key = [string]$r.account; $label = $key; $fresh = [bool]$r.asOf
  }
  if (-not $key) { continue }
  if ($Labels.ContainsKey("$($r.provider)-$key")) { $label = $Labels["$($r.provider)-$key"] }
  $r.account = "* $label"; $curKeys["$($r.provider)-$key"] = 1
  if ($fresh) { Save-Snap $r $key $label; $SavedRow["$($r.provider)-$key"] = $r }
}
# protected accounts used by single windows -> their own snapshot (key from that account's own config dir)
foreach ($spl in @($SpFiles.Keys)) {
  try {
    $sj = Join-Path (Join-Path $BUTLER.special_root $spl) '.claude.json'; if (-not [IO.File]::Exists($sj)) { continue }
    $mm = [regex]::Match([IO.File]::ReadAllText($sj), '"oauthAccount"\s*:\s*\{[^}]*\}'); $uu = [regex]::Match($mm.Value, '"accountUuid"\s*:\s*"([^"]+)"').Groups[1].Value
    if (-not $uu) { continue }
    $spKey = $uu.Substring(0, [math]::Min(8, $uu.Length))
    $bk = $null; foreach ($kv in $SpFiles[$spl]) { $at = $kv.updated_at -as [long]; if (-not $bk -or $at -gt ($bk.updated_at -as [long])) { $bk = $kv } }
    $w5 = $bk.rl_5h -as [double]; $w7 = $bk.rl_7d -as [double]; $b5 = $bk.rl_5h_reset -as [long]; $b7 = $bk.rl_7d_reset -as [long]
    foreach ($o in $SpFiles[$spl]) {
      if ($b5 -and [math]::Abs($b5 - ($o.rl_5h_reset -as [long])) -le 120 -and ($o.rl_5h -as [double]) -gt $w5) { $w5 = $o.rl_5h -as [double] }
      if ($b7 -and [math]::Abs($b7 - ($o.rl_7d_reset -as [long])) -le 120 -and ($o.rl_7d -as [double]) -gt $w7) { $w7 = $o.rl_7d -as [double] }
    }
    $sr = Row 'claude' "* $spl (special)" $w5 $b5 $w7 $b7 '' ($bk.updated_at -as [long]) 'single-window special login'
    # the shared login can be the same account and was saved above: merge instead of overwriting.
    #   Idle windows re-stamp their last reading every 30 s, so asOf says little; within one reset window usage only grows -> take the larger.
    $hasFig = ("$($bk.rl_5h)" -ne '' -or "$($bk.rl_7d)" -ne '')
    $prev = $SavedRow["claude-$spKey"]
    if ($hasFig -and $prev) {
      $m = Row 'claude' $sr.account $prev.w5 $prev.r5 $prev.w7 $prev.r7 '' ([math]::Max([long]$prev.asOf, [long]$sr.asOf)) ''
      if ($null -ne $sr.w5 -and "$($bk.rl_5h)" -ne '' -and ($null -eq $m.w5 -or -not $m.r5 -or ([math]::Abs([long]$m.r5 - [long]$sr.r5) -le 120 -and $sr.w5 -gt $m.w5) -or [long]$sr.r5 -gt [long]$m.r5 + 120)) { $m.w5 = $sr.w5; $m.r5 = $sr.r5 }
      if ($null -ne $sr.w7 -and "$($bk.rl_7d)" -ne '' -and ($null -eq $m.w7 -or -not $m.r7 -or ([math]::Abs([long]$m.r7 - [long]$sr.r7) -le 120 -and $sr.w7 -gt $m.w7) -or [long]$sr.r7 -gt [long]$m.r7 + 120)) { $m.w7 = $sr.w7; $m.r7 = $sr.r7 }
      Save-Snap $m $spKey $spl
    } elseif ($hasFig) { Save-Snap $sr $spKey $spl }
    $curKeys["claude-$spKey"] = 1; $rows += $sr
  } catch {}
}
foreach ($s in (Load-Snaps)) {
  if ($curKeys.ContainsKey("$($s.provider)-$($s.key)")) { continue }
  # Codex snapshots from before per-folder accounts were keyed by the weekly reset time (codex-w<n>.json) and could split one login
  # into two rows; they are no longer shown (safe to delete those files by hand)
  if ($s.provider -eq 'codex' -and "$($s.key)" -match '^w\d+$') { continue }
  $lab = $s.label; if ($Labels.ContainsKey("$($s.provider)-$($s.key)")) { $lab = $Labels["$($s.provider)-$($s.key)"] }
  $rows += (Row $s.provider "  $lab" $s.w5 ([long]$s.r5) $s.w7 ([long]$s.r7) ([string]$s.plan) ([long]$s.asOf) 'not logged in now (last saved)')
}
# last outcome of work handed to Codex, per login folder -> coordination\live\codex-health.json (shown in the console status bar;
# not in accounts\, where every .json is read as a usage snapshot)
if ([string]$BUTLER.show_codex -ne 'off') { try { $hl = @(); foreach ($h in (Get-CodexHomes)) { $x = Get-CodexHealth $h.dir; $x | Add-Member -NotePropertyName name -NotePropertyValue $h.name; $hl += $x }; [IO.File]::WriteAllText("$LIVE\codex-health.json", (ConvertTo-Json -InputObject @($hl) -Depth 3), $U8) } catch {} }
$rows = @($rows | Sort-Object provider, @{ e = { $_.account -notmatch '^\*' } })
if ($Json) { $rows | ConvertTo-Json -Depth 3; exit 0 }

$now = NowEpoch
function Pct($v) { if ($null -eq $v) { '-' } else { "$([int]$v)%" } }
function Left($epoch) { if (-not $epoch) { return '-' }; $d = $epoch - $now; if ($d -le 0) { return 'reset' }; if ($d -ge 86400) { return "$([int][math]::Floor($d / 86400))d$([int][math]::Floor(($d % 86400) / 3600))h" }; "$([int][math]::Floor($d / 3600))h$([int][math]::Floor(($d % 3600) / 60))m" }
function Ago($epoch) { if (-not $epoch) { return '-' }; $d = $now - $epoch; if ($d -lt 120) { return 'now' }; if ($d -lt 7200) { return "$([int]($d / 60)) min ago" }; if ($d -lt 172800) { return "$([int]($d / 3600)) h ago" }; "$([int]($d / 86400)) d ago" }
'{0,-8} {1,-16} {2,5} {3,-8} {4,5} {5,-8} {6,-6} {7,-10} {8}' -f 'provider', 'account', '5h', 'resets', '7d', 'resets', 'plan', 'as of', 'note'
foreach ($r in $rows) {
  # a window whose reset time has passed is back to 0 even though the last recorded figure is older
  $w5 = $r.w5; $w7 = $r.w7; $note = $r.note
  if ($r.r5 -and $r.r5 -le $now -and $null -ne $w5) { $w5 = 0; $note = ($note + ' 5h window has reset since').Trim() }
  if ($r.r7 -and $r.r7 -le $now -and $null -ne $w7) { $w7 = 0; $note = ($note + ' 7d window has reset since').Trim() }
  '{0,-8} {1,-16} {2,5} {3,-8} {4,5} {5,-8} {6,-6} {7,-10} {8}' -f $r.provider, $r.account, (Pct $w5), (Left $r.r5), (Pct $w7), (Left $r.r7), $r.plan, (Ago $r.asOf), $note
}
"(* = logged in now; other rows are the last figures saved for that account)"