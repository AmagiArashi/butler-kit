# butler-slack-board.ps1 -- Slack Phase A: mirror the control panel board into one Slack channel (read-only view). ASCII only.
# Started hidden by the control panel (butler-live-slack.ps1 Board-Ensure); one instance (tmp\butler-slack-board.pid).
# Input: tmp\butler-slack-board-in.json (written by the panel when the board changes) + tmp\butler-slack-board.beat (panel heartbeat)
# State: tmp\butler-slack-board-state.json (channel, summary ts, task -> message ts / sig / last update)
# Mode: slack.cfg board=off|dryrun|on, board_channel=C... dryrun = log only (tmp\butler-slack.log), fake ts, no network.
# Layout: one message per window (edited in place with chat.update) + one summary message kept as the newest message
#         (deleted and re-posted when a new window message is added). Ended windows get a final "ended" edit and are dropped.
# Never prints or logs the token. Exits when the panel heartbeat is older than 90 s or board=off.
param([switch]$Once, [string]$Root = '', [string]$LogFile = '')
if (-not $Root) { $Root = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent }   # kit root (two levels above addons\slack)
$U8 = New-Object System.Text.UTF8Encoding($false)
$TMP = "$Root\tmp"; $CfgPath = "$Root\coordination\live\slack.cfg"   # not $CFG: PowerShell names are case-insensitive and $cfg holds the settings below
$IN = "$TMP\butler-slack-board-in.json"; $BEAT = "$TMP\butler-slack-board.beat"; $STATE = "$TMP\butler-slack-board-state.json"; $PIDF = "$TMP\butler-slack-board.pid"
$LOG = "$TMP\butler-slack.log"; if ($LogFile) { $LOG = $LogFile }
$TOK = Join-Path $env:USERPROFILE '.butler-slack\bot-token'
function Write-Log($s) { try { [IO.File]::AppendAllText($LOG, "$((Get-Date).ToString('MM-dd HH:mm:ss')) [board] $s`r`n", $U8) } catch {} }
function Now { [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() }
function Read-Cfg {
  $h = @{ board = 'off'; board_channel = '' }
  try { foreach ($ln in [IO.File]::ReadAllLines($CfgPath, $U8)) { $l = ($ln -replace '#.*$', '').Trim(); if ($l -match '^([A-Za-z_]+)\s*=\s*(.*)$') { $h[$Matches[1].ToLower()] = $Matches[2].Trim() } } } catch {}
  $h
}
function Load-State {
  $s = @{ channel = ''; mode = ''; sumTs = ''; sumSig = ''; sumAt = 0; items = @{} }
  try {
    $sf = $STATE; if (-not [IO.File]::Exists($sf) -and [IO.File]::Exists("$STATE.bak")) { $sf = "$STATE.bak" }
    if ([IO.File]::Exists($sf)) {
      $o = [IO.File]::ReadAllText($sf, $U8) | ConvertFrom-Json
      $s.channel = [string]$o.channel; $s.mode = [string]$o.mode; $s.sumTs = [string]$o.sumTs; $s.sumSig = [string]$o.sumSig; $s.sumAt = [long]$o.sumAt
      if ($o.items) { foreach ($p in $o.items.PSObject.Properties) { $s.items[$p.Name] = @{ ts = [string]$p.Value.ts; sig = [string]$p.Value.sig; at = [long]$p.Value.at; text = [string]$p.Value.text; endText = [string]$p.Value.endText; detailKey = [string]$p.Value.detailKey; evSeen = [string]$p.Value.evSeen; evInit = [string]$p.Value.evInit; notifyKey = [string]$p.Value.notifyKey; prevTs = [string]$p.Value.prevTs; infoDone = [string]$p.Value.infoDone } } }
    }
  } catch {}
  $s
}
function Save-State($s) {
  $it = [ordered]@{}; foreach ($k in $s.items.Keys) { $it[$k] = [pscustomobject]$s.items[$k] }
  $o = [pscustomobject]@{ channel = $s.channel; mode = $s.mode; sumTs = $s.sumTs; sumSig = $s.sumSig; sumAt = $s.sumAt; items = [pscustomobject]$it }
  try { [IO.File]::WriteAllText("$STATE.tmp", ($o | ConvertTo-Json -Depth 5 -Compress), $U8); if ([IO.File]::Exists($STATE)) { [IO.File]::Copy($STATE, "$STATE.bak", $true); [IO.File]::Delete($STATE) }; [IO.File]::Move("$STATE.tmp", $STATE) } catch {}
}

$script:Hdr = $null; $script:Dry = $true; $script:BackoffUntil = 0
function Slack($method, $obj) {
  # returns the response object, or $null on failure (logged). dryrun: fake ok with a fake ts.
  if ($script:Dry) {
    $t = if ($obj.text) { ([string]$obj.text) -replace "`n", ' / ' } else { '' }; if ($obj.attachments) { $t += ' || ' + ((@($obj.attachments)[0].blocks | ForEach-Object { if ($_.text) { $_.text.text } elseif ($_.fields) { ($_.fields | ForEach-Object { $_.text }) -join ' ' } elseif ($_.elements) { ($_.elements | ForEach-Object { $_.text }) -join ' ' } }) -join ' | ' -replace "`n", ' / ') }
    Write-Log ("DRYRUN $method" + $(if ($obj.ts) { " ts=$($obj.ts)" }) + $(if ($t) { " :: $t" }))
    return [pscustomobject]@{ ok = $true; ts = ('dry.' + [guid]::NewGuid().ToString('N').Substring(0, 10)); channel = $obj.channel }
  }
  if ((Now) -lt $script:BackoffUntil) { return $null }
  try {
    $json = $obj | ConvertTo-Json -Depth 12 -Compress
    $r = Invoke-RestMethod -Uri "https://slack.com/api/$method" -Method Post -Headers $script:Hdr -ContentType 'application/json; charset=utf-8' -Body ($U8.GetBytes($json)) -TimeoutSec 10
    if (-not $r.ok) {
      Write-Log ("$method failed: $($r.error) " + ((@($r.response_metadata.messages) | Select-Object -First 3) -join ' ; '))
      if ($r.error -eq 'ratelimited') { $script:BackoffUntil = (Now) + 30 }
      return $r
    }
    return $r
  } catch {
    $m = $_.Exception.Message; Write-Log "$method error: $m"
    if ($m -match '429') { $ra = 30; try { $h = $_.Exception.Response.Headers['Retry-After']; if ($h) { $ra = [int]$h } } catch {}; $script:BackoffUntil = (Now) + [math]::Max(5, $ra) }
    return $null
  }
}

# v3: plain Block Kit at the top level.
# text = notification / fallback only (not displayed when blocks exist). One message per window, edited in place, never deleted.
$script:TeamUrl = ''
function Sec($md) { return @{ type = 'section'; text = @{ type = 'mrkdwn'; text = [string]$md } } }
function Ctx($md) { return @{ type = 'context'; elements = @(@{ type = 'mrkdwn'; text = [string]$md }) } }
# drop section / context blocks whose text is empty (Slack: invalid_blocks 'must be more than 0 characters')
function Clean-Blocks($bl) { return @(@($bl) | Where-Object { $_ -and -not (($_.type -eq 'section' -and -not $_.fields -and -not ([string]$_.text.text).Trim()) -or ($_.type -eq 'context' -and -not ([string]@($_.elements)[0].text).Trim())) }) }
function Sum-Blocks($snap, $st, $ch) {
  # rows link to each window's own message (permalink = workspace url + archives/<channel>/p<ts without the dot>)
  $lines = @()
  foreach ($r in @($snap.sumRows)) {
    if (-not $r) { continue }
    $tk = [string]$r.task; $it = $st.items[$tk]
    $lab = $tk; if ($script:TeamUrl -and $it -and $it.ts -and $it.ts -notmatch '^dry') { $lab = '<' + $script:TeamUrl + 'archives/' + $ch + '/p' + ($it.ts -replace '\.', '') + '|' + $tk + '>' }
    $lines += ([string]$r.emo + ' *' + $lab + '*  ' + [string]$r.text)
  }
  $b = @(Sec ([string]$snap.sumHead + '  |  ' + [string]$snap.sumCounts))
  if ($lines.Count) { $b += Sec ($lines -join "`n") }
  $b += Ctx ([string]$snap.sumFoot)
  return $b
}
# single instance (named mutex: a pid-file check alone is not atomic)
$mutex = New-Object System.Threading.Mutex($false, ('Local\butler-slack-board-' + [Math]::Abs($Root.ToLower().GetHashCode()))); $got = $false; try { $got = $mutex.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $got = $true }; if (-not $got) { exit 0 }   # a killed instance leaves the mutex abandoned: we own it then
try { [IO.File]::WriteAllText($PIDF, "$PID") } catch {}
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
Write-Log "runner start pid=$PID"
$lastSeq = ''
while ($true) {
  $cfg = Read-Cfg
  if ($cfg.board -notin 'on', 'dryrun') { Write-Log 'runner exit: board=off'; break }
  if (-not $Once) {
    $beatOk = $false; try { $beatOk = [IO.File]::Exists($BEAT) -and ((Get-Date) - [IO.File]::GetLastWriteTime($BEAT)).TotalSeconds -lt 90 } catch {}
    if (-not $beatOk) { Write-Log 'runner exit: panel heartbeat stale'; break }
  }
  $script:Dry = ($cfg.board -ne 'on')
  if (-not $script:Dry -and -not $script:Hdr) {
    if (-not [IO.File]::Exists($TOK)) { Write-Log 'skip: token file missing'; Start-Sleep 30; continue }
    $tok = ([IO.File]::ReadAllText($TOK, $U8)).Trim(); if ($tok -notmatch '^xoxb-') { Write-Log 'skip: token file is not a bot token'; Start-Sleep 30; continue }
    $script:Hdr = @{ Authorization = "Bearer $tok" }; $tok = $null
    $au = Slack 'auth.test' @{}; if ($au -and $au.ok -and $au.url) { $script:TeamUrl = [string]$au.url; if (-not $script:TeamUrl.EndsWith('/')) { $script:TeamUrl += '/' } }
  }
  $ch = [string]$cfg.board_channel
  if (-not $script:Dry -and $ch -notmatch '^[CG][A-Z0-9]{6,}$') { Write-Log 'skip: board_channel missing or malformed in slack.cfg'; Start-Sleep 30; continue }
  if ($script:Dry -and -not $ch) { $ch = 'CDRYRUN' }

  $snap = $null; try { if ([IO.File]::Exists($IN)) { $snap = [IO.File]::ReadAllText($IN, $U8) | ConvertFrom-Json } } catch {}
  if ($snap) {
    $st = Load-State
    if ($st.channel -ne $ch -or ($st.mode -and $st.mode -ne $cfg.board)) { $st = @{ channel = $ch; mode = $cfg.board; sumTs = ''; sumSig = ''; sumAt = 0; items = @{} } }; $st.mode = $cfg.board   # new channel (or dryrun<->on): start over
    $now = Now; $added = $false; $pending = $false
    $want = @{}; foreach ($w in @($snap.items)) { if ($w -and $w.task) { $want[[string]$w.task] = $w } }
    # cards: post once, then edit in place (one edit per message per 30 s)
    foreach ($k in @($want.Keys | Sort-Object)) {
      $w = $want[$k]; $cur = $st.items[$k]
      if (-not $cur -or -not $cur.ts) {
        $r = Slack 'chat.postMessage' @{ channel = $ch; text = [string]$w.text; blocks = (Clean-Blocks $w.blocks); unfurl_links = $false; unfurl_media = $false }
        if ($r -and $r.ok) { $st.items[$k] = @{ ts = [string]$r.ts; sig = [string]$w.sig; at = $now; text = [string]$w.text; endText = [string]$w.endText }; $added = $true } else { $pending = $true }
      } elseif ($cur.sig -ne [string]$w.sig) {
        if (($now - $cur.at) -lt 30) { $pending = $true; continue }
        $r = Slack 'chat.update' @{ channel = $ch; ts = $cur.ts; text = [string]$w.text; blocks = (Clean-Blocks $w.blocks); attachments = @() }
        if ($r -and $r.ok) { $cur.sig = [string]$w.sig; $cur.at = $now; $cur.text = [string]$w.text; $cur.endText = [string]$w.endText }
        elseif ($r -and $r.error -eq 'message_not_found') { $st.items.Remove($k); $pending = $true }   # deleted by hand: post again next round
        else { $pending = $true }
      }
    }
    # thread: task info once per card; full message once per wait; @mention once per notifyKey (merged into one reply)
    foreach ($k in @($want.Keys)) {
      $w = $want[$k]; $cur = $st.items[$k]
      if (-not $cur -or -not $cur.ts) { continue }
      if (-not $cur.infoDone -and $w.info) {
        $r = Slack 'chat.postMessage' @{ channel = $ch; thread_ts = $cur.ts; text = [string]$w.info; unfurl_links = $false; unfurl_media = $false }
        if ($r -and $r.ok) { $cur.infoDone = '1' } else { $pending = $true; continue }
      }
      $newDetail = ($w.detail -and $w.detailKey -and [string]$cur.detailKey -ne [string]$w.detailKey)
      $mention = ''; if ($w.notifyKey -and [string]$cur.notifyKey -ne [string]$w.notifyKey -and $cfg.user_id) { $mention = '<@' + [string]$cfg.user_id + '> ' + [string]$w.notifyText }
      if ($newDetail -or $mention) {
        $txt = (@($mention, $(if ($newDetail) { [string]$w.detail })) | Where-Object { $_ }) -join "`n"
        $r = Slack 'chat.postMessage' @{ channel = $ch; thread_ts = $cur.ts; text = $txt; unfurl_links = $false; unfurl_media = $false }
        if ($r -and $r.ok) { if ($newDetail) { $cur.detailKey = [string]$w.detailKey }; if ($mention) { $cur.notifyKey = [string]$w.notifyKey; Write-Log "notify $k (thread)" } } else { $pending = $true }
      }
    }
    # thread events (report / request / manager reply): post each new one once; the first time a card is seen, existing ones are only marked
    foreach ($k in @($want.Keys)) {
      $w = $want[$k]; $cur = $st.items[$k]
      if (-not $cur -or -not $cur.ts) { continue }
      $evs = @($w.events | Where-Object { $_ -and $_.key })
      $seenList = @(([string]$cur.evSeen) -split "`n" | Where-Object { $_ })
      if (-not $cur.evInit) { $cur.evSeen = (@($evs | ForEach-Object { [string]$_.key }) -join "`n"); $cur.evInit = '1'; continue }
      foreach ($x in $evs) {
        if ($seenList -contains [string]$x.key) { continue }
        $r = Slack 'chat.postMessage' @{ channel = $ch; thread_ts = $cur.ts; text = [string]$x.text; unfurl_links = $false; unfurl_media = $false }
        if ($r -and $r.ok) { $seenList += [string]$x.key; $cur.evSeen = ($seenList | Select-Object -Last 30) -join "`n" } else { $pending = $true }
      }
    }
    # ended windows: final edit (one line), then forget
    foreach ($k in @($st.items.Keys)) {
      if ($want.ContainsKey($k)) { continue }
      $cur = $st.items[$k]
      $et = [string]$cur.endText; if (-not $et -or $et -notmatch [char]0x2705) { $et = ([char]0x2705) + ' *' + $k + '*' }
      $r = Slack 'chat.update' @{ channel = $ch; ts = $cur.ts; text = ($et -replace '\*', ''); blocks = @((Sec $et), (Ctx ((Get-Date).ToString('MM-dd HH:mm')))); attachments = @() }
      if (($r -and $r.ok) -or ($r -and $r.error -in 'message_not_found', 'channel_not_found')) { $st.items.Remove($k) } else { $pending = $true }
    }
    # summary: always the newest message in the channel (it has no thread, so deleting it leaves no trace)
    $sumSig = [string]$snap.summarySig
    if (-not $st.sumTs -or $added) {
      if ($st.sumTs) { [void](Slack 'chat.delete' @{ channel = $ch; ts = $st.sumTs }) }
      $r = Slack 'chat.postMessage' @{ channel = $ch; text = [string]$snap.summary; blocks = (Clean-Blocks (Sum-Blocks $snap $st $ch)); unfurl_links = $false; unfurl_media = $false }
      if ($r -and $r.ok) { $st.sumTs = [string]$r.ts; $st.sumSig = $sumSig; $st.sumAt = $now } else { $st.sumTs = ''; $pending = $true }
    } elseif ($st.sumSig -ne $sumSig) {
      if (($now - $st.sumAt) -ge 60) {
        $r = Slack 'chat.update' @{ channel = $ch; ts = $st.sumTs; text = [string]$snap.summary; blocks = (Clean-Blocks (Sum-Blocks $snap $st $ch)); attachments = @() }
        if ($r -and $r.ok) { $st.sumSig = $sumSig; $st.sumAt = $now } elseif ($r -and $r.error -eq 'message_not_found') { $st.sumTs = '' } else { $pending = $true }
      } else { $pending = $true }
    }
    Save-State $st
    if (-not $pending) { $lastSeq = [string]$snap.seq }
  }
  if ($Once) { break }
  Start-Sleep -Seconds 5
}
try { if ([IO.File]::Exists($PIDF) -and ([IO.File]::ReadAllText($PIDF)).Trim() -eq "$PID") { [IO.File]::Delete($PIDF) } } catch {}
try { $mutex.ReleaseMutex() } catch {}
