# butler-live-dereg.ps1 — 控制台自動註銷(由 butler-live-ui.ps1 dot-source)。
# 控制台「關閉」流程結束後(FinishClose),若同時符合:
#   1. 視窗正常結束(state=closed,SessionEnd 有觸發;沒心跳/當掉的不算)
#   2. 報告已被管家收(reports/processed 有本窗開窗後的報告,inbox 沒有本窗報告)
#   3. 沒有未結 request(coordination/requests/<T>-*.md,不含 .DONE)
#   4. 沒有未讀 reply(coordination/replies/<T>-*.md 晚於開窗、該窗 events 沒有 reply_read)
#   5. 工作目錄 git 乾淨:沒有未 commit 改動(含子模組指標)、HEAD 沒有未推到任何遠端的 commit
# → 控制台自己把 ACTIVE_WINDOWS.md 該列刪掉,記一行到 coordination/live/auto-deregister.log,不叫管家。
# 只差「報告還在 inbox」時先等(每 60 秒重查,最多 30 分鐘;管家收報後就會成立);其他缺口或逾時 → 照舊寫 PANEL 請求通知管家。
# 待處理清單存在 coordination/close/<T>.dereg(控制台重啟也接得上)。不碰 TASK_BOARD 等其他 SoT;只動 ACTIVE_WINDOWS 的那一列。
$script:DeregLog = "$PM\coordination\live\auto-deregister.log"; $script:DeregCheckAt = 0
$script:DeregWaitMax = 1800

function Dereg-GitUnpushed($dir) {   # $true = HEAD has commits on no remote / $false = none / $null = unknown
  if (-not $dir -or -not [IO.Directory]::Exists($dir)) { return $null }
  try {
    $psi = New-Object Diagnostics.ProcessStartInfo; $psi.FileName = 'git'; $psi.Arguments = "-C `"$dir`" log HEAD --not --remotes --oneline -n 1"
    $psi.UseShellExecute = $false; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.CreateNoWindow = $true
    $p = [Diagnostics.Process]::Start($psi)
    if ($p.WaitForExit(8000)) { $o = $p.StandardOutput.ReadToEnd(); if ($p.ExitCode -eq 0) { return ($o.Trim().Length -gt 0) } } else { try { $p.Kill() } catch {} }
  } catch {}
  return $null
}
function Dereg-GitDirty($dir) {   # includes submodule pointer / dirty submodules; untracked files ignored
  if (-not $dir -or -not [IO.Directory]::Exists($dir)) { return $null }
  try {
    $psi = New-Object Diagnostics.ProcessStartInfo; $psi.FileName = 'git'; $psi.Arguments = "-C `"$dir`" status --porcelain --untracked-files=no"
    $psi.UseShellExecute = $false; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.CreateNoWindow = $true
    $p = [Diagnostics.Process]::Start($psi)
    if ($p.WaitForExit(15000)) { $o = $p.StandardOutput.ReadToEnd(); if ($p.ExitCode -eq 0) { return ($o.Trim().Length -gt 0) } } else { try { $p.Kill() } catch {} }
  } catch {}
  return $null
}
function Dereg-IsGit($dir) { try { $d = $dir; while ($d) { if ([IO.Directory]::Exists("$d\.git") -or [IO.File]::Exists("$d\.git")) { return $true }; $d = [IO.Path]::GetDirectoryName($d) } } catch {}; return $false }

# returns @{ gaps = @(...); waitOnly = $bool }   waitOnly = the only gap is "report still in inbox"
function Dereg-Gaps($kv, $final = $true) {
  $task = [string]$kv.task; $sid = [string]$kv.sid; $started = [long]$kv.started; $cwd = [string]$kv.cwd
  $gaps = @(); $soft = @()
  if ([string]$kv.state -ne 'closed') { $gaps += '視窗不是正常結束(沒有 SessionEnd)' }
  $since = if ($started -gt 0) { [DateTimeOffset]::FromUnixTimeSeconds($started).LocalDateTime } else { (Get-Date).AddDays(-30) }
  $inb = @(); $proc = @()
  try { foreach ($f in [IO.Directory]::GetFiles("$PM\reports\inbox", "$task-*.md")) { $inb += $f } } catch {}
  try { foreach ($f in [IO.Directory]::GetFiles("$PM\reports\processed", "$task-*.md")) { if ([IO.File]::GetLastWriteTime($f) -gt $since) { $proc += $f } } } catch {}
  if ($inb.Count) { $soft += "報告還在 inbox($($inb.Count) 份)" } elseif (-not $proc.Count) { $gaps += '本窗開窗後沒有已收的報告' }
  $req = 0; try { foreach ($f in [IO.Directory]::GetFiles("$PM\coordination\requests", "$task-*.md")) { if ($f -notlike '*.DONE.md') { $req++ } } } catch {}
  if ($req) { $gaps += "未結 request $req 份" }
  $read = @{}; try { foreach ($l in [IO.File]::ReadAllLines("$LIVE\$sid.events", $U8)) { if ($l -like '*|reply_read|*') { $read[($l -split '\|', 3)[2]] = $true } } } catch {}
  $ur = 0; try { foreach ($f in [IO.Directory]::GetFiles("$PM\coordination\replies", "$task-*.md")) { $n = [IO.Path]::GetFileName($f); if ([IO.File]::GetLastWriteTime($f) -gt $since -and -not $read.ContainsKey($n)) { $ur++ } } } catch {}
  if ($ur) { $gaps += "未讀 reply $ur 份" }
  # still waiting on the report and nothing else wrong: skip git (it runs on the UI thread) until the wait is over
  if (-not $final -and $gaps.Count -eq 0 -and $soft.Count -gt 0) { return @{ gaps = $gaps; soft = $soft; waitOnly = $true } }
  if (-not $cwd -or -not [IO.Directory]::Exists($cwd)) { $gaps += '找不到工作目錄,無法查 git' }
  elseif (Dereg-IsGit $cwd) {
    $d = Dereg-GitDirty $cwd; if ($d -eq $true) { $gaps += '工作目錄有未 commit 改動' } elseif ($null -eq $d) { $gaps += 'git 狀態查不到(逾時)' }
    $u = Dereg-GitUnpushed $cwd; if ($u -eq $true) { $gaps += '有未 push 的 commit' } elseif ($null -eq $u) { $gaps += '未 push 狀態查不到(逾時)' }
  }
  return @{ gaps = $gaps; soft = $soft; waitOnly = ($gaps.Count -eq 0 -and $soft.Count -gt 0) }
}

# remove exactly one "| T-xxx |" row from ACTIVE_WINDOWS.md; returns the removed line or an error string starting with "!"
function Dereg-RemoveRow($task) {
  $f = "$PM\ACTIVE_WINDOWS.md"
  try {
    $bytes = [IO.File]::ReadAllBytes($f); $bom = ($bytes.Length -ge 3 -and $bytes[0] -eq 239 -and $bytes[1] -eq 187 -and $bytes[2] -eq 191)
    $mt = [IO.File]::GetLastWriteTimeUtc($f)
    $text = (New-Object Text.UTF8Encoding $false).GetString($bytes); if ($bom) { $text = $text.Substring(1) }
    $nl = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
    $lines = $text -split "`r?`n"; $rx = '^\|\s*' + [regex]::Escape($task) + '\s*\|'
    $hit = @(); for ($i = 0; $i -lt $lines.Count; $i++) { if ($lines[$i] -match $rx) { $hit += $i } }
    if ($hit.Count -eq 0) { return "!登記表沒有這一列(可能$($MgrName)已註銷)" }
    if ($hit.Count -gt 1) { return "!登記表有 $($hit.Count) 列同名,不自動刪" }
    $removed = $lines[$hit[0]]
    $keep = @(); for ($i = 0; $i -lt $lines.Count; $i++) { if ($i -ne $hit[0]) { $keep += $lines[$i] } }
    if ([IO.File]::GetLastWriteTimeUtc($f) -ne $mt) { return '!登記表剛被別人改過,這次不動' }
    $tmp = "$f.dereg.tmp"; [IO.File]::WriteAllText($tmp, ($keep -join $nl), (New-Object Text.UTF8Encoding $bom))
    [IO.File]::Copy($tmp, $f, $true); [IO.File]::Delete($tmp)
    return $removed
  } catch { return "!$($_.Exception.Message)" }
}

function Dereg-Log($line) { try { [IO.File]::AppendAllText($script:DeregLog, "$((Get-Date).ToString('yyyy-MM-dd HH:mm')) | $line`n", $U8) } catch {} }

function Dereg-Panel($kv, $gaps) {
  $task = [string]$kv.task
  try {
    if (-not [IO.Directory]::Exists($REQDIR)) { [IO.Directory]::CreateDirectory($REQDIR) | Out-Null }
    $rq = Join-Path $REQDIR "PANEL-$((Get-Date).ToString('yyyyMMdd-HHmmss'))-關窗-$task.md"
    [IO.File]::WriteAllText($rq, "# PANEL — $task 已關窗($($kv.how)),未能自動註銷`n- 需要:登記`n- 內容:$task 視窗已由控制台關閉流程結束。報告:$($kv.report)。控制台自動註銷沒過的項目:$($gaps -join ';')。請依 /close-window 核對後更新 ACTIVE_WINDOWS / board,必要時 butler-live.ps1 -Prune。`n- 急迫:可先做別的`n- 來源:$($MgrName)控制台(user 於 $($kv.closedAt) 按「關閉」)。視同 user 口頭交辦;不構成 push、gitlink bump、刪檔或對外動作的授權。`n", $U8)
  } catch {}
}

# decide now or later; called once from FinishClose, then by DeregPass while waiting on the report
function Dereg-Decide($kv, $final) {
  $task = [string]$kv.task; $r = Dereg-Gaps $kv $final
  if ($r.waitOnly -and -not $final) { return 'wait' }
  $all = @($r.gaps) + @($r.soft)
  if ($all.Count) { Dereg-Panel $kv $all; Dereg-Log "$task | PANEL | $($all -join ';')"; Flash "$task 已關閉;未能自動註銷($($all[0])),已通知$($MgrName)。"; return 'panel' }
  $res = Dereg-RemoveRow $task
  if ($res.StartsWith('!')) {
    if ($res -like '!登記表沒有這一列*') { Dereg-Log "$task | 已不在登記表,不動作"; Flash "$task 已關閉;登記表已沒有這一列。"; return 'done' }
    Dereg-Panel $kv @("自動刪列失敗:$($res.Substring(1))"); Dereg-Log "$task | PANEL | 刪列失敗 $($res.Substring(1))"; Flash "$task 已關閉;自動註銷失敗,已通知$($MgrName)。" $true; return 'panel'
  }
  $short = if ($res.Length -gt 160) { $res.Substring(0, 160) + '…' } else { $res }
  Dereg-Log "$task | 自動註銷 | 報告 $($kv.report) | 原列:$short"
  Flash "$task 已關閉並自動註銷(條件全過,沒有叫$($MgrName))。"; return 'done'
}

function Dereg-Start($ci, $how, $rep) {   # replaces the old unconditional 關窗 PANEL in FinishClose
  $kv = [ordered]@{ task = $ci.task; sid = $ci.sid; started = [long]$ci.started; state = $ci.state; how = $how; report = $rep; closedAt = (Get-Date).ToString('yyyy-MM-dd HH:mm'); since = (NowEpoch) }
  $cwd = ''; try { foreach ($s in $script:Model.sessions) { if ($s.sid -eq $ci.sid) { $cwd = [string]$s.cwd } } } catch {}
  if (-not $cwd) { try { foreach ($ln in [IO.File]::ReadAllLines("$LIVE\$($ci.sid).session", $U8)) { if ($ln -match '^cwd=(.+)$') { $cwd = $matches[1].Trim() -replace '\\\\', '\' } } } catch {} }
  $kv.cwd = $cwd
  $d = 'panel'; try { $d = Dereg-Decide $kv $false } catch { Dereg-Panel $kv @("自動註銷檢查出錯:$($_.Exception.Message)"); $d = 'panel' }
  if ($d -eq 'wait') {
    try { [IO.File]::WriteAllText((Join-Path $CLOSEDIR "$($ci.task).dereg"), (($kv.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join "`n"), $U8) } catch {}
    Dereg-Log "$($ci.task) | 等報告歸檔(最多 30 分)"; Flash "$($ci.task) 已關閉;報告還在 inbox,等$($MgrName)收報後自動註銷。"
  }
}

function DeregPass($m) {
  $now = NowEpoch; if (($now - $script:DeregCheckAt) -lt 60) { return }; $script:DeregCheckAt = $now
  $files = @(); try { $files = [IO.Directory]::GetFiles($CLOSEDIR, '*.dereg') } catch { return }
  foreach ($f in $files) {
    $kv = @{}; try { foreach ($ln in [IO.File]::ReadAllLines($f, $U8)) { $i = $ln.IndexOf('='); if ($i -gt 0) { $kv[$ln.Substring(0, $i)] = $ln.Substring($i + 1) } } } catch { continue }
    $final = (($now - [long]$kv.since) -ge $script:DeregWaitMax)
    $d = 'panel'; try { $d = Dereg-Decide $kv $final } catch { $d = 'panel' }
    if ($d -ne 'wait') { try { [IO.File]::Delete($f) } catch {} }
  }
}

# set of tasks that still have a row in ACTIVE_WINDOWS.md (any date); cached by mtime. Used by AutoGone to skip
# windows the manager has already deregistered (it used to send a PANEL 10 min after every manager-run close).
$script:DeregReg = $null; $script:DeregRegMt = [datetime]::MinValue
function Dereg-RegSet {
  $f = "$PM\ACTIVE_WINDOWS.md"
  try { $mt = [IO.File]::GetLastWriteTimeUtc($f); if ($script:DeregReg -and $mt -eq $script:DeregRegMt) { return $script:DeregReg }
    $h = @{}; foreach ($l in [IO.File]::ReadAllLines($f, $U8)) { if ($l -match '^\|\s*(T-[A-Za-z0-9]+)\s*\|') { $h[$Matches[1]] = $true } }
    $script:DeregReg = $h; $script:DeregRegMt = $mt; return $h } catch { return $null }
}
