# Slack 第 1 階段:推手機(單向)。由 butler-live-ui.ps1 dot-source。
# 只看 user 手動切的「推手機」開關(slack.cfg push_phone),不看鍵盤滑鼠閒置。
# - enabled=off 時一律試跑:訊息只寫 tmp\butler-slack.log,不連網。enabled=on 才真的送。
# - 發送交給 addons\slack\butler-slack.ps1 在背景執行;token 只由該腳本讀,本模組不碰。
# - 不經 Claude、不耗 token。Slack 上的任何回覆都不構成授權。

$script:SlackCfgPath = "$PM\coordination\live\slack.cfg"
$script:SlackLedgerPath = "$PM\tmp\butler-slack-sent.json"
$script:SlackOutDir = "$PM\tmp\butler-slack-out"
$script:SlackLogPath = "$PM\tmp\butler-slack.log"
$script:SlackCfg = $null; $script:SlackCfgAt = [DateTime]::MinValue
$script:SlackLedger = $null
$script:SlackSentTimes = New-Object System.Collections.ArrayList   # rate guard (epochs of recent sends)
$script:SlackBtn = $null; $script:MascotPushMI = $null; $script:MasterBtn = $null; $script:MascotPushSep = $null

$script:SlackCfgTemplate = @'
# butler-slack 設定(控制台每 5 秒讀一次,改完不用重啟)
slack=off            # Slack 總開關(控制台「🔌 Slack」):off = 所有 Slack 選項收起、相關程式不跑
enabled=off          # on 才真的連 Slack;off = 試跑,訊息只寫 tmp\butler-slack.log
push_phone=off       # 推手機開關(控制台頂列按鈕、角色右鍵切換)
user_id=             # 你的 Slack 成員 ID(U 開頭;Slack 個人檔案 → ⋮ → 複製成員 ID)
yellow_after_min=20  # 黃色件(需你決定)等滿幾分才推
digest_min=60        # 開關打開期間,「目前等你 N 件」彙總最短間隔(分)
quiet=               # 勿擾時段,例 22:00-08:00:這段只推紅色
board=off            # 任務看板(Phase A):off / dryrun(只寫 tmp\butler-slack.log)/ on
board_channel=       # 看板頻道 ID(C 開頭;頻道名稱 → 頻道詳細資訊最下方)
listen=off           # Slack → 視窗留言(Socket Mode):on / off;需 %USERPROFILE%\.butler-slack\app-token
slim=off             # 短訊息與總覽:on / off(下面三個在控制台「🧩 Slack 選項」開)
ask_buttons=off      # 選項題按鈕
pushq=off            # 推送清單
approve_all=off      # 全部核准
# bot token 不放這裡:放 %USERPROFILE%\.butler-slack\bot-token(只有 addons\slack\butler-slack.ps1 會讀)
'@

function Slack-EnsureCfg {
  try { if (-not [IO.File]::Exists($script:SlackCfgPath)) { [IO.File]::WriteAllText($script:SlackCfgPath, $script:SlackCfgTemplate.Replace("`r`n", "`n").Replace("`n", "`r`n"), $U8) } } catch {}
}

function Slack-Cfg {
  try {
    Slack-EnsureCfg
    $t = [IO.File]::GetLastWriteTime($script:SlackCfgPath)
    if ($script:SlackCfg -and $t -eq $script:SlackCfgAt) { return $script:SlackCfg }
    $h = @{ enabled = 'off'; push_phone = 'off'; user_id = ''; yellow_after_min = '20'; digest_min = '60'; quiet = '' }
    foreach ($ln in [IO.File]::ReadAllLines($script:SlackCfgPath, $U8)) {
      $l = ($ln -replace '#.*$', '').Trim(); if ($l -notmatch '^([A-Za-z_]+)\s*=\s*(.*)$') { continue }
      $h[$Matches[1].ToLower()] = $Matches[2].Trim()
    }
    # 總開關:沒寫過這一項的舊設定檔,有在用 Slack 的當成開,其餘當成關;關的時候底下三項一律視為關
    if ([string]$h.slack -notin 'on', 'off') { $h.slack = $(if ('on' -in $h.enabled, $h.push_phone, [string]$h.listen -or [string]$h.board -in 'on', 'dryrun') { 'on' } else { 'off' }) }
    if ($h.slack -eq 'off') { foreach ($sk in 'listen', 'push_phone', 'board') { $h[$sk] = 'off' } }
    $script:SlackCfg = $h; $script:SlackCfgAt = $t
  } catch { if (-not $script:SlackCfg) { $script:SlackCfg = @{ enabled = 'off'; push_phone = 'off'; user_id = ''; yellow_after_min = '20'; digest_min = '60'; quiet = '' } } }
  return $script:SlackCfg
}

function Slack-SetKey($key, $val) {
  Slack-EnsureCfg
  $lines = [Collections.Generic.List[string]]::new([IO.File]::ReadAllLines($script:SlackCfgPath, $U8)); $done = $false
  for ($i = 0; $i -lt $lines.Count; $i++) {
    if ($lines[$i] -match "^\s*$key\s*=") {
      $cm = ''; if ($lines[$i] -match '(\s+#.*)$') { $cm = $Matches[1] }
      $lines[$i] = "$key=$val$cm"; $done = $true; break
    }
  }
  if (-not $done) { $lines.Add("$key=$val") }
  [IO.File]::WriteAllLines($script:SlackCfgPath, $lines, $U8)
  $script:SlackCfgAt = [DateTime]::MinValue
  if ($val -eq 'off' -and $key -in 'listen', 'relay', 'pushq') { Tkt-Void }
}

# ---- Slack 總開關:沒啟用的人只看到這一顆,其他 Slack 選項都收起來 ----
function Slack-On { return ([string](Slack-Cfg).slack -eq 'on') }
function Master-BtnText { return $(if (Slack-On) { '🔌 Slack:開' } else { '🔌 Slack:關' }) }
function Slack-Vis {   # 依總開關顯示 / 收起。設定檔被手動改過也會跟上
  $v = $(if (Slack-On) { 'Visible' } else { 'Collapsed' })
  foreach ($vb in $script:SlackBtn, $script:ListenBtn, $script:ApproveBtn, $script:OptBtn, $script:MascotPushMI, $script:MascotPushSep) { if ($vb -and "$($vb.Visibility)" -ne $v) { $vb.Visibility = $v } }
  if ($script:MasterBtn) { Tog-Set $script:MasterBtn (Master-BtnText) }
}
function Slack-SetMaster($on) {
  # 關:記下傳話 / 推手機 / 看板原本的狀態再寫成 off,傳話程式與核准掛鉤只認這幾項,會自己停。開:還原記下的狀態。核准與選項的設定不動
  $c0 = Slack-Cfg; $keys = 'listen', 'push_phone', 'board'
  if ($on) {
    $was = @(([string]$c0.slack_was).Split(',') | ForEach-Object { $_.Trim() } | Where-Object { $_ -match '^(listen|push_phone):on$|^board:(on|dryrun)$' })
    Slack-SetKey 'slack' 'on'; Slack-SetKey 'slack_was' ''
    foreach ($w in $was) { $kv = $w.Split(':'); if ($kv[0] -eq 'push_phone') { Slack-SetPush $true } else { Slack-SetKey $kv[0] $kv[1] } }
  } elseif ([string]$c0.slack -ne 'off') {
    $was = @($keys | Where-Object { [string]$c0[$_] -in 'on', 'dryrun' } | ForEach-Object { "$($_):$($c0[$_])" })
    Slack-SetKey 'slack_was' ($was -join ',')
    foreach ($k in $keys) { if ([string]$c0[$k] -in 'on', 'dryrun') { Slack-SetKey $k 'off' } }
    Slack-SetKey 'slack' 'off'
  }
  $script:ListenCheckAt = 0; $script:ListenFails = 0; $script:ListenSpawnAt = 0
  Slack-Log "slack=$(if ($on) { 'on' } else { 'off' }) (panel button) was=$($was -join ',')"
  Slack-Vis; Slack-UiRefresh
  try { Tog-Set $script:ListenBtn (Listen-BtnText) } catch {}
  if (Get-Command Flash -ErrorAction SilentlyContinue) { Flash $(if (-not $on) { 'Slack 已停用:選項已收起,約 10 秒內停止接收。設定都還在,再開會還原。' } elseif ($was.Count) { 'Slack 已啟用,並還原上次的設定。' } else { 'Slack 已啟用:右邊多出 Slack 選項,請自行打開要用的。' }) }
}
function Slack-PushOn { return ((Slack-Cfg).push_phone -eq 'on') }
function Slack-Live { return ((Slack-Cfg).enabled -eq 'on') }

function Slack-Log($text) {
  try { [IO.File]::AppendAllText($script:SlackLogPath, "$((Get-Date).ToString('MM-dd HH:mm:ss')) [panel] $text`r`n", $U8) } catch {}
}

# ---- ledger: key -> epoch sent; 'digest' / 'digestSig' kept too. Pruned after 3 days. ----
function Slack-Ledger {
  if ($script:SlackLedger) { return $script:SlackLedger }
  $h = @{}
  try {
    if ([IO.File]::Exists($script:SlackLedgerPath)) {
      $o = [IO.File]::ReadAllText($script:SlackLedgerPath, $U8) | ConvertFrom-Json
      foreach ($p in $o.PSObject.Properties) { $h[$p.Name] = $p.Value }
    }
  } catch {}
  $script:SlackLedger = $h; return $h
}
function Slack-SaveLedger {
  $h = Slack-Ledger; $cut = (NowEpoch) - 3 * 86400
  foreach ($k in @($h.Keys)) { if ($k -match '^(red|yel)\|' -and [long]$h[$k] -lt $cut) { $h.Remove($k) } }
  try { [IO.File]::WriteAllText($script:SlackLedgerPath, ([pscustomobject]$h | ConvertTo-Json -Compress), $U8) } catch {}
}

function Slack-InQuiet {
  $q = (Slack-Cfg).quiet; if ($q -notmatch '^(\d{1,2}):(\d{2})\s*-\s*(\d{1,2}):(\d{2})$') { return $false }
  $a = [int]$Matches[1] * 60 + [int]$Matches[2]; $b = [int]$Matches[3] * 60 + [int]$Matches[4]
  $n = (Get-Date).Hour * 60 + (Get-Date).Minute
  if ($a -le $b) { return ($n -ge $a -and $n -lt $b) } else { return ($n -ge $a -or $n -lt $b) }
}

# 只送摘要:拿掉路徑、壓空白、截 60 字,並跳脫 Slack 特殊字元
function Slack-Clean($t, $max = 60) {
  $s = [string]$t
  $s = $s -replace '[A-Za-z]:\\[^\s,;)」]*', '‹路徑›' -replace '\\\\[^\s,;)」]+', '‹路徑›' -replace '(?<![\w/])/(?:[\w.-]+/)+[\w.-]*', '‹路徑›'
  $s = ($s -replace '\s+', ' ').Trim()
  if ($s.Length -gt $max) { $s = $s.Substring(0, $max) + '…' }
  return ($s -replace '&', '&amp;' -replace '<', '&lt;' -replace '>', '&gt;')
}

function Slack-WaitKind($s) {
  switch ([string]$s.waitType) { 'decide' { '需你決定' } 'perm' { '等權限' } default { '等你' } }
}

function Push-Text($s, $head) {
  $task = [string]$s.task; $info = $null; if (Get-Command Board-TaskInfo -ErrorAction SilentlyContinue) { $info = Board-TaskInfo $task }
  $title = $(if ($info -and $info.title) { ' ' + (Slack-Clean ($info.title -replace '\*\*', '') 60) } else { '' })
  $q = ''; if (Get-Command Board-Reason -ErrorAction SilentlyContinue) { $q = Board-Reason $s.waitText 400 } else { $q = Slack-Clean $s.waitText 400 }
  $txt = "$head`n*$(Slack-Clean $task 24)*$title"
  if ([string]$s.waitType -eq 'perm') { $pi1 = Perm-Info $s; $txt += "`n> 要求:$($pi1.act)`n🖥 *請回電腦按*:$($pi1.why)"; $q = '' }   # 寫清楚在要求什麼、為什麼 Slack 上沒有按鈕
  if ($q) { $txt += "`n> $q" }
  if ($info -and $info.next) { $txt += "`n*Next Action*:$(Slack-Clean ($info.next -replace '\*\*', '') 140)" }
  $txt += "`n_在這則訊息底下回覆 = 傳話給 $task(不構成 push、刪檔等不可逆動作的授權)_"
  return $txt
}
function Slack-Send($text, $why, $task = '') {
  $now = NowEpoch
  while ($script:SlackSentTimes.Count -and ($now - [long]$script:SlackSentTimes[0]) -gt 3600) { $script:SlackSentTimes.RemoveAt(0) }
  if ($script:SlackSentTimes.Count -ge 20) { Slack-Log "rate guard: 1 小時內已送 20 則,略過($why)"; return $false }
  try {
    if (-not [IO.Directory]::Exists($script:SlackOutDir)) { [IO.Directory]::CreateDirectory($script:SlackOutDir) | Out-Null }
    $f = Join-Path $script:SlackOutDir ("msg-{0}-{1}.txt" -f (Get-Date).ToString('yyyyMMdd-HHmmss'), ([guid]::NewGuid().ToString('N').Substring(0, 6)))
    [IO.File]::WriteAllText($f, $text, $U8)
    $al = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PM\addons\slack\butler-slack.ps1`"", '-TextFile', "`"$f`"", '-Why', $why)
    if (-not (Slack-Live)) { $al += '-DryRun' }
    if ($task) { $al += @('-Task', $task) }
    if ($script:SlackSendExtra) { $al += $script:SlackSendExtra }   # tests only
    Start-Process powershell -ArgumentList $al -WindowStyle Hidden | Out-Null
    [void]$script:SlackSentTimes.Add($now)
    return $true
  } catch { Slack-Log "send spawn failed: $($_.Exception.Message)"; return $false }
}

# 每次有新 model(約 5 秒)由 Tick 呼叫
$script:ListenPid = "$PM\tmp\butler-slack-listen.pid"; $script:ListenCheckAt = 0
# 控制台自己的心跳(listener 用它判斷控制台還在;和桌寵、看板開關無關)+ 連線狀態
$script:PanelBeat = "$PM\tmp\butler-slack-panel.beat"; $script:PanelBeatAt = 0; $script:ListenLink = "$PM\tmp\butler-slack-listen.link"
$script:ListenFails = 0; $script:ListenSpawnAt = 0; $script:HookSeen = @{}
function Panel-Beat { $now = NowEpoch; if (($now - $script:PanelBeatAt) -lt 10) { return }; try { [IO.File]::WriteAllText($script:PanelBeat, "$now"); $script:PanelBeatAt = $now } catch {} }
function Listen-Link { try { $p = ([IO.File]::ReadAllText($script:ListenLink, $U8)).Split('|'); return @{ state = $p[0]; at = [long]$p[1]; why = [string]$p[3] } } catch { return @{ state = ''; at = 0; why = '' } } }
function Listen-Alive { try { $lp = [int](([IO.File]::ReadAllText($script:ListenPid)).Trim()); return [bool]($lp -and (Get-Process -Id $lp -ErrorAction SilentlyContinue)) } catch { return $false } }
# 這個窗用的設定目錄有沒有註冊 PermissionRequest hook(只看有沒有,不取其他內容;60 秒快取)
function Hook-On($sid) {
  $dir = ''; try { foreach ($l in [IO.File]::ReadAllLines("$PM\coordination\live\$sid.usage", $U8)) { if ($l -match '^cfg=(.+)$') { $dir = $Matches[1].Trim() } } } catch {}
  if (-not $dir) { $dir = Join-Path $env:USERPROFILE '.claude' }
  $c = $script:HookSeen[$dir]; if ($c -and ((NowEpoch) - $c.at) -lt 60) { return $c.on }
  $on = $false; try { $o = [IO.File]::ReadAllText((Join-Path $dir 'settings.json'), $U8) | ConvertFrom-Json; $on = (@($o.hooks.PermissionRequest | ForEach-Object { $_.hooks } | Where-Object { [string]$_.command -like '*butler-slack-approve*' }).Count -gt 0) } catch {}
  $script:HookSeen[$dir] = @{ at = (NowEpoch); on = $on }; return $on
}
# hook 記下的「這次在要求什麼、為什麼不能在 Slack 按」(approve\<sid>.ask)
function Ask-Of($s) { try { $a = [IO.File]::ReadAllText("$PM\coordination\live\approve\$($s.sid).ask", $U8) | ConvertFrom-Json; if ([long]$a.at -ge ([long]$s.stateAt - 60)) { return $a } } catch {}; return $null }
function Slack-Hide($t) {   # 指令內容送出前遮掉像權杖 / 密碼的字串
  return ([string]$t -replace '(?i)\b(glpat-|xox[a-z]-|xapp-|sk-|ghp_|github_pat_)[\w-]+', '‹已遮›' -replace '(?i)(bearer\s+|(?:token|password|passwd|pwd|secret|api[_-]?key)["'']?\s*[=:]\s*|--?(?:token|password)\s+)\S+', '$1‹已遮›')
}
# 權限詢問的推播內容:在要求什麼 + 為什麼要回電腦按
function Perm-Info($s) {
  $tool = ''; $what = ''; $why = ''; $a = Ask-Of $s
  if ($a) { $tool = [string]$a.tool; $what = [string]$a.what; $why = [string]$a.why; if (-not $why) { $why = '核准按鈕沒有送到 Slack' } }
  else {
    $lt = @{}; try { foreach ($l in [IO.File]::ReadAllLines("$PM\coordination\live\$($s.sid).lasttool", $U8)) { $i = $l.IndexOf('='); if ($i -gt 0) { $lt[$l.Substring(0, $i)] = $l.Substring($i + 1) } } } catch {}
    if ($lt.tool -and [long]$lt.at -ge ([long]$s.stateAt - 120)) { $tool = [string]$lt.tool; $what = ([string]$lt.cmd) -replace '\\n', ' ' -replace '\\"', '"' -replace '\\\\', '\' }
    elseif ([string]$s.waitText -match 'permission to use (\S+)') { $tool = $Matches[1] }
    if (-not (Hook-On $s.sid)) { $why = 'Slack 核准還沒接上這個帳號的設定(settings.json 沒有 PermissionRequest)' }
    elseif (-not (Approve-IsOn)) { $why = 'Slack 核准是關的(控制台「🔐 Slack 核准」可開)' }
    elseif (-not (Listen-Alive)) { $why = '接收 Slack 的程式沒在跑' }
    else { $why = '這個窗還沒載入核准設定(重開這個窗後生效)' }
  }
  if ($what -match '^[A-Za-z]:[\\/][^"|<>]*$') { $what = '…\' + ($what -split '[\\/]')[-1] }   # 單純路徑:只留檔名,才看得出是哪個檔
  $act = $(if ($tool) { "*$(Slack-Clean $tool 40)*" } else { '(抓不到內容)' }); if ($what) { $act += " $(Slack-Clean (Slack-Hide $what) 200)" }
  return @{ act = $act; why = $why; tool = $tool; desc = $(if ($a) { [string]$a.desc } else { '' }) }
}
function Pq-HasOk($sid) {   # 這個窗有沒有剛核准、還沒結案的推送單(讀不到 = 沒有,照舊立刻通知)
  try { return [bool]@(([IO.File]::ReadAllText("$PM\coordination\live\approve\pushq.json", $U8) | ConvertFrom-Json).orders | Where-Object { [string]$_.sid -ceq [string]$sid -and $_.state -eq 'ok' }).Count } catch { return $false }
}
# 這次詢問有沒有核准按鈕:posted = 已發 / 已在 Slack 回答;soon = 剛寫出請求,等 listener 發;none = 沒有
function Perm-Button($s) {
  $a = Ask-Of $s; if ($a -and $a.done) { return 'posted' }; if ($a -and $a.why) { return 'none' }
  $r = Board-ApproveReq $s.sid; if (-not $r) { if (((NowEpoch) - [long]$s.stateAt) -lt 20 -and (Pq-HasOk $s.sid)) { return 'soon' }; return 'none' }   # 掛鉤還在核對核准票(要幾秒),先不喊「要回電腦按」
  if ([IO.File]::Exists("$PM\coordination\live\approve\$($r.id).posted")) { return 'posted' }
  if (((NowEpoch) - [long]$r.at) -lt 30) { return 'soon' }
  return 'none'
}
# (b):Slack 傳話的緊急停止 —— 控制台頂列一鍵關掉;listener 約 10 秒內自行結束,不再收 Slack 訊息
$script:ListenBtn = $null
function Listen-BtnText { if ([string](Slack-Cfg).listen -eq 'on') { if ($script:ListenFails -ge 3) { return '💬 Slack 傳話:連不上' }; return '💬 Slack 傳話:開' } else { return '💬 Slack 傳話:關' } }
function Listen-Toggle {
  $on = ([string](Slack-Cfg).listen -ne 'on')
  Slack-SetKey 'listen' $(if ($on) { 'on' } else { 'off' })
  Slack-Log "listen=$(if ($on) { 'on' } else { 'off' }) (panel button)"
  if (Get-Command Flash -ErrorAction SilentlyContinue) { Flash $(if ($on) { 'Slack 傳話已開:回覆在看板卡片或推播底下的話會送進視窗。' } else { 'Slack 傳話已關(緊急停止):10 秒內停止接收,Slack 上的回覆不會再送進任何視窗。' }) }
  try { if ($script:ListenBtn) { Tog-Set $script:ListenBtn (Listen-BtnText) } } catch {}
  $script:ListenCheckAt = 0; $script:ListenFails = 0; $script:ListenSpawnAt = 0
}
# 🔐 Slack 核准(階段 1):只有這顆鈕能把 coordination\live\slack-approve.cfg 寫成 stage=1(先跳風險說明,預設按鈕 = 否);Slack 上只能關。
$script:ApproveBtn = $null; $script:ApproveCfg = "$PM\coordination\live\slack-approve.cfg"
function Approve-IsOn { try { foreach ($ln in [IO.File]::ReadAllLines($script:ApproveCfg, $U8)) { if ($ln -match '^\s*stage\s*=\s*1\s*$') { return $true } } } catch {}; return $false }
function Approve-Has($key) { try { foreach ($ln in [IO.File]::ReadAllLines($script:ApproveCfg, $U8)) { if ($ln -match "^\s*$key\s*=\s*1\s*$") { return $true } } } catch {}; return $false }
function Approve-BtnText { if (Approve-IsOn) { if (-not (Approve-Has 'shell')) { return '🔐 Slack 核准:開(不含指令)' }; if (-not (Approve-Has 'risky')) { return '🔐 Slack 核准:開(不含高風險)' }; if (-not (Approve-Has 'protected')) { return '🔐 Slack 核准:開(不含改設定)' }; return '🔐 Slack 核准:開' } else { return '🔐 Slack 核准:關' } }
function Approve-Toggle {
  if (Approve-IsOn) {
    [IO.File]::WriteAllLines($script:ApproveCfg, @('stage=0', "# off by panel at $((Get-Date).ToString('yyyy-MM-dd HH:mm:ss'))"), $U8)
    Tkt-Void   # 先關再收票:中間被搶走的票,掛鉤複查開關時會擋
    Slack-Log 'approve stage=0 (panel button)'
    if (Get-Command Flash -ErrorAction SilentlyContinue) { Flash 'Slack 核准已關閉:之後的權限詢問只能在電腦上按。' }
  } else {
    $risk = @"
開啟「Slack 核准」前,請確認你了解以下風險:

能從 Slack 放行的:
- 各視窗「工作目錄內」的讀檔、搜尋、建立 / 修改檔案。
- 一般的 PowerShell / Bash 指令(建置、測試、查詢、commit 等),Slack 卡片寫摘要,按「看完整指令」看原文。
- 高風險動作:push、刪分支、reset --hard、還原檔案、強制 / 遞迴刪檔、送資料到遠端、Common 共用層。Slack 會標 🚨 並再確認一次。
- 會動到 settings、hook、授權規則、核准票的指令。標 🚨 並再確認一次。
只能回電腦按:這些開關本身、帳號與 token、含密碼的,太長或看不出內容的;用寫檔工具改上面那些檔案也是。

風險:
1. 手機或 Slack 帳號被他人取得,對方可以按核准,讓視窗修改專案檔案、在你的電腦上執行指令,包含 push 和刪除檔案。
2. 在手機上只看得到摘要,可能看不完整就核准;改錯的檔案要自己還原。
3. Slack 訊息、檔案摘要與完整指令內容會經過 Slack(第三方服務)。
4. 每次核准只放行那一次工具呼叫,但核准後不會自動復原:push 出去別人就看得到,刪掉的檔案不一定救得回來。
5. 改設定、授權規則、核准票的指令也能在手機放行:手機或 Slack 被別人拿到,對方可以放行一條改掉安全規則的指令,之後的保護可能失效。
6. 🚨 標示是比對指令文字判斷的,不是百分之百:包在腳本檔裡的刪檔或 push 可能沒有標示,看不懂的指令請不要按。

隨時可以關閉:控制台這顆鈕、「💬 Slack 傳話」緊急停止,或在 Slack 打「核准 關閉」。
所有請求與按鈕紀錄寫在 tmp\butler-slack-approvals.jsonl。

我了解以上風險,並願意自行承擔 —— 要開啟嗎?
"@
    $r = [System.Windows.MessageBox]::Show($risk, 'Slack 核准:風險確認', 'YesNo', 'Warning', 'No')
    if ("$r" -ne 'Yes') { Slack-Log 'approve enable declined at risk prompt'; return }
    [IO.File]::WriteAllLines($script:ApproveCfg, @('stage=1', 'shell=1', 'risky=1', 'protected=1', "accepted_at=$((Get-Date).ToString('yyyy-MM-dd HH:mm:ss'))", 'accepted_by=panel (user read the risk notice and chose Yes)'), $U8)
    Slack-Log 'approve stage=1 shell=1 risky=1 protected=1 (panel, risk accepted)'
    try { [IO.File]::AppendAllText("$PM\tmp\butler-slack-approvals.jsonl", ((@{ at = (NowEpoch); ev = 'enabled'; by = 'panel'; stage = 1; mode = 'live' } | ConvertTo-Json -Compress) + "`n"), $U8) } catch {}
    if (Get-Command Flash -ErrorAction SilentlyContinue) { Flash 'Slack 核准已開:工作目錄內的讀取 / 編輯,以及指令(含 🚨 高風險),可在 Slack 按核准。' }
  }
  try { if ($script:ApproveBtn) { Tog-Set $script:ApproveBtn (Approve-BtnText) } } catch {}
}
function Listen-Ensure {
  $now = NowEpoch; if (($now - $script:ListenCheckAt) -lt 20) { return }; $script:ListenCheckAt = $now
  if ([string](Slack-Cfg).listen -ne 'on') { return }
  if (-not [IO.File]::Exists((Join-Path $env:USERPROFILE '.butler-slack\app-token'))) { return }
  if (Listen-Alive) { if ($script:ListenFails -and (Listen-Link).state -eq 'connected') { $script:ListenFails = 0; Slack-Log 'listener back' }; return }
  # 一啟動就退出 → 重試間隔加倍(20 秒 … 10 分);第 3 次失敗在控制台提示一次原因,不再每 20 秒洗紀錄
  if ($script:ListenSpawnAt) {
    if (((Listen-Link).at - $script:ListenSpawnAt) -gt 60) { $script:ListenFails = 0; $script:ListenSpawnAt = 0 }   # 跑過一陣子才結束,不算啟動失敗
    else {
      if (($now - $script:ListenSpawnAt) -lt [math]::Min(600, 20 * [math]::Pow(2, $script:ListenFails))) { return }
      $script:ListenFails++
      if ($script:ListenFails -eq 3) { $lw = (Listen-Link).why; if (-not $lw) { $lw = '原因不明,見 tmp\butler-slack.log' }; Slack-Log "listener failed 3 times: $lw"; if (Get-Command Flash -ErrorAction SilentlyContinue) { Flash "Slack 傳話連不上:$lw。會自動重試,間隔逐步拉長到 10 分鐘。" $true } }
    }
  }
  $script:ListenSpawnAt = $now
  & { try { Start-Process powershell -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', "`"$PM\addons\slack\butler-slack-listen.ps1`"") -WindowStyle Hidden | Out-Null; if ($script:ListenFails -lt 3) { Slack-Log 'listener started' } } catch { Slack-Log "listener spawn failed: $($_.Exception.Message)" } }
}
# 同一次詢問的 stateAt 會變(Claude Code 自報一次,約 6 秒後 Notification hook 再寫一次)→ 不推第二則。先看 .ask 的時間;
# 沒有 .ask(窗還沒載入核准 hook)就看 lasttool:同一次工具呼叫、stateAt 相差 10 秒內。不記 red|perm 那個鍵,之後真的有新詢問仍會推
function Perm-Dup($s, $led) {
  $sa = [long]$s.stateAt; $a = Ask-Of $s; $ka = ''; $kt = ''
  if ($a) { $ka = "red|ask|$($s.sid)|$($a.at)"; if ($led.ContainsKey($ka)) { return $true } }
  try { foreach ($l in [IO.File]::ReadAllLines("$PM\coordination\live\$($s.sid).lasttool", $U8)) { if ($l -match '^at=(\d+)') { if ([long]$Matches[1] -ge ($sa - 120)) { $kt = "red|call|$($s.sid)|$($Matches[1])" } } } } catch {}
  if ($kt -and $led.ContainsKey($kt)) { $first = [long]$led[$kt]; if (($sa - $first) -le 10 -and (-not $a -or [long]$a.at -le ($first + 3))) { if ($ka) { $led[$ka] = $sa }; return $true } }
  if ($ka) { $led[$ka] = $sa }; if ($kt) { $led[$kt] = $sa }
  return $false
}
# ---- Slack 改版----
# slim=on:紅色只留「要回電腦按」與「出事」(窗沒回應、全部帳號到上限),黃色改成最後一段 3 行,彙總 / ctx / 額度併進總覽。
# 卡片交給 listener 發(tmp\butler-slack-cards-out\*.json,文字與去重在 butler-slack-cards.ps1);listener 沒連上時退回 Slack-Send 的短文字。
$script:CardOut = "$PM\tmp\butler-slack-cards-out"; $script:OvFile = "$PM\tmp\butler-slack-overview.json"; $script:OvAt = 0; $script:OptBtn = $null
function Slack-Slim { return ([string](Slack-Cfg).slim -eq 'on') }
function Slack-Plain($t, $max) { return ((Slack-Clean $t $max) -replace '&lt;', '<' -replace '&gt;', '>' -replace '&amp;', '&') }   # 交給 listener 的文字不先跳脫,由它跳脫一次
# 新版 listener 啟動時寫 butler-slack-cards.ver(版本|pid)。pid 對不上 = 跑的還是舊版,它不會收 butler-slack-cards-out,也不認得選項題與推送清單
function Card-Ready { try { return ((Listen-Alive) -and ([IO.File]::ReadAllText("$PM\tmp\butler-slack-cards.ver")).Trim() -eq "1|$(([IO.File]::ReadAllText($script:ListenPid)).Trim())") } catch { return $false } }
function Card-Rescue {   # listener 停了、換回舊版:60 秒還沒收走的卡片改走短文字,不讓它無聲消失
  if ((Card-Ready) -or -not [IO.Directory]::Exists($script:CardOut)) { return }
  foreach ($f in [IO.Directory]::GetFiles($script:CardOut, '*.json')) {
    try {
      $c1 = [IO.File]::ReadAllText($f, $U8) | ConvertFrom-Json; $age = (NowEpoch) - [long]$c1.at; if ($age -lt 60) { continue }
      [IO.File]::Move($f, "$f.back"); [IO.File]::Delete("$f.back"); if ($age -gt 1800) { continue }
      if ($c1.kind -eq 'text') { [void](Slack-Send ([string]$c1.text) ([string]$c1.why) ([string]$c1.task)) }
      else { [void](Slack-Send "🟡 *$(Slack-Clean $c1.task 24)* 等你決定`n$(Slack-Clean $c1.fallback 120)" 'yellow' ([string]$c1.task)) }
    } catch {}
  }
}
function Card-Out($o, $why) {   # $true = 已交給 listener
  if (-not (Slack-Live) -or [string](Slack-Cfg).listen -ne 'on' -or -not (Card-Ready) -or (Listen-Link).state -ne 'connected') { return $false }
  try {
    if (-not [IO.Directory]::Exists($script:CardOut)) { [void][IO.Directory]::CreateDirectory($script:CardOut) }
    $o.at = NowEpoch; $o.why = $why; $f = "$($script:CardOut)\$(NowEpoch)-$([guid]::NewGuid().ToString('N').Substring(0, 6))"
    [IO.File]::WriteAllText("$f.tmp", ($o | ConvertTo-Json -Compress), $U8); [IO.File]::Move("$f.tmp", "$f.json"); return $true
  } catch { Slack-Log "card out failed: $($_.Exception.Message)"; return $false }
}
function Slim-Text($text, $why, $task) { if (-not (Card-Out @{ kind = 'text'; text = $text; task = $task } $why)) { [void](Slack-Send $text $why $task) } }
function SlackPass-Slim($m) {
  $now = NowEpoch; $led = Slack-Ledger; $dirty = $false
  try { Card-Rescue } catch {}
  $yMin = 20; [void][int]::TryParse([string](Slack-Cfg).yellow_after_min, [ref]$yMin)
  foreach ($r in @($m.redItems)) {
    if (-not $r -or $r.kind -notin 'perm', 'dead') { continue }   # 對話快滿、額度只進總覽
    $k = "red|$($r.key)"; if ($led.ContainsKey($k)) { continue }
    $rs = ([string]$r.key).Split('|')[1]
    if ($r.kind -eq 'dead') { $led[$k] = $now; $dirty = $true; Slim-Text "🔴 *$(Slack-Clean $r.task 24)* 視窗沒回應(沒有心跳)`n請回電腦看這個窗:可能當掉或被關掉" 'red' ([string]$r.task); continue }
    $w = @($m.active) | Where-Object { $_ -and [string]$_.sid -eq $rs } | Select-Object -First 1; if (-not $w) { continue }
    $pb = Perm-Button $w; if ($pb -eq 'soon') { continue }; if ($pb -eq 'posted') { $led[$k] = $now; $dirty = $true; continue }
    $pi1 = Perm-Info $w; $h = "red|pc|$rs|$([string]$pi1.act)|$([string]$pi1.why)"; if ($h.Length -gt 300) { $h = $h.Substring(0, 300) }
    if ($led.ContainsKey($h) -and ($now - [long]$led[$h]) -lt 600) { continue }   # 同一個窗、同一件事 10 分鐘內不重發;這裡不記帳,滿 10 分鐘還在等的新詢問會補響
    if (Perm-Dup $w $led) { $led[$k] = $now; $dirty = $true; continue }
    $led[$k] = $now; $led[$h] = $now; $dirty = $true
    $act = [string]$pi1.act; if ($act.Length -gt 110) { $act = $act.Substring(0, 110) + '…' }
    $ds = ''; if ($pi1.tool -in 'Bash', 'PowerShell') { $act = "執行 $($pi1.tool) 指令"; if ($pi1.desc) { $ds = "`n視窗說明:$(Slack-Clean (Slack-Hide $pi1.desc) 150)" } }   # 不放指令內容
    Slim-Text "🖥 *$(Slack-Clean $r.task 24)* 要回電腦按:$act$ds`n原因:$($pi1.why)" 'pc' ([string]$r.task)
  }
  $lim = @(@($m.sessions) | Where-Object { $_ -and $_.limitStop -and $_.state -notin 'dead', 'closed' })
  $k = 'red|allacct|on'   # 全滿期間只響一次;恢復超過 10 分鐘才算下一次
  if ($script:AcctNoneAt -and ($now - [long]$script:AcctNoneAt) -lt 1900 -and $lim.Count) {
    if (-not $led.ContainsKey($k)) { $dirty = $true; Slim-Text "🔴 *全部帳號到上限*,$($lim.Count) 個視窗停下:$(Slack-Clean ((@($lim | ForEach-Object { $_.task }) | Select-Object -Unique) -join '、') 80)`n不用處理,額度恢復後再接續;急的話回電腦換帳號" 'red' '' }
    if (-not $led.ContainsKey($k) -or ($now - [long]$led[$k]) -gt 300) { $led[$k] = $now; $dirty = $true }
  } elseif ($led.ContainsKey($k) -and ($now - [long]$led[$k]) -gt 600) { $led.Remove($k); $dirty = $true }
  if (-not (Slack-InQuiet)) {
    $done = @{}; foreach ($c1 in @($m.close)) { if ($c1 -and $c1.report) { $done[[string]$c1.task] = 1 } }
    foreach ($s in @($m.wait)) {
      if (-not $s -or [string]$s.waitType -in '', 'perm', 'external', 'limit' -or $s.limitStop -or $done.ContainsKey([string]$s.task)) { continue }   # 額度擋下、已交報告的不響,只在總覽
      $at = [long]$s.stateAt; if (-not $at -or ($now - $at) -lt $yMin * 60) { continue }
      $k = "yel|$($s.sid)|$at"; if ($led.ContainsKey($k)) { continue }
      if (Board-ApproveReq $s.sid) { continue }   # 選項題或核准卡已經在 Slack 上
      $led[$k] = $now; $dirty = $true
      if (-not (Card-Out @{ kind = 'decide'; sid = [string]$s.sid; task = [string]$s.task; wait = [string]$s.waitType; stateAt = $at; fallback = [string]$s.waitText } 'yellow')) {
        [void](Slack-Send "🟡 *$(Slack-Clean $s.task 24)* 等你決定`n$(Slack-Clean $s.waitText 120)" 'yellow' ([string]$s.task))
      }
    }
  }
  if ($dirty) { Slack-SaveLedger }
  if (($now - $script:OvAt) -ge 20) { $script:OvAt = $now; try { Overview-Out $m } catch { Slack-Log "overview failed: $($_.Exception.Message)" } }
}
function Overview-Out($m) {   # 總覽資料;排版與何時更新由 listener 決定
  $rows = @(); $seen = @{}; $waitBy = @{}; foreach ($s in @($m.wait)) { if ($s) { $waitBy[[string]$s.sid] = $s } }
  $fin = @{}; foreach ($c in @($m.close)) { if ($c -and $c.report) { $fin[[string]$c.task] = 1 } }
  foreach ($s in @($m.active)) {
    if (-not $s -or -not $s.task -or $s.state -eq 'closed' -or $seen.ContainsKey([string]$s.sid)) { continue }; $seen[[string]$s.sid] = 1
    $g = 4; $ic = '🔵'; $tx = '執行中'; $since = 0
    if ($s.limitStop) { $g = 3; $ic = '⛔'; $tx = '帳號到上限,停下'; $since = [long]$s.limitAt }
    elseif ($s.state -eq 'dead') { $g = 3; $ic = '🔴'; $tx = '沒回應'; $since = [long]$s.updated }
    elseif ($s.waitType -eq 'perm') { $a = Ask-Of $s; $q = Board-ApproveReq $s.sid; $since = [long]$s.stateAt; if ($q -and $q.kind -eq 'ask') { $g = 2; $ic = '🟡'; $tx = '等你回答選項題' } else { $g = 1; $ic = '🔐'; $tx = $(if ($q) { '等你核准' } else { '要回電腦按' }) } }
    elseif ($s.waitType -eq 'external') { $ic = '⏳'; $tx = $(if ($s.dueText) { "等時間:$(Slack-Plain $s.dueText 20)" } else { '等外部' }) }
    elseif ($waitBy.ContainsKey([string]$s.sid)) { $since = [long]$s.stateAt; if ($fin.ContainsKey([string]$s.task)) { $g = 5; $ic = '✅'; $tx = '已交報告' } else { $g = 2; $ic = '🟡'; $tx = '等你決定' } }
    if ($g -eq 4) { $i = Board-TaskInfo ([string]$s.task); if ($i -and $i.title) { $tx += ":$(Slack-Plain ($i.title -replace '\*\*', '') 24)" } }
    $rows += [pscustomobject]@{ g = $g; icon = $ic; task = (Slack-Plain $s.task 24); text = $tx; since = $since }
  }
  $x = @(); foreach ($r in @($m.redItems)) { if ($r -and $r.kind -in 'ctx', 'quota') { $x += Slack-Plain $r.text 40 } }
  [IO.File]::WriteAllText("$($script:OvFile).tmp", ([pscustomobject]@{ at = (NowEpoch); rows = @($rows); extra = @($x) } | ConvertTo-Json -Depth 5 -Compress), $U8)
  if ([IO.File]::Exists($script:OvFile)) { [IO.File]::Delete($script:OvFile) }; [IO.File]::Move("$($script:OvFile).tmp", $script:OvFile)
}
# 🧩 Slack 選項:四個開關。後三個放寬了手機能做的事,只能在這裡開,開之前先跳風險說明(預設 = 否);關不用問
$script:OptRisk = @{
  ask_buttons = "開啟「選項題按鈕」前請確認:`n`n做什麼:視窗用選項題問你時,Slack 會出現選項按鈕,你按了就等於在該窗回答那一題。`n`n限制:只是答案,不是任何指令的授權;視窗之後要執行的指令照樣要核准。複選題與要打字的題目仍要回電腦答。`n`n風險:`n1. 手機或 Slack 帳號被他人取得,對方可以替你回答。`n2. 手機上只看到問題摘要,選之前可按「看全文」。`n3. 題目與選項文字會經過 Slack(第三方服務)。`n`n要開啟嗎?"
  pushq = "開啟「推送清單」前請確認:`n`n做什麼:視窗把要推送的項目排進 Slack 清單,你逐筆按核准後,程式開一張核准票;視窗在 2 小時內逐字執行那一條指令時不會再問你。`n`n限制:只收單一一條、釘住 commit 的一般推送;強制推送、刪分支、打 tag 不收。一張票只能用一次,指令差一個字就不認。需要「🔐 Slack 核准」(含高風險)也開著。`n`n風險:`n1. 按下核准就會推出去,別人看得到,不會自動復原。`n2. 手機或 Slack 帳號被他人取得,對方可以核准推送。`n3. 核准票是本機檔案;能寫入這台電腦工作目錄的程式理論上可以偽造,程式會定期刪掉沒有對應單的票。`n4. repo 名稱、分支、指令內容會經過 Slack(第三方服務)。`n`n我了解以上風險,並願意自行承擔 —— 要開啟嗎?"
  approve_all = "開啟「全部核准」前請確認:`n`n做什麼:同一張推送清單有 2 筆以上在等時,多一顆「🚨 全部核准」。確認框會逐筆列出 repo → 分支,按下後每一筆各開一張票。`n`n限制:只算確認框裡列出的;之後才排進來的不算。`n`n風險:一次放行多筆推送,漏看其中一筆也會推出去,不會自動復原。`n`n我了解以上風險,並願意自行承擔 —— 要開啟嗎?"
}
$script:OptName = [ordered]@{ slim = '短訊息與總覽'; ask_buttons = '選項題按鈕'; pushq = '推送清單'; approve_all = '全部核准' }
function Tkt-Void {   # 沒用過的核准票改成作廢(只收回,不開票)
  try { foreach ($f in [IO.Directory]::GetFiles("$PM\coordination\live\approve", '*.tkt')) { $rf = $f -replace '\.tkt$', '.refused'; try { [IO.File]::WriteAllText($rf, '功能已關閉', $U8); [IO.File]::Move($f, "$f.void"); [IO.File]::Delete("$f.void") } catch {} } } catch {}
}
function Opt-On($key) { return ([string](Slack-Cfg)[$key] -eq 'on') }
function Opt-BtnText { return "🧩 Slack 選項:$(@($script:OptName.Keys | Where-Object { Opt-On $_ }).Count)/4" }
function Opt-Set($key, $on) {
  $nm = $script:OptName[$key]
  if ($on -and $key -eq 'approve_all' -and -not (Opt-On 'pushq')) { Flash '要先開「推送清單」,才能開「全部核准」。' $true; return }
  if ($on -and $key -ne 'slim' -and -not (Card-Ready)) { Flash '接收 Slack 的程式沒在跑,或還是舊版。先打開「💬 Slack 傳話」(或關掉再開),約 20 秒後再試。' $true; return }
  if ($on -and $script:OptRisk.ContainsKey($key)) {
    $r = [System.Windows.MessageBox]::Show($script:OptRisk[$key], "Slack 選項:$nm", 'YesNo', 'Warning', 'No')
    if ("$r" -ne 'Yes') { Slack-Log "option $key declined at risk prompt"; return }
  }
  Slack-SetKey $key $(if ($on) { 'on' } else { 'off' }); if ($key -eq 'pushq' -and -not $on) { Slack-SetKey 'approve_all' 'off' }
  Slack-Log "option $key=$(if ($on) { 'on' } else { 'off' }) (panel)"
  try { [IO.File]::AppendAllText("$PM\tmp\butler-slack-approvals.jsonl", (([pscustomobject]@{ at = (NowEpoch); ev = $(if ($on) { 'option-on' } else { 'option-off' }); key = $key; by = 'panel'; mode = 'live' } | ConvertTo-Json -Compress) + "`n"), $U8) } catch {}
  Flash "Slack 選項「$nm」已$(if ($on) { '開' } else { '關' })。"
  try { if ($script:OptBtn) { Tog-Set $script:OptBtn (Opt-BtnText) } } catch {}
}
function Opt-Menu {
  $cm = New-Object Windows.Controls.ContextMenu
  foreach ($k in $script:OptName.Keys) {
    $mi = New-Object Windows.Controls.MenuItem; $mi.Header = $script:OptName[$k]; $mi.IsChecked = (Opt-On $k); $mi.Tag = $k
    $mi.Add_Click({ param($s, $e) try { Opt-Set ([string]$s.Tag) (-not (Opt-On ([string]$s.Tag))) } catch { Flash "error: $($_.Exception.Message)" $true } }); [void]$cm.Items.Add($mi)
  }
  $cm.PlacementTarget = $script:OptBtn; $cm.Placement = 'Bottom'; $cm.IsOpen = $true
}
# ---- delivery results (butler-slack.ps1 appends one JSON line per send to tmp\butler-slack-result.jsonl) ----
# Shows whether Slack accepted the last message, retries a failed one once after 2 minutes, and turns a final failure
# into a red console message (which also lands in the console's error list). "accepted" = Slack API ok, not "read on phone".
$script:SlackResF = "$PM\tmp\butler-slack-result.jsonl"; $script:SlackResPos = -1L
$script:SlackLastOk = 0; $script:SlackLastFail = $null; $script:SlackRetryQ = New-Object System.Collections.ArrayList
function Slack-ResultTick {
  $f = $script:SlackResF; if (-not [IO.File]::Exists($f)) { return }
  $len = ([IO.FileInfo]$f).Length
  if ($script:SlackResPos -lt 0 -or $len -lt $script:SlackResPos) { $script:SlackResPos = $len; return }   # console start / file reset: only new lines count
  if ($len -gt $script:SlackResPos) {
    $fs = [IO.File]::Open($f, 'Open', 'Read', 'ReadWrite'); try { [void]$fs.Seek($script:SlackResPos, 'Begin'); $buf = New-Object byte[] ($len - $script:SlackResPos); $n = $fs.Read($buf, 0, $buf.Length) } finally { $fs.Dispose() }
    $script:SlackResPos = $len
    foreach ($ln in ($U8.GetString($buf, 0, $n) -split "`n")) {
      if (-not $ln.Trim()) { continue }; $r = $null; try { $r = $ln | ConvertFrom-Json } catch { continue }
      if ($r.dry) { continue }
      if ($r.ok) { $script:SlackLastOk = [long]$r.at; $script:SlackLastFail = $null; continue }
      $script:SlackLastFail = $r
      if ($r.retry) { [void]$script:SlackRetryQ.Add(@{ at = (NowEpoch) + 120; file = [string]$r.retry; why = [string]$r.why; task = [string]$r.task }) }
      else { Flash "推手機沒送到$(if ($r.retried) { '(重試也失敗)' }):$($r.err)$(if ($r.task) { " · $($r.task)" })" $true }
    }
    Slack-UiRefresh
  }
  foreach ($q in @($script:SlackRetryQ)) {
    if ((NowEpoch) -lt $q.at) { continue }
    [void]$script:SlackRetryQ.Remove($q)
    if (-not [IO.File]::Exists($q.file)) { continue }
    $al = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PM\addons\slack\butler-slack.ps1`"", '-TextFile', "`"$($q.file)`"", '-Why', $q.why, '-Retry')
    if ($q.task) { $al += @('-Task', $q.task) }
    try { Start-Process powershell -ArgumentList $al -WindowStyle Hidden | Out-Null; Slack-Log "retry once: $($q.why) $($q.task)" } catch {}
  }
}
function Slack-DeliveryText {
  if ($script:SlackLastFail) { return " · ⚠ 沒送到$(if ($script:SlackRetryQ.Count) { ',2 分後重試' })" }
  if ($script:SlackLastOk) { return " · $([DateTimeOffset]::FromUnixTimeSeconds($script:SlackLastOk).ToLocalTime().ToString('HH:mm')) 已送出" }
  return ''
}

function SlackPass($m) {
  try { Slack-Vis } catch {}
  if (-not (Slack-On)) { return }   # 總開關關著,什麼都不跑
  Panel-Beat
  try { Slack-ResultTick } catch {}
  try { Listen-Ensure } catch {}
  try { if ($script:ListenBtn -and $script:ListenBtn.Tag.text -ne (Listen-BtnText)) { Tog-Set $script:ListenBtn (Listen-BtnText) } } catch {}
  try { if ($script:ApproveBtn -and $script:ApproveBtn.Tag.text -ne (Approve-BtnText)) { Tog-Set $script:ApproveBtn (Approve-BtnText) } } catch {}   # turned off from Slack
  try { if ($script:SlackBtn -and $script:SlackBtn.Tag.text -ne (Slack-BtnText)) { Slack-UiRefresh } } catch {}   # cfg edited by hand
  try { if ($script:OptBtn -and $script:OptBtn.Tag.text -ne (Opt-BtnText)) { Tog-Set $script:OptBtn (Opt-BtnText) } } catch {}
  if (-not $m -or -not (Slack-PushOn)) { return }
  # 看板開著時,通知 = 看板卡片重發並 @你(butler-slack-board.ps1),這裡不另推
  if ((Board-Mode) -eq 'on') { return }
  if (Slack-Slim) { SlackPass-Slim $m; return }
  $cfg = Slack-Cfg; $now = NowEpoch; $led = Slack-Ledger; $quiet = Slack-InQuiet
  $yMin = 20; [void][int]::TryParse([string]$cfg.yellow_after_min, [ref]$yMin)
  $dMin = 60; [void][int]::TryParse([string]$cfg.digest_min, [ref]$dMin)
  $lines = @(); $dirty = $false; $sent = 0
  $byTask = @{}; foreach ($x in @($m.active)) { if ($x -and $x.task -and -not $byTask.ContainsKey([string]$x.task)) { $byTask[[string]$x.task] = $x } }

  foreach ($r in @($m.redItems)) {
    if (-not $r) { continue }
    $k = "red|$($r.key)"; if ($led.ContainsKey($k)) { continue }
    # 用 key 裡的 sid 找窗(任務名稱會重複);找不到才用任務名稱
    $w = $null; $rs = ([string]$r.key).Split('|')[1]; if ($rs) { $w = @($m.active) | Where-Object { $_ -and [string]$_.sid -eq $rs } | Select-Object -First 1 }
    if (-not $w -and $r.task -and $byTask.ContainsKey([string]$r.task)) { $w = $byTask[[string]$r.task] }
    if ($r.kind -eq 'perm' -and $w) {   # 有核准按鈕那則就不再另推同一件;同一次詢問只推一則
      $pb = Perm-Button $w; if ($pb -eq 'soon') { continue }; if ($pb -eq 'posted') { $led[$k] = $now; $dirty = $true; continue }
      if (Perm-Dup $w $led) { continue }
    }
    $led[$k] = $now; $dirty = $true
    # 一窗一則、寫出任務與完整問題;回覆在這則底下 = 傳話給該窗
    if ($w) { [void](Slack-Send (Push-Text $w "🔴 $(Slack-Clean $r.text 60)") 'red' ([string]$r.task)); $sent++ }
    else { $lines += "🔴 $(Slack-Clean $r.text)" }
  }
  if (-not $quiet) {
    foreach ($s in @($m.wait)) {
      if (-not $s -or -not $s.waitType -or $s.waitType -in 'perm', 'external') { continue }   # decide, or a plugin's own wait for the user
      $at = [long]$s.stateAt; if (-not $at) { continue }
      $mins = [int](($now - $at) / 60); if ($mins -lt $yMin) { continue }
      $k = "yel|$($s.sid)|$at"; if ($led.ContainsKey($k)) { continue }
      $led[$k] = $now; $dirty = $true
      [void](Slack-Send (Push-Text $s "🟡 $(Slack-WaitKind $s) · 已等 $mins 分") 'yellow' ([string]$s.task)); $sent++
    }
  }
  if ($lines.Count) { [void](Slack-Send (($lines + @('', '_推手機開關開著_')) -join "`n") 'red' '') }
  if ($lines.Count -or $sent) {
    $led['digest'] = $now   # an individual push resets the digest clock
  } elseif (-not $quiet) {
    $ws = @(@($m.wait) | Where-Object { $_ -and $_.waitType -ne 'external' })
    $last = 0; if ($led.ContainsKey('digest')) { $last = [long]$led['digest'] }
    if ($ws.Count -ge 2 -and ($now - $last) -ge $dMin * 60) {
      $sig = (($ws | ForEach-Object { "$($_.sid)|$($_.stateAt)" } | Sort-Object) -join ',')
      if ($sig -ne [string]$led['digestSig']) {
        $rows = $ws | Sort-Object { [long]$_.stateAt } | Select-Object -First 6 | ForEach-Object { "• *$(Slack-Clean $_.task 20)* $(Slack-WaitKind $_) · $([int](($now - [long]$_.stateAt) / 60)) 分" }
        $more = ''; if ($ws.Count -gt 6) { $more = "`n…還有 $($ws.Count - 6) 件" }
        [void](Slack-Send ("🟡 目前等你 $($ws.Count) 件`n" + ($rows -join "`n") + $more + "`n`n_推手機開關開著 · 請回電腦處理_") 'digest')
        $led['digest'] = $now; $led['digestSig'] = $sig; $dirty = $true
      }
    }
  }
  if ($dirty) { Slack-SaveLedger }
}

function Slack-BtnText {
  if (-not (Slack-PushOn)) { return '📱 推手機:關' }
  if (Slack-Live) { return "📱 推手機:開$(Slack-DeliveryText)" } else { return '📱 推手機:開(試跑)' }
}

function Slack-UiRefresh {
  try { if ($script:SlackBtn -and $script:SlackBtn.Child) { Tog-Set $script:SlackBtn (Slack-BtnText) } } catch {}
  try { if ($script:MascotPushMI) { $script:MascotPushMI.IsChecked = (Slack-PushOn) } } catch {}
  try { if (Get-Command Mascot-Render -ErrorAction SilentlyContinue) { Mascot-Render } } catch {}
}

function Slack-SetPush($on) {
  Slack-SetKey 'push_phone' $(if ($on) { 'on' } else { 'off' })
  if ($on) {
    # 打開那一刻:清掉舊的紅/黃已送紀錄 → 現在還在等的件補送一次;彙總從現在起算
    $led = Slack-Ledger
    foreach ($k in @($led.Keys)) { if ($k -match '^(red|yel)\|') { $led.Remove($k) } }
    $led['digest'] = NowEpoch; $led['digestSig'] = ''; Slack-SaveLedger
    Slack-Log "push_phone=on (enabled=$((Slack-Cfg).enabled))"
    # not $msg: PowerShell names are case-insensitive, and Flash writes to the panel's $Msg text block ( "找不到屬性 'Text'")
    $flashText = '推手機已開'; if (-not (Slack-Live)) { $flashText += '(試跑:只寫 tmp\butler-slack.log,不連 Slack)' }
    if (Get-Command Flash -ErrorAction SilentlyContinue) { Flash $flashText }
  } else {
    Slack-Log 'push_phone=off'
    if (Get-Command Flash -ErrorAction SilentlyContinue) { Flash '推手機已關,只用桌面角色提醒' }
  }
  Slack-UiRefresh
}
function Slack-Toggle { Slack-SetPush (-not (Slack-PushOn)) }

# ================= Slack Phase A: 任務看板(唯讀鏡像) =================
# 控制台每次有新 model(約 5 秒)整理一份看板快照寫到 tmp\butler-slack-board-in.json(有變才寫),
# 背景程序 addons\slack\butler-slack-board.ps1 負責對 Slack 發/改訊息。slack.cfg:board=off|dryrun|on、board_channel=C…
# 簽章刻意不含「每分鐘都會變」的東西(等待分鐘數、執行中窗的活動時間),避免一直改訊息。
$script:BoardIn = "$PM\tmp\butler-slack-board-in.json"; $script:BoardBeat = "$PM\tmp\butler-slack-board.beat"; $script:BoardPid = "$PM\tmp\butler-slack-board.pid"
$script:BoardSig = ''; $script:BoardCheckAt = 0; $script:ProjectNames = $null

function Board-Mode { $b = [string](Slack-Cfg).board; if ($b -in 'on', 'dryrun') { return $b }; return 'off' }

function Board-ProjectName($g) {
  if (-not $script:ProjectNames) {
    $script:ProjectNames = @{}
    try { foreach ($row in (Import-Csv "$PM\personal\projects.csv" -Encoding UTF8)) { if ($(if ($row.project) { $row.project } else { $row.game }) -and $row.name -and $row.name -ne '待填') { $script:ProjectNames[[string]$(if ($row.project) { $row.project } else { $row.game })] = [string]$row.name } } } catch {}   # "game" = column name before v0.1.0
  }
  return [string]$script:ProjectNames["$g"]
}

function Board-Clock($epoch) { try { if ($epoch) { return [DateTimeOffset]::FromUnixTimeSeconds([long]$epoch).ToLocalTime().ToString('HH:mm') } } catch {}; return '' }

# v2:Slack attachment 彩色側條 + Block Kit 區塊 ----
$script:BoardColors = @{ red = '#D6334A'; amber = '#E0A100'; violet = '#7C5CD6'; blue = '#2F7FD0'; grey = '#8A8D93'; green = '#2F9E66' }
$script:BoardTasks = $null; $script:BoardTasksAt = 0

# TASK_BOARD.md 的 Title / Next Action(每 60 秒最多重讀一次);沒有列在 board 的任務改讀 spec 第一行標題
function Board-TaskInfo($task) {
  $now = NowEpoch
  if (-not $script:BoardTasks -or ($now - $script:BoardTasksAt) -ge 60) {
    $h = @{}
    try {
      $p = "$PM\TASK_BOARD.md"; $cols = $null
      foreach ($l in [IO.File]::ReadAllLines($p, $U8)) {
        if ($l -notmatch '^\|') { continue }
        $c = @($l.Trim().Trim('|').Split('|') | ForEach-Object { $_.Trim() })
        if (-not $cols -and $c -contains 'ID') { $cols = @{}; for ($i = 0; $i -lt $c.Count; $i++) { $cols[$c[$i]] = $i }; continue }
        if ($cols -and $c[0] -match '^(T-\w+)') { $h[$Matches[1]] = @{ title = $(if ($cols.ContainsKey('Title')) { $c[$cols['Title']] }); next = $(if ($cols.ContainsKey('Next Action')) { $c[$cols['Next Action']] }) } }
      }
    } catch {}
    $script:BoardTasks = $h; $script:BoardTasksAt = $now
  }
  $i = $script:BoardTasks["$task"]
  if (-not $i -and $task -match '^T-') {
    try { $sp = @(Get-ChildItem "$PM\tasks" -Filter "$task-*.md" -ErrorAction SilentlyContinue)[0]; if ($sp) { $first = [IO.File]::ReadAllLines($sp.FullName, $U8) | Where-Object { $_ -match '^#\s' } | Select-Object -First 1; $i = @{ title = (([string]$first -replace '^#\s*', '') -replace ('^' + [regex]::Escape($task) + '\s*[—\-:: ]*'), ''); next = '' }; $script:BoardTasks["$task"] = $i } } catch {}
  }
  return $i
}

# 等待原因:清掉 Markdown 記號、清單編號、多餘空白,再交給 Slack-Clean(路徑、跳脫、截斷)
function Board-Reason($t, $max) {
  $s = [string]$t
  $s = $s -replace '\*\*', '' -replace '`', '' -replace '(?m)^\s*(#+|[-*•]|\d+[\.\)、])\s+', '' -replace '^\s*(⏳|\[⏳\])\s*', ''
  return Slack-Clean $s $max
}

# 討論串用的完整訊息:保留換行,逐行清理(路徑、Markdown 記號),上限約 1500 字
function Board-Detail($t) {
  $out = @(); foreach ($ln in ([string]$t -split "\r?\n")) { $c = ($ln -replace '\*\*', '' -replace '`', '').Trim(); if ($c) { $out += (Slack-Clean $c 300) } }
  $d = $out -join "`n"; if ($d.Length -gt 1500) { $d = $d.Substring(0, 1500) + '…' }
  return $d
}
# 選項鈕:從等待訊息抓「A. … / B) … / 1. …」這類選項(至少 2 個,最多 5 個)
function Board-Options($t) {
  $opts = New-Object System.Collections.ArrayList; $seen = @{}
  foreach ($ln in ([string]$t -split "\r?\n")) {
    $c = ($ln -replace '\*\*', '' -replace '`', '').Trim()
    if ($c -match '^(?:[-*•]\s*)?(?:選項\s*)?\(?([A-Ea-e]|[1-5])\s*[\.\)、::)]\s*(.+)$') {
      $lab = $Matches[1].ToUpper(); if ($seen.ContainsKey($lab)) { continue }; $seen[$lab] = $true
      [void]$opts.Add(@{ label = $lab; text = (Slack-Clean $Matches[2] 60) })
      if ($opts.Count -ge 5) { break }
    }
  }
  if ($opts.Count -lt 2) { return @() }
  return @($opts)
}
# 快速鈕(送一則固定留言給該窗)與選項鈕的 Block Kit 區塊;value = 種類|T 號|內容(listener 解析)
$script:QuickButtons = @(
  @{ id = 'quick_wait';  text = '稍等,我晚點回' },
  @{ id = 'quick_indep'; text = '先做不相依的部分' },
  @{ id = 'quick_opts';  text = '整理成選項給我' },
  @{ id = 'quick_close'; text = '準備收窗' })
function Board-Buttons($task, $opts) {
  $out = @()
  if (@($opts).Count) {
    $els = @(); foreach ($o in @($opts)) { $lbl = "$($o.label). $($o.text)"; if ($lbl.Length -gt 70) { $lbl = $lbl.Substring(0, 70) + '…' }; $els += @{ type = 'button'; action_id = "opt_$($o.label)"; value = "opt|$task|$($o.label)|$($o.text)"; text = @{ type = 'plain_text'; text = $lbl } } }
    $out += @{ type = 'actions'; elements = $els }
  }
  $q = @(); foreach ($b in $script:QuickButtons) { $q += @{ type = 'button'; action_id = $b.id; value = "quick|$task|$($b.id)"; text = @{ type = 'plain_text'; text = $b.text } } }
  $out += @{ type = 'actions'; elements = $q }
  return $out
}

# 討論串事件:該窗寫了報告 / 送出 request / 收到管家回覆(近 24 小時,各取最新一份)→ 看板程式貼進卡片討論串一次
# 時間軸:對話快滿、帳號上限停下(同一件只貼一次)
function Board-StateEvents($s) {
  $out = @()
  try { if ([double]$s.ctx -ge 85) { $out += [pscustomobject]@{ key = "ctx85|$($s.sid)"; text = "⚠️ *對話快滿了* · ctx $([int]$s.ctx)%(建議讓它寫 HANDOVER 或整理後收窗)" } } } catch {}
  if ($s.limitStop) { $out += [pscustomobject]@{ key = "limit|$($s.sid)|$((Get-Date).ToString('yyyyMMdd'))"; text = "⛔ *帳號上限停下* · $(Board-Clock $s.limitAt)(額度重置後控制台會叫它接續)" } }
  return $out
}
function Board-Events($task) {
  $out = @(); if (-not $task -or $task -notmatch '^T-') { return $out }
  $kinds = @(@{ dir = "$PM\reports\inbox"; icon = '📄'; label = '寫了報告' }, @{ dir = "$PM\coordination\requests"; icon = '📮'; label = "送出 request 給$($MgrName)" }, @{ dir = "$PM\coordination\replies"; icon = '📬'; label = "$($MgrName)回覆" })
  foreach ($k in $kinds) {
    try {
      $fi = @(Get-ChildItem $k.dir -Filter "$task-*.md" -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -gt (Get-Date).AddHours(-24) } | Sort-Object LastWriteTime -Descending)[0]
      if (-not $fi) { continue }
      $lines = @([IO.File]::ReadAllLines($fi.FullName, $U8) | Where-Object { $_.Trim() } | Select-Object -First 10 | ForEach-Object { Slack-Clean ($_ -replace '\*\*', '' -replace '^#+\s*', '') 160 })
      $body = ($lines -join "`n"); if ($body.Length -gt 900) { $body = $body.Substring(0, 900) + '…' }
      $out += [pscustomobject]@{ key = "$($k.icon)|$($fi.Name)|$($fi.LastWriteTime.Ticks)"; text = "$($k.icon) *$($k.label)* · $($fi.Name) · $($fi.LastWriteTime.ToString('HH:mm'))`n$body" }
    } catch {}
  }
  return $out
}

function Board-Sec($md) { return @{ type = 'section'; text = @{ type = 'mrkdwn'; text = $md } } }
function Board-Ctx($md) { return @{ type = 'context'; elements = @(@{ type = 'mrkdwn'; text = $md }) } }

# 一個窗只有一則卡片;固定條列格式;需要你時卡片重發到最下面並 @你(取代另外的推播)
# 卡片格式:
# *🟡 需你決定 · *
# • 視窗:· 專案 · 模型 · ctx · 🔒特殊帳號
#   • 任務目標:TASK_BOARD Title(或 spec 標題)
#   • 目前進度:最近動作(執行中)
#   • 需要你:等待原因(權限卡另附指令框與能否在 Slack 核准)
#   • 下一步:TASK_BOARD Next Action
#   [選項鈕][快速鈕] 或 [✅ 核准這一次][⛔ 拒絕]
# 自 14:20 · 完整訊息在討論串 · 回覆討論串 = 傳話給
function Board-ApproveReq($sid) {
  try {
    $d = "$PM\coordination\live\approve"; if (-not [IO.Directory]::Exists($d)) { return $null }
    foreach ($f in [IO.Directory]::GetFiles($d, '*.req')) { try { $r = [IO.File]::ReadAllText($f, $U8) | ConvertFrom-Json; if ([string]$r.sid -ne "$sid") { continue }
        $exp = [long]$r.exp; $end = $(if ([long]$r.end -gt 0) { [long]$r.end } else { $exp }); try { $exp = [Math]::Max($exp, [long]([IO.File]::ReadAllText("$d\$($r.id).renew")).Trim()) } catch {}
        if ((NowEpoch) -le $end) { $r | Add-Member -NotePropertyName expired -NotePropertyValue ((NowEpoch) -gt $exp) -Force; return $r } } catch {} }
  } catch {}
  return $null
}
function Board-Item($s, $kind, $extra) {
  #   一般 Block Kit(不用舊式彩色側條)、一窗一則原地更新、不刪不重發;卡片只留 2~3 行 + 按鈕;
  #   任務目標 / Next Action / 完整訊息放討論串;需要你時在討論串 @你(手機會響,頻道不多出訊息)
  $task = [string]$s.task; if (-not $task) { $task = [string]$s.short }
  $tk = Slack-Clean $task 24
  $g = [string]$s.project; $gn = Board-ProjectName $g
  $since = Board-Clock $s.stateAt
  $info = Board-TaskInfo $task
  $title = $(if ($info -and $info.title) { Slack-Clean ($info.title -replace '\*\*', '') 80 } else { '' })
  $next = $(if ($info -and $info.next) { Slack-Clean ($info.next -replace '\*\*', '') 300 } else { '' })
  $tool = ''; if ([string]$s.waitText -match 'permission to use (\S+)') { $tool = $Matches[1] }
  $need = ''
  switch ($kind) {
    'limit'  { $emo = '🔴'; $lbl = '帳號上限停下'; $need = Board-Reason $s.waitText 120 }
    'perm'   { $emo = '🔐'; $lbl = '等權限'; $need = $(if ($tool) { "要用 $tool" } else { Board-Reason $s.waitText 120 }) }
    'decide' { $emo = '🟡'; $lbl = '需你決定'; $need = Board-Reason $s.waitText 150 }
    'wait'   { $emo = '🟡'; $lbl = '等你'; $need = Board-Reason $s.waitText 150 }
    'ext'    { $emo = '⏳'; $lbl = '等時間'; $need = (@($extra, (Board-Reason $s.waitText 100)) | Where-Object { $_ }) -join ' · ' }
    'dead'   { $emo = '⚫'; $lbl = '沒心跳'; $need = '視窗可能已關或當掉,請回電腦確認' }
    default  { $emo = '🔵'; $lbl = '執行中' }
  }
  $needYou = ($kind -in 'perm', 'decide', 'wait', 'limit')
  # 最近動作(執行中才顯示)
  $recent = ''
  if ($kind -eq 'busy') {
    $lt = @{}; try { foreach ($l in [IO.File]::ReadAllLines("$LIVE\$($s.sid).lasttool", $U8)) { $i = $l.IndexOf('='); if ($i -gt 0) { $lt[$l.Substring(0, $i)] = $l.Substring($i + 1) } } } catch {}
    if ($lt.tool -and [long]$lt.at -gt ((NowEpoch) - 1800)) { $recent = "$(Board-Clock $lt.at) $($lt.tool) $(Slack-Clean (([string]$lt.cmd) -replace '\\n', ' ' -replace '\\"', '"') 60)" }
    else { $recent = Board-Reason $s.lastMsg 80 }
  }
  # 權限:要做什麼 + 能不能在 Slack 核准
  $approve = $null; $code = ''
  if ($kind -eq 'perm') {
    $lt = @{}; try { foreach ($l in [IO.File]::ReadAllLines("$LIVE\$($s.sid).lasttool", $U8)) { $i = $l.IndexOf('='); if ($i -gt 0) { $lt[$l.Substring(0, $i)] = $l.Substring($i + 1) } } } catch {}
    $approve = Board-ApproveReq $s.sid; $askQ = $null; if ($approve -and $approve.kind -eq 'ask') { $askQ = $approve; $approve = $null }   # 選項題有自己的卡,看板不放核准鈕、不另外響
    if ($askQ) { $need = "選項題:$(Slack-Clean $askQ.target 90)" }
    elseif ($approve) { $need = "$($approve.tool)  ``$(Slack-Clean $approve.target 90)``" }
    else {
      $cmdTxt = ([string]$lt.cmd) -replace '\\"', '"' -replace '\\\\', '\' -replace '\\n', "`n"
      if ($cmdTxt -and [long]$lt.at -ge ([long]$s.stateAt - 120)) {
        $one = ($cmdTxt -split "`n")[0]; if ($one.Length -gt 120) { $one = $one.Substring(0, 120) + '…' }
        $need = "$([string]$lt.tool)  ``$($one -replace '`', "'")``"
        if ($lt.risk -eq 'high') { $need = "🚨 $need" }
      }
    }
  }
  # 選項已做成按鈕 → 問題文字不再重複選項行
  $opts = @(); if ($kind -in 'decide', 'wait', 'limit') { $opts = @(Board-Options $s.waitText); if ($opts.Count) { $q = (([string]$s.waitText -split "\r?\n") | Where-Object { $_ -notmatch '^\s*(?:[-*•]\s*)?(?:選項\s*)?\(?([A-Ea-e]|[1-5])\s*[\.\)、::)]\s*' }) -join "`n"; $nq = Board-Reason $q 150; if ($nq) { $need = $nq } } }
  if ($g -eq 'PM') { $gn = '' }
  # ---- 卡片 ----
  $head = "*$emo $tk $lbl*$(if ($since -and $kind -ne 'busy') { "  ·  自 $since" })"
  $body = $(if ($kind -eq 'busy') { '' } else { $need })
  $blocks = @(Board-Sec ($head + $(if ($body) { "`n$body" })))
  $meta = @($(if ($title) { Slack-Clean $title 28 }), $(if ($gn) { $gn } elseif ($g -and $g -ne 'PM') { $g }), [string]$s.model, $(if ("$($s.ctx)" -ne '') { "ctx $([int]([math]::Floor([double]$s.ctx / 10) * 10))%" })) | Where-Object { $_ }
  if ($kind -eq 'busy' -and $recent) { $blocks += Board-Ctx "最近:$recent" }
  elseif (@($meta).Count) { $blocks += Board-Ctx ($meta -join '  ·  ') }   # Slack rejects an empty context text (invalid_blocks)
  $optSig = ''
  # plugins (ui.ps1 boardMenu = { param($task, $kind) @(@{ text = '...'; id = 'my_action' }) }) add items to the card's ⋯ menu;
  # the Slack listener sends them back as quick_menu with value quick|<task>|<id>, for the plugin's listen.ps1 action hook
  $plugMenu = @(); if ($script:BPUi) { foreach ($r in (Invoke-ButlerHook $script:BPUi 'boardMenu' @($task, $kind))) { foreach ($it in @($r.value)) { if ($it -and $it.text -and $it.id) { $plugMenu += @{ text = @{ type = 'plain_text'; text = [string]$it.text }; value = "quick|$task|$($it.id)" } } } } }
  if ($approve) {
    $ab = @{ type = 'button'; action_id = 'approve_live'; style = 'primary'; value = [string]$approve.id; text = @{ type = 'plain_text'; text = '✅ 核准一次' } }
    if ($approve.risk) { $blocks += Board-Ctx "🚨 高風險:$($approve.risk)(做了可能無法復原)"; $ab.confirm = @{ title = @{ type = 'plain_text'; text = '高風險,確定核准?' }; text = @{ type = 'plain_text'; text = "$($approve.risk)。做了可能無法復原。" }; confirm = @{ type = 'plain_text'; text = '確定核准' }; deny = @{ type = 'plain_text'; text = '先不要' }; style = 'danger' } }
    if ($approve.shell) { $ac = [string]$approve.detail; for ($i = 0; $i -lt $ac.Length; $i += 2800) { $blocks += @{ type = 'section'; text = @{ type = 'plain_text'; emoji = $false; text = $ac.Substring($i, [Math]::Min(2800, $ac.Length - $i)) } } } }   # 指令要看得到全文
    if ($approve.expired) { $blocks += @{ type = 'actions'; elements = @(@{ type = 'button'; action_id = 'renew_live'; value = [string]$approve.id; text = @{ type = 'plain_text'; text = '🔄 按鈕已過期,重新申請' } }) } }
    else {
    $blocks += @{ type = 'actions'; elements = @(
        $ab,
        @{ type = 'button'; action_id = 'deny_live'; style = 'danger'; value = [string]$approve.id; text = @{ type = 'plain_text'; text = '⛔ 拒絕' } }) }
    }
  } elseif ($kind -eq 'perm') {
    $blocks += Board-Ctx $(if ($askQ) { '請到選項題卡回答,或回電腦答' } elseif ($need -like '🚨*') { '高風險動作只能回電腦按' } else { "請回電腦按:$((Perm-Info $s).why)" })
  } elseif ($kind -in 'decide', 'wait', 'limit') {
    $optSig = ((@($opts) | ForEach-Object { $_.label }) -join '')
    $els = @()
    foreach ($o in @($opts)) { $l = "$($o.label). $($o.text)"; if ($l.Length -gt 28) { $l = $l.Substring(0, 28) + '…' }; $els += @{ type = 'button'; action_id = "opt_$($o.label)"; value = "opt|$task|$($o.label)|$($o.text)"; text = @{ type = 'plain_text'; text = $l } } }
    $menu = @(); foreach ($b in $script:QuickButtons) { $menu += @{ text = @{ type = 'plain_text'; text = $b.text }; value = "quick|$task|$($b.id)" } }
    $menu += @($plugMenu)
    $els += @{ type = 'overflow'; action_id = 'quick_menu'; options = $menu }
    $blocks += @{ type = 'actions'; elements = $els }
  } elseif ($plugMenu.Count) {   # plugin menu items stay reachable on cards that have no quick menu
    $blocks += @{ type = 'actions'; elements = @(@{ type = 'overflow'; action_id = 'quick_menu'; options = @($plugMenu) }) }
  }
  # ---- 討論串內容 ----
  $infoLines = @("📌 *$tk*$(if ($title) { "  $title" })"); if ($gn -or ($g -and $g -ne 'PM')) { $infoLines += "專案:$((@($g, $gn) | Where-Object { $_ }) -join ' ')" }; if ($next) { $infoLines += "下一步:$next" }; $infoLines += "_在這個討論串回覆 = 傳話給 $tk(不構成 push、刪檔等不可逆動作的授權)_"
  $detail = ''; $detailKey = ''
  if ($needYou) { $d = Board-Detail $s.waitText; if ($d) { $detail = "🗒 $since 的完整訊息`n$d"; $detailKey = "$($s.sid)|$($s.stateAt)" } }
  # 需要你時在討論串 @你:權限 / 上限立刻,其餘等滿 yellow_after_min 分(預設 20);上限每天一次
  $notifyKey = ''
  if ($needYou -and (Slack-PushOn) -and $s.stateAt -and -not ($kind -eq 'perm' -and $askQ)) {
    $yMin = 20; [void][int]::TryParse([string](Slack-Cfg).yellow_after_min, [ref]$yMin)
    if ($kind -eq 'limit') { $notifyKey = "$($s.sid)|limit|$((Get-Date).ToString('yyyyMMdd'))" }
    elseif ($kind -eq 'perm' -or ((NowEpoch) - [long]$s.stateAt) -ge $yMin * 60) { $notifyKey = "$($s.sid)|$($s.stateAt)|$kind" }
  }
  $plainNeed = ($need -replace '[*`]', '') -replace '\s+', ' '
  return [pscustomobject]@{
    task = $task; text = "$emo $task $lbl$(if ($plainNeed) { ':' + $plainNeed })"; blocks = $blocks
    info = ($infoLines -join "`n"); detail = $detail; detailKey = $detailKey; events = @(@(Board-Events $task) + @(Board-StateEvents $s))
    endText = "✅ *$tk 已結束*$(if ($title) { '  ·  ' + (Slack-Clean $title 28) })"
    notifyKey = $notifyKey; notifyText = "$emo $lbl$(if ($plainNeed) { ':' + $plainNeed })"
    sig = "$kind|$since|$title|$need|$recent|$optSig|$($approve.id)$(if ($approve.expired) { 'x' })|$($s.model)|$([int]([math]::Floor([double]$s.ctx / 10)))"
    rank = $(switch ($kind) { 'perm' { 1 } 'limit' { 2 } 'decide' { 3 } 'wait' { 5 } 'dead' { 6 } default { 9 } })
    emo = $emo; short = $(if ($kind -eq 'busy') { $lbl } elseif ($plainNeed) { Slack-Clean $plainNeed 30 } else { $lbl })
  }
}

function Board-Build($m) {
  $items = @(); $seen = @{}
  $waitBy = @{}; foreach ($s in @($m.wait)) { if ($s) { $waitBy[[string]$s.sid] = $s } }
  $extBy = @{}; foreach ($s in @($m.waitExt)) { if ($s) { $extBy[[string]$s.sid] = $s } }
  $nB = 0; $nE = 0
  foreach ($s in @($m.active)) {
    if (-not $s -or -not $s.task) { continue }
    if ($seen.ContainsKey([string]$s.task)) { continue }; $seen[[string]$s.task] = $true
    $kind = 'busy'; $extra = ''
    if ($s.limitStop) { $kind = 'limit' }
    elseif ($waitBy.ContainsKey([string]$s.sid)) { $kind = $(if ($s.waitType -in 'perm', 'decide') { $s.waitType } else { 'wait' }) }
    elseif ($extBy.ContainsKey([string]$s.sid)) { $kind = 'ext'; $extra = $(if ($s.dueText) { "預計 $($s.dueText)" } else { '' }); $nE++ }
    else { $nB++ }
    $items += Board-Item $s $kind $extra
  }
  foreach ($r in @($m.redItems)) {
    if (-not $r -or $r.kind -ne 'dead' -or -not $r.task -or $seen.ContainsKey([string]$r.task)) { continue }
    $seen[[string]$r.task] = $true
    $s = @($m.sessions | Where-Object { $_ -and $_.task -eq $r.task } | Sort-Object updated -Descending | Select-Object -First 1)[0]
    if ($s) { $items += Board-Item $s 'dead' '' }
  }
  $need = @($items | Where-Object { $_.rank -le 5 } | Sort-Object rank)
  $nD = @($items | Where-Object { $_.rank -eq 6 }).Count
  $rows = @($items | Where-Object { $_.rank -le 6 } | Sort-Object rank | ForEach-Object { [pscustomobject]@{ task = $_.task; emo = $_.emo; text = $_.short } })
  $acct = ''; try { if (Get-Command ActiveAcct -ErrorAction SilentlyContinue) { $a = ActiveAcct; if ($a) { $acct = [string]$a.label } } } catch {}
  $r5 = $(if ("$($m.rl5)" -ne '') { [int]([math]::Floor([double]$m.rl5 / 10) * 10) } else { -1 }); $r7 = $(if ("$($m.rl7)" -ne '') { [int]([math]::Floor([double]$m.rl7 / 10) * 10) } else { -1 })
  $quota = ''; if ($r5 -ge 0 -or $r7 -ge 0) { $quota = "Claude$(if ($acct) { ' ' + (Slack-Clean $acct 20) }) 5h $(if ($r5 -ge 0) { "${r5}%+" } else { '—' }) · 7d $(if ($r7 -ge 0) { "${r7}%+" } else { '—' })" }
  $counts = "*需你處理 $($need.Count)*  ·  執行中 $nB  ·  等時間 $nE$(if ($nD) { "  ·  沒心跳 $nD" })"
  $sumFootTxt = "待驗收 $([int]$m.valOpen) · 待拍板 $([int]$m.pendOpen) · 報告待收 $([int]$m.inbox)$(if ($quota) { '  ·  ' + $quota })"
  $sumSig = "$counts|$sumFootTxt|" + (($rows | ForEach-Object { "$($_.task)=$($_.text)" }) -join ',')
  $summary = "📋 $($MgrName)看板 | 需你處理 $($need.Count)" + $(if ($rows.Count) { ' | ' + (($rows | ForEach-Object { "$($_.task) $($_.text)" }) -join ' / ') } else { '' })
  return [pscustomobject]@{
    items = $items; summary = $summary; summarySig = $sumSig; endedText = '已結束'; seq = ''
    sumHead = "*📋 $($MgrName)看板*  ·  $((Get-Date).ToString('HH:mm'))"; sumCounts = $counts; sumRows = $rows; sumEmpty = '目前沒有要你處理的窗'; sumFoot = $sumFootTxt; sumColor = $script:BoardColors['grey']; endColor = $script:BoardColors['green']
  }
}

function Board-Ensure {
  $now = NowEpoch; if (($now - $script:BoardCheckAt) -lt 15) { return }; $script:BoardCheckAt = $now
  $alive = $false
  try { if ([IO.File]::Exists($script:BoardPid)) { $bp = [int](([IO.File]::ReadAllText($script:BoardPid)).Trim()); if ($bp -and (Get-Process -Id $bp -ErrorAction SilentlyContinue)) { $alive = $true } } } catch {}
  if (-not $alive) {
    try { Start-Process powershell -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', "`"$PM\addons\slack\butler-slack-board.ps1`"") -WindowStyle Hidden | Out-Null; Slack-Log "board runner started (mode=$(Board-Mode))" } catch { Slack-Log "board runner spawn failed: $($_.Exception.Message)" }
  }
}

# 由 Tick 在每次新 model 時呼叫
function BoardPass($m) {
  if (-not $m -or (Board-Mode) -eq 'off') { return }
  try { [IO.File]::WriteAllText($script:BoardBeat, "$(NowEpoch)") } catch {}
  $b = Board-Build $m
  $sig = (($b.items | ForEach-Object { "$($_.task)=$($_.sig)" }) -join ';') + '#' + $b.summarySig
  if ($sig -ne $script:BoardSig) {
    $b.seq = [string](NowEpoch)
    try { [IO.File]::WriteAllText("$($script:BoardIn).tmp", ($b | ConvertTo-Json -Depth 12 -Compress), $U8); if ([IO.File]::Exists($script:BoardIn)) { [IO.File]::Delete($script:BoardIn) }; [IO.File]::Move("$($script:BoardIn).tmp", $script:BoardIn); $script:BoardSig = $sig } catch {}
  }
  Board-Ensure
}
