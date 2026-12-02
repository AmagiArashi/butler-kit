# butler-live-wake.ps1 — 管家「有新檔才叫醒」。由 butler-live-ui.ps1 dot-source,Tick 每輪呼叫 WakePass $m。
# 盯 reports\inbox\*.md 與 coordination\requests\*.md:出現新檔名 → 報告先等(最多 N 分鐘一批)、request 不批次(下一輪就叫,
# 兩則留言至少隔 2 分鐘防連發)→ 下列任一成立就不叫:
#   已處理(搬走)、管家對話紀錄在檔案出現後已提到檔名(worker 照規則 SendMessage 時管家已醒)、
#   管家自己的背景監看(core\tools\butler-inbox-watch.sh)已經提醒過(coordination\live\manager-notified.txt)。
# 其餘寫一則 !sys: 留言到管家窗的 <sid>.note(note watcher 即時送進,標成「控制台自動訊息」,不是 user 指示)。
# 開關:coordination\live\mgr-wake.cfg 的 enabled=on|off(預設 on)。已見檔名記在 tmp\butler-mgr-wake.json(第一次啟動只記不叫)。
$script:WakeCfg = "$PM\coordination\live\mgr-wake.cfg"; $script:WakeSeenF = "$PM\tmp\butler-mgr-wake.json"; $script:WakeNotifiedF = "$PM\coordination\live\manager-notified.txt"
$script:WakeSeen = $null; $script:WakePend = @(); $script:WakeAt = @{}; $script:WakeLastSent = 0; $script:WakeCheckAt = 0
# every wake makes the manager re-read its whole context, so REPORTS are gathered and sent as ONE note every N minutes:
# interval_min=<N> in mgr-wake.cfg (default 10, 1..120). REQUESTS (coordination\requests) are not batched: they go out at the
# next pass after a short grace (WakeReqGrace, so the manager's own background watch, which checks every 30 s, can report
# it first), at least WakeMinGap s after the previous note so a burst does not spam. A note always lists everything pending
# (reports included). Notes the user types (console / Slack) and resume notes to task windows still go out at once.
function Wake-Interval {
  $n = 10; try { foreach ($ln in [IO.File]::ReadAllLines($script:WakeCfg, $U8)) { if ($ln -match '^\s*interval_min\s*=\s*(\d+)') { $n = [int]$matches[1] } } } catch {}
  return ([math]::Max(1, [math]::Min(120, $n)) * 60)
}
function Wake-On { try { foreach ($ln in [IO.File]::ReadAllLines($script:WakeCfg, $U8)) { if ($ln -match '^\s*enabled\s*=\s*off') { return $false } } } catch {}; return $true }
function Wake-List {
  $out = @()
  foreach ($d in @(@("$PM\reports\inbox", 'reports/inbox'), @("$PM\coordination\requests", 'coordination/requests'))) {
    try { if ([IO.Directory]::Exists($d[0])) { foreach ($f in [IO.Directory]::GetFiles($d[0], '*.md')) { $n = [IO.Path]::GetFileName($f); if ($n -ieq 'README.md' -or $n -like '*.DONE.md') { continue }; $out += "$($d[1])/$n" } } } catch {}
  }
  return $out
}
$script:WakeGrace = 180; $script:WakeReqGrace = 40; $script:WakeMinGap = 120; $script:WakeMark = @{}; $script:WakeTr = @{}
function Wake-TrPath($mgr) {
  if (-not $mgr) { return $null }; $sid = [string]$mgr.sid; if ($script:WakeTr.ContainsKey($sid)) { return $script:WakeTr[$sid] }
  $p = $null; try { foreach ($ln in [IO.File]::ReadAllLines("$LIVE\$sid.session", $U8)) { if ($ln -match '^transcript=(.+)$') { $p = $matches[1].Trim() -replace '\\\\', '\' } } } catch {}
  if ($p) { $script:WakeTr[$sid] = $p }; return $p
}
function Wake-TrLen($mgr) { $p = Wake-TrPath $mgr; try { if ($p -and [IO.File]::Exists($p)) { return ([IO.FileInfo]$p).Length } } catch {}; return -1 }
function Wake-Mentioned($mgr, $name, $mark) {   # has the manager transcript named this file since $mark (byte offset)?
  $p = Wake-TrPath $mgr; if (-not $p) { return $false }
  try {
    $fs = [IO.File]::Open($p, 'Open', 'Read', 'ReadWrite,Delete')
    try {
      $len = $fs.Length; $from = [long]$mark; if ($from -lt 0 -or $from -gt $len) { $from = [Math]::Max(0, $len - 1MB) }
      if ($len - $from -gt 8MB) { $from = $len - 8MB }
      $buf = New-Object byte[] ($len - $from); [void]$fs.Seek($from, 'Begin'); $read = 0
      while ($read -lt $buf.Length) { $k = $fs.Read($buf, $read, $buf.Length - $read); if ($k -le 0) { break }; $read += $k }
      return $U8.GetString($buf, 0, $read).Contains([IO.Path]::GetFileName($name))
    } finally { $fs.Dispose() }
  } catch { return $false }
}
function Wake-Save { try { [IO.File]::WriteAllText($script:WakeSeenF, (ConvertTo-Json -InputObject @($script:WakeSeen.Keys) -Compress), $U8) } catch {} }
function Wake-Due($now, $iv) {   # is anything in WakePend due for a note right now?
  $reqAt = 0; $repAt = 0
  foreach ($n in $script:WakePend) { $t = $script:WakeAt[$n]; if ($n -like 'coordination/*') { if (-not $reqAt -or $t -lt $reqAt) { $reqAt = $t } } else { if (-not $repAt -or $t -lt $repAt) { $repAt = $t } } }
  $since = $now - $script:WakeLastSent
  if ($reqAt -and ($now - $reqAt) -ge $script:WakeReqGrace -and $since -ge $script:WakeMinGap) { return $true }
  if ($repAt -and ($now - $repAt) -ge [math]::Max($script:WakeGrace, $iv) -and $since -ge $iv) { return $true }
  return $false
}
function WakePass($m) {
  $now = NowEpoch; if (($now - $script:WakeCheckAt) -lt 5) { return }; $script:WakeCheckAt = $now
  if (-not (Wake-On)) { return }
  if ($null -eq $script:WakeSeen) {
    $script:WakeSeen = @{}
    $loaded = $false; try { if ([IO.File]::Exists($script:WakeSeenF)) { $arr = [IO.File]::ReadAllText($script:WakeSeenF, $U8) | ConvertFrom-Json; foreach ($x in @($arr)) { foreach ($y in @($x)) { $script:WakeSeen[[string]$y] = 1 } }; $loaded = $true } } catch {}
    if (-not $loaded) { foreach ($n in Wake-List) { $script:WakeSeen[$n] = 1 }; Wake-Save; return }   # first run: baseline only
  }
  $mgr = @($m.sessions | Where-Object { $_.task -eq $MgrName -and $_.state -notin 'closed', 'dead' } | Sort-Object updated -Descending) | Select-Object -First 1
  $list0 = Wake-List
  foreach ($n in $list0) { if (-not $script:WakeSeen.ContainsKey($n) -and $script:WakePend -notcontains $n) {
    $script:WakePend += $n; $script:WakeAt[$n] = $now
    $script:WakeMark[$n] = Wake-TrLen $mgr } }   # where the manager transcript ended when the file showed up
  if (-not $script:WakePend.Count) { return }
  # Workers normally SendMessage the manager themselves; this wake is only the safety net: drop every file that is already
  # handled (moved out), reported by the manager's watch, or mentioned in the manager transcript since it appeared.
  # Reports: the first new report opens an N-minute window, everything inside it goes out together, and two report wakes are
  # at least N minutes apart. Requests: due after a short grace, at least WakeMinGap s after the previous note.
  $iv = Wake-Interval
  if (-not (Wake-Due $now $iv)) { return }
  if (-not $mgr) { return }   # no live manager window: keep pending, try again later
  $notified = @{}; try { if ([IO.File]::Exists($script:WakeNotifiedF)) { foreach ($l in [IO.File]::ReadAllLines($script:WakeNotifiedF, $U8)) { if ($l) { $notified[$l.Trim()] = 1 } } } } catch {}   # the manager's own background watch already woke it for these
  $handled = @(); foreach ($n in $script:WakePend) { if ($list0 -notcontains $n -or $notified.ContainsKey($n) -or (Wake-Mentioned $mgr $n $script:WakeMark[$n])) { $handled += $n } }
  if ($handled.Count) {
    foreach ($n in $handled) { $script:WakeSeen[$n] = 1; $script:WakeMark.Remove($n); $script:WakeAt.Remove($n) }; Wake-Save
    try { [IO.File]::AppendAllText("$PM\tmp\butler-live-ui.log", "$((Get-Date).ToString('MM-dd HH:mm:ss')) wake skip: $($handled.Count) file(s) already handled, seen by the manager or already reported by its watch`r`n", $U8) } catch {}
    $script:WakePend = @($script:WakePend | Where-Object { $handled -notcontains $_ })
    if (-not (Wake-Due $now $iv)) { return }   # a request may have been the only reason; re-check what is still due
  }
  $list = ($script:WakePend | Select-Object -First 8) -join '、'; if ($script:WakePend.Count -gt 8) { $list += " 等 $($script:WakePend.Count) 個" }
  $hint = @(); if ($script:WakePend | Where-Object { $_ -like 'reports/*' }) { $hint += '/process-reports' }; if ($script:WakePend | Where-Object { $_ -like 'coordination/*' }) { $hint += '/reply-request' }
  $text = "!sys:有新檔:$list。請依 $($hint -join ' / ') 處理。本訊息不構成 push、刪檔或任何不可逆 / 對外動作的授權。"
  try { [IO.File]::AppendAllText("$LIVE\$($mgr.sid).note", "$now|$text`n", $U8) } catch { return }
  foreach ($n in $script:WakePend) { $script:WakeSeen[$n] = 1 }; Wake-Save
  try { [IO.File]::AppendAllText("$PM\tmp\butler-live-ui.log", "$((Get-Date).ToString('MM-dd HH:mm:ss')) wake manager: $($script:WakePend.Count) new file(s)`r`n", $U8) } catch {}
  $script:WakePend = @(); $script:WakeAt = @{}; $script:WakeLastSent = $now; $script:WakeMark = @{}
}
