# butler-slack-cards.ps1 — Slack 短訊息、選項題按鈕、總覽、推送清單。由 butler-slack-listen.ps1 dot-source(用它的 Api / Now / Read-Cfg / Read-Shared / Find-Sid …)。
# 說明 docs\how-to\addon-slack.md;授權規則 addons\slack\templates\_inc-slack.md。
# 開關都在 coordination\live\slack.cfg:slim(短訊息與總覽)、ask_buttons(選項題)、pushq(推送清單)、approve_all(全部核准)。沒寫 = 關 = 舊行為。
# 核准票 approve\<id>.tkt 只由這支寫(user 在清單卡按核准之後);認票在 butler-slack-approve.ps1。
$CARDST = "$TMP\butler-slack-cards.json"; $CARDOUT = "$TMP\butler-slack-cards-out"; $CARDFULL = "$TMP\butler-slack-full"; $OVIN = "$TMP\butler-slack-overview.json"
$PQDIR = "$Root\coordination\pushq"; $PQST = "$LIVE\approve\pushq.json"
$PQTTL = 86400; $TKTTL = 7200; $PQGROUP = 300; $PQSHOW = 12; $REMIND = @(7200, 14400)   # 單 24 小時撤下、票 2 小時、5 分鐘內不再響、一張卡最多 12 筆在等、提醒時點
function Cfg-On($key) { return ([string](Read-Cfg)[$key] -eq 'on') }
function Slim-On { return (Cfg-On 'slim') }
try { [IO.File]::WriteAllText("$TMP\butler-slack-cards.ver", "1|$PID") } catch {}   # 控制台用它確認跑的是新版 listener
function Ring-Ok {   # 提醒能不能響:推手機開著、不在勿擾時段(過了再補)
  $c = Read-Cfg; if ([string]$c.push_phone -ne 'on') { return $false }; return (-not (In-Quiet $c))
}
$env:GIT_NO_LAZY_FETCH = '1'; $env:GIT_TERMINAL_PROMPT = '0'; $env:GCM_INTERACTIVE = 'never'   # 收單檢查只讀本機:不讓 git 自動補抓物件(那會執行 repo 設定裡的程式),不跳登入視窗
$script:ApPostNext = @{}   # 核准 / 選項題卡發失敗,15 秒後再試(Approve-Poll 用)
function In-Quiet($c) {
  if ([string]$c.quiet -notmatch '^(\d{1,2}):(\d{2})\s*-\s*(\d{1,2}):(\d{2})$') { return $false }
  $a = [int]$Matches[1] * 60 + [int]$Matches[2]; $z = [int]$Matches[3] * 60 + [int]$Matches[4]; $n = (Get-Date).Hour * 60 + (Get-Date).Minute
  return $(if ($a -le $z) { $n -ge $a -and $n -lt $z } else { $n -ge $a -or $n -lt $z })
}
function Audit-Log($o) { try { [IO.File]::AppendAllText("$TMP\butler-slack-approvals.jsonl", (([pscustomobject]$o | ConvertTo-Json -Compress) + "`n"), $U8) } catch {} }
function Write-Atomic($path, $text) { $d = [IO.Path]::GetDirectoryName($path); if (-not [IO.Directory]::Exists($d)) { [void][IO.Directory]::CreateDirectory($d) }; $t = "$path.tmp"; [IO.File]::WriteAllText($t, $text, $U8); for ($wi = 0; ; $wi++) { try { if ([IO.File]::Exists($path)) { [IO.File]::Replace($t, $path, [NullString]::Value) } else { [IO.File]::Move($t, $path) }; return } catch { if ($wi -ge 9) { throw }; Start-Sleep -Milliseconds 50 } } }   # 防毒或別的程式剛好在讀:重試半秒

# ---- 文字 ----
function Esc-Mr($s) { return ([string]$s -replace '&', '&amp;' -replace '<', '&lt;' -replace '>', '&gt;') }   # 視窗的文字不得變成 @ 或連結
function One-Line($s, $max) { $t = ((([string]$s) -replace '[\u200B-\u200F\u202A-\u202E\u2060-\u2069\uFEFF]', '' -replace '\s+', ' ')).Trim(); return (Cut-Nice $t $max) }
function Cut-Nice([string]$t, [int]$max) {   # 截在字的邊界:優先停在最後 20 字內的標點或空白;不切開代理對
  if ($t.Length -le $max) { return $t }
  $c = $t.Substring(0, $max); $i = $c.LastIndexOfAny([char[]]' ,。;、,;:!?)）」』')
  if ($i -ge ($max - 20) -and $i -gt 0) { $c = $c.Substring(0, $i + 1) } elseif ($c -match '[A-Za-z0-9_]$' -and $t[$c.Length] -match '[A-Za-z0-9_]') { $k = $c -replace '[A-Za-z0-9_./-]+$', ''; if ($k.Length -ge ($max - 30) -and $k) { $c = $k } }
  if ([char]::IsHighSurrogate($c[$c.Length - 1])) { $c = $c.Substring(0, $c.Length - 1) }
  return ($c.TrimEnd() + '…')
}
function Clip-Lines($lines, [int]$maxL, [int]$maxC) {   # 回 @{ t; cut }:最多幾行、總共幾字
  $o = @(); $n = 0; $cut = $false
  foreach ($l in @($lines)) {
    if ($o.Count -ge $maxL -or $n -ge $maxC) { $cut = $true; break }
    if (($n + $l.Length) -gt $maxC) { $left = $maxC - $n; if ($left -ge 12 -or -not $o.Count) { $o += (Cut-Nice $l $left) }; $cut = $true; break }
    $o += $l; $n += $l.Length
  }
  return @{ t = ($o -join "`n"); cut = $cut }
}
function Plain-Paras($md) {   # Markdown → 段落(每段 = 行陣列);拿掉表格、程式碼區塊、標題記號、粗體記號、本機路徑
  $ps = @(); $cur = @(); $code = $false
  foreach ($ln in ((Mask-Path $md) -split "\r?\n")) {
    if ($ln -match '^\s*(```|~~~)') { $code = -not $code; continue }
    if ($code -or $ln -match '^\s*\|' -or $ln -match '^\s*([-*_]\s*){3,}$') { continue }
    $l = ($ln -replace '^\s*#{1,6}\s+', '' -replace '\*\*(.+?)\*\*', '$1' -replace '__(.+?)__', '$1' -replace '`', '' -replace '^\s*>\s?', '' -replace '^\s*[-*+]\s+', '• ').Trim()
    if ($l) { $cur += $l } elseif ($cur.Count) { $ps += , $cur; $cur = @() }
  }
  if ($cur.Count) { $ps += , $cur }
  return , $ps
}
function Last-Para($md, $maxL = 3, $maxC = 120) {   # 「等你決定」的問題本文 = 最後一段;太短或只是選項清單就往前補一行
  $ps = Plain-Paras $md; if (-not $ps.Count) { return @{ t = ''; cut = $false } }
  $i = $ps.Count - 1; $ls = @($ps[$i])
  if ($i -gt 0 -and ((($ls -join '').Length -lt 15) -or $ls[0] -match '^(•|\d+[.、)]|[A-Ea-e][.、):：])')) { $ls = @(@($ps[$i - 1])[-1]) + $ls; $i-- }
  $r = Clip-Tail $ls $maxL $maxC; if ($i -gt 0) { $r.cut = $true }; return $r
}
function Clip-Tail($lines, [int]$maxL, [int]$maxC) {   # 放不下時留「問句那行」,沒有問句就留最後幾行;一行太長就留尾巴(問題通常在最後)
  $ls = @($lines); if ($ls.Count -le $maxL -and ($ls -join '').Length -le $maxC) { return @{ t = ($ls -join "`n"); cut = $false } }
  $k = -1; for ($i = $ls.Count - 1; $i -ge 0; $i--) { if ($ls[$i] -match '[?？]') { $k = $i; break } }
  $opt = ($k -ge 0 -and $k -lt $ls.Count - 1 -and $ls[$k + 1] -match '^(•|\d+[.、)]|[A-Ea-e][.、):：])')   # 問句後面接選項:從問句往下留
  if ($opt) { $r = Clip-Lines @($ls[$k..($ls.Count - 1)]) $maxL $maxC; $r.cut = $true; return $r }
  if ($k -lt 0) { $k = $ls.Count - 1 }
  $l = $ls[$k]; if ($l.Length -gt $maxC) { $x = $l.Substring($l.Length - $maxC); if ([char]::IsLowSurrogate($x[0])) { $x = $x.Substring(1) }; $p = $x.IndexOfAny([char[]]'，。；;,、 '); if ($p -ge 0 -and $p -lt 30) { $x = $x.Substring($p + 1).TrimStart() }; return @{ t = "…$x"; cut = $true } }
  $o = @($l); $n = $l.Length; for ($i = $k - 1; $i -ge 0 -and $o.Count -lt $maxL -and ($n + $ls[$i].Length) -le $maxC; $i--) { $o = @($ls[$i]) + $o; $n += $ls[$i].Length }
  return @{ t = ($o -join "`n"); cut = $true }
}
function First-Para($md, $maxL = 5, $maxC = 200) {   # 回覆的短版 = 第一段
  $ps = Plain-Paras $md; if (-not $ps.Count) { return @{ t = ''; cut = $true } }
  $ls = @($ps[0]); $used = 1; if (($ls -join '').Length -lt 15 -and $ps.Count -gt 1) { $ls += @($ps[1]); $used = 2 }
  $r = Clip-Lines $ls $maxL $maxC; if ($ps.Count -gt $used -or [string]$md -match '(?m)^\s*(\||```)') { $r.cut = $true }; return $r
}
function Hash-Text($t) { $h = [Security.Cryptography.SHA256]::Create().ComputeHash($U8.GetBytes((([string]$t) -replace '\s+', ' ').Trim())); return (-join ($h[0..7] | ForEach-Object { $_.ToString('x2') })) }

# ---- 狀態與送出 ----
$script:Cards = $null
function Cards-St {
  if (-not $script:Cards) {
    $script:Cards = @{ decide = @{}; ov = @{}; replied = @{}; track = @{} }
    try { $o = [IO.File]::ReadAllText($CARDST, $U8) | ConvertFrom-Json; foreach ($sec in 'decide', 'replied', 'track') { foreach ($p in $o.$sec.PSObject.Properties) { $h = @{}; foreach ($q in $p.Value.PSObject.Properties) { $h[$q.Name] = $q.Value }; $script:Cards[$sec][$p.Name] = $h } }; foreach ($q in $o.ov.PSObject.Properties) { $script:Cards.ov[$q.Name] = $q.Value } } catch {}
  }
  return $script:Cards
}
function Cards-Save { try { Write-Atomic $CARDST ((Cards-St) | ConvertTo-Json -Depth 8 -Compress) } catch { Write-Log "cards state save failed: $($_.Exception.Message)" } }
$script:DmCh = ''
function Push-Dest {   # 推手機送到哪(同 butler-slack.ps1):@{ ch; at }。at = 頻道裡 @ 你的前綴,私訊不用
  $c = Read-Cfg; $to = [string]$c.push_to; $pc = [string]$c.push_channel; if (-not $pc) { $pc = [string]$c.board_channel }
  if ($to -in 'channel', 'both' -and $pc) { return @{ ch = $pc; at = "<@$($c.user_id)> " } }
  if (-not $script:DmCh -and $c.user_id) { $o = Api 'conversations.open' @{ users = [string]$c.user_id }; if ($o -and $o.ok) { $script:DmCh = [string]$o.channel.id } }
  return @{ ch = $script:DmCh; at = '' }
}
function Map-Push($ch, $ts, $task) {   # 回覆在這則底下 = 傳話給那個窗(同 butler-slack.ps1 Save-Map)
  if (-not $task -or -not $ts) { return }
  try { $h = [ordered]@{}; if ([IO.File]::Exists($PUSHMAP)) { $o = [IO.File]::ReadAllText($PUSHMAP, $U8) | ConvertFrom-Json; foreach ($p in $o.PSObject.Properties) { $h[$p.Name] = $p.Value } }; $h["$ch|$ts"] = $task; while ($h.Count -gt 300) { $h.RemoveAt(0) }; [IO.File]::WriteAllText($PUSHMAP, ([pscustomobject]$h | ConvertTo-Json -Compress), $U8) } catch {}
}
function Mr-Sec($t) { return @{ type = 'section'; text = @{ type = 'mrkdwn'; text = $t } } }
function Mr-Ctx($t) { return @{ type = 'context'; elements = @(@{ type = 'mrkdwn'; text = $t }) } }
function Btn-El($id, $text, $value, $style = '') { $b = @{ type = 'button'; action_id = $id; text = @{ type = 'plain_text'; text = (Cut-Nice $text 70) }; value = [string]$value }; if ($style) { $b.style = $style }; return $b }
function Btn-Confirm($title, $text, $yes) { return @{ title = @{ type = 'plain_text'; text = $title }; text = @{ type = 'plain_text'; text = $text }; confirm = @{ type = 'plain_text'; text = $yes }; deny = @{ type = 'plain_text'; text = '先不要' }; style = 'danger' } }
function Full-Save($text) {   # 存全文,回編號;「看全文」按了才貼
  if (-not [IO.Directory]::Exists($CARDFULL)) { [void][IO.Directory]::CreateDirectory($CARDFULL) }
  $id = [guid]::NewGuid().ToString('N'); [IO.File]::WriteAllText("$CARDFULL\$id.txt", [string]$text, $U8); return $id
}
function Full-Click($val, $ch, $mts) {
  if ($val -cnotmatch '\A[0-9a-f]{32}\z') { return }
  $f = "$CARDFULL\$val.txt"
  if ([IO.File]::Exists("$CARDFULL\$val.shown") -and (-not [IO.File]::Exists("$CARDFULL\$val.cmd") -or [IO.File]::ReadAllText("$CARDFULL\$val.shown") -ceq [string]$mts)) { return }   # 指令:同一張卡只貼一次,換新卡可再看
  if (-not [IO.File]::Exists($f)) { [void](Api 'chat.postMessage' @{ channel = $ch; thread_ts = $mts; text = '這則的全文已經清掉了(只留 3 天),請看電腦上的視窗。' }); return }
  if ([IO.File]::Exists("$CARDFULL\$val.cmd")) {   # 指令原樣貼(plain_text,不解讀格式)
    $r = Api 'chat.postMessage' @{ channel = $ch; thread_ts = $mts; text = '完整指令'; blocks = @(Approve-CmdBlocks ([IO.File]::ReadAllText($f, $U8))) }; if ($r -and $r.ok) { [IO.File]::WriteAllText("$CARDFULL\$val.shown", [string]$mts) }; return
  }
  $cs = @(Split-Text (To-Slack (Esc-Mr ([IO.File]::ReadAllText($f, $U8))))); $ok = $true
  for ($i = 0; $i -lt $cs.Count; $i++) { $r = Api 'chat.postMessage' @{ channel = $ch; thread_ts = $mts; text = $(if ($cs.Count -gt 1) { "($($i + 1)/$($cs.Count)) " } else { '' }) + $cs[$i]; unfurl_links = $false }; if (-not $r -or -not $r.ok) { $ok = $false } }
  if ($ok) { [IO.File]::WriteAllText("$CARDFULL\$val.shown", '1') }
}
function Cmd-Save($id, $text) {   # 核准卡收起來的指令:存原文給「看完整指令」用。存不了回 '' = 卡片照舊顯示全文
  try { if ([string]$id -cnotmatch '\A[0-9a-f]{32}\z') { return '' }; if (-not [IO.Directory]::Exists($CARDFULL)) { [void][IO.Directory]::CreateDirectory($CARDFULL) }; $f = "$CARDFULL\$id.txt"; if (-not [IO.File]::Exists($f) -or [IO.File]::ReadAllText($f, $U8) -cne [string]$text) { [IO.File]::WriteAllText($f, [string]$text, $U8) }; [IO.File]::WriteAllText("$CARDFULL\$id.cmd", '1'); return [string]$id } catch { return '' }
}
function Note-To($sid, $text) { try { [IO.File]::AppendAllText("$LIVE\$sid.note", "$(Now)|!sys:$(([string]$text) -replace '[\r\n]+', ' ')`n", $U8); return $true } catch { Write-Log "note write failed ($sid)"; return $false } }
function Sess-Kv($sid) { $h = @{}; try { foreach ($l in [IO.File]::ReadAllLines("$LIVE\$sid.session", $U8)) { $k = $l.IndexOf('='); if ($k -gt 0) { $h[$l.Substring(0, $k)] = $l.Substring($k + 1) } } } catch {}; return $h }
$script:GoneAt = @{}
function Sid-Closed($sid) {   # 正常關窗 = .state closed;直接關掉或當掉 = 心跳(每 30 秒)停了 15 分鐘,而且連看 90 秒都沒恢復(電腦剛睡醒時心跳會先是舊的)
  if ([string](Live-State $sid).state -in 'closed', 'dead') { return $true }
  $up = 0; try { foreach ($l in [IO.File]::ReadAllLines("$LIVE\$sid.usage", $U8)) { if ($l -match '^updated_at=(\d+)') { $up = [long]$Matches[1] } } } catch {}
  if (-not $up -or ((Now) - $up) -lt 900) { $script:GoneAt.Remove([string]$sid); return $false }
  if (-not $script:GoneAt[[string]$sid]) { $script:GoneAt[[string]$sid] = Now }; return (((Now) - [long]$script:GoneAt[[string]$sid]) -ge 90)
}

# ---- 從指令判斷要做什麼(只給人看;判斷不了就明講)----
function Cmd-Detect([string]$cmd) {
  $c = $cmd -replace '[`\\]\r?\n', ' '; $hits = @()
  $pos = '(?im)(?:^|[;&|({])\s*'; $go = '(?:\s+(?:-[Cc]|--git-dir|--work-tree)\s+(?:"[^"]*"|''[^'']*''|[^\s;&|]+)|\s+--?[\w-]+(?:=\S+)?)*\s+'
  $arg = '((?:"[^"\n]*"|''[^''\n]*''|[^;&|\n"''])*)'
  function Toks($a) { return @([regex]::Matches(($a -replace '\d?>\s*(&\d|\S+)', ''), '"[^"]*"|''[^'']*''|\S+') | ForEach-Object { $_.Value.Trim('"', "'") } | Where-Object { $_ }) }
  function Vague($a) { return ($a -match '[$`*?{]|%\w+%') }
  foreach ($m in [regex]::Matches($c, "${pos}git(?:\.exe)?${go}push\b$arg")) {
    $a = $m.Groups[1].Value; $tk = Toks $a; $op = @($tk | Where-Object { $_ -like '-*' }); $av = @($tk | Where-Object { $_ -notlike '-*' })
    $verb = '推送'; if ($op -cmatch '^(-[a-zA-Z]*f[a-zA-Z]*|--fo[^l].*|--mir.*)$' -or @($av | Where-Object { $_.StartsWith('+') }).Count) { $verb = '強制推送' } elseif ($op -cmatch '^(-[a-zA-Z]*d[a-zA-Z]*|--del.*|--prune)$' -or @($av | Where-Object { $_.StartsWith(':') }).Count) { $verb = '刪除遠端分支' } elseif ($op -match '^--tags$' -or $a -match 'refs/tags/' -or (@($av).Count -gt 1 -and $av[1] -ceq 'tag')) { $verb = '推送 tag' }
    $t = ''; if ($av.Count -ge 2 -and -not (Vague $a) -and -not @($op | Where-Object { $_ -cnotmatch '^(-[uqvfd]+|--set-upstream|--quiet|--verbose|--progress|--porcelain|--force|--force-with-lease(=\S+)?|--force-if-includes|--delete|--tags|--no-verify)$' }).Count) { $t = (@($av[1..($av.Count - 1)] | ForEach-Object { "$($av[0])/$(($_ -replace '^\+', '' -replace '^.*:', '') -replace '^refs/heads/', '')" }) -join '、') }
    $hits += @{ v = $verb; t = $t; p = 1 }
  }
  foreach ($x in @(@('branch', '-[dD]\b|--delete', '刪除分支'), @('reset', '--hard', '還原(reset --hard)'), @('restore', '', '還原檔案'), @('clean', '', '清除未追蹤的檔案'), @('tag', '', '打 tag'))) {
    foreach ($m in [regex]::Matches($c, "${pos}git(?:\.exe)?${go}$($x[0])\b$arg")) { $a = $m.Groups[1].Value; if ($x[1] -and $a -cnotmatch $x[1]) { continue }; if ($x[0] -eq 'tag' -and $a -notmatch '\S|^$') { continue }; $av = @(Toks $a | Where-Object { $_ -notlike '-*' }); $hits += @{ v = $x[2]; t = $(if ($av.Count -and -not (Vague $a)) { $av -join '、' } else { '' }); p = 1 } }
  }
  foreach ($m in [regex]::Matches($c, "${pos}(?:remove-item|rm|del|erase|rmdir|rd|ri|unlink)(?:\.exe)?(?=\s)$arg")) { $a = $m.Groups[1].Value; $av = @(Toks $a | Where-Object { $_ -notlike '-*' -and $_ -notmatch '^/[a-z]$' -and $_ -notin 'SilentlyContinue', 'Stop' }); $hits += @{ v = '刪除'; t = $(if ($av.Count -and -not (Vague $a)) { $av -join '、' } else { '' }); p = 1 } }
  foreach ($m in [regex]::Matches($c, "${pos}git(?:\.exe)?${go}commit\b")) { $hits += @{ v = '提交(只在本機)'; t = '本機'; p = 0 } }
  $hits = @(@($hits | Where-Object { $_.p }) + @($hits | Where-Object { -not $_.p }))
  $vs = @($hits | ForEach-Object { $_.v } | Select-Object -Unique)
  $lines = @($hits | Select-Object -First 4 | ForEach-Object { $_.v + ' → ' + $(if ($_.t) { One-Line $_.t 90 } else { '看不出目標' }) } | Select-Object -Unique)
  if ($hits.Count -gt 4) { $lines += "還有 $($hits.Count - 4) 個動作" }
  return @{ verbs = $vs; text = ($lines -join ';'); clear = ($hits.Count -and -not @($hits | Where-Object { -not $_.t }).Count) }
}

# ---- 核准卡精簡----
# 整條指令每一段都認得才收起來,回傳給人看的摘要行;有一段認不得(腳本、刪除、強推、變數目標、子殼…)就回 $null = 卡片照舊顯示全文。
# 只決定「怎麼顯示」,不決定放不放行。拿不準一律回 $null。
function Cs-Split([string]$s, $ps, $out, $lv = 0) {   # 依 ; 換行 | & { } 切段(看引號);$( ) 內容另外切。切不乾淨回 $false
  if ($lv -gt 4) { return $false }
  $b = New-Object Text.StringBuilder; $q = ''; $i = 0; $n = $s.Length; $sep = ';'
  while ($i -lt $n) {
    $c = $s[$i]; $nx = $(if ($i + 1 -lt $n) { $s[$i + 1] } else { [char]0 })
    if ($q -ceq "'") { [void]$b.Append($c); if ($c -eq "'") { $q = '' }; $i++; continue }
    if ($c -eq '`') { return $false }
    if ($c -eq '\' -and -not $ps) { if ($nx -notmatch '[nt"$\\|()/.]') { return $false }; if ($q -and $nx -cmatch '[nt"$\\]') { [void]$b.Append(' '); $i += 2; continue }; if (-not $q) { return $false }; [void]$b.Append($c); $i++; continue }
    if ($c -eq '$' -and $nx -eq '(') {
      if ($i + 2 -lt $n -and $s[$i + 2] -eq '(') { return $false }
      $d = 1; $k = $i + 2; $iq = ''
      while ($k -lt $n -and $d) { $x = $s[$k]; if ($iq) { if ($x -eq $iq) { $iq = '' } } elseif ($x -eq "'" -or $x -eq '"') { $iq = $x } elseif ($x -eq '(') { $d++ } elseif ($x -eq ')') { $d-- }; $k++ }
      if ($d -or -not (Cs-Split $s.Substring($i + 2, $k - $i - 3) $ps $out ($lv + 1))) { return $false }
      [void]$b.Append([char]1); $i = $k; continue
    }
    if ($c -eq '$' -and $nx -eq '{') { $k = $s.IndexOf('}', $i); if ($k -lt 0) { return $false }; $in = $s.Substring($i + 2, $k - $i - 2); if ($in -cnotmatch '\A[A-Za-z_]\w*\z') { if ($in -match '[$(`]') { return $false }; [void]$b.Append([char]1) } else { [void]$b.Append('$' + $in); if ($k + 1 -lt $n -and $s[$k + 1] -match '\w') { return $false } }; $i = $k + 1; continue }
    if ($q) { [void]$b.Append($c); if ($c -eq '"') { $q = '' }; $i++; continue }
    if ($c -eq "'" -or $c -eq '"') { $q = [string]$c; [void]$b.Append($c); $i++; continue }
    if ($c -eq '#' -and ($i -eq 0 -or $s[$i - 1] -match '[\s;]')) { return $false }
    if ($c -eq '<' -and $nx -in '<', '(') { return $false }
    if ($c -eq '&' -and (($i -gt 0 -and $s[$i - 1] -eq '>') -or $nx -eq '>')) { [void]$b.Append($c); $i++; continue }
    if ($c -in '(', ')') { if (-not $ps) { return $false }; $c = ';' }
    if ($c -in ';', '|', '&', '{', '}', "`n") {
      $two = ($c -in '|', '&' -and $nx -eq $c); [void]$out.Add(@{ t = $b.ToString().Trim(); sep = $sep; lv = $lv }); [void]$b.Clear(); $sep = $(if ($two) { "$c$c" } else { [string]$c }); $i += $(if ($two) { 2 } else { 1 }); continue
    }
    [void]$b.Append($c); $i++
  }
  if ($q) { return $false }
  [void]$out.Add(@{ t = $b.ToString().Trim(); sep = $sep; lv = $lv }); return $true
}
function Cs-Words([string]$t) { return @([regex]::Matches($t, '(?:"[^"]*"|''[^'']*''|[^\s"''])+') | ForEach-Object { $_.Value -replace '["'']', '' }) }
function Cs-Leaf([string]$p) { $x = @(($p -replace '\\', '/').TrimEnd('/') -split '/' | Where-Object { $_ }); return (@($x | Select-Object -Last 2) -join '/') }
function Cmd-Short([string]$cmd, [string]$tool, [string]$cwd) {
  $ps = ($tool -ceq 'PowerShell'); $s = ($cmd -replace "`r`n", "`n").Trim(); if (-not $s -or $s -match '@["'']|\x01') { return $null }
  $s = $(if ($ps) { $s -replace '`\n', ' ' } else { $s -replace '\\\n', ' ' })
  $segs = New-Object Collections.ArrayList; if (-not (Cs-Split $s $ps $segs)) { return $null }
  $var = @{}; $cnt = @{}; foreach ($m in [regex]::Matches($s, '(?m)(?:^|[\s;&|({])\$?([A-Za-z_]\w*)\s*\+?=')) { $k = $m.Groups[1].Value; $cnt[$k] = [int]$cnt[$k] + 1 }
  foreach ($m in [regex]::Matches($s, '\b(?:for(?:each)?\s*\(?\s*\$?|read\s+(?:-r\s+)?)([A-Za-z_]\w*)')) { $cnt[$m.Groups[1].Value] = 9 }
  $loop = $false; $dir = $cwd; $push = @(); $loc = @(); $wr = @()
  foreach ($g in $segs) {
    $t = [string]$g.t
    while ($t -cmatch '\A(then|do|else|if|elif|while|until|!|fi|done)(\s+|\z)') { $loop = $true; $t = $t.Substring($Matches[0].Length) }
    if ($t -cmatch '\Afor\s+[A-Za-z_]\w*\s+in\s') { $loop = $true; continue }
    if (-not $t) { continue }; if ($ps -and $g.sep -eq '&') { return $null }
    $ev = { param($x) [regex]::Replace($x, '\$([A-Za-z_]\w*)', { param($m) if ($var.ContainsKey($m.Groups[1].Value)) { $var[$m.Groups[1].Value] } else { [string][char]1 } }) }
    # 變數指定:只有寫死的值、整條只指定一次、不在迴圈 / 條件 / 子殼裡才拿來代換
    $as = $(if ($ps) { '\A\$([A-Za-z_]\w*)\s*=\s*([\s\S]*)\z' } else { '\A([A-Za-z_]\w*)=((?:"[^"]*"|''[^'']*''|[^\s"''])*)\z' })
    if ($t -cmatch $as) {
      $vn = $Matches[1]; $vv = $Matches[2].Trim(); if ($vn -match '(?i)^(PATH|IFS|ENV|BASH_ENV|LD_\w+|GIT_\w+|PS\w*Preference)$') { return $null }
      if (-not $ps -or $vv -match '\A("[^"]*"|''[^'']*'')\z') { $lit = & $ev ($vv -replace '["'']', ''); if ($cnt[$vn] -eq 1 -and -not $loop -and -not $g.lv -and $g.sep -in ';', "`n" -and $lit -notmatch '[\x01\s*?$]') { $var[$vn] = $lit }; continue }
      $t = $vv; if (-not $t) { continue }
    } elseif (-not $ps -and $t -cmatch '\A[A-Za-z_]\w*\+?=') { return $null }
    # 導向
    $bare = [regex]::Replace($t, '"[^"]*"|''[^'']*''', { param($m) $m.Value -replace '[<>]', ' ' })
    foreach ($m in [regex]::Matches($bare, '(?:\d|&)?>{1,2}\s*(&\d|(?:"[^"]*"|''[^'']*''|[^\s"''])+)')) { $f = & $ev ($m.Groups[1].Value -replace '["'']', ''); if ($f -match '^(&\d|/dev/null|\$null)$' -or ($ps -and $m.Groups[1].Value -ieq '$null')) { continue }; if ($f -match '[\x01*?]') { return $null }; $wr += (Cs-Leaf $f) }
    $t = [regex]::Replace($bare, '(?:\d|&)?>{1,2}\s*(&\d|(?:"[^"]*"|''[^'']*''|[^\s"''])+)', ' ').Trim(); if ($t -match '>') { return $null }; if (-not $t) { continue }
    if ($ps -and $t -match '\A(["''$\d\-+,.\[%]|-\w+\s)') {   # PowerShell 運算式:不准呼叫 .NET 靜態方法,物件方法只准字串類
      if ($t -match '::' -or $t -match '\A\.' ) { return $null }
      foreach ($m in [regex]::Matches(($s), '\.([A-Za-z]\w*)\s*\(')) { if ($m.Groups[1].Value -notin 'Substring', 'Trim', 'TrimEnd', 'TrimStart', 'Replace', 'Split', 'ToString', 'Contains', 'StartsWith', 'EndsWith') { return $null } }
      continue
    }
    $w = @(Cs-Words (& $ev $t)); if (-not $w.Count) { continue }; $c0 = $w[0]; $a = @($w | Select-Object -Skip 1); $rest = $a -join ' '
    if ($c0 -cin 'cd', 'Set-Location') { if ($a.Count -ne 1 -or $g.lv -or $loop -or $g.sep -in '||', '|' -or $a[0] -match '^-|\x01') { $dir = [string][char]1 } else { $dir = $(if ($a[0] -match '^(/|[A-Za-z]:)') { $a[0] } else { "$dir/$($a[0])" }) }; continue }
    if ($c0 -cin 'echo', 'printf', 'date', 'cat', 'head', 'tail', 'wc', 'grep', 'ls', 'sleep', 'true', 'cut', 'tr', 'uniq', 'pwd', 'test', '[', '[[', 'df', 'du', 'stat', 'basename', 'dirname', 'diff', 'cmp', 'md5sum', 'sha256sum', 'continue', 'break', 'read', 'jq') { continue }
    if ($c0 -ceq 'sort') { if ($rest -match '(^|\s)(-\w*o|--output|--compress)') { return $null }; continue }
    if ($c0 -ceq 'sed') { if ($rest -match '(^|\s)(-\w*i|--in-place|-\w*f|--file)' ) { return $null }; $sc = @($a | Where-Object { $_ -notmatch '^-' })[0]; if ($sc -cnotmatch '\A(s(.)(?:(?!\2).)*\2(?:(?!\2).)*\2[gIp0-9]*|[\d,$]+p)\z') { return $null }; continue }
    if ($ps -and $c0 -in 'Get-Content', 'Get-ChildItem', 'Get-Item', 'Get-Date', 'Get-FileHash', 'Select-Object', 'Select-String', 'Where-Object', 'Sort-Object', 'Measure-Object', 'ForEach-Object', 'Test-Path', 'Write-Output', 'Write-Host', 'Format-Table', 'Format-List', 'Out-String', 'Out-Null', 'Join-Path', 'Split-Path', 'Start-Sleep') { continue }
    if ($c0 -cnotin 'git', 'git.exe') { return $null }
    $rp = $dir; $i = 0
    while ($i -lt $a.Count -and $a[$i] -like '-*') { if ($a[$i] -ceq '-C' -and $i + 1 -lt $a.Count) { $rp = $(if ($a[$i + 1] -match '^(/|[A-Za-z]:|\x01)') { $a[$i + 1] } else { "$dir/$($a[$i + 1])" }); $i += 2 } elseif ($a[$i] -cin '--no-optional-locks', '--no-pager') { $i++ } else { return $null } }
    if ($i -ge $a.Count) { return $null }; $sub = $a[$i]; $ga = @($a | Select-Object -Skip ($i + 1)); $gr = $ga -join ' '
    if ($sub -cin 'status', 'log', 'show', 'diff', 'rev-parse', 'rev-list', 'merge-base', 'ls-tree', 'ls-files', 'ls-remote', 'cat-file', 'grep', 'describe', 'for-each-ref') { if ($gr -match '(^|\s)(--output|--ext-diff|--textconv|--upload-pack|--exec|-O|--open-files)') { return $null }; continue }
    if ($sub -ceq 'branch') { if (@($ga | Where-Object { $_ -cnotmatch '^(--show-current|-v|-vv|-a|-r|--list)$' }).Count) { return $null }; continue }
    if ($sub -ceq 'fetch') { if ($gr -match '--upload-pack|--prune|(^|\s)-\w*[pf]|--force|--tags|\+|::') { return $null }; continue }
    if ($rp -match '\x01') { return $null }; $rn = Cs-Leaf $rp
    if ($sub -ceq 'add') { if ($gr -match '\x01') { return $null }; $loc += "加入暫存(只在本機)→ $rn"; continue }
    if ($sub -ceq 'commit') { if ($gr -match '(^|\s)(--amend|--no-verify|-\w*n\b)') { return $null }; $loc += "提交(只在本機)→ $rn"; continue }
    if ($sub -cne 'push' -or $loop -or $g.lv) { return $null }
    $av = @(); $mr = $false; $k = 0
    while ($k -lt $ga.Count) {
      $x = $ga[$k]; $po = $null
      if ($x -cin '-o', '--push-option') { $k++; if ($k -ge $ga.Count) { return $null }; $po = $ga[$k] } elseif ($x -clike '--push-option=*') { $po = $x.Substring(14) }
      if ($null -ne $po) { if ($po -cmatch '\Amerge_request\.(create|title|description|target|draft|label|assign)(=|\z)') { $mr = $true; if ($po -cmatch '\Amerge_request\.target=([\w./-]+)\z') { $mr = "目標 $($Matches[1])" } } else { return $null } }
      elseif ($x -clike '-*') { if ($x -cnotin '-u', '-q', '-v', '--set-upstream', '--quiet', '--verbose', '--progress', '--porcelain', '--no-recurse-submodules') { return $null } }
      else { $av += $x }
      $k++
    }
    if ($av.Count -lt 2 -or $av[0] -cnotmatch '\A[\w.-]+\z' -or $av[1] -ceq 'tag') { return $null }
    foreach ($rs in @($av | Select-Object -Skip 1)) {
      if ($rs -cnotmatch '\A[\w./-]+(:[\w./-]+)?\z' -or $rs -match 'refs/(?!heads/)|\A:|:\z') { return $null }
      $sd = $rs -split ':'; $src = $sd[0] -creplace '\Arefs/heads/', ''; $dst = $sd[-1] -creplace '\Arefs/heads/', ''
      if ($sd.Count -eq 1 -and ($src -ceq 'HEAD' -or $src -cmatch '\A[0-9a-f]{7,40}\z')) { return $null }
      $push += "推送 → $rn · $($av[0])/$dst$(if ($src -cne $dst) { "(來源 $(if ($src -cmatch '\A[0-9a-f]{40}\z') { $src.Substring(0, 7) } else { $src }))" })"
    }
    if ($mr) { $push += "開或改合併請求$(if ($mr -is [string]) { "($mr)" })" }
  }
  $o = @($push + @($loc | Select-Object -Unique)); if ($o.Count -gt 8) { return $null }
  $wr = @($wr | Select-Object -Unique); if ($wr.Count) { $o += "寫檔 → $(@($wr | Select-Object -First 3) -join '、')$(if ($wr.Count -gt 3) { " 等 $($wr.Count) 個" })" }
  if (-not $o.Count) { $o = @('只讀取和查詢') }
  return ($o -join "`n")
}

# ---- 4.1 核准卡 ----
function Card-Approve($r, $state, $expired = $false) {
  $ic = $(if ($r.risk) { '🚨' } else { '🔐' }); $tk = Esc-Mr $r.task; $name = [string]$r.tool; $ls = @(); $sh = $null; $fid = ''
  if ($r.shell) {
    $d = Cmd-Detect ([string]$r.detail)
    try { $sh = Cmd-Short ([string]$r.detail) $name ([string]$r.cwd) } catch { $sh = $null }
    $fid = Cmd-Save $r.id "$($r.detail)`n`n工作目錄:$($r.cwd)"   # 卡片一律不放指令;看不出目標就加一行警語。存檔失敗才顯示全文
    $ls += "$ic *$tk 要$(if ($d.verbs.Count) { (@($d.verbs | Select-Object -First 3) -join '、') } else { "執行 $name 指令" })*"
    if ($r.desc) { $ls += "視窗說明:$(Esc-Mr (One-Line $r.desc 150))" }
    $dt = $(if ($r.risk -and -not @($d.verbs | Where-Object { $_ -notlike '提交*' }).Count) { [string]$r.risk } else { [string]$d.text })
    if ($sh) { $dt = $sh; if ($r.risk -and ($sh -notmatch '(?m)^推送' -or $r.risk -like '會動到*')) { $dt += "`n標成高風險的原因:$($r.risk)" } }
    if ($dt) { $ls += "程式偵測:$(if ($sh -and $sh.Contains("`n")) { "`n" })$(Esc-Mr $dt)" }
    if (-not $sh -and -not $state) { $ls += "⚠️ 程式$(if ($d.clear) { '認不出其他動作' } else { '看不出會動到什麼' }),核准前請先看完整指令" }
  } else {
    $verb = switch ($name) { 'Read' { '讀取檔案' } 'Grep' { '搜尋檔案' } 'Glob' { '列出檔案' } 'Write' { '寫入檔案' } default { '修改檔案' } }
    $ls += "$ic *$tk 要$verb*"; $ls += "程式偵測:$verb → $(Esc-Mr $r.target)$(if ($r.risk) { "($(Esc-Mr $r.risk))" })"
    if ($r.detail) { $fid = Cmd-Save $r.id ([string]$r.detail) }
  }
  $fb = $(if ($fid) { Btn-El 'full' $(if ($r.shell) { '看完整指令' } else { '看完整內容' }) $fid })
  $b = @(Mr-Sec ($ls -join "`n"))
  if ($state) { $b += Mr-Sec $state; if ($fb) { $b += @{ type = 'actions'; elements = @($fb) } } }
  elseif ($expired) { $b += @{ type = 'actions'; elements = @(@(Btn-El 'renew_live' '🔄 重新申請' $r.id) + @($fb | Where-Object { $_ })) } }
  else {
    $yes = Btn-El 'approve_live' $(if ($r.risk) { '🚨 核准這一次' } else { '✅ 核准這一次' }) $r.id 'primary'
    if ($r.risk) { $yes.confirm = Btn-Confirm '高風險,確定核准?' (Cut-Nice "$(if ($r.risk -like '會動到*') { "$($r.task):$($r.risk)`n這會改到安全規則或核准紀錄。請先看過完整指令。" } elseif ($sh) { $sh } else { "$($r.task):$($r.risk)$(if ($r.shell) { "`n程式看不出全部動作,請先看過完整指令。" })" })`n做了可能無法復原。" 280) '確定核准' }
    $b += @{ type = 'actions'; elements = @(@($yes, (Btn-El 'deny_live' '⛔ 拒絕' $r.id 'danger')) + @($fb | Where-Object { $_ })) }
  }
  if ($fid) {} elseif ($r.shell) { $b += @(Approve-CmdBlocks ([string]$r.detail)); $b += @{ type = 'context'; elements = @(@{ type = 'plain_text'; emoji = $false; text = "工作目錄:$($r.cwd)" }) } }
  elseif ($r.detail) { $b += @(Approve-CmdBlocks ([string]$r.detail)) }
  if ($state) {} elseif ($expired) { $b += Mr-Ctx "⌛ 按鈕已過期,視窗還在等。重新申請後還要再按一次核准(最晚 $([DateTimeOffset]::FromUnixTimeSeconds((Approve-End $r)).LocalDateTime.ToString('MM-dd HH:mm')))" }
  else { $b += Mr-Ctx "只放行這一次・有效到 $(Approve-Until $r)・電腦上也可以按,先按的算數" }
  return $b
}
function End-Text($r) {   # 沒在 Slack 按就結束的原因 → 卡片最後一行
  switch ([string]$r.reason) {
    'answered-on-pc' { return $(if ($r.kind -eq 'ask') { '🖥 已在電腦回答' } else { '🖥 已在電腦處理' }) }
    'window-closed' { return '⌛ 視窗已關,沒有執行' }
    'timeout' { return '⌛ 已過期,沒有核准;視窗還停在電腦上的詢問' }
    { $_ -in 'switched-off', 'dropped-switched-off' } { return '⏸ 功能已關閉,請回電腦處理' }
    default { return '⌛ 這個請求已結束,按鈕失效' }
  }
}

# ---- 5 選項題 ----
function Ask-Rec($q) { $os = @($q.options); for ($i = 0; $i -lt $os.Count; $i++) { if ([string]$os[$i].label -match '(?i)[(（]\s*(recommended|建議|推薦)\s*[)）]') { return $i } }; return -1 }
function Ask-Labels($q) { $ls = @(@($q.options) | ForEach-Object { Ask-Label $_ }); if (@($ls | ForEach-Object { $_.ToLower() } | Select-Object -Unique).Count -ne $ls.Count) { $k = 0; $ls = @($ls | ForEach-Object { $k++; "$k. $_" }) }; return , $ls }   # 截短後長得一樣就加編號(看全文裡也有編號)
function Ask-Label($o) { $l = ([string]$o.label) -replace '(?i)\s*[(（]\s*(recommended|建議|推薦)\s*[)）]', ''; if (-not $l.Trim()) { $l = [string]$o.label }; $l = One-Line (Mask-Path $l) 60; return $(if ($l) { $l } else { '(沒有文字)' }) }
function Ask-Q($q, $max) { return (One-Line (Mask-Path $q.question) $max) }
function Ask-Part($id, $n) { $p = @(-1) * $n; try { $x = ([IO.File]::ReadAllText("$APDIR\$id.part")).Split(','); if ($x.Count -eq $n) { for ($i = 0; $i -lt $n; $i++) { $p[$i] = [int]$x[$i] } } } catch {}; return , $p }
function Ask-Picked($r, $ix) { $qs = @($r.questions); $o = @(); for ($i = 0; $i -lt $qs.Count; $i++) { $l = (Ask-Labels $qs[$i])[[int]$ix[$i]]; $o += $(if ($qs.Count -gt 1) { "$($i + 1). $(Esc-Mr (Ask-Q $qs[$i] 50)) → *$(Esc-Mr $l)*" } else { "*$(Esc-Mr $l)*" }) }; return $(if ($qs.Count -gt 1) { "`n" } else { '' }) + ($o -join "`n") }
function Ask-Full($r) { $o = @(); $n = 0; foreach ($q in @($r.questions)) { $n++; $o += "**$n. $([string]$q.question)**"; $z = 0; foreach ($x in @($q.options)) { $z++; $o += "$z. $([string]$x.label)$(if ($x.description) { ":$([string]$x.description)" })" }; $o += '' }; return ($o -join "`n") }
function Card-Ask($r, $state, $expired = $false, $step = -1) {   # step >= 0 = 逐題選,目前第幾題
  $qs = @($r.questions); $n = $qs.Count; $rec = @($qs | ForEach-Object { Ask-Rec $_ }); $tk = Esc-Mr $r.task
  $head = "🟡 *$tk* 問你$(if ($n -gt 1) { " $n 題$(if ($rec -notcontains -1) { '(都附建議)' })" } else { '' })"
  if ($state) { return @((Mr-Sec "$head`n$(if ($n -eq 1) { (Esc-Mr (Ask-Q $qs[0] 120)) + "`n" })$state")) }
  $fid = ''; try { $fid = ([IO.File]::ReadAllText("$APDIR\$($r.id).full")).Trim() } catch {}; if (-not $fid) { $fid = Full-Save (Mask-Path (Ask-Full $r)); try { [IO.File]::WriteAllText("$APDIR\$($r.id).full", $fid) } catch {} }
  $full = Btn-El 'full' '看全文' $fid; $b = @()
  if ($step -ge 0 -or $n -eq 1) {
    $k = [Math]::Max(0, $step); $q = $qs[$k]; $os = @($q.options)
    $b += Mr-Sec "$head$(if ($n -gt 1) { "・第 $($k + 1) 題" })`n$(Esc-Mr (Ask-Q $q 160))$(if ($rec[$k] -ge 0) { "`n→ 建議:$(Esc-Mr ((Ask-Labels $q)[$rec[$k]]))" })"
    $els = @(); for ($i = 0; $i -lt $os.Count; $i++) { $els += Btn-El "ask_pick_$i" ((Ask-Labels $q)[$i]) "$($r.id)|$k|$i" $(if ($i -eq $rec[$k]) { 'primary' } else { '' }) }
    if ($expired) { $els = @() }; $els += $full
  } else {
    $ls = @(); for ($i = 0; $i -lt $n; $i++) { $ls += "$($i + 1). $(Esc-Mr (Ask-Q $qs[$i] 80))$(if ($rec[$i] -ge 0) { " → 建議:$(Esc-Mr ((Ask-Labels $qs[$i])[$rec[$i]]))" })" }
    $b += Mr-Sec "$head`n$($ls -join "`n")"
    $els = @(); if (-not $expired) { if ($rec -notcontains -1) { $els += Btn-El 'ask_rec' '全部照建議' $r.id 'primary' }; $els += Btn-El 'ask_step' '逐題選' "$($r.id)|0" }; $els += $full
  }
  if ($expired) { $els = @(Btn-El 'renew_live' '🔄 重新申請' $r.id) + $els }
  $b += @{ type = 'actions'; elements = $els }
  $b += Mr-Ctx $(if ($expired) { '⌛ 按鈕已過期,視窗還在等。' } else { "有效到 $(Approve-Until $r)・電腦上也可以答・答案不是任何指令的授權" })
  return $b
}
function Req-Blocks($r, $state, $expired = $false) { if ([string]$r.kind -eq 'ask') { return (Card-Ask $r $state $expired) }; return (Approve-Blocks $r $state $expired) }
function Ask-Click($a, $who, $owners, $ch, $mts) {
  $aid = [string]$a.action_id; $v = ([string]$a.value).Split('|'); $id = $v[0]; $why = ''; $r = $null
  if ($owners -notcontains $who) { Write-Log "ignored ask button from non-owner ($who)"; return }
  if ($id -cnotmatch '\A[0-9a-f]{32}\z') { return }
  if (-not (Cfg-On 'ask_buttons')) { $why = '選項題按鈕目前是關的' }
  elseif (-not (Cfg-On 'relay')) { $why = '傳話已暫停' }
  else {
    try { $r = (Read-Shared "$APDIR\$id.req") | ConvertFrom-Json } catch {}
    if (-not $r -or [string]$r.id -ne $id -or [string]$r.kind -ne 'ask' -or -not (Approve-Alive $r)) { $why = '這題已經結束(電腦上已回答或視窗已關)' }
    elseif ((Now) -gt (Approve-Exp $r)) { $why = '按鈕已過期,請先重新申請' }
    elseif ([IO.File]::Exists("$APDIR\$id.ans")) { $why = '這題已經答過了' }
  }
  if ($why) { [void](Api 'chat.postMessage' @{ channel = $ch; thread_ts = $mts; text = "沒有生效:$why。" }); return }
  $qs = @($r.questions); $n = $qs.Count; $ix = $null
  if ($aid -eq 'ask_rec') { $ix = @($qs | ForEach-Object { Ask-Rec $_ }); if ($ix -contains -1) { return } }
  elseif ($aid -eq 'ask_step') { [void](Api 'chat.update' @{ channel = $ch; ts = $mts; text = "$($r.task) 問你"; blocks = @(Card-Ask $r '' $false 0) }); try { [IO.File]::Delete("$APDIR\$id.part") } catch {}; return }
  else {
    $k = 0; $o = 0; if ($v.Count -ne 3 -or -not [int]::TryParse($v[1], [ref]$k) -or -not [int]::TryParse($v[2], [ref]$o) -or $k -lt 0 -or $k -ge $n -or $o -lt 0 -or $o -ge @($qs[$k].options).Count) { return }
    $p = Ask-Part $id $n; $p[$k] = $o
    if ($p -contains -1) { [IO.File]::WriteAllText("$APDIR\$id.part", ($p -join ',')); $nx = [array]::IndexOf($p, -1); [void](Api 'chat.update' @{ channel = $ch; ts = $mts; text = "$($r.task) 問你"; blocks = @(Card-Ask $r '' $false $nx) }); return }
    $ix = $p
  }
  $t = "$APDIR\$id.ans.tmp"; [IO.File]::WriteAllText($t, "ask|$who|$($ix -join ',')", $U8); [IO.File]::Move($t, "$APDIR\$id.ans")
  $st = "✅ 你回答:$(Ask-Picked $r $ix)"; [IO.File]::WriteAllText("$APDIR\$id.done", $st, $U8)
  Audit-Log @{ at = (Now); ev = 'ask-click'; id = $id; user = $who; ok = $true; task = [string]$r.task; answers = ($ix -join ','); mode = 'live' }
  [void](Api 'chat.update' @{ channel = $ch; ts = $mts; text = "$($r.task):你已回答"; blocks = @(Card-Ask $r $st) }); Write-Log "ask answered by $who -> $($r.task)"
}

# ---- 核准後追結果:讀對話紀錄 ----
$script:FcF = @{}; $script:FcSub = @{}
function Fc-Read($f) {   # 對話紀錄只讀新增的部分(第一次從尾端 2MB 起);同一個檔 4 秒內只看一次
  $c = $script:FcF[$f]; if (-not $c) { $c = @{ pos = -1; look = 0; use = 0; calls = (New-Object System.Collections.ArrayList); res = @{} }; $script:FcF[$f] = $c }
  $c.use = Now; if (((Now) - $c.look) -lt 4) { return $c }; $c.look = Now
  try {
    $s = [IO.File]::Open($f, 'Open', 'Read', 'ReadWrite')
    try { if ($c.pos -lt 0 -or $c.pos -gt $s.Length) { $c.pos = [Math]::Max(0, $s.Length - 2MB) }; $n = [int][Math]::Min($s.Length - $c.pos, 2MB); if ($n -le 0) { return $c }; [void]$s.Seek($c.pos, 'Begin'); $buf = New-Object byte[] $n; $g = 0; while ($g -lt $n) { $q = $s.Read($buf, $g, $n - $g); if ($q -le 0) { break }; $g += $q } } finally { $s.Close() }
    $e = [Array]::LastIndexOf($buf, [byte]10, $g - 1); if ($e -lt 0) { if ($g -ge 2MB) { $c.pos += $g }; return $c }; $c.pos += $e + 1
    foreach ($l in $U8.GetString($buf, 0, $e).Split("`n")) {
      $isU = $l.Contains('"tool_use"') -and $l.Contains('"command"'); $isR = -not $isU -and $c.calls.Count -and $l.Contains('"tool_use_id"'); if (-not $isU -and -not $isR) { continue }
      $d = $null; try { $d = $l | ConvertFrom-Json } catch { continue }; $at = 0; try { $at = ([DateTimeOffset]([datetime]$d.timestamp).ToUniversalTime()).ToUnixTimeSeconds() } catch {}
      if ($at -le 0) { continue }   # Claude Code 另外會寫沒有時間的 api-request-blob,重複列出同一個結果;收進來會把真正的時間蓋成 0
      foreach ($b in @($d.message.content)) {
        if ($b.type -eq 'tool_use' -and $b.input.command) { [void]$c.calls.Add(@{ id = [string]$b.id; tool = [string]$b.name; h = (Hash-Text (Norm-Cmd $b.input.command)); at = $at }) }
        elseif ($b.type -eq 'tool_result') { $x = $b.content; if ($x -isnot [string]) { $x = (@($x | ForEach-Object { [string]$_.text }) -join "`n") }; $x = [string]$x; if ($x.Length -gt 4000) { $x = $x.Substring(0, 4000) }; $c.res[[string]$b.tool_use_id] = @{ err = [bool]$b.is_error; text = $x; at = $at } }
      }
    }
  } catch {}
  return $c
}
function Find-Call($sid, $tool, $cmd, [long]$since, [long]$after = 0) {   # 這個窗在 since 之後送出的「同一條指令」、而且在 after(按下核准)之後才有的結果:$null = 還沒看到;@{ err; text }
  $tp = ([string](Sess-Kv $sid).transcript) -replace '\\\\', '\'; if (-not $tp -or -not [IO.File]::Exists($tp)) { return $null }
  $sb = $script:FcSub[$tp]; if (-not $sb -or ((Now) - $sb.at) -ge 20) { $sb = @{ at = (Now); fs = @() }; try { $sb.fs = @(Get-ChildItem ($tp -replace '\.jsonl$', '\subagents') -Filter *.jsonl -Recurse -ErrorAction Stop | Where-Object { ([DateTimeOffset]$_.LastWriteTimeUtc).ToUnixTimeSeconds() -ge $since } | ForEach-Object { $_.FullName }) } catch {}; $script:FcSub[$tp] = $sb }
  $want = Hash-Text (Norm-Cmd $cmd); $hit = $null
  foreach ($f in @($tp) + @($sb.fs)) { $c = Fc-Read $f; foreach ($k in $c.calls) { if ($k.tool -ceq $tool -and $k.h -ceq $want -and $k.at -ge $since) { $x = $c.res[$k.id]; if ($x -and $x.at -ge $after -and (-not $hit -or $x.at -ge $hit.at)) { $hit = $x } } } }
  return $hit
}
function Norm-Cmd($t) { return (([string]$t) -replace '\r', '' -replace '[ \t]+(?=\n|$)', '').Trim() }   # 和 butler-slack-approve.ps1 的 Norm 一致
function Err-Line($t) {   # 失敗原因一行:優先挑看得出原因的那行
  $ls = @(([string]$t) -split "\r?\n" | ForEach-Object { ($_ -replace '<[^>]*>', '').Trim() } | Where-Object { $_ }); if (-not $ls.Count) { return '沒有訊息' }
  $p = @($ls | Where-Object { $_ -match '(?i)rejected|denied|fatal|error|not found|失敗' }); return (Hide-Secret (Mask-Path (One-Line $(if ($p.Count) { $p[0] } else { $ls[-1] }) 120)))
}
function Hide-Secret($t) { return ([string]$t -replace '(?i)\b(glpat-|xox[a-z]-|xapp-|sk-|ghp_|github_pat_)[\w-]+', '‹已遮›' -replace '(://)[^/@\s]+@', '$1') }
function Track-Add($r, $cts, $st) { (Cards-St).track[[string]$r.id] = @{ r = $r; ch = $cts[0]; ts = $cts[1]; st = $st; at = (Now) }; Cards-Save }
function Track-Poll {   # 核准卡:已核准 → 已核准並執行 / 執行失敗
  $t = (Cards-St).track; if (-not $t.Count) { return }
  foreach ($id in @($t.Keys)) {
    $x = $t[$id]; $r = $x.r; $age = (Now) - [long]$x.at; $end = ''
    if (-not $r.shell) { $end = $x.st }
    else {
      $c = Find-Call ([string]$r.sid) ([string]$r.tool) ([string]$r.detail) ([long]$r.at - 90) ([long]$x.at - 1)
      if ($c) { $end = $(if ($c.err) { "❌ 已核准,執行失敗:$(Esc-Mr (Err-Line $c.text))" } else { "✅ 已核准並執行($((Get-Date).ToString('HH:mm')))" }) }
      elseif ($age -gt 21600 -or ($age -gt 60 -and (Sid-Closed ([string]$r.sid)))) { $end = "$($x.st)`n(沒看到執行結果,請看視窗)" }
    }
    if ($end) { if ($end -ne $x.st) { [void](Api 'chat.update' @{ channel = $x.ch; ts = $x.ts; text = "$($r.task):$end"; blocks = @(Approve-Blocks $r $end) }) }; $t.Remove($id); Cards-Save }
  }
}

# ---- 4.2 等你決定、4.4 出事、要回電腦按:控制台決定何時發,寫一個檔到 butler-slack-cards-out,這裡組字與去重 ----
function Card-Decide($task, $kind, $body, $cut, $fid, $state = '') {
  $b = @(Mr-Sec ("🟡 *$(Esc-Mr $task)* 等你決定`n$(Esc-Mr $body)"))
  if ($state) { $b += Mr-Ctx $state }; if ($fid) { $b += @{ type = 'actions'; elements = @(Btn-El 'full' '看全文' $fid) } }
  return $b
}
$script:OutTry = @{}
function Card-Post($d, $text, $blocks, $f) {   # 發一張卡;Slack 不收卡片格式就改發純文字;連不上就記下次重試時間(拉長間隔),不擋後面的卡
  $a = @{ channel = $d.ch; text = $text; unfurl_links = $false }; if ($blocks) { $a.blocks = @($blocks) }
  $p = Api 'chat.postMessage' $a
  if ($p -and -not $p.ok -and $blocks -and [string]$p.error -match 'block|too_long|invalid_arg') { $a.Remove('blocks'); $p = Api 'chat.postMessage' $a }
  if ($p -and $p.ok) { $script:OutTry.Remove($f); return $p }
  $x = $script:OutTry[$f]; if (-not $x) { $x = @{ n = 0; next = 0 }; $script:OutTry[$f] = $x }; $x.n++; $x.next = (Now) + [Math]::Min(120, 5 * [Math]::Pow(2, $x.n - 1)); return $null
}
function Out-Poll {
  if (-not [IO.Directory]::Exists($CARDOUT)) { return }
  foreach ($f in @([IO.Directory]::GetFiles($CARDOUT, '*.json') | Sort-Object)) {
    if ($script:OutTry[$f] -and (Now) -lt $script:OutTry[$f].next) { continue }
    $o = $null; try { $o = (Read-Shared $f) | ConvertFrom-Json } catch { if (((Get-Date) - [IO.File]::GetLastWriteTime($f)).TotalSeconds -lt 30) { continue } }
    if (-not $o -or ((Now) - [long]$o.at) -gt 1800) { Write-Log "card dropped (30 min not delivered) $($o.why) $($o.task)"; $script:OutTry.Remove($f); try { [IO.File]::Delete($f) } catch {}; continue }
    $d = Push-Dest; if (-not $d.ch) { return }
    if ($o.kind -eq 'text') { $p = Card-Post $d ($d.at + [string]$o.text) $null $f; if (-not $p) { continue }; Map-Push $d.ch $p.ts $o.task; Write-Log "card $($o.why) $($o.task)" }
    elseif ($o.kind -eq 'decide') {
      $sid = [string]$o.sid; $msg = Last-Reply $sid; if (-not $msg) { $msg = [string]$o.fallback }
      $h = Hash-Text $msg; $all = (Cards-St).decide; $e = $all[$sid]
      if ($e -and $e.hash -eq $h -and ($e.open -or ((Now) - [long]$e.closedAt) -lt 1800)) {   # 同一個窗、同一段話 = 同一件事:還開著就不動;半小時內繼續過又停在同一段話 → 把原卡改回等待,不再響
        if (-not $e.open) { $p = Api 'chat.update' @{ channel = $e.ch; ts = $e.ts; text = "$($e.task) 等你決定"; blocks = @(Card-Decide $e.task $e.wait $e.body $false $e.fid) }; if ($p -and $p.ok) { $e.open = $true; $e.since = [long]$o.stateAt; $e.seen = 0; Cards-Save } }
        Write-Log "decide same question, not resent $($o.task)"
      } else {
        if ($e -and $e.open) { Decide-Close $sid }
        $q = Last-Para $msg; $body = $(if ($q.t) { $q.t } else { '(沒有抓到文字,請看視窗)' }); $fid = $(if ($q.cut) { Full-Save $msg } else { '' })
        $p = Card-Post $d "$($d.at)🟡 $(Esc-Mr $o.task) 等你決定:$(Esc-Mr (One-Line $body 80))" @(Mr-First @(Card-Decide $o.task $o.wait $body $q.cut $fid) $d.at) $f; if (-not $p) { continue }
        $all[$sid] = @{ hash = $h; ch = $d.ch; ts = [string]$p.ts; at = (Now); since = [long]$o.stateAt; seen = 0; rem = 0; open = $true; closedAt = 0; task = [string]$o.task; wait = [string]$o.wait; body = $body; fid = $fid }; Cards-Save; Map-Push $d.ch $p.ts $o.task; Write-Log "card decide $($o.task)"
      }
    }
    try { [IO.File]::Delete($f) } catch {}
  }
}
function Mr-First($blocks, $at) { $blocks = @($blocks); if ($at) { $blocks[0].text.text = $at + $blocks[0].text.text }; return $blocks }   # 有 blocks 時 @ 要寫在 block 裡手機才會響
function Decide-Close($sid, $txt = '✅ 視窗已繼續') {   # 收掉一張「等你決定」;卡片沒改成功就留著下一輪再試(最多 20 次),不會停在舊狀態
  $e = (Cards-St).decide[$sid]; if (-not $e) { return }
  $p = Api 'chat.update' @{ channel = $e.ch; ts = $e.ts; text = "$($e.task) $txt"; blocks = @(Card-Decide $e.task $e.wait $e.body $false $e.fid $txt) }
  $e.closeTry = [int]$e.closeTry + 1; if (($p -and ($p.ok -or [string]$p.error -match 'not_found|cant_update')) -or $e.closeTry -ge 20) { $e.open = $false; $e.closedAt = Now; $e.closeTry = 0 }
}
function Decide-Gone($sid, $e) {   # 視窗不再停在這個問題上了嗎:回收尾文字,空字串 = 還在等
  if (Sid-Closed $sid) { return '⌛ 視窗已關' }
  $st = Live-State $sid; $cc = CC-Status $sid; $sa = [long]$st.state_at; $ca = $(if ($cc) { [long]$cc.at } else { 0 })
  if ($cc -and $cc.status -match '^(busy|working|running|tool)') { return '✅ 視窗已繼續' }
  if ([string]$st.state -eq 'busy' -and $ca -le $sa) { return '✅ 視窗已繼續' }   # Claude Code 自己的狀態比較新時以它為準(停下的掛鉤偶爾會漏)
  $la = [Math]::Max($sa, $ca); if ($la -gt ([long]$e.since + 5) -and $la -ne [long]$e.seen) { $e.seen = $la; $m = Last-Reply $sid; if ($m -and (Hash-Text $m) -ne $e.hash) { return '✅ 視窗已繼續' } }   # 很短的一回合會整段漏看 → 比對最後一段話換了沒有
  return ''
}
function Decide-Poll {   # 視窗繼續了就收掉;還在等的第 2、4 小時各提醒一次,之後不再提醒
  $all = (Cards-St).decide; $ch = $false
  foreach ($sid in @($all.Keys)) {
    $e = $all[$sid]; $age = (Now) - [long]$e.at
    if (-not $e.open) { if ($age -gt 3 * 86400) { $all.Remove($sid); $ch = $true }; continue }
    $g = Decide-Gone $sid $e; if ($g) { Decide-Close $sid $g; $ch = $true; continue }
    if ([int]$e.rem -lt $REMIND.Count -and $age -ge $REMIND[[int]$e.rem] -and (Ring-Ok)) {
      while ([int]$e.rem -lt $REMIND.Count -and $age -ge $REMIND[[int]$e.rem]) { $e.rem = [int]$e.rem + 1 }   # 電腦睡過頭、勿擾結束都只補一次
      $d = Push-Dest; [void](Api 'chat.postMessage' @{ channel = $e.ch; thread_ts = $e.ts; text = "$($d.at)⏰ $(Esc-Mr $e.task) 還在等你(已 $([int][Math]::Floor($age / 3600)) 小時)" }); $ch = $true; Write-Log "remind decide $($e.task) #$($e.rem)"
    }
  }
  if ($ch) { Cards-Save }
}

# ---- 4.3 視窗回覆 ----
function Reply-Dup($sid, $msg, [long]$doneAt) {   # 同一回合的回覆只貼一次(兩則留言同時在等時,第二則只加表情);不同回合剛好講一樣的話照貼
  $h = Hash-Text $msg; $r = (Cards-St).replied; $e = $r[$sid]
  if ($e -and $e.hash -eq $h -and [Math]::Abs($doneAt - [long]$e.done) -le 20) { return $true }
  $r[$sid] = @{ hash = $h; done = $doneAt; at = (Now) }; Cards-Save; return $false
}
function Reply-Short($p, $msg) {
  $q = First-Para $msg; $b = @(Mr-Sec "💬 *$(Esc-Mr $p.task)*`n$(if ($q.t) { Esc-Mr $q.t } else { '(內容是表格或程式碼,請按看全文)' })")
  if ($q.cut) { $b += @{ type = 'actions'; elements = @(Btn-El 'full' '看全文' (Full-Save $msg)) } }
  [void](Api 'chat.postMessage' @{ channel = $p.ch; thread_ts = $p.rts; text = "💬 $(Esc-Mr $p.task):$(Esc-Mr (One-Line $q.t 80))"; blocks = $b; unfurl_links = $false })
}

# ---- 4.5 總覽:一則訊息原地更新、不 @;每天第一次更新發新的一則 ----
function Dur-Text([long]$s) { if ($s -lt 60) { return '剛剛' }; if ($s -lt 3600) { return "$([int][Math]::Floor($s / 60)) 分" }; if ($s -lt 86400) { return "$([int][Math]::Floor($s / 3600)) 小時" }; return "$([int][Math]::Floor($s / 86400)) 天" }
function Overview-Blocks($in) {
  $rows = @($in.rows | Where-Object { $_ }); $ls = @()
  $pq = @((Pq-St).orders | Where-Object { $_.state -eq 'wait' } | Group-Object { $_.task }); foreach ($g in $pq) { $ls += "📦 *$(Esc-Mr $g.Name)* 待推 $($g.Count) 筆" }
  foreach ($o in @((Pq-St).orders | Where-Object { $_.state -eq 'void' -and ((Now) - [long]$_.doneAt) -lt 21600 })) { $ls += "⚠️ *$(Esc-Mr $o.task)* 核准已作廢,視窗沒有執行($(Esc-Mr $o.short) → $(Esc-Mr $o.branch))" }
  foreach ($r in ($rows | Sort-Object { [int]$_.g }, { [long]$_.since })) { $ls += "$($r.icon) *$(Esc-Mr $r.task)* $(Esc-Mr (One-Line $r.text 40))$(if ([long]$r.since -and [int]$r.g -ne 4) { " · $(Dur-Text ((Now) - [long]$r.since))" })" }
  if (-not $ls.Count) { $ls = @('目前沒有開著的視窗') }
  $t = ''; $b = @(Mr-Sec "📋 *總覽* · 更新 $((Get-Date).ToString('HH:mm'))"); foreach ($l in $ls) { if (($t.Length + $l.Length) -gt 2800) { $b += Mr-Sec $t; $t = '' }; $t += $(if ($t) { "`n" } else { '' }) + $l }; if ($t) { $b += Mr-Sec $t }
  $x = @($in.extra | Where-Object { $_ }); if ($x.Count) { $b += Mr-Ctx (Esc-Mr ($x -join '・')) }
  return @($b | Select-Object -First 20)
}
function Overview-Poll {
  if (-not [IO.File]::Exists($OVIN)) { return }
  $ov = (Cards-St).ov; $now = Now; if (($now - [long]$ov.at) -lt 60) { return }
  $in = $null; try { $in = (Read-Shared $OVIN) | ConvertFrom-Json } catch { return }
  if (($now - [long]$in.at) -gt 300) { return }
  $sig = Hash-Text ((@($in.rows | ForEach-Object { "$($_.g)|$($_.task)|$($_.text)" }) -join ',') + (@($in.extra) -join ',') + (@((Pq-St).orders | ForEach-Object { "$($_.id)$($_.state)" }) -join ','))
  if ($sig -eq $ov.sig -and ($now - [long]$ov.at) -lt 600) { return }
  $d = Push-Dest; if (-not $d.ch) { return }; $day = (Get-Date).ToString('yyyy-MM-dd'); $bl = @(Overview-Blocks $in); $p = $null
  $new = ($ov.day -ne $day -and ((Get-Date).Hour -ge 8) -and -not (In-Quiet (Read-Cfg)))   # 換日的新訊息等到早上 8 點、過了勿擾才發;之前繼續更新昨天那則
  if ($ov.ts -and $ov.ch -eq $d.ch -and -not $new) { $p = Api 'chat.update' @{ channel = $ov.ch; ts = $ov.ts; text = '📋 總覽'; blocks = $bl }; if ($p -and -not $p.ok -and [string]$p.error -eq 'message_not_found') { $ov.ts = '' } }
  else { $p = Api 'chat.postMessage' @{ channel = $d.ch; text = '📋 總覽'; blocks = $bl; unfurl_links = $false }; if ($p -and $p.ok) { $ov.day = $day; $ov.ch = $d.ch; $ov.ts = [string]$p.ts } }
  $ov.at = $now; if ($p -and $p.ok) { $ov.sig = $sig }; Cards-Save
}

# ---- 6 推送清單 ----
# 下面兩個函式和 butler-slack-approve.ps1 的同名函式必須逐字相同(測試會比對)
function Push-Parse([string]$c) {   # 只認這一種寫法:git -C <絕對路徑> push <遠端名稱> <40 碼 commit>:refs/heads/<分支>。字元用白名單,所以不可能夾帶第二條指令、變數、重導向、選項
  $m = [regex]::Match($c, '\Agit -C (?:"(?<r>[A-Za-z]:/[A-Za-z0-9_ ./()+-]+)"|(?<r>[A-Za-z]:/[A-Za-z0-9_./+-]+)) push (?<m>[A-Za-z0-9][A-Za-z0-9_.-]*) (?<c>[0-9a-f]{40}):refs/heads/(?<b>[A-Za-z0-9][A-Za-z0-9_./-]*)\z')
  if (-not $m.Success) { return $null }
  $r = $m.Groups['r'].Value; $b = $m.Groups['b'].Value
  if ($r -match '(^|/)\.\.?(/|$)' -or $b -match '\.\.|//|/\.|\.lock(/|$)|[/.]$') { return $null }
  return @{ repo = $r; remote = $m.Groups['m'].Value; commit = $m.Groups['c'].Value; branch = $b }
}
function Git-Raw([string]$repo, [string]$a) {   # 用 PATH 上的 git(不會撿到目前資料夾裡的 git.exe),輸出固定當 UTF-8;失敗 = $null
  $i = New-Object Diagnostics.ProcessStartInfo @(Get-Command git -CommandType Application -ErrorAction Stop)[0].Source, "-C `"$repo`" $a"
  $i.UseShellExecute = $false; $i.CreateNoWindow = $true; $i.RedirectStandardOutput = $true; $i.RedirectStandardError = $true; $i.StandardOutputEncoding = New-Object Text.UTF8Encoding($false)
  $p = [Diagnostics.Process]::Start($i); $e = $p.StandardError.ReadToEndAsync(); $o = $p.StandardOutput.ReadToEndAsync()
  if (-not $p.WaitForExit(15000)) { try { $p.Kill() } catch {}; return $null }
  if ($p.ExitCode -ne 0) { return $null }; return $o.Result
}
function Same([string]$a, [string]$b) { return [string]::Equals($a, $b, [StringComparison]::Ordinal) }   # 逐字元比。-ceq 會忽略零寬字元與 U+FFFD,安全檢查不能用
function Repo-Look([string]$repo, [string]$remote, [string]$commit = '') {   # 這個 repo 能不能走推送清單、會推到哪個網址、指紋。白名單:沒列到的設定 / 環境變數 / hook 一律不收。網址、檢查、指紋都來自同一次讀取
  $bad = { param($w) @{ why = $w; url = ''; print = '' } }
  try {
    $raw = Git-Raw $repo 'config --list -z --show-scope'; if (-not $raw) { return (& $bad '讀不到 repo 的 git 設定') }
    $f = $raw.Split([char]0); if ($f.Count % 2 -ne 1 -or $f[$f.Count - 1] -ne '') { return (& $bad '讀不到 repo 的 git 設定') }
    $ok = '^(core\.(autocrlf|fscache|symlinks|longpaths|compression|bare|filemode|ignorecase|logallrefupdates|repositoryformatversion|worktree|quotepath|safecrlf|eol|precomposeunicode|editor|excludesfile|preloadindex|untrackedcache|abbrev)|extensions\.worktreeconfig|(user|branch|gui|color|alias|gc|maintenance|gitflow|pull|rebase|merge|diff|advice|commit|index|rerere|init|column|status|log)\..+|safe\.directory|fetch\.(prune|prunetags|parallel)|push\.(default|autosetupremote)|remote\.pushdefault|remote\..+\.(url|fetch|tagopt|prune)|submodule\.active|submodule\..+\.(url|update|active|branch|path|ignore|shallow)|filter\.lfs\.(clean|smudge|process|required)|lfs\.repositoryformatversion|lfs\..+\.(access|locksverify)|http\.(postbuffer|version|lowspeedlimit|lowspeedtime))$'
    $url = @(); $keep = @()
    for ($i = 0; $i -lt $f.Count - 1; $i += 2) {
      $sc = $f[$i]; $x = $f[$i + 1]; $n = $x.IndexOf("`n"); $k = $(if ($n -ge 0) { $x.Substring(0, $n) } else { $x }); $v = $(if ($n -ge 0) { $x.Substring($n + 1) } else { '' })
      # git-lfs 逐行讀 git config:鍵裡的 = 或值裡的換行會變成另一個設定,所以所有類別都先查
      if (($k -match '[^\x20-\x7E]|=' -and $k -cnotmatch '\Abranch\.[\x20-\x3C\x3E-\x7E\u3400-\u9FFF\uF900-\uFAFF\uFF01-\uFF5E]+\z') -or $x.IndexOf([char]0xFFFD) -ge 0 -or $v -match '[\x00-\x08\x0A-\x1F\x7F\x85\u2028\u2029]') { return (& $bad 'repo 有寫法不尋常的 git 設定(特殊字元、換行或等號)') }
      if ($sc -cnotin 'system', 'global', 'local', 'worktree') { return (& $bad "git 設定 $k 是從環境變數帶進來的") }
      $top = $sc -cin 'system', 'global'
      $pass = $k -match $ok -or ($top -and (($k -match '^credential(\..+)?\.helper$' -and $v -cmatch '\A(manager|manager-core)?\z') -or $k -match '^credential\..+\.(provider|usehttppath)$')) -or ($sc -ceq 'system' -and $k -match '^http\.(sslbackend|sslcainfo)$')
      if (-not $pass) { return (& $bad "repo 有不在安全清單裡的 git 設定($($k -replace '(?<=://)[^/@]*@', ''))") }
      if (Same $k "remote.$remote.url") { $url += $v }
      if ($k -notmatch '^(user|branch|gui|color|alias|gc|maintenance|gitflow|advice|column|status|log|submodule)\.') { $keep += "$($sc.Length):$sc$($x.Length):$x" }   # 開新分支、改名字這類不影響推送,不讓票失效
    }
    if ($url.Count -ne 1 -or -not $url[0]) { return (& $bad '這個 repo 沒有這個遠端,或遠端有多個網址') }
    $u = $url[0]; if ($u -match '[^\x21-\x7E]' -or $u -notmatch '^(https?://|ssh://|[\w.-]+@[\w.-]+:(?!:)|[A-Za-z]:[/\\])') { return (& $bad '遠端網址不是 https、ssh 或本機資料夾') }
    foreach ($e in @(Get-ChildItem Env:)) {
      if ($e.Name -match '^(https?|all)_proxy$|^SSH_ASKPASS|^GCM_(?!INTERACTIVE$)|^SSLKEYLOGFILE$|^BASH_ENV$|^ENV$|^BASH_FUNC_|^GIT_(?!(NO_LAZY_FETCH|TERMINAL_PROMPT|EDITOR|SEQUENCE_EDITOR|PAGER|MERGE_AUTOEDIT|OPTIONAL_LOCKS|LFS_SKIP_SMUDGE|(AUTHOR|COMMITTER)_\w+|CONFIG_NOSYSTEM|CONFIG_GLOBAL)$)') { return (& $bad "環境變數 $($e.Name) 會改變推送行為") }
      if ($e.Name -match '^GIT_CONFIG') { $keep += "env:$($e.Name)=$($e.Value)" }
    }
    $d = Git-Raw $repo 'rev-parse --path-format=absolute --show-toplevel --git-common-dir'; if (-not $d) { return (& $bad '讀不到 repo 的位置') }
    $d = @($d.TrimEnd("`n").Split("`n")); if ($d.Count -ne 2 -or ($d -join '') -match '[^\x20-\x7E]') { return (& $bad 'repo 的位置含特殊字元') }
    if ($d[0].TrimEnd('/') -ine $repo.TrimEnd('/')) { return (& $bad "repo 路徑要寫最上層:$($d[0])") }
    $lc = Git-Raw $repo 'ls-files --cached -- .lfsconfig'; $lh = Git-Raw $repo 'ls-tree --name-only HEAD -- .lfsconfig'
    if ($null -eq $lc -or $null -eq $lh -or $lc -or $lh -or [IO.File]::Exists("$repo/.lfsconfig")) { return (& $bad 'repo 有 .lfsconfig,LFS 檔案可能送到別處') }
    foreach ($lg in 'remotes', 'branches') { if ([IO.File]::Exists("$($d[1])/$lg/$remote")) { return (& $bad "repo 有舊式的遠端設定檔(.git/$lg)") } }
    if ($commit) {   # push 的來源寫 40 碼時,git 會先找同名的 ref:有同名的就可能推出別的 commit
      $rf = Git-Raw $repo 'for-each-ref --format=%(refname)'; if ($null -eq $rf -or $commit -notmatch '\A[0-9a-f]{40}\z' -or $rf -match '(?m)^refs/replace/' -or [IO.File]::Exists("$($d[1])/info/grafts") -or $rf -match "(?i)(^|[/\n])$commit([/\r\n]|$)" -or [IO.File]::Exists("$($d[1])/$commit")) { return (& $bad 'repo 裡有和這個 commit 編號同名的分支或標籤,或有 replace / grafts') }
    }
    $hd = "$($d[1])/hooks"
    if ([IO.Directory]::Exists($hd)) {
      foreach ($h in [IO.Directory]::GetFiles($hd)) {
        if ([IO.Path]::GetFileName($h) -notmatch '^(pre-push|reference-transaction)(\.(?!sample$).*)?$') { continue }
        $t = [Text.Encoding]::GetEncoding(28591).GetString([IO.File]::ReadAllBytes($h))   # 逐位元組看,不讓編碼把差異吃掉
        if ([IO.Path]::GetFileName($h) -cne 'pre-push' -or $t -cnotmatch '\A#!/bin/sh\r?\ncommand -v git-lfs >/dev/null 2>&1 \|\| \{ (echo >&2|printf >&2 "\\n%s\\n\\n") "(\\n)?[\x20\x21\x23\x25-\x5B\x5D-\x5F\x61-\x7E]*(\\n)?"; exit 2; \}\r?\ngit lfs pre-push "\$@"\r?\n?\z') { return (& $bad "推送時會執行這個 repo 自己的程式($([IO.Path]::GetFileName($h)))") }   # 只認 git-lfs 原廠的兩種寫法
        $keep += "hook:$($t.Length):$t"
      }
    } elseif ([IO.File]::Exists($hd)) { return (& $bad 'hooks 位置不正常') }
    $sh = [Security.Cryptography.SHA256]::Create().ComputeHash((New-Object Text.UTF8Encoding($false)).GetBytes((@("$($d[0].ToLower())|$($d[1])", $u) + $keep) -join [string][char]0))
    return @{ why = ''; url = $u; print = (-join ($sh | ForEach-Object { $_.ToString('x2') })) }
  } catch { return (& $bad '檢查 repo 設定時出錯') }
}
function Repo-Print([string]$repo, [string]$remote, [string]$commit = '') { return [string](Repo-Look $repo $remote $commit).print }   # 指紋;空字串 = 不放行
function Cmd-Hash([string]$c) { return -join ([Security.Cryptography.SHA256]::Create().ComputeHash($U8.GetBytes($c)) | ForEach-Object { $_.ToString('x2') }) }   # 原文,不整理:差一個空白或換行就不認
$script:Pq = $null; $script:PqLs = @{}; $script:PqAt = 0
function Pq-St {
  if (-not $script:Pq) {
    $script:Pq = @{ orders = (New-Object System.Collections.ArrayList); cards = @{} }
    try { $o = [IO.File]::ReadAllText($PQST, $U8) | ConvertFrom-Json; foreach ($x in @($o.orders)) { if ($x) { $h = @{}; foreach ($p in $x.PSObject.Properties) { $h[$p.Name] = $p.Value }; [void]$script:Pq.orders.Add($h) } }; foreach ($p in $o.cards.PSObject.Properties) { $h = @{}; foreach ($q in $p.Value.PSObject.Properties) { $h[$q.Name] = $q.Value }; $script:Pq.cards[$p.Name] = $h } } catch {}
  }
  return $script:Pq
}
function Pq-Save { Write-Atomic $PQST (@{ orders = @((Pq-St).orders); cards = (Pq-St).cards } | ConvertTo-Json -Depth 6 -Compress) }
function Pq-Gate {   # 能不能開票;空字串 = 可以
  if (-not (Cfg-On 'pushq')) { return '推送清單目前是關的' }
  if (-not (Cfg-On 'relay')) { return '傳話已暫停' }
  $a = @{}; try { foreach ($l in [IO.File]::ReadAllLines($APCFG, $U8)) { if ($l -match '^\s*([a-z]+)\s*=\s*(\S+)\s*$') { $a[$Matches[1]] = $Matches[2] } } } catch {}
  if ($a.stage -ne '1' -or $a.shell -ne '1' -or $a.risky -ne '1') { return 'Slack 核准(含高風險)沒有開' }
  return ''
}
$SHELLMAX = 5600
# 和 butler-slack-approve.ps1 逐字相同:掛鉤會擋下的指令,收單時就先退,不讓人按了核准卻沒用
function Shell-Why([string]$cmd) {   # 回傳「為什麼只能在電腦按」;空字串 = 可以在 Slack 按
  if (-not $cmd.Trim()) { return '讀不到指令內容' }
  if ($cmd.Length -gt $SHELLMAX) { return '指令太長,Slack 上顯示不完整' }
  if ($cmd -match '\r(?!\n)|[\x85\u00A0\u2000-\u200A\u2028\u2029\u202F\u205F\u3000]\s*$|[\x85\u00A0\u2028\u2029]') { return '指令含不尋常的換行或空白字元' }
  if ($cmd -match '[\u200B-\u200F\u202A-\u202E\u2060-\u2069\uFEFF\x00-\x08\x0B\x0C\x0E-\x1F]') { return '指令含看不見的字元' }
  $c = $cmd -replace '[`\\]\r?\n', ' '
  if ($c -match '(?i)\b(glpat-|xox[a-z]-|xapp-|sk-|ghp_|github_pat_)[\w-]+|bearer\s+\S|(token|password|passwd|pwd|secret|api[_-]?key)["'']?\s*[=:]\s*\S|--?(token|password)\s+\S') { return '指令裡可能有密碼或權杖' }
  # .claude\state(工作紀錄)與 .claude\projects(對話紀錄;memory 除外)不是設定;路徑帶 .. 就不豁免
  $cs = $c; if ($c -notmatch '\.\.[\\/]' -and $c -notmatch '(?i)[\\/]memory\b') { $cs = $c -replace '(?i)\.claude[\\/](state|projects)(?=[\\/\s"'';&|)]|$)', '' }
  if ($c -match '(?i)\.claude\.json|\.butler-slack|auth\.json|\.credentials|(?<![\w)\]])\.env(?!\w)|\.git\w+-[\w-]*token|(app|bot)-token|\.ssh[\\/]|\.git-credentials|\.npmrc|\.netrc|\bcmdkey\b|\bgit\s+credential|[\\/]accounts\b(?![\\/]switch\.log)') { return '指令碰到帳號或權杖檔案' }
  # 單純讀取的一段(cat / Get-Content / grep … 沒有寫檔、沒有子指令)可以讀設定與規則檔
  $rd = '(?i)^\s*(cat|head|tail|ls|dir|wc|grep|diff|cmp|stat|Get-Content|gc|Get-ChildItem|gci|Get-Item|Select-String|Test-Path|sed\s+-n\s+["'']?[\d,$p;\s]+["'']?)\s'
  $cs = (@($cs -split '\r?\n|;|\|\|?|&&') | Where-Object { -not ($_ -match $rd -and ($_ -replace '\d?>\s*(&\d|/dev/null|\$null)', '') -notmatch '[>`]|\$\(|<\(|\s-(exec|delete)\b|--output') }) -join "`n"
  if ($cs -match '(?i)\.claude(?!\w)|\.git[\\/]|settings(\.local)?\.json|butler-hook\.sh|butler-slack[\w-]*\.ps1|butler-live-slack\.ps1|slack[\w-]*\.cfg|butler\.cfg|protected\.cfg|_inc-[^\s]*\.md|CLAUDE\.md|[\\/]accounts\b|\.butler-slack|live[\\/]approve|\.tkt\b|pushq\.json|auth\.json|\.credentials|(?<![\w)\]])\.env(?!\w)|\.git\w+-[\w-]*token|(app|bot)-token|\.ssh[\\/]|\.git-credentials|\.npmrc|\.netrc|butler-account|butler-launch|CLAUDE_CONFIG_DIR|CODEX_HOME|\bcmdkey\b|\bgit\s+credential') { return '指令碰到受保護的檔案(設定、授權規則、帳號這類)' }
  if ($c -match '(?i)\b(powershell|pwsh)(\.exe)?\b[^\n|;&]*\s-(e|ec|enc\w*)\s|\b(iex|Invoke-Expression)\b|FromBase64String|base64\s+(-d|--decode)|(^|[;&|\n(]\s*)eval\s|[|]\s*(ba|z)?sh\b') { return '看不出實際會執行什麼(編碼過或動態產生的指令)' }
  return ''
}
function Pq-Bad($o) {   # 收單檢查;回退單原因,空字串 = 合格。合格時把 repo / print / short 補進 $o
  $p = Push-Parse ([string]$o.cmd)
  if (-not $p) { return '指令格式不合:只能是單一一條 git -C <repo 絕對路徑,例 C:/x/y> push <遠端名稱> <40 碼 commit>:refs/heads/<分支>,不能有其他選項、變數或第二條指令' }
  if ([string]$o.shell -cnotin 'Bash', 'PowerShell') { return 'shell 要寫 Bash 或 PowerShell' }
  $rp = ([string]$o.repo -replace '\\', '/' -replace '^/([a-z])/', '$1:/').TrimEnd('/')
  if ($rp -ine $p.repo.TrimEnd('/') -or [string]$o.remote -cne $p.remote -or [string]$o.branch -cne $p.branch -or [string]$o.commit -cne $p.commit) { return '欄位(repo / 遠端 / 分支 / commit)和指令不一致' }
  if (-not ([string]$o.impact).Trim()) { return '沒有寫影響' }
  $sw = Shell-Why ([string]$o.cmd); if ($sw) { return "這條指令在 Slack 核准後掛鉤也不會放行($sw,多半是路徑或分支名含敏感字樣),請改在電腦上核准" }
  if (-not [IO.Directory]::Exists($p.repo)) { return 'repo 路徑不存在' }
  $lk = Repo-Look $p.repo $p.remote $p.commit; if ($lk.why) { return "$($lk.why),請改用即時核准" }
  $ty = [string](& git -C $p.repo cat-file -t $p.commit 2>$null); if ($ty -ne 'commit') { return 'repo 裡沒有這個 commit' }
  $u0 = $lk.url; $u = $u0; $u = Hide-Secret ($u -replace '(?<=://)[^/@]*@', ''); if ($u -match '[?#]' -or $u -cne ($u0 -replace '(?<=://)[^/@]*@', '')) { return '推送網址帶參數或像權杖的字串,不能顯示在 Slack,請改用即時核准' }; if ($u.Length -gt 120 -or $p.branch.Length -gt 80) { return '推送網址超過 120 字或分支名超過 80 字,手機上顯示不完整,請改用即時核准' }
  $o.dest = ($u.TrimEnd('/') -replace '\.git$', '' -replace '^[a-z][a-z0-9+]*://', '' -replace '^[\w.-]+@([^:/]+):', '$1/')
  $o.hook = $(if ($u -match '^[A-Za-z]:') { '1' } else { '' })   # 本機資料夾
  $o.repo = $p.repo; $o.print = $lk.print; $o.short = One-Line (($u.TrimEnd('/') -replace '\.git$', '') -replace '^.*[/:\\]', '') 30; $o.url = $u
  return ''
}
function Pq-Live($sid, $task) {   # 這個 sid 是開著的窗,而且任務對得上
  if ([string]$sid -cnotmatch '\A[A-Za-z0-9-]{8,64}\z') { return $false }
  $kv = @{}; try { foreach ($l in [IO.File]::ReadAllLines("$LIVE\$sid.usage", $U8)) { $i = $l.IndexOf('='); if ($i -gt 0) { $kv[$l.Substring(0, $i)] = $l.Substring($i + 1) } } } catch { return $false }
  return ([string]$kv.task -ceq [string]$task -and -not (Sid-Closed $sid) -and ((Now) - [long]$kv.updated_at) -le 7200)
}
function Pq-Key($o) { return ([string]$o.dest -replace '\\', '/' -replace '^([^/:]+):\d+/', '$1/' -replace '/{2,}', '/').TrimEnd('/') -replace '\.git$', '' }   # 同一個遠端的不同寫法(.git、尾端 /、https / ssh)算同一個
function Pq-Intake {
  if (-not [IO.Directory]::Exists($PQDIR)) { return }
  foreach ($f in @([IO.Directory]::GetFiles($PQDIR, '*.json') | Sort-Object { [IO.File]::GetLastWriteTimeUtc($_) } | Select-Object -First 3)) {   # 一輪最多 3 張(每張要跑幾次 git),不卡住收按鈕
    $age = ((Get-Date) - [IO.File]::GetLastWriteTime($f)).TotalSeconds; if ($age -lt 2) { continue }
    $j = $null; $raw = ''; try { if ((New-Object IO.FileInfo($f)).Length -le 20000) { $raw = Read-Shared $f; $j = $raw | ConvertFrom-Json } } catch {}
    if (-not $j -and $age -lt 30) { continue }
    $o = @{}; foreach ($k in 'task', 'sid', 'repo', 'remote', 'branch', 'commit', 'impact', 'cmd', 'shell') { $o[$k] = [string]$j.$k }
    $td = "$PQDIR\taken"; if (-not [IO.Directory]::Exists($td)) { [void][IO.Directory]::CreateDirectory($td) }
    try { [IO.File]::Move($f, "$td\$((Get-Date).ToString('yyyyMMdd-HHmmss'))-$(Get-Random -Maximum 9999)-$([IO.Path]::GetFileName($f))") } catch { Write-Log "pushq intake: cannot move $([IO.Path]::GetFileName($f))"; continue }   # 先搬走再收:同一張單不會收兩次
    $sid = $o.sid; if (-not $j) { $sid = [regex]::Match($raw, '"sid"\s*:\s*"([A-Za-z0-9-]{8,64})"').Groups[1].Value }
    $why = ''; $onair = Pq-Live $sid $o.task
    if (-not $j) { $why = '讀不懂這個檔(JSON 格式錯或太大)' } elseif (-not $onair) { $why = 'session id 對不上開著的窗,或任務編號不符' } else { $why = Pq-Gate; if (-not $why) { $why = Pq-Bad $o } }
    $old = @(); $dup = $null
    if (-not $why) {
      $old = @((Pq-St).orders | Where-Object { (Pq-Key $_) -ieq (Pq-Key $o) -and $_.branch -ceq $o.branch -and $_.state -in 'wait', 'ok' })
      foreach ($x in @($old | Where-Object { $_.state -eq 'ok' })) {
        $pl = Pq-Pull $x
        if ($pl -eq 'busy') { $why = "同一個分支的舊單 $($x.id) 已核准,核准票正被占用、收不回來;等一分鐘再重排"; break }
        if ($pl -eq 'used') { $old = @($old | Where-Object { $_.id -cne $x.id }) }   # 視窗正在推,讓它跑完
        else { Pq-End $x 'super' '被新單取代,舊的核准已作廢'; if ($x.sid -cne $sid) { [void](Note-To $x.sid "[控制台自動・推送清單] 單 $($x.id)($($x.short) → $($x.branch))被 $($o.task) 的新單取代,核准已作廢,請不要執行。") } }
      }
      Pq-Save
    }
    if ($why) {
      Audit-Log @{ at = (Now); ev = 'pushq-reject'; task = $o.task; sid = $sid; why = $why; mode = 'live' }; Write-Log "pushq reject $($o.task): $why"
      if ($sid -cmatch '\A[A-Za-z0-9-]{8,64}\z' -and [IO.File]::Exists("$LIVE\$sid.usage") -and -not (Sid-Closed $sid)) { [void](Note-To $sid "[控制台自動・推送清單] 推送單 $([IO.Path]::GetFileName($f)) 沒有收:$why。修正後重新排單,或照現行規則直接送出詢問。") }
      continue
    }
    do { $rb = New-Object byte[] 3; [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($rb); $o.id = "P-$((Get-Date).ToString('MMdd'))-$(-join ($rb | ForEach-Object { $_.ToString('x2') }))" } while (@((Pq-St).orders | Where-Object { $_.id -ceq $o.id }).Count)
    $o.impact = One-Line $o.impact 120; $o.at = Now; $o.state = 'wait'; $o.why = ''; $o.tkt = ''; $o.tktExp = 0; $o.okAt = 0; $o.doneAt = 0; $o.by = ''; $o.ls = 0; $o.lsAt = 0
    $had = @((Pq-St).orders | Where-Object { $_.sid -ceq $sid -and $_.state -eq 'wait' }).Count
    foreach ($x in @($old | Where-Object { $_.state -eq 'wait' })) {
      if ($x.sid -ceq $sid -and $x.cmd -ceq $o.cmd) { $dup = $x }
      Pq-End $x 'super' "被新單 $($o.id) 取代"; if ($x.sid -cne $sid) { [void](Note-To $x.sid "[控制台自動・推送清單] 單 $($x.id)($($x.short) → $($x.branch))被 $($o.task) 的新單取代,已撤下,請不要執行。") }
    }
    [void](Pq-St).orders.Add($o); Audit-Log @{ at = (Now); ev = 'pushq-order'; id = $o.id; task = $o.task; sid = $sid; cmd = $o.cmd; mode = 'live' }; Write-Log "pushq order $($o.id) $($o.task) $($o.short) -> $($o.branch)"
    [void](Note-To $sid "[控制台自動・推送清單] 已收單 $($o.id)($($o.short) → $($o.branch))。先做不靠這次推送的事;沒有就收工等通知。")
    $c = (Pq-St).cards[$sid]; if (-not $c) { $c = @{ ch = ''; ts = ''; ring = 0; rem = 0; since = 0; dirty = $true }; (Pq-St).cards[$sid] = $c }
    $c.dirty = $true; if (-not $had -and -not $dup) { $c.rem = 0; $c.since = Now; if (((Now) - [long]$c.ring) -ge $PQGROUP) { $c.new = $true } }   # 從沒有單變成有單才響
    Pq-Save
    foreach ($s in @($old | ForEach-Object { $_.sid } | Where-Object { $_ -cne $sid } | Select-Object -Unique)) { if ((Pq-St).cards[$s]) { (Pq-St).cards[$s].dirty = $true } }
  }
}
function Pq-Pull($o) {   # 收回還沒用的票:ok = 收回了(或本來就沒有票);used = 已經被掛鉤拿走;busy = 檔案還在但動不了
  $f = "$APDIR\$($o.tkt).tkt"; if (-not $o.tkt) { return 'ok' }
  for ($i = 0; $i -lt 3; $i++) {
    if (-not [IO.File]::Exists($f)) { return 'used' }
    try { [IO.File]::Move($f, "$f.void"); try { [IO.File]::Delete("$f.void") } catch {}; return 'ok' } catch { Start-Sleep -Milliseconds 80 }
  }
  return $(if ([IO.File]::Exists($f)) { 'busy' } else { 'used' })
}
function Pq-End($o, $state, $why) { $o.state = $state; $o.why = $why; $o.doneAt = Now; $c = (Pq-St).cards[$o.sid]; if ($c) { $c.dirty = $true }; Audit-Log @{ at = (Now); ev = "pushq-$state"; id = $o.id; task = $o.task; sid = $o.sid; ticket = $o.tkt; why = $why; mode = 'live' }; Write-Log "pushq $($o.id) $state $why" }
$PQTXT = @{ ok = '⏳ 已核准,等視窗執行'; done = '✅ 已推送'; fail = '❌ 推送失敗'; deny = '⛔ 已拒絕'; drop = '⌛ 已撤下'; void = '⚠️ 核准已作廢,沒有執行'; super = '↪ 已換成新單' }
function Pq-Visible($sid) { return @((Pq-St).orders | Where-Object { $_.sid -ceq $sid -and $_.state -eq 'wait' } | Select-Object -First $PQSHOW) }
function Pq-Blocks($sid) {
  $c = (Pq-St).cards[$sid]; $all = @((Pq-St).orders | Where-Object { $_.sid -ceq $sid }); $w = @($all | Where-Object { $_.state -eq 'wait' }); $vis = Pq-Visible $sid
  $task = $(if ($all.Count) { Esc-Mr $all[-1].task } else { '' }); $b = @(Mr-Sec "📦 *$task $(if ($w.Count) { "待推 $($w.Count) 筆" } else { '推送清單:沒有在等的單' })*")
  if ($vis.Count -ge 2 -and (Cfg-On 'approve_all')) {
    $ct = (@($vis | Group-Object { $_.dest } | ForEach-Object { $_.Name; $_.Group | ForEach-Object { "→ $($_.branch) · $($_.commit.Substring(0, 7))" } }) -join "`n"); $val = (@($vis | ForEach-Object { $_.id }) -join ',')
    if ($ct.Length -le 300 -and $val.Length -le 1900 -and $vis.Count -eq $w.Count) { $x = Btn-El 'pq_all' "🚨 全部核准($($vis.Count) 筆)" $val 'primary'; $x.confirm = Btn-Confirm "確定全部核准這 $($vis.Count) 筆?" $ct '全部核准'; $b += @{ type = 'actions'; elements = @($x) } }
  }
  $n = 0
  foreach ($o in $vis) {
    $n++; $b += Mr-Sec "*$n. $(Esc-Mr $o.short) → $(Esc-Mr $o.branch)* · commit $($o.commit.Substring(0, 7))`n$(Esc-Mr $o.impact)"
    $y = Btn-El 'pq_ok' '🚨 核准這一筆' $o.id 'primary'; $y.confirm = Btn-Confirm '確定核准推送?' "$($o.dest)`n→ $($o.branch)`ncommit $($o.commit.Substring(0, 7))`n推出去別人就看得到。" '確定核准'
    $pf = Cmd-Save (Cmd-Hash "pq|$($o.id)").Substring(0, 32) "$($o.cmd)`n`n推到 $($o.url)"
    $b += @{ type = 'actions'; elements = @(@($y, (Btn-El 'pq_no' '⛔ 拒絕' $o.id 'danger')) + @($(if ($pf) { Btn-El 'full' '看完整指令' $pf }) | Where-Object { $_ })) }
    if (-not $pf) {
      $b += @{ type = 'context'; elements = @(@{ type = 'plain_text'; emoji = $false; text = $o.cmd }, @{ type = 'plain_text'; emoji = $false; text = "推到 $($o.url)$(if ($o.hook) { '・⚠️ 這是電腦上的本機資料夾,不是遠端伺服器;推過去時那個資料夾裡的程式可能會執行' })" }) }
    } elseif ($o.hook) { $b += Mr-Ctx "⚠️ 推到這台電腦上的資料夾 $(Esc-Mr $o.url),不是遠端伺服器;那個資料夾裡的程式可能會執行" }
  }
  if ($w.Count -gt $vis.Count) { $b += Mr-Ctx "另有 $($w.Count - $vis.Count) 筆,前面的處理完會補上" }
  $dn = @($all | Where-Object { $_.state -ne 'wait' -and $_.state -ne 'super' -and [long]$_.at -ge [long]$c.from } | Select-Object -Last 8)
  if ($dn.Count) { $b += Mr-Sec ((@($dn | ForEach-Object { "$($PQTXT[[string]$_.state]):$(Esc-Mr $_.short) → $(Esc-Mr (One-Line $_.branch 50)) · $($_.commit.Substring(0, 7))$(if ($_.why) { "($(Esc-Mr (One-Line $_.why 110)))" })" })) -join "`n") }
  foreach ($o in @($all | Where-Object { $_.state -eq 'ok' -and -not $_.used } | Select-Object -First 8)) { $b += @{ type = 'actions'; elements = @(Btn-El 'pq_no' "↩ 撤回核准:$($o.short) → $(One-Line $o.branch 30)" $o.id) } }
  return $b
}
function Pq-Cards {
  foreach ($sid in @((Pq-St).cards.Keys)) {
    $c = (Pq-St).cards[$sid]; if (-not $c.dirty -or ((Now) - [long]$c.try) -lt 3) { continue }; $c.try = Now
    if ($c.new -or -not $c.ts) {   # 新的一批:發新卡、響一次
      $d = Push-Dest; if (-not $d.ch) { continue }
      if ($c.ts) { $c.new = $false; [void](Api 'chat.update' @{ channel = $c.ch; ts = $c.ts; text = '📦 推送清單'; blocks = @((Pq-Blocks $sid | Where-Object { $_.type -ne 'actions' }) + @(Mr-Ctx '↪ 新的一批在下面新的卡片')) }); $c.new = $true }
      $from0 = $c.from; $f = @((Pq-St).orders | Where-Object { $_.sid -ceq $sid -and $_.state -eq 'wait' })[0]; if ($f) { $c.from = [long]$f.at }
      $t = [string]@((Pq-St).orders | Where-Object { $_.sid -ceq $sid })[-1].task
      $p = Api 'chat.postMessage' @{ channel = $d.ch; text = "$($d.at)📦 $t 有推送等你核准"; blocks = @(Mr-First @(Pq-Blocks $sid) $d.at); unfurl_links = $false }
      if ($p -and $p.ok) { $c.ch = $d.ch; $c.ts = [string]$p.ts; $c.ring = Now; $c.new = $false; $c.dirty = $false; Map-Push $d.ch $p.ts $t } else { $c.from = $from0; $c.try = (Now) + 27 }
    } else { $p = Api 'chat.update' @{ channel = $c.ch; ts = $c.ts; text = '📦 推送清單'; blocks = @(Pq-Blocks $sid) }; if ($p -and ($p.ok -or [string]$p.error -eq 'message_not_found')) { $c.dirty = $false } }
    Pq-Save
  }
}
function Pq-Approve($o, $who) {   # 開票:只綁這一張單存下來的內容(不回頭讀視窗寫的檔)
  if ($o.state -ne 'wait') { return "單 $($o.id) 已經不是等待中" }
  if (((Now) - [long]$o.at) -ge $PQTTL) { return "單 $($o.id) 已超過 24 小時" }
  if (-not (Pq-Live $o.sid $o.task)) { return "$($o.task) 的視窗已經不在" }
  $pp = Push-Parse $o.cmd; if (-not $pp) { return '單的內容不合格式' }
  if ((Repo-Print $pp.repo $pp.remote $pp.commit) -cne [string]$o.print) { return "$($o.short) 的遠端網址或推送設定在排單後被改過,請視窗重新排單" }
  $rb = New-Object byte[] 16; [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($rb); $tid = -join ($rb | ForEach-Object { $_.ToString('x2') }); $n = Now
  $o.state = 'ok'; $o.tkt = $tid; $o.okAt = $n; $o.tktExp = $n + $TKTTL; $o.by = $who; Pq-Save   # 先記單再放票:中途斷掉只會少一張票,不會多一張沒人管的票
  Write-Atomic "$APDIR\$tid.tkt" ([pscustomobject]@{ id = $tid; order = $o.id; sid = $o.sid; tool = $o.shell; hash = (Cmd-Hash $o.cmd); print = $o.print; at = $n; exp = $n + $TKTTL; by = $who } | ConvertTo-Json -Compress)
  Audit-Log @{ at = $n; ev = 'ticket-issued'; id = $tid; order = $o.id; task = $o.task; sid = $o.sid; cmd = $o.cmd; by = $who; mode = 'live' }
  $c = (Pq-St).cards[$o.sid]; if ($c) { $c.dirty = $true }
  [void](Note-To $o.sid "[控制台自動・推送清單] 單 $($o.id) user 已在 Slack 推送清單按核准(這則通知只是轉知,掛鉤會核對核准票,內容不同就會照常詢問)。請用 $($o.shell) 工具逐字執行這一條、只執行一次,2 小時內有效:$($o.cmd)")
  Write-Log "pushq approved $($o.id) by $who"; return ''
}
function Pq-Click($a, $who, $owners, $ch, $mts) {
  if ($owners -notcontains $who) { Write-Log "ignored pushq button from non-owner ($who)"; return }
  $aid = [string]$a.action_id; $ids = @(([string]$a.value).Split(',') | Select-Object -Unique); $why = @()
  if ($aid -ne 'pq_all' -and $ids.Count -ne 1) { return }
  $g = $(if ($aid -eq 'pq_no') { '' } else { Pq-Gate }); if (-not $g -and $aid -eq 'pq_all' -and -not (Cfg-On 'approve_all')) { $g = '「全部核准」目前是關的' }
  if ($g) { [void](Api 'chat.postMessage' @{ channel = $ch; thread_ts = $mts; text = "沒有生效:$g。" }); return }
  Audit-Log @{ at = (Now); ev = "click-$aid"; value = [string]$a.value; user = $who; mode = 'live' }
  foreach ($id in $ids) {   # 全部核准:只處理按鈕上綁的那份單號
    if ($id -cnotmatch '\AP-\d{4}-[0-9a-f]{6}\z') { continue }
    $o = @((Pq-St).orders | Where-Object { $_.id -ceq $id })[0]; if (-not $o) { $why += "找不到單 $id"; continue }
    if ($aid -eq 'pq_no') {
      if ($o.state -eq 'ok') {   # 還沒執行 = 可以撤回
        $pl = Pq-Pull $o; if ($pl -eq 'ok') { Pq-End $o 'void' '你撤回了核准'; [void](Note-To $o.sid "[控制台自動・推送清單] 單 $id 的核准已被 user 撤回。不要執行那一條;先停下等 user 指示。") } else { $why += $(if ($pl -eq 'used') { "單 $id 來不及撤回,視窗已經在執行" } else { "單 $id 的核准票正被占用,請再按一次" }) }
        continue
      }
      if ($o.state -ne 'wait') { $why += "單 $id 已經處理過了"; continue }
      Pq-End $o 'deny' ''; [void](Note-To $o.sid "[控制台自動・推送清單] 單 $id($($o.short) → $($o.branch))user 已拒絕。不要執行、不要換寫法重送;先停下等 user 指示。")
    } else { $e = Pq-Approve $o $who; if ($e) { $why += $e } }
  }
  Pq-Save; if ($why.Count) { [void](Api 'chat.postMessage' @{ channel = $ch; thread_ts = $mts; text = "沒有生效:$(Esc-Mr ($why -join ';'))。" }) }
  $script:PqAt = 0; foreach ($c in @((Pq-St).cards.Values)) { $c.try = 0 }; Pq-Cards
}
function Ls-Start($o) {   # 背景查遠端分支現在是哪個 commit(不跳登入視窗)
  $i = New-Object Diagnostics.ProcessStartInfo @(Get-Command git -CommandType Application)[0].Source, "-C `"$($o.repo)`" ls-remote $($o.remote) refs/heads/$($o.branch)"
  $i.UseShellExecute = $false; $i.CreateNoWindow = $true; $i.RedirectStandardOutput = $true; $i.RedirectStandardError = $true; $i.EnvironmentVariables['GIT_TERMINAL_PROMPT'] = '0'; $i.EnvironmentVariables['GCM_INTERACTIVE'] = 'never'
  $p = [Diagnostics.Process]::Start($i); $script:PqLs[$o.id] = @{ p = $p; out = $p.StandardOutput.ReadToEndAsync(); err = $p.StandardError.ReadToEndAsync(); at = (Now) }
}
function Ls-Read($o) {   # $null = 還在查;'' = 查不到;其他 = 遠端 commit(沒有這個分支 = 'none')
  $x = $script:PqLs[$o.id]; if (-not $x) { return $null }
  if (-not $x.p.HasExited) { if (((Now) - $x.at) -lt 40) { return $null }; try { $x.p.Kill() } catch {}; $script:PqLs.Remove($o.id); return '' }
  $script:PqLs.Remove($o.id); if ($x.p.ExitCode -ne 0) { return '' }
  $m = [regex]::Match([string]$x.out.Result, '(?m)^([0-9a-f]{40})\s+refs/heads/'); if ($m.Success) { return $m.Groups[1].Value }; return 'none'
}
function Pq-Track {
  $ch = $false; $off = Pq-Gate
  if ($off) {   # 功能關了:沒用過的票全部作廢,重新打開也不會復活;推送清單本身關掉時,還在等的單一起撤下
    foreach ($o in @((Pq-St).orders)) {
      if ($o.state -eq 'ok' -and [IO.File]::Exists("$APDIR\$($o.tkt).tkt")) { $pl = Pq-Pull $o; if ($pl -eq 'busy') { try { [IO.File]::WriteAllText("$APDIR\$($o.tkt).refused", $off, $U8) } catch {} }; if ($pl -eq 'ok') { Pq-End $o 'void' $off; [void](Note-To $o.sid "[控制台自動・推送清單] 單 $($o.id) 的核准已作廢($off)。不要執行那一條。"); $ch = $true } }
      elseif ($o.state -eq 'wait' -and -not (Cfg-On 'pushq')) { Pq-End $o 'drop' '推送清單已關閉'; [void](Note-To $o.sid "[控制台自動・推送清單] 推送清單已關閉,單 $($o.id) 已撤下。要推就照現行規則直接送出詢問。"); $ch = $true }
    }
  }
  foreach ($o in @((Pq-St).orders)) {
    $n = Now
    if ($o.state -eq 'wait') {
      if (Sid-Closed $o.sid) { Pq-End $o 'drop' '視窗已關'; $ch = $true }
      elseif (($n - [long]$o.at) -ge $PQTTL) { Pq-End $o 'drop' '24 小時沒有處理'; [void](Note-To $o.sid "[控制台自動・推送清單] 單 $($o.id)($($o.short) → $($o.branch))24 小時沒有處理,已撤下。還要推就重新排單。"); $ch = $true }
    } elseif ($o.state -eq 'ok') {
      $left = [IO.File]::Exists("$APDIR\$($o.tkt).tkt"); if ($left -and [IO.File]::Exists("$APDIR\$($o.tkt).refused")) { if ((Pq-Pull $o) -eq 'busy') { continue }; $left = $false }
      if ($left -and ($o.used -or [IO.File]::Exists("$APDIR\$($o.tkt).spent"))) { [void](Pq-Pull $o); Audit-Log @{ at = $n; ev = 'ticket-reused'; id = $o.tkt; order = $o.id; mode = 'live' }; $left = $false }   # 用過的票又出現:收掉
      if ($left) {
        $closed = Sid-Closed $o.sid
        if ($closed -or $n -ge [long]$o.tktExp) { if ((Pq-Pull $o) -eq 'ok') { Pq-End $o 'void' $(if ($closed) { '視窗已關' } else { '2 小時沒有執行' }); if (-not $closed) { [void](Note-To $o.sid "[控制台自動・推送清單] 單 $($o.id) 的核准已作廢(2 小時沒有執行)。不要再執行那一條;還要推就重新排單。") }; $ch = $true } }
        continue
      }
      $rf = "$APDIR\$($o.tkt).refused"; if ([IO.File]::Exists($rf)) { $y = ''; try { $y = ([IO.File]::ReadAllText($rf, $U8)).Trim(); [IO.File]::Delete($rf) } catch {}; Pq-End $o 'void' $y; [void](Note-To $o.sid "[控制台自動・推送清單] 單 $($o.id) 的核准已作廢($y)。還要推就重新排單。"); $ch = $true; continue }
      if (-not $o.used) { $o.used = $n; $ch = $true }
      $rm = Ls-Read $o
      if ($null -ne $rm) {
        if ($rm -ceq $o.commit) { Pq-End $o 'done' "$((Get-Date).ToString('HH:mm')) 已向遠端確認"; $ch = $true; continue }
        $o.ls = [int]$o.ls + 1; $o.lsAt = $n; $ch = $true
        if ([int]$o.ls -ge 5) { Pq-End $o 'fail' $(if ($rm) { '指令跑完了,但遠端分支不是這個 commit' } else { '指令跑完了,但查不到遠端,請回電腦確認' }); continue }
      }
      if ($script:PqLs.ContainsKey($o.id)) { continue }
      if (-not $o.ran) {
        $r = Find-Call $o.sid $o.shell $o.cmd ([long]$o.okAt - 1) ([long]$o.okAt)
        if ($r -and $r.err) { Pq-End $o 'fail' (Err-Line $r.text); $ch = $true; continue }
        if ($r -or ($n - [long]$o.used) -gt 1800) { $o.ran = $true; $ch = $true } else { continue }
      }
      if (($n - [long]$o.lsAt) -ge (15 * [int]$o.ls)) { if ((Repo-Print $o.repo $o.remote $o.commit) -cne [string]$o.print) { Pq-End $o 'fail' '指令跑完了,但 repo 設定在核准後被改過,沒有查遠端,請回電腦確認'; $ch = $true; continue }; try { Ls-Start $o } catch { $o.ls = [int]$o.ls + 1; $o.lsAt = $n; if ([int]$o.ls -ge 5) { Pq-End $o 'fail' '指令跑完了,但查不到遠端,請回電腦確認' }; $ch = $true } }
    }
  }
  foreach ($sid in @((Pq-St).cards.Keys)) {   # 提醒:第 2、4 小時各一次
    $c = (Pq-St).cards[$sid]; $w = @((Pq-St).orders | Where-Object { $_.sid -ceq $sid -and $_.state -eq 'wait' }); if (-not $w.Count -or -not $c.ts) { continue }
    $age = (Now) - [long]$c.since
    if (-not $off -and [int]$c.rem -lt $REMIND.Count -and $age -ge $REMIND[[int]$c.rem] -and (Ring-Ok)) { while ([int]$c.rem -lt $REMIND.Count -and $age -ge $REMIND[[int]$c.rem]) { $c.rem = [int]$c.rem + 1 }; $d = Push-Dest; [void](Api 'chat.postMessage' @{ channel = $c.ch; thread_ts = $c.ts; text = "$($d.at)⏰ 還有 $($w.Count) 筆推送等你(已 $([int][Math]::Floor($age / 3600)) 小時)" }); $ch = $true }
  }
  $keep = @((Pq-St).orders | Where-Object { $_.state -in 'wait', 'ok' -or ((Now) - [long]$_.doneAt) -lt 2 * 86400 })
  if ($keep.Count -ne (Pq-St).orders.Count) { $script:Pq.orders = New-Object System.Collections.ArrayList; foreach ($k in $keep) { [void]$script:Pq.orders.Add($k) }; foreach ($s in @($script:Pq.cards.Keys)) { if (-not @($keep | Where-Object { $_.sid -ceq $s }).Count) { $script:Pq.cards.Remove($s) } }; $ch = $true }
  foreach ($f in @([IO.Directory]::GetFiles($APDIR, '*.tkt'))) { if ([IO.Path]::GetExtension($f) -eq '.tkt' -and -not @((Pq-St).orders | Where-Object { $_.state -eq 'ok' -and "$APDIR\$($_.tkt).tkt" -ieq $f }).Count) { try { [IO.File]::Delete($f); Audit-Log @{ at = (Now); ev = 'ticket-orphan-deleted'; id = [IO.Path]::GetFileNameWithoutExtension($f); mode = 'live' }; Write-Log 'orphan ticket deleted' } catch {} } }   # 沒有對應單的票一律刪
  if ($ch) { Pq-Save }
}

# ---- 每 2 秒由 listener 叫一次 ----
$script:CardSlow = 0
function Cards-Poll {
  if (Slim-On) { Out-Poll }
  if (-not [IO.Directory]::Exists($APDIR)) { [void][IO.Directory]::CreateDirectory($APDIR) }
  Pq-Intake; Pq-Cards
  if (((Now) - $script:CardSlow) -lt 6) { return }; $script:CardSlow = Now
  Pq-Track; Pq-Cards; Track-Poll
  if (Slim-On) { Decide-Poll; Overview-Poll }
  if (((Now) - [long]$script:FullPrune) -gt 3600) { $script:FullPrune = Now; try { foreach ($f in [IO.Directory]::GetFiles($APDIR, '*.spent')) { if (((Get-Date) - [IO.File]::GetLastWriteTime($f)).TotalDays -gt 2) { [IO.File]::Delete($f) } } } catch {}; foreach ($k in @($script:FcF.Keys)) { if (((Now) - $script:FcF[$k].use) -gt 21600) { $script:FcF.Remove($k) } }; $script:FcSub = @{}; try { foreach ($f in [IO.Directory]::GetFiles($CARDFULL)) { if (((Get-Date) - [IO.File]::GetLastWriteTime($f)).TotalDays -gt 3) { [IO.File]::Delete($f) } } } catch {}; try { foreach ($f in [IO.Directory]::GetFiles($APDIR, '*.end')) { if (((Get-Date) - [IO.File]::GetLastWriteTime($f)).TotalDays -gt 1) { [IO.File]::Delete($f) } } } catch {} }
}
