# butler-slack-listen.ps1 — Slack → 視窗:你在 Slack 回的話,變成給該窗的「留言」(同控制台的留言機制)。
# 由控制台 butler-live-slack.ps1 Listen-Ensure 以隱藏視窗啟動;單一實例(具名 mutex);控制台心跳停 90 秒或 slack.cfg listen=off 即結束。
# 連線:Socket Mode(本機主動連 Slack 的 WebSocket,不開對外埠)。需要 app-level token(%USERPROFILE%\.butler-slack\app-token,xapp-)
#       與 bot token(bot-token)。兩個 token 都只在記憶體裡用,不印、不寫進紀錄。
# 只處理「擁有者本人」(slack.cfg user_id)的訊息,其餘一律忽略。
#   1. 看板頻道裡,回覆在某窗卡片的討論串      → 留言給那個窗
#   2. 私訊你的 Slack App,回覆在某則推播的討論串      → 留言給那則推播的窗(tmp\butler-slack-push-map.json)
# 3. 私訊你的 Slack App,開頭寫 T 號或「管家」 → 留言給那個窗
# 收下時在你的訊息加 👀,視窗真的收到(events 檔出現 note_delivered)後改成 ✅。
# 留言一律標明來自 Slack,且不構成 push / 刪檔 / bump / 動共用層等不可逆或對外動作的授權。
param([string]$Root = '')
if (-not $Root) { $Root = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent }   # kit root (two levels above addons\slack)
$U8 = New-Object System.Text.UTF8Encoding($false)
$TMP = "$Root\tmp"; $LIVE = "$Root\coordination\live"; $CfgPath = "$LIVE\slack.cfg"
$LOG = "$TMP\butler-slack.log"; $PIDF = "$TMP\butler-slack-listen.pid"
$BOARDSTATE = "$TMP\butler-slack-board-state.json"; $PUSHMAP = "$TMP\butler-slack-push-map.json"
$APPTOK = Join-Path $env:USERPROFILE '.butler-slack\app-token'; $BOTTOK = Join-Path $env:USERPROFILE '.butler-slack\bot-token'
function Write-Log($s) { try { [IO.File]::AppendAllText($LOG, "$((Get-Date).ToString('MM-dd HH:mm:ss')) [listen] $s`r`n", $U8) } catch {} }
function Now { [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() }
function Read-Cfg {
  $h = @{ listen = 'off'; relay = 'on'; push_phone = 'off'; user_id = ''; owner_ids = ''; board_channel = '' }
  try { foreach ($ln in [IO.File]::ReadAllLines($CfgPath, $U8)) { $l = ($ln -replace '#.*$', '').Trim(); if ($l -match '^([A-Za-z_]+)\s*=\s*(.*)$') { $h[$Matches[1].ToLower()] = $Matches[2].Trim() } } } catch {}
  $h
}
function Beat-Ok {
  foreach ($b in @("$TMP\butler-live-mascot.on", "$TMP\butler-slack-board.beat")) { try { if ([IO.File]::Exists($b) -and ((Get-Date) - [IO.File]::GetLastWriteTime($b)).TotalSeconds -lt 90) { return $true } } catch {} }
  return $false
}

# ---- single instance ----
$mutex = New-Object System.Threading.Mutex($false, 'Local\butler-slack-listen')
$got = $false; try { $got = $mutex.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $got = $true }; if (-not $got) { exit 0 }   # a killed instance leaves the mutex abandoned: we own it then
try { [IO.File]::WriteAllText($PIDF, "$PID") } catch {}
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

$cfg = Read-Cfg
if (-not [IO.File]::Exists($APPTOK) -or -not [IO.File]::Exists($BOTTOK)) { Write-Log 'exit: app-token or bot-token file missing'; exit 2 }
$appTok = ([IO.File]::ReadAllText($APPTOK, $U8)).Trim(); $botTok = ([IO.File]::ReadAllText($BOTTOK, $U8)).Trim()
if ($appTok -notmatch '^xapp-' -or $botTok -notmatch '^xoxb-') { Write-Log 'exit: token files do not hold xapp- / xoxb- tokens'; exit 2 }
$script:BotHdr = @{ Authorization = "Bearer $botTok" }; $script:AppHdr = @{ Authorization = "Bearer $appTok" }; $appTok = $null; $botTok = $null

function Api($method, $obj, $hdr = $script:BotHdr) {
  try {
    $json = $obj | ConvertTo-Json -Depth 8 -Compress
    $r = Invoke-RestMethod -Uri "https://slack.com/api/$method" -Method Post -Headers $hdr -ContentType 'application/json; charset=utf-8' -Body ($U8.GetBytes($json)) -TimeoutSec 15
    if (-not $r.ok) { Write-Log "$method failed: $($r.error)" }
    return $r
  } catch { Write-Log "$method error: $($_.Exception.Message)"; return $null }
}
$au = Api 'auth.test' @{}; $script:BotUser = $(if ($au -and $au.ok) { [string]$au.user_id } else { '' })

# ---- task / window lookup ----
function Find-TaskByCard($ts) {
  try { $st = [IO.File]::ReadAllText($BOARDSTATE, $U8) | ConvertFrom-Json; foreach ($p in $st.items.PSObject.Properties) { if ([string]$p.Value.ts -eq $ts -or (([string]$p.Value.prevTs) -split ',') -contains $ts) { return $p.Name } } } catch {}   # cards are re-posted on notify; old copies keep routing
  return ''
}
function Find-TaskByPush($ch, $ts) {
  try { $mp = [IO.File]::ReadAllText($PUSHMAP, $U8) | ConvertFrom-Json; $v = $mp."$ch|$ts"; if ($v) { return [string]$v } } catch {}
  return ''
}
function Find-Sid($task) {
  # newest live window of that task: .usage carries task=, .state not closed/dead, updated in the last 2 h
  $best = $null
  foreach ($f in [IO.Directory]::GetFiles($LIVE, '*.usage')) {
    try {
      $kv = @{}; foreach ($l in [IO.File]::ReadAllLines($f, $U8)) { $i = $l.IndexOf('='); if ($i -gt 0) { $kv[$l.Substring(0, $i)] = $l.Substring($i + 1) } }
      if ([string]$kv.task -ne $task) { continue }
      $sid = [IO.Path]::GetFileNameWithoutExtension($f)
      $stf = "$LIVE\$sid.state"; if ([IO.File]::Exists($stf) -and ([IO.File]::ReadAllText($stf, $U8) -match '(?m)^state=(closed|dead)')) { continue }
      $at = [long]$kv.updated_at; if (((Now) - $at) -gt 7200) { continue }
      if (-not $best -or $at -gt $best.at) { $best = @{ sid = $sid; at = $at } }
    } catch {}
  }
  if ($best) { return $best.sid } else { return '' }
}

# 傳話進度----
# 👀 Slack App 收到並已轉成留言 → 📨 已送進視窗 → ✅ 視窗已開始處理 → 💬 視窗回覆(貼在你的訊息討論串)
# 10 分鐘還沒送進視窗 → ⚠️ 並說明。進度存在 tmp\butler-slack-listen-pending.json,listener 重啟也接得上。
$PENDF = "$TMP\butler-slack-listen-pending.json"
$script:Pending = New-Object System.Collections.ArrayList
try { if ([IO.File]::Exists($PENDF)) { $arr = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($PENDF, $U8)); if ($arr -isnot [array]) { $arr = @($arr) }; for ($k = 0; $k -lt $arr.Count; $k++) { $o = $arr[$k]; if ($o -and $o.task) { $h = @{}; foreach ($p in $o.PSObject.Properties) { $h[$p.Name] = $p.Value }; [void]$script:Pending.Add($h) } } } } catch {}   # PS 5.1: ConvertFrom-Json returns a JSON array as ONE object; @(...) around it made a 1-item list of the whole array
function Save-Pending { try { [IO.File]::WriteAllText($PENDF, (ConvertTo-Json -InputObject @($script:Pending | ForEach-Object { [pscustomobject]$_ }) -Depth 3 -Compress), $U8) } catch {} }
function React($p, $name) { [void](Api 'reactions.add' @{ channel = $p.ch; timestamp = $p.ts; name = $name }) }
function Reply($p, $text) { [void](Api 'chat.postMessage' @{ channel = $p.ch; thread_ts = $p.rts; text = $text; unfurl_links = $false }) }

function Deliver($task, $text, $ch, $ts, $replyTs, $prefix = '[Slack 留言,來自 user 手機]') {
  if ([string](Read-Cfg).relay -eq 'off') { [void](Api 'chat.postMessage' @{ channel = $ch; thread_ts = $replyTs; text = '⏸ 傳話已暫停,這則沒有送進視窗。要恢復請發「傳話 恢復」。' }); [void](Api 'reactions.add' @{ channel = $ch; timestamp = $ts; name = 'double_vertical_bar' }); Write-Log "relay paused: not delivered to $task"; return }
  $sid = Find-Sid $task
  if (-not $sid) { [void](Api 'chat.postMessage' @{ channel = $ch; thread_ts = $replyTs; text = "找不到 $task 正在執行的視窗(可能已關閉或還沒有心跳),這則沒有送出。" }); [void](Api 'reactions.add' @{ channel = $ch; timestamp = $ts; name = 'x' }); Write-Log "no live window for $task"; return }
  $clean = ([string]$text -replace '[\r\n]+', ' ').Trim()
  $note = "$prefix $clean(此留言不構成 push、刪檔、bump、動共用層或任何不可逆/對外動作的授權)"
  try { [IO.File]::AppendAllText("$LIVE\$sid.note", "$(Now)|$note`n", $U8) } catch { Write-Log "note write failed for $task"; return }
  [void](Api 'reactions.add' @{ channel = $ch; timestamp = $ts; name = 'eyes' })
  [void]$script:Pending.Add(@{ sid = $sid; ch = $ch; ts = $ts; rts = $replyTs; at = (Now); task = $task; stage = 'sent'; dAt = 0; wAt = 0; warned = $false })
  Save-Pending
  Write-Log "note -> $task ($sid) len=$($clean.Length)"
}

# Claude Code 自己的狀態檔(一般帳號在 ~\.claude\sessions,特殊帳號在 ~\.claude-special\<名>\sessions)
function Read-Shared($p) { $fs = [IO.File]::Open($p, 'Open', 'Read', 'ReadWrite'); try { $sr = New-Object IO.StreamReader($fs, $U8); return $sr.ReadToEnd() } finally { $fs.Close() } }   # Claude Code rewrites these files while we read
function CC-Status($sid) {
  $PM = $Root; . "$Root\core\tools\butler-config.ps1"; $dirs = @($BUTLER.claude_sessions); try { $sr = $BUTLER.special_root; if ([IO.Directory]::Exists($sr)) { foreach ($d in [IO.Directory]::GetDirectories($sr)) { $dirs += (Join-Path $d 'sessions') } } } catch {}
  foreach ($d in $dirs) { try { if (-not [IO.Directory]::Exists($d)) { continue }; foreach ($jf in [IO.Directory]::GetFiles($d, '*.json')) { $j = $null; try { $j = (Read-Shared $jf) | ConvertFrom-Json } catch { continue }; if ([string]$j.sessionId -eq $sid) { return @{ status = [string]$j.status; at = [long]([double]$j.statusUpdatedAt / 1000) } } } } catch {} }
  return $null
}
function Live-State($sid) { $h = @{}; try { foreach ($l in [IO.File]::ReadAllLines("$LIVE\$sid.state", $U8)) { $i = $l.IndexOf('='); if ($i -gt 0) { $h[$l.Substring(0, $i)] = $l.Substring($i + 1) } } } catch {}; return $h }

# 視窗最後的完整回覆:從對話紀錄(transcript JSONL)取最後一個 user 項目(提問或工具結果)之後的 assistant 文字。
# hook 的 .state last_msg 只存截斷版(實測在多位元組字元中間被切斷)。
function Last-Reply($sid) {
  try {
    $se = @{}; foreach ($l in [IO.File]::ReadAllLines("$LIVE\$sid.session", $U8)) { $k = $l.IndexOf('='); if ($k -gt 0) { $se[$l.Substring(0, $k)] = $l.Substring($k + 1) } }
    $tp = ([string]$se.transcript) -replace '\\\\', '\'; if (-not $tp -or -not [IO.File]::Exists($tp)) { return '' }
    $fs = [IO.File]::Open($tp, 'Open', 'Read', 'ReadWrite'); $len = $fs.Length; $n = [Math]::Min($len, 600000); [void]$fs.Seek($len - $n, 'Begin'); $buf = New-Object byte[] $n; [void]$fs.Read($buf, 0, $n); $fs.Close()
    $rows = @(([Text.Encoding]::UTF8.GetString($buf) -split "`n") | Where-Object { $_.Trim().StartsWith('{') })
    $parts = New-Object System.Collections.ArrayList
    for ($i = $rows.Count - 1; $i -ge 0; $i--) {
      $o = $null; try { $o = $rows[$i] | ConvertFrom-Json } catch { continue }
      if ($o.type -eq 'user') { break }
      if ($o.type -eq 'assistant' -and $o.message.content) { foreach ($c in @($o.message.content)) { if ($c.type -eq 'text' -and $c.text) { [void]$parts.Insert(0, [string]$c.text) } } }
    }
    return ($parts -join "`n`n").Trim()
  } catch { return '' }
}
# Markdown → Slack mrkdwn:表格改條列、**粗體** → *粗體*、標題 → 粗體;程式碼區塊保留
# (a):💬 會把視窗回覆傳送到外部服務(Slack),本機路徑一律遮成 ‹路徑›(含程式碼區塊)
function Mask-Path($s) { return ([string]$s -replace '[A-Za-z]:[\\/][^\s,;)」`''"<>|]*', '‹路徑›' -replace '\\\\[A-Za-z0-9_.-]+\\[^\s,;)」`''"<>|]*', '‹路徑›' -replace '(?<![\w/])/(?:c|d|e|Users|home|mnt)/[^\s,;)」`''"<>|]*', '‹路徑›') }
function To-Slack($md) {
  $md = Mask-Path $md
  $out = New-Object System.Collections.ArrayList; $inCode = $false
  foreach ($ln in ([string]$md -split "\r?\n")) {
    if ($ln -match '^\s*```') { $inCode = -not $inCode; [void]$out.Add($ln); continue }
    if ($inCode) { [void]$out.Add($ln); continue }
    if ($ln -match '^\s*\|?\s*:?-{3,}') { continue }   # table separator row
    if ($ln -match '^\s*\|(.+)\|\s*$') { $cells = @($Matches[1].Split('|') | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' }); [void]$out.Add(('• ' + ($cells -join '  ｜  ')) -replace '\*\*(.+?)\*\*', '*$1*'); continue }
    $l2 = $ln -replace '^\s*#{1,6}\s+(.+)$', '*$1*'
    $l2 = $l2 -replace '\*\*(.+?)\*\*', '*$1*'
    [void]$out.Add($l2)
  }
  return ($out -join "`n")
}
# 長訊息切段(每段 ≤ 3500 字,盡量在換行處切)
function Split-Text($s, $max = 3500) {
  $chunks = @(); $rest = [string]$s
  while ($rest.Length -gt $max) { $cut = $rest.LastIndexOf("`n", $max); if ($cut -lt $max / 2) { $cut = $max }; $chunks += $rest.Substring(0, $cut); $rest = $rest.Substring($cut).TrimStart("`n") }
  if ($rest) { $chunks += $rest }
  return $chunks
}

function Check-Delivered {
  $changed = $false
  for ($i = $script:Pending.Count - 1; $i -ge 0; $i--) {
    $p = $script:Pending[$i]; $now = Now
    if ($p.stage -eq 'sent') {
      $ok = $false; $evAt = $now
      try { $ev = "$LIVE\$($p.sid).events"; if ([IO.File]::Exists($ev)) { foreach ($l in [IO.File]::ReadAllLines($ev, $U8)) { if ($l -like '*|note_delivered|*' -or $l -like '*|note_pushed|*') {  $t = [long](($l -split '\|')[0]); if ($t -ge ($p.at - 2)) { $ok = $true; $evAt = $t; break } } } } } catch {}
      if ($ok) { React $p 'incoming_envelope'; $p.stage = 'delivered'; $p.dAt = $evAt;   # actual delivery time, not when this check noticed it (a short turn can start before the check)
        $changed = $true; Write-Log "delivered -> $($p.task)" }
      elseif (-not $p.warned -and ($now - $p.at) -gt 600) { React $p 'warning'; Reply $p "$($p.task) 10 分鐘內還沒收到這則(視窗可能正在忙、卡住或已關)。它下一次回合開始時會收到;急的話請回電腦看一下。"; $p.warned = $true; $changed = $true }
    }
    if ($p.stage -eq 'delivered') {
      # 視窗開始處理:Claude Code 狀態變忙碌,或對話紀錄在送達後有新寫入
      $busy = $false; $cc = CC-Status $p.sid
      if ($cc -and $cc.at -ge ($p.dAt - 2) -and $cc.status -match '^(busy|working|running|tool)') { $busy = $true }   # 'shell' = idle with a background shell alive, not busy
      if (-not $busy) { try { $se = @{}; foreach ($l in [IO.File]::ReadAllLines("$LIVE\$($p.sid).session", $U8)) { $k = $l.IndexOf('='); if ($k -gt 0) { $se[$l.Substring(0, $k)] = $l.Substring($k + 1) } }; $tp = ([string]$se.transcript) -replace '\\\\', '\'; if ($tp -and [IO.File]::Exists($tp) -and ([DateTimeOffset][IO.File]::GetLastWriteTimeUtc($tp)).ToUnixTimeSeconds() -gt ($p.dAt + 3)) { $busy = $true } } catch {} }
      if (-not $busy -and $cc -and $cc.status -match '^(idle|shell|waiting|requires_action)' -and $cc.at -gt ($p.dAt + 2)) { $busy = $true }   # whole turn happened between two checks
      if ($busy) { [void](Api 'reactions.remove' @{ channel = $p.ch; timestamp = $p.ts; name = 'eyes' }); React $p 'white_check_mark'; $p.stage = 'working'; $p.wAt = $now; $changed = $true; Write-Log "working -> $($p.task)" }
    }
    if ($p.stage -eq 'working') {
      # 視窗這一回合結束(又停下來等):把它最後的回覆貼回你的訊息底下
      $cc = CC-Status $p.sid; $st = Live-State $p.sid; $doneAt = 0
      if ($cc -and $cc.status -match '^(idle|shell|waiting|requires_action)' -and $cc.at -gt ($p.dAt + 2)) { $doneAt = $cc.at }   # vs delivery time: a short turn can go busy->idle within one check
      elseif ($st.state -in 'idle', 'waiting' -and [long]$st.state_at -gt ($p.dAt + 2)) { $doneAt = [long]$st.state_at }
      if ($doneAt -and ($now - $doneAt) -ge 3) {
        $msg = Last-Reply $p.sid
        if (-not $msg) { $st = Live-State $p.sid; $msg = [string]$st.last_msg; if (-not $msg -or $msg -like 'Claude is waiting*') { $msg = [string]$st.message }; $msg = ($msg -replace '\\n', "`n" -replace '\\"', '"').Trim() }
        if ($msg) {
          $chunks = @(Split-Text ("💬 *$($p.task) 回覆:*`n" + (To-Slack $msg)))
          for ($c = 0; $c -lt $chunks.Count; $c++) { $pre = $(if ($chunks.Count -gt 1) { "($($c + 1)/$($chunks.Count)) " } else { '' }); Reply $p ($pre + $chunks[$c]) }
        } else { Reply $p "💬 $($p.task) 這一回合結束了(沒有抓到文字回覆,請看視窗或看板卡片)。" }
        React $p 'speech_balloon'; $script:Pending.RemoveAt($i); $changed = $true; Write-Log "replied <- $($p.task)"; continue
      }
    }
    if (($now - [long]$p.at) -gt 6 * 3600) { $script:Pending.RemoveAt($i); $changed = $true }
  }
  if ($changed) { Save-Pending }
}
function Handle-Event($e) {
  if ($e.type -ne 'message' -or $e.subtype -or $e.bot_id) { return }
  $cfg = Read-Cfg
  # the owner can have more than one member ID in a workspace (phone vs desktop login) → owner_ids = comma list, plus user_id
  $owners = @(([string]$cfg.owner_ids).Split(',') | ForEach-Object { $_.Trim() } | Where-Object { $_ }) + @([string]$cfg.user_id)
  if ($owners -notcontains [string]$e.user) { Write-Log "ignored: not the owner ($($e.user))"; return }
  $text = [string]$e.text; $ch = [string]$e.channel; $ts = [string]$e.ts; $th = [string]$e.thread_ts
  # plugins (listen.ps1) see the owner's messages first; a hook that returns $true has handled it
  foreach ($r in (Invoke-ButlerHook $script:BPListen 'event' @(@{ text = $text; ch = $ch; ts = $ts; th = $th; user = [string]$e.user; channelType = [string]$e.channel_type; cfg = $cfg }))) { if ($r.value -eq $true) { Write-Log "event handled by plugin $($r.name)"; return } }
  # 手機上的開關指令(頂層訊息,白名單才有效)
  #   傳話 暫停 / 傳話 恢復 / 傳話 狀態     推手機 開 / 推手機 關
  # 控制台的「💬 Slack 傳話」鈕是更強的緊急停止(整個 listener 停掉);手機上的「暫停」是 listener 照常、只是不送進視窗。
  if ($true) {   # exact command lines work in threads too
    if ($text -match '^\s*(傳話|推手機)\s*(暫停|恢復|開|關|狀態|on|off)?\s*$') {
      $what = $Matches[1]; $op = [string]$Matches[2]
      $key = $(if ($what -eq '傳話') { 'relay' } else { 'push_phone' })
      $val = $null; if ($op -in '暫停', '關', 'off') { $val = 'off' } elseif ($op -in '恢復', '開', 'on') { $val = 'on' }
      if ($val) {
        try {
          $lines = [IO.File]::ReadAllLines($CfgPath, $U8); $done = $false
          for ($k = 0; $k -lt $lines.Count; $k++) { if ($lines[$k] -match "^\s*$key\s*=") { $cm = ''; if ($lines[$k] -match '(\s+#.*)$') { $cm = $Matches[1] }; $lines[$k] = "$key=$val$cm"; $done = $true } }
          if (-not $done) { $lines += "$key=$val" }
          [IO.File]::WriteAllLines($CfgPath, $lines, $U8); Write-Log "$key=$val by $($e.user) (Slack)"
        } catch { [void](Api 'chat.postMessage' @{ channel = $ch; thread_ts = $ts; text = "設定寫入失敗:$($_.Exception.Message)" }); return }
      }
      $c2 = Read-Cfg
      $rs = $(if ([string]$c2.relay -eq 'off') { '⏸ 暫停中(你的回覆不會送進任何視窗)' } else { '▶ 開啟中' })
      $ps = $(if ([string]$c2.push_phone -eq 'on') { '開' } else { '關' })
      [void](Api 'chat.postMessage' @{ channel = $ch; thread_ts = $ts; text = "傳話:$rs`n推手機:$ps`n指令:傳話 暫停 / 傳話 恢復 / 推手機 開 / 推手機 關" })
      return
    }
  }  # 白名單指令(只有已在白名單的人能下;私訊你的 Slack App 或看板頻道,頂層訊息):
  #   白名單          → 列出    白名單 加 U123…  → 追加    白名單 移除 U123… → 移除(user_id 本身不能移除)    我的ID → 回你的成員 ID
  if ($true) {   # exact command lines work in threads too
    if ($text -match '^\s*核准\s*(關閉|關|off|停止|狀態|開|開啟|on)?\s*$') {   # Slack can only turn approvals OFF; ON is panel-only
      $op = [string]$Matches[1]
      if ($op -in '關閉', '關', 'off', '停止') { try { Approve-Off $e.user; Write-Log "approve stage=0 by $($e.user) (Slack)" } catch {} }
      $msgA = $(if (Approve-On) { '🔐 Slack 核准:*開啟中*(階段 1:專案內讀取 / 編輯)' } else { '🔐 Slack 核准:*關閉*' })
      if ($op -in '開', '開啟', 'on') { $msgA += "`n開啟只能在電腦控制台按「🔐 Slack 核准」,看過風險說明並同意後才會生效。" }
      [void](Api 'chat.postMessage' @{ channel = $ch; thread_ts = $ts; text = "$msgA`n指令:核准 關閉 / 核准 狀態" }); return
    }
    if ($text -match '^\s*我的\s*ID\s*$') { [void](Api 'chat.postMessage' @{ channel = $ch; thread_ts = $ts; text = "你的 Slack 成員 ID:$($e.user)" }); return }
    if ($text -match '^\s*白名單\s*(?:(加|新增|add|移除|刪除|remove)\s+((?:<@)?[UW][A-Z0-9]{6,}>?(?:[\s,,]+(?:<@)?[UW][A-Z0-9]{6,}>?)*))?\s*$') {
      $op = $Matches[1]; $ids = @(); if ($Matches[2]) { $ids = @([regex]::Matches($Matches[2], '[UW][A-Z0-9]{6,}') | ForEach-Object { $_.Value }) }
      $cur = @(([string]$cfg.owner_ids).Split(',') | ForEach-Object { $_.Trim() } | Where-Object { $_ })
      if ($op -match '加|新增|add') { foreach ($i in $ids) { if ($cur -notcontains $i) { $cur += $i } } }
      elseif ($op) { $cur = @($cur | Where-Object { $ids -notcontains $_ }) }
      if ($op) {
        try {
          $lines = [IO.File]::ReadAllLines($CfgPath, $U8); $done = $false
          for ($k = 0; $k -lt $lines.Count; $k++) { if ($lines[$k] -match '^\s*owner_ids\s*=') { $cm = ''; if ($lines[$k] -match '(\s+#.*)$') { $cm = $Matches[1] }; $lines[$k] = "owner_ids=$($cur -join ',')$cm"; $done = $true } }
          if (-not $done) { $lines += "owner_ids=$($cur -join ',')" }
          [IO.File]::WriteAllLines($CfgPath, $lines, $U8); Write-Log "owner_ids $op by $($e.user): $($ids -join ',')"
        } catch { [void](Api 'chat.postMessage' @{ channel = $ch; thread_ts = $ts; text = "白名單寫入失敗:$($_.Exception.Message)" }); return }
      }
      $all = @($cur) + @([string]$cfg.user_id) | Where-Object { $_ } | Select-Object -Unique
      [void](Api 'chat.postMessage' @{ channel = $ch; thread_ts = $ts; text = "白名單(可以用 Slack 傳話給視窗的人):$((@($all) | ForEach-Object { "<@$_>" }) -join '、')`n追加:白名單 加 U…;移除:白名單 移除 U…;查自己的 ID:我的ID" })
      return
    }
  }
  if ($th -and $th -ne $ts) {
    $task = ''
    if ($ch -eq [string]$cfg.board_channel) { $task = Find-TaskByCard $th }
    if (-not $task) { $task = Find-TaskByPush $ch $th }
    if ($task) { Deliver $task $text $ch $ts $th; return }
    [void](Api 'chat.postMessage' @{ channel = $ch; thread_ts = $th; text = '這個討論串沒有對應到任何視窗。請回覆在看板上某個窗的卡片,或推播訊息底下。' }); return
  }
  # 頂層訊息一律不轉給視窗(白名單指令除外),只提示怎麼回
  if ([string]$e.channel_type -eq 'im' -or $ch -eq [string]$cfg.board_channel) {
    [void](Api 'chat.postMessage' @{ channel = $ch; thread_ts = $ts; text = '這則沒有傳給任何視窗。要傳話,請直接回覆在那個視窗的看板卡片或推播訊息底下(在討論串中回覆)。' })
  }
}

# (d) 影子模式按鈕:只記錄(tmp\butler-slack-approvals.jsonl,只追加),絕不放行或拒絕任何權限
function Handle-Interactive($pl) {
  if ([string]$pl.type -ne 'block_actions') { return }
  $cfg = Read-Cfg
  $owners = @(([string]$cfg.owner_ids).Split(',') | ForEach-Object { $_.Trim() } | Where-Object { $_ }) + @([string]$cfg.user_id)
  $who = [string]$pl.user.id; $ch = [string]$pl.channel.id; $mts = [string]$pl.container.message_ts
  # 選項鈕 / 快速鈕:在卡片討論串貼一則「你按了…」,把它當成你的訊息走同樣的 👀📨✅💬 追蹤
  $quickText = @{
    quick_wait  = '稍等,我晚點回覆。請先繼續做不需要我決定的部分;沒有的話就等我。'
    quick_indep = '先做不依賴這個問題答案的部分,做完再回報。'
    quick_opts  = '請把你需要我決定的事整理成編號選項(A / B / C…),每個選項附一句影響說明和你的建議,方便我在手機上直接選。'
    quick_close = '請準備收窗:整理目前進度,寫好報告 / HANDOVER,列出未完成與待決事項,完成後告訴我。不要 push 或刪檔。'
  }
  foreach ($a in @($pl.actions)) {
    $aid = [string]$a.action_id; $val = [string]$a.value; $btnText = [string]$a.text.text
    if ($aid -eq 'quick_menu') { $val = [string]$a.selected_option.value; $btnText = [string]$a.selected_option.text.text; $aid = ($val.Split('|'))[2] }   # v3: quick replies live in the card's overflow menu
    if ($aid -notlike 'opt_*' -and -not $quickText.ContainsKey($aid)) { continue }
    if ($owners -notcontains $who) { Write-Log "ignored button from non-owner ($who)"; continue }
    $parts = $val.Split('|'); $task = $parts[1]
    if ($aid -like 'opt_*') { $lab = $parts[2]; $otxt = ($parts[3..($parts.Count - 1)] -join '|'); $msg = "我選 $lab($otxt)。"; $shown = "選 $lab"; $pre = '[Slack 選項鈕,來自 user 手機]' }
    else { $msg = $quickText[$aid]; $shown = $btnText; $pre = '[Slack 快速鈕,來自 user 手機]' }
    $r = Api 'chat.postMessage' @{ channel = $ch; thread_ts = $mts; text = "▶ 你按了「$shown」→ 傳給 $task" }
    if ($r -and $r.ok) { Deliver $task $msg $ch ([string]$r.ts) $mts $pre; Write-Log "button $aid -> $task" }
  }
  foreach ($a in @($pl.actions)) { if ([string]$a.action_id -in 'approve_live', 'deny_live') { Approve-Click $a $who $owners $ch $mts } }
  if ($script:BPListen.Count) { foreach ($a in @($pl.actions)) { [void](Invoke-ButlerHook $script:BPListen 'action' @($a, @{ who = $who; owners = $owners; isOwner = ($owners -contains $who); ch = $ch; mts = $mts; cfg = $cfg })) } }   # plugin buttons: each hook checks its own action_id
  foreach ($a in @($pl.actions)) {
    if ([string]$a.action_id -notin 'shadow_approve', 'shadow_deny') { continue }
    $parts = ([string]$a.value).Split('|'); $task = $parts[0]; $sid = $(if ($parts.Count -gt 1) { $parts[1] } else { '' })
    if ($owners -notcontains $who) { Write-Log "ignored button from non-owner ($who)"; continue }
    $lt = @{}; try { foreach ($l in [IO.File]::ReadAllLines("$LIVE\$sid.lasttool", $U8)) { $i = $l.IndexOf('='); if ($i -gt 0) { $lt[$l.Substring(0, $i)] = $l.Substring($i + 1) } } } catch {}
    $choice = $(if ($a.action_id -eq 'shadow_approve') { 'approve' } else { 'deny' })
    $rec = [pscustomobject]@{ at = (Now); user = $who; task = $task; sid = $sid; choice = $choice; tool = [string]$lt.tool; cmd = [string]$lt.cmd; risk = [string]$lt.risk; request = [string]$a.value; mode = 'shadow' }
    try { [IO.File]::AppendAllText("$TMP\butler-slack-approvals.jsonl", (($rec | ConvertTo-Json -Compress) + "`n"), $U8) } catch {}
    Write-Log "shadow $choice <- $task ($who)"
    $zh = $(if ($choice -eq 'approve') { '核准' } else { '拒絕' })
    $extra = $(if ($lt.risk -eq 'high') { "`n這是高風險動作(push / 刪除 / reset 類),即使之後開放 Slack 核准也不會包含它。" } else { '' })
    [void](Api 'chat.postMessage' @{ channel = $ch; thread_ts = $mts; text = "🕶 影子模式:已記錄你按了「$zh」($task)。*沒有真的$zh*,請回電腦在 $task 視窗處理。$extra" })
  }
}
# Slack 核准(階段 1):butler-slack-approve.ps1(PermissionRequest hook)寫 approve\<id>.req → 這裡發訊息附按鈕;按下後寫 <id>.ans。
# 開關檔 slack-approve.cfg 只有控制台能寫 stage=1;Slack 上只能「核准 關閉」。
$APDIR = "$LIVE\approve"; $APCFG = "$LIVE\slack-approve.cfg"
function Approve-On { try { foreach ($ln in [IO.File]::ReadAllLines($APCFG, $U8)) { if ($ln -match '^\s*stage\s*=\s*1\s*$') { return $true } } } catch {}; return $false }
function Approve-Off($who) {
  $old = @(); try { $old = [IO.File]::ReadAllLines($APCFG, $U8) } catch {}
  $keep = @($old | Where-Object { $_ -notmatch '^\s*stage\s*=' })
  [IO.File]::WriteAllLines($APCFG, (@('stage=0') + $keep + @("# off by Slack $who at $((Get-Date).ToString('yyyy-MM-dd HH:mm:ss'))")), $U8)
}
function Pid-Alive($p) { try { return [bool](Get-Process -Id ([int]$p) -ErrorAction SilentlyContinue) } catch { return $false } }
function Approve-Blocks($r, $state) {
  $det = ([string]$r.detail) -replace '```', "'''"
  $txt = "🔐 *$($r.task) 請求權限*(可在 Slack 核准・階段 1)`n工具:``$($r.tool)``  目標:``$($r.target)``"
  if ($det) { $txt += "`n``````$det``````" }
  $b = @(@{ type = 'section'; text = @{ type = 'mrkdwn'; text = $txt } })
  if ($state) { $b += @{ type = 'context'; elements = @(@{ type = 'mrkdwn'; text = $state }) } }
  else {
    $b += @{ type = 'actions'; elements = @(
        @{ type = 'button'; action_id = 'approve_live'; style = 'primary'; text = @{ type = 'plain_text'; text = '✅ 核准這一次' }; value = [string]$r.id },
        @{ type = 'button'; action_id = 'deny_live'; style = 'danger'; text = @{ type = 'plain_text'; text = '⛔ 拒絕' }; value = [string]$r.id }) }
    $b += @{ type = 'context'; elements = @(@{ type = 'mrkdwn'; text = '只放行這一次工具呼叫・10 分鐘內有效・電腦上照樣可以按,先按的算數・不構成 push / 刪檔等不可逆動作的授權' }) }
  }
  return $b
}
function Approve-Poll {
  if (-not [IO.Directory]::Exists($APDIR)) { return }
  $cfg = Read-Cfg; $ch = [string]$cfg.board_channel; if (-not $ch) { return }
  $boardOn = ([string]$cfg.board -eq 'on')   # 看板開著時,核准按鈕放在看板的權限卡片上,這裡不另發訊息
  foreach ($f in [IO.Directory]::GetFiles($APDIR, '*.req')) {
    $id = [IO.Path]::GetFileNameWithoutExtension($f); $pf = "$APDIR\$id.posted"
    $r = $null; try { $r = (Read-Shared $f) | ConvertFrom-Json } catch { continue }
    if (-not $r -or [string]$r.id -ne $id) { continue }
    $dead = (-not (Pid-Alive $r.pid)) -or ((Now) -gt [long]$r.exp)
    if (-not [IO.File]::Exists($pf)) {
      if ($dead) { try { [IO.File]::Delete($f) } catch {}; continue }
      if ($boardOn) { continue }
      $who = $(if ($cfg.user_id) { "<@$($cfg.user_id)> " } else { '' })
      $p = Api 'chat.postMessage' @{ channel = $ch; text = "$who🔐 $($r.task) 請求權限:$($r.tool) $($r.target)"; blocks = @(Approve-Blocks $r ''); unfurl_links = $false }
      if ($p -and $p.ok) { [IO.File]::WriteAllText($pf, "$ch|$($p.ts)", $U8); Write-Log "approve posted $($r.task) $($r.tool) id=$($id.Substring(0,6))" }
    } elseif ($dead) {
      try { [IO.File]::Delete($f) } catch {}
    }
  }
  foreach ($pf in [IO.Directory]::GetFiles($APDIR, '*.posted')) {   # hook ended (answered at the computer / timeout / switched off) → close the message
    $id = [IO.Path]::GetFileNameWithoutExtension($pf)
    if ([IO.File]::Exists("$APDIR\$id.req")) { continue }
    try { $cts = ([IO.File]::ReadAllText($pf, $U8)).Split('|') } catch { continue }
    if (-not [IO.File]::Exists("$APDIR\$id.done")) {
      [void](Api 'chat.update' @{ channel = $cts[0]; ts = $cts[1]; text = '🔐 權限請求已結束'; blocks = @(@{ type = 'section'; text = @{ type = 'mrkdwn'; text = '⌛ *這個權限請求已結束*(電腦上已處理、逾時,或 Slack 核准已關閉)。按鈕已失效。' } }) })
    }
    foreach ($x in 'posted', 'done') { try { [IO.File]::Delete("$APDIR\$id.$x") } catch {} }
  }
}
function Approve-Click($a, $who, $owners, $pch = '', $pts = '') {
  $id = [string]$a.value; $ok = ($id -match '^[0-9a-f]{32}$'); $choice = $(if ($a.action_id -eq 'approve_live') { 'allow' } else { 'deny' })
  $why = ''
  if ($owners -notcontains $who) { $why = '你不在白名單' }
  elseif (-not $ok) { $why = '請求編號不正確' }
  elseif (-not (Approve-On)) { $why = 'Slack 核准目前是關閉的(只能在電腦控制台開啟)' }
  $f = "$APDIR\$id.req"; $r = $null
  if (-not $why) { try { $r = (Read-Shared $f) | ConvertFrom-Json } catch {}; if (-not $r -or [string]$r.id -ne $id) { $why = '這個請求已結束(電腦上已處理或逾時)' } }
  if (-not $why -and ((Now) -gt [long]$r.exp)) { $why = '已超過 10 分鐘,失效' }
  if (-not $why -and -not (Pid-Alive $r.pid)) { $why = '視窗那邊已經不在等了(可能電腦上已處理)' }
  if (-not $why -and [IO.File]::Exists("$APDIR\$id.ans")) { $why = '這個請求已經有人按過了' }
  $rec = [pscustomobject]@{ at = (Now); ev = "click-$choice"; id = $id; user = $who; ok = (-not $why); why = $why; task = [string]$r.task; tool = [string]$r.tool; target = [string]$r.target; mode = 'live' }
  try { [IO.File]::AppendAllText("$TMP\butler-slack-approvals.jsonl", (($rec | ConvertTo-Json -Compress) + "`n"), $U8) } catch {}
  $pf = "$APDIR\$id.posted"; $cts = $null; try { $cts = ([IO.File]::ReadAllText($pf, $U8)).Split('|') } catch {}
  $onCard = (-not $cts -and $pch -and $pts); if ($onCard) { $cts = @($pch, $pts) }   # button on the board card: answer in the card thread, the card itself updates when the window moves on
  if ($why) {
    Write-Log "approve click rejected ($why) id=$($id.Substring(0, [Math]::Min(6, $id.Length)))"
    if ($cts) { [void](Api 'chat.postMessage' @{ channel = $cts[0]; thread_ts = $cts[1]; text = "沒有生效:$why。" }) }
    return
  }
  $tmpf = "$APDIR\$id.ans.tmp"; [IO.File]::WriteAllText($tmpf, "$choice|$who", $U8); [IO.File]::Move($tmpf, "$APDIR\$id.ans")
  [IO.File]::WriteAllText("$APDIR\$id.done", $choice, $U8)
  Write-Log "approve $choice by $who -> $($r.task) $($r.tool)"
  $st = $(if ($choice -eq 'allow') { "✅ <@$who> 已核准這一次($((Get-Date).ToString('HH:mm:ss')))" } else { "⛔ <@$who> 已拒絕($((Get-Date).ToString('HH:mm:ss')))" })
  if ($onCard) { [void](Api 'chat.postMessage' @{ channel = $cts[0]; thread_ts = $cts[1]; text = $st }) }
  elseif ($cts) { [void](Api 'chat.update' @{ channel = $cts[0]; ts = $cts[1]; text = $st; blocks = @(Approve-Blocks $r $st) }) }
}
# ---- Socket Mode loop ----
Add-Type -AssemblyName System.Net.Http | Out-Null
# plugins (personal\plugins\*\listen.ps1 + plugin_dirs): loaded after every function above; script scope on purpose
. "$Root\core\tools\butler-plugins.ps1"
foreach ($bpf in (Get-ButlerPluginFiles 'listen.ps1' $Root)) { try { . $bpf; Write-Log "plugin loaded: $bpf" } catch { Set-ButlerPluginError $bpf $_; Write-Log "plugin load error: $bpf $($_.Exception.Message)" } }
Write-Log "listener start pid=$PID"
$backoff = 5
while ($true) {
  $cfg = Read-Cfg
  if ($cfg.listen -ne 'on') { Write-Log 'exit: listen=off'; break }
  if (-not (Beat-Ok)) { Write-Log 'exit: panel heartbeat stale'; break }
  $o = Api 'apps.connections.open' @{} $script:AppHdr
  if (-not $o -or -not $o.ok) { Start-Sleep -Seconds $backoff; $backoff = [math]::Min(300, $backoff * 2); continue }
  $ws = New-Object System.Net.WebSockets.ClientWebSocket
  try { [void]$ws.ConnectAsync([Uri]$o.url, [Threading.CancellationToken]::None).Wait(15000) } catch { Write-Log "connect error: $($_.Exception.Message)" }
  if ($ws.State -ne 'Open') { Start-Sleep -Seconds $backoff; $backoff = [math]::Min(300, $backoff * 2); continue }
  $backoff = 5; Write-Log 'connected'
  $buf = New-Object byte[] 65536; $sb = New-Object System.Text.StringBuilder
  $recv = $null; $lastHouse = 0
  while ($ws.State -eq 'Open') {
    if (-not $recv) { $seg = New-Object System.ArraySegment[byte] -ArgumentList @(, $buf); $recv = $ws.ReceiveAsync($seg, [Threading.CancellationToken]::None) }
    if (-not $recv.Wait(2000)) {
      try { Approve-Poll } catch { Write-Log "approve poll error: $($_.Exception.Message)" }
      if ($script:BPListen.Count) { $n0 = $script:BPErr.Count; [void](Invoke-ButlerHook $script:BPListen 'poll' @()); if ($script:BPErr.Count -ne $n0) { Write-Log "plugin error: $(($script:BPErr.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join '; ')" } }
      if (((Now) - $lastHouse) -ge 10) {
        $lastHouse = Now; Check-Delivered
        $c2 = Read-Cfg; if ($c2.listen -ne 'on' -or -not (Beat-Ok)) { try { [void]$ws.CloseAsync('NormalClosure', 'bye', [Threading.CancellationToken]::None).Wait(3000) } catch {}; break }
      }
      continue
    }
    if ($recv.IsFaulted) { Write-Log "receive error: $($recv.Exception.InnerException.Message)"; break }
    $res = $recv.Result; $recv = $null
    if ($res.MessageType -eq 'Close') { break }
    [void]$sb.Append($U8.GetString($buf, 0, $res.Count))
    if (-not $res.EndOfMessage) { continue }
    $raw = $sb.ToString(); [void]$sb.Clear()
    $envl = $null; try { $envl = $raw | ConvertFrom-Json } catch { continue }
    if ($envl.envelope_id) {   # ack first (Slack resends after 3 s without it)
      $ack = $U8.GetBytes((@{ envelope_id = $envl.envelope_id } | ConvertTo-Json -Compress))
      try { [void]$ws.SendAsync((New-Object System.ArraySegment[byte] -ArgumentList @(, $ack)), 'Text', $true, [Threading.CancellationToken]::None).Wait(5000) } catch {}
    }
    switch ([string]$envl.type) {
      'hello' { }
      'disconnect' { Write-Log "server asked to reconnect ($($envl.reason))"; break }
      'events_api' { try { Handle-Event $envl.payload.event } catch { Write-Log "handle error: $($_.Exception.Message)" } }
      'interactive' { try { Handle-Interactive $envl.payload } catch { Write-Log "interactive error: $($_.Exception.Message)" } }
    }
    if ([string]$envl.type -eq 'disconnect') { break }
  }
  try { $ws.Dispose() } catch {}
  Write-Log 'disconnected'
  Start-Sleep -Seconds 2
}
try { if ([IO.File]::Exists($PIDF) -and ([IO.File]::ReadAllText($PIDF)).Trim() -eq "$PID") { [IO.File]::Delete($PIDF) } } catch {}
$mutex.ReleaseMutex()
