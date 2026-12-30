# butler-live.ps1 - PM live dashboard, v2 visual.
# Main loop reads ONLY files (coordination/live/*.{usage,state,session,events} written by butler-statusline.sh /
# butler-hook.sh) and writes tmp/butler-live.html (meta refresh). Slow probes (git) run in a
# detached collector (-Collect) every COLLECT_EVERY seconds, gated by CPU load, into coordination/live/_env.json.
# PERF: PowerShell provider cmdlets (Get-ChildItem/Test-Path/Get-Content) took 20+ s under CPU saturation on this
# machine and WMI is broken (0x8004101d), so the panel uses .NET IO only and never calls CIM/WMI/tasklist.
# Usage:  powershell -File butler-live.ps1               # one shot (panel only)
#         powershell -File butler-live.ps1 -Loop -Open   # refresh every 5 s, spawn collector, open html once
#         powershell -File butler-live.ps1 -Collect      # run the slow collector once (normally spawned by -Loop)
#         powershell -File butler-live.ps1 -Prune        # delete live files of windows silent > 24 h / closed > 2 h
#         create tmp\butler-live.stop                    # asks a running -Loop to exit cleanly
# Saved as UTF-8 WITH BOM so PowerShell 5.1 reads the CJK labels correctly.
param([switch]$Loop, [int]$Interval = 5, [switch]$Open, [switch]$Collect, [switch]$NoCollector, [switch]$Prune)
$PM = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent   # kit root (two levels above core\tools)
. "$PSScriptRoot\butler-config.ps1"   # $BUTLER settings + $MgrName (manager window name)
. "$PSScriptRoot\butler-plugins.ps1"  # plugin registry; the data.ps1 files are loaded at the end of this file
$LIVE = "$PM\coordination\live"
$OUT = "$PM\tmp\butler-live.html"
$STOP = "$PM\tmp\butler-live.stop"
$ENVF = "$LIVE\_env.json"; $LOCK = "$LIVE\_env.lock"
$DEAD_AFTER = 300          # seconds without heartbeat (statusline refreshInterval = 30; idle windows refresh less often)
$COLLECT_EVERY = 600       # seconds between collector runs
$LOCK_STALE = 900          # collector lock considered stale after 15 min
$CPU_GATE = 80             # collector skips git probes when CPU is above this (percent)
$GIT_TIMEOUT_MS = 20000    # kill a single git probe after this
$U8 = New-Object Text.UTF8Encoding($false)
$PALETTE = @('#4bc477', '#6e9bf0', '#a37cf0', '#e0a53a', '#f06ea0', '#3cc4c4', '#f0655a', '#9ccc3c', '#f08c3c', '#5c8cf0')
$projects = @{}; $projectDirs = @{}
# optional git sub-checkouts probed by -Collect (one relative path per line, e.g. libs\shared); none by default
$SUBPROBE = @(); try { if ([IO.File]::Exists("$PM\personal\git-subdirs.txt")) { $SUBPROBE = @([IO.File]::ReadAllLines("$PM\personal\git-subdirs.txt") | ForEach-Object { ($_ -replace '#.*$', '').Trim() } | Where-Object { $_ }) } } catch {}
if ([IO.File]::Exists("$PM\personal\projects.csv")) { foreach ($l in [IO.File]::ReadAllLines("$PM\personal\projects.csv", [Text.Encoding]::UTF8) | Select-Object -Skip 1) { $c = $l -split ','; if ($c.Count -ge 3) { $projects[$c[0]] = $c[1]; $projectDirs[$c[0]] = $c[2] } } }

# shared read + one retry. Hooks / watcher rewrite these files at any moment; an exclusive ReadAllLines threw
# "being used by another process" and the whole Build of that tick was lost (panel looked frozen).
function ReadText($path) {
  foreach ($try in 1..3) {
    try { $fs = [IO.File]::Open($path, [IO.FileMode]::Open, [IO.FileAccess]::Read, ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete)); try { $sr = New-Object IO.StreamReader($fs, [Text.Encoding]::UTF8); return $sr.ReadToEnd() } finally { $fs.Dispose() } }
    catch [IO.FileNotFoundException] { return $null } catch { if ($try -lt 3) { Start-Sleep -Milliseconds 25 } else { return $null } }
  }
}
function ReadLinesShared($path) { $t = ReadText $path; if ($null -eq $t) { return @() }; return @($t -split "`r?`n") }
function ReadKv($path) { $h = @{}; if ([IO.File]::Exists($path)) { foreach ($l in (ReadLinesShared $path)) { $i = $l.IndexOf('='); if ($i -gt 0) { $h[$l.Substring(0, $i)] = $l.Substring($i + 1) } } }; return $h }
function ResetText($epoch) {   # "HH:mm(2.3 小時後)" / "MM-dd HH:mm(1.5 天後)" / ''
  $e = $epoch -as [long]; if (-not $e) { return '' }
  $d = [DateTimeOffset]::FromUnixTimeSeconds($e).LocalDateTime; $h = ($e - (NowEpoch)) / 3600.0
  $when = if ($d.Date -eq (Get-Date).Date) { $d.ToString('HH:mm') } else { $d.ToString('MM-dd HH:mm') }
  $in = if ($h -lt 0) { '已過' } elseif ($h -lt 1) { "$([int][math]::Round($h * 60)) 分後" } elseif ($h -lt 48) { "$([math]::Round($h, 1)) 小時後" } else { "$([math]::Round($h / 24, 1)) 天後" }
  return "$when($in)"
}
function NowEpoch { return [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() }
function Epoch($dt) { return [DateTimeOffset]::new($dt.ToUniversalTime()).ToUnixTimeSeconds() }
function Age($epoch) { if (-not $epoch) { return '' }; $s = [int]((NowEpoch) - [long]$epoch); if ($s -lt 0) { $s = 0 }; if ($s -lt 60) { return "$s 秒" } elseif ($s -lt 3600) { return "$([int][math]::Floor($s/60)) 分" } else { return "$([math]::Round($s/3600,1)) 時" } }
function Esc($s) { return [System.Net.WebUtility]::HtmlEncode([string]$s) }
function Clock($epoch) { if (-not $epoch) { return '' }; return [DateTimeOffset]::FromUnixTimeSeconds([long]$epoch).LocalDateTime.ToString('HH:mm') }
function WriteAtomic($path, $text) { [IO.File]::WriteAllText($path, $text, $U8) }
function Files($dir, $pattern) { if ([IO.Directory]::Exists($dir)) { return @([IO.Directory]::GetFiles($dir, $pattern)) }; return @() }
# launch record written by butler-launch.ps1 (coordination\live\launch\<task>.json), cached by file time; $null when there is none
$script:LaunchCache = @{}
function LaunchInfo($task) {
  if (-not $task -or $task -notmatch '^T-') { return $null }
  $f = "$LIVE\launch\$task.json"; if (-not [IO.File]::Exists($f)) { return $null }
  try { $m = [IO.File]::GetLastWriteTimeUtc($f).Ticks; $c0 = $script:LaunchCache[$task]; if ($c0 -and $c0.m -eq $m) { return $c0.v }
    $v = (ReadText $f) | ConvertFrom-Json; $script:LaunchCache[$task] = @{ m = $m; v = $v }; return $v } catch { return $null }
}
function ProjectColor($g) { if (-not $g) { return '#7c8290' }; if ($g -eq 'PM') { return '#e8903f' }; $h = 0; foreach ($ch in $g.ToCharArray()) { $h = ($h * 31 + [int]$ch) % 1000003 }; return $PALETTE[$h % $PALETTE.Count] }
function ProcCount($n) { try { return [Diagnostics.Process]::GetProcessesByName($n).Count } catch { return 0 } }

# 提醒批次 (A2): seen-tracking for the red "unread" dot ----------------
# tmp\butler-live-seen.txt: <sid>=<epoch> written by MarkSeen when the user presses 切過去 / docks that window.
$SEENF = "$PM\tmp\butler-live-seen.txt"
function ReadSeen { $h = @{}; if ([IO.File]::Exists($SEENF)) { foreach ($l in (ReadLinesShared $SEENF)) { $i = $l.IndexOf('='); if ($i -gt 0) { $h[$l.Substring(0, $i)] = ($l.Substring($i + 1) -as [long]) } } }; return $h }
function MarkSeen($sid) { if (-not $sid) { return }; $h = ReadSeen; $h[$sid] = (NowEpoch); $sb = New-Object Text.StringBuilder; foreach ($k in $h.Keys) { [void]$sb.Append("$k=$($h[$k])`n") }; try { [IO.File]::WriteAllText($SEENF, $sb.ToString(), $U8) } catch {} }
function LatestMtime($dir, $pattern) { $m = 0; foreach ($fp in Files $dir $pattern) { $t = Epoch ([IO.File]::GetLastWriteTime($fp)); if ($t -gt $m) { $m = $t } }; return $m }

# a request refused for a usage / spend limit ends the turn with a
# synthetic assistant entry carrying "apiError" in the transcript. No Stop hook fires, so hooks keep saying busy. Read the transcript
# tail (cached by size+mtime): limit-stopped = the newest user/assistant entry is such an error. Any later prompt clears it by itself.
# (audit #2, #12): one parser for every reset text. Seen in real transcripts: "at 7:30pm", "at 11am", "resets 6am",
# "resets Dec 3, 6am", "resets Nov 26, 12am". A bare time already passed by < 10 min (local clock a little ahead) is "now", not tomorrow.
# Returns local epoch, 0 = not understood.
function ParseResetAt($txt, $base) {
  try {
    if (-not $base) { $base = NowEpoch }
    $b = [DateTimeOffset]::FromUnixTimeSeconds([long]$base).ToLocalTime().DateTime
    $mo = '(?<mon>Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)[a-z]*\.?\s+(?<day>\d{1,2}),?\s+'
    $m = [regex]::Match([string]$txt, "(?i)(?:at|resets?)\s+(?:$mo)?(?:at\s+)?(?<h>\d{1,2})(?::(?<mi>\d{2}))?\s*(?<ap>am|pm)")
    if (-not $m.Success) { return 0 }
    $h = [int]$m.Groups['h'].Value % 12; if ($m.Groups['ap'].Value -ieq 'pm') { $h += 12 }
    $mi = $(if ($m.Groups['mi'].Success) { [int]$m.Groups['mi'].Value } else { 0 })
    if ($m.Groups['mon'].Success) {
      $mn = [array]::IndexOf(@('jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec'), $m.Groups['mon'].Value.Substring(0, 3).ToLower()) + 1
      $d = [datetime]::new($b.Year, $mn, [int]$m.Groups['day'].Value, $h, $mi, 0)
      if ($d -lt $b.AddDays(-2)) { $d = $d.AddYears(1) }   # "Jan 2" read on Dec 30
    } else {
      $d = $b.Date.AddHours($h).AddMinutes($mi)
      if ($d -le $b -and ($b - $d).TotalMinutes -gt 10) { $d = $d.AddDays(1) }
    }
    return [DateTimeOffset]::new($d).ToUnixTimeSeconds()
  } catch { return 0 }
}
function TranscriptLimit($tp) {
  try {
    if (-not $script:tlCache) { $script:tlCache = @{} }
    $fi = New-Object IO.FileInfo($tp); if (-not $fi.Exists) { return $null }
    $sig = "$($fi.Length)|$($fi.LastWriteTimeUtc.Ticks)"; $c = $script:tlCache[$tp]; if ($c -and $c.sig -eq $sig) { return $c.val }
    $val = $null; $buf = $null; $r = 0
    $fs = New-Object IO.FileStream($tp, [IO.FileMode]::Open, [IO.FileAccess]::Read, ([IO.FileShare]'ReadWrite, Delete'))
    try { $n = [int][math]::Min([long]131072, $fs.Length); [void]$fs.Seek(-$n, [IO.SeekOrigin]::End); $buf = New-Object byte[] $n; while ($r -lt $n) { $k = $fs.Read($buf, $r, $n - $r); if ($k -le 0) { break }; $r += $k } } finally { $fs.Close() }
    $lines = [Text.Encoding]::UTF8.GetString($buf, 0, $r).Split("`n")
    # (audit #4): Claude Code continues a window by itself at the reset ("Usage limit reset · Continuing automatically",
    # 13 times in real transcripts) unless the login changed ("Automatic continue stopped"). armed = that self-continue is still on;
    # LimitWatch then leaves the window to Claude Code at the reset instead of sending a second "carry on" note.
    $acStopped = $false; $resumed = $false
    for ($i = $lines.Length - 1; $i -ge 1; $i--) {   # index 0 may be a cut line
      $l = $lines[$i]; if ($l.Length -lt 20) { continue }
      # (windows stopped this way got no resume note): Claude Code 2.1.33x ends the turn normally and then writes
      # a system line "Usage limit reached · set to continue automatically at 7:30pm" (no apiError entry at all). Switching the login
      # cancels that ("Automatic continue stopped · your login changed or ended"), so the window waits for a prompt. The time of the
      # "Usage limit reached" line is the refusal time (the later "stopped" line is not: it comes after the switch).
      if ($l.Contains('"subtype":"informational"')) {
        if ($l -match '"content":"(Usage limit reached[^"]{0,120})"') {
          $txt = $Matches[1]; $at = 0; if ($l -match '"timestamp":"([^"]+)"') { try { $at = [DateTimeOffset]::Parse($Matches[1], [Globalization.CultureInfo]::InvariantCulture).ToUnixTimeSeconds() } catch {} }
          $rs = ParseResetAt $txt $at
          # the request that hit the limit went out on the login in place when it STARTED (a long answer can finish after a switch):
          # use the main-thread api-request just before this line, so LimitWatch blames the right account
          $req = 0
          for ($j = $i - 1; $j -ge 1 -and $j -ge $i - 200; $j--) {
            $lj = $lines[$j]
            if ($lj.Contains('"type":"api-request"') -and $lj.Contains('"querySource":"repl_main_thread"') -and $lj -match '"timestamp":"([^"]+)"') { try { $req = [DateTimeOffset]::Parse($Matches[1], [Globalization.CultureInfo]::InvariantCulture).ToUnixTimeSeconds() } catch {}; break }
            if ($lj.Contains('"type":"user"') -and -not $lj.Contains('"tool_result"')) { break }   # a new prompt: no request found for this turn
          }
          $val = @{ at = $(if ($req -gt 0 -and $req -le $at) { $req } else { $at }); seenAt = $at; err = 'usage_limit_reached'; text = $txt; resets = $rs; armed = (-not $acStopped) }
          break
        }
        if ($l -match '"content":"Automatic continue stopped') { $acStopped = $true }
        elseif ($l -match '"content":"Usage limit reset') { $resumed = $true; break }   # Claude Code already carried on by itself
        continue   # other notices never end the search
      }
      # (windows once got no resume note this way): right after the main thread's own refusal, the failure notices of its
      # subagents are dequeued as plain-string user lines "<task-notification>…". They are not a new prompt; stopping the scan there
      # hid the main refusal behind them, the window was taken for "only subagents refused" and waited for a stop that never came.
      if ($l.Contains('"role":"user","content":"<task-notification>')) { continue }
      $isA = $l.Contains('"type":"assistant"'); if (-not $isA -and -not $l.Contains('"type":"user"')) { continue }
      if ($isA -and $l -match '"apiError":"([^"]*)"') {
        $err = $Matches[1]; $txt = ''; if ($l -match '"text":"([^"]{0,160})') { $txt = $Matches[1] }
        # "You're out of usage credits. Run /usage-credits to keep using Fable 5.2 or /model to switch models"
        # (apiError model_requires_usage_credits, 429, no reset time) = this login may not use that MODEL at all (the paid personal
        # account without bought credits). Other models on it work, so it is not a usage limit: never block / switch on it.
        # LoadSessions shows it as "needs you"; LimitWatch only wakes the window once the shared login has moved to another account.
        if ($err -eq 'model_requires_usage_credits' -or $txt -match 'requires usage credits|to keep using .{1,40} or /model') {
          $at = 0; if ($l -match '"timestamp":"([^"]+)"') { try { $at = [DateTimeOffset]::Parse($Matches[1], [Globalization.CultureInfo]::InvariantCulture).ToUnixTimeSeconds() } catch {} }
          $mn = ''; if ($txt -match 'keep using (.{1,40}?) or /model') { $mn = $Matches[1] } elseif ($txt -match '^(.{1,40}?) requires usage credits') { $mn = $Matches[1] }
          $val = @{ at = $at; err = $err; text = $txt; resets = 0; model = $true; modelName = $mn }
        }
        elseif ($err -match 'limit|billing|credit|quota' -or $txt -match 'limit') {
          $at = 0; if ($l -match '"timestamp":"([^"]+)"') { try { $at = [DateTimeOffset]::Parse($Matches[1], [Globalization.CultureInfo]::InvariantCulture).ToUnixTimeSeconds() } catch {} }
          $rs = 0; if ($l -match '"resetsAt":(\d+)') { $rs = [long]$Matches[1] }
          $val = @{ at = $at; err = $err; text = $txt; resets = $rs }
        }
      }
      break
    }
    # (a window once sat 8 h this way): only its background SUBAGENTS were refused (on the old login, 1 s before the auto switch);
    # the main thread read "resets 6am" in their failure notices and stopped to wait. The refusal is only visible as a queue-operation
    # "enqueue" line carrying the task-notification ("hit your 5-hour limit ... error type rate_limit"). Counts as a limit stop until the
    # window gets a new prompt (typed by the user or a console note: a "type":"user" line with plain-string content).
    if (-not $val -and -not $resumed) {
      for ($i = $lines.Length - 1; $i -ge 1; $i--) {
        $l = $lines[$i]; if ($l.Length -lt 20) { continue }
        # 12-02 review #6: when the main thread already sat idle, the failure notice is dequeued at once and written as a plain-string
        # user line starting with <task-notification>. That is the refusal itself, not a new prompt.
        $isNotice = $l.Contains('"role":"user","content":"<task-notification>')
        if ($l.Contains('"type":"user"') -and $l -match '"role":"user","content":"' -and -not $isNotice) { break }   # a real new prompt
        # 12-02 review #7: only a FAILED subagent notice counts (a summary quoting limit text, e.g. while discussing this code, does not)
        if ((($l.Contains('"type":"queue-operation"') -and $l.Contains('"operation":"enqueue"')) -or $isNotice) -and $l.Contains('<status>failed') -and $l.Contains('rate_limit') -and $l -match "hit your ([^`"\\]{0,60}?)limit([^`"\\]{0,60})") {
          $txt = "hit your $($Matches[1])limit$($Matches[2])"; $at = 0; if ($l -match '"timestamp":"([^"]+)"') { try { $at = [DateTimeOffset]::Parse($Matches[1], [Globalization.CultureInfo]::InvariantCulture).ToUnixTimeSeconds() } catch {} }
          if (-not $at -or ((NowEpoch) - $at) -gt 8 * 86400) { break }   # how long it stays relevant is decided in LoadSessions (6 h, or until its reset)
          $rs = ParseResetAt $txt $at
          $val = @{ at = $at; seenAt = $at; err = 'subagent_rate_limit'; text = "子代理被拒:$txt"; resets = $rs; sub = $true }
          break
        }
      }
    }
    $script:tlCache[$tp] = @{ sig = $sig; val = $val }; return $val
  } catch { return $null }
}
# Console note stuck in a window's queue. butler-note-watcher logs note_pushed as soon as the pipe write succeeds, but Claude Code
# only puts the note in its command queue (transcript: queue-operation enqueue); seen sitting there from 40 min to 12 h, mostly
# after a turn ended by a usage-limit error. Delivered = a later dequeue / remove after the note's enqueue in the transcript
# (a `prompt` hook event is not enough: Claude Code has been seen to put a prompted note back in the queue).
# Returns $null, or @{ at = note_pushed epoch; text = first words } when the newest note has sat in the queue >= 90 s while the
# transcript is silent (a busy window drains its queue when the turn ends; that is not stuck).
function NoteStuckOf($sid, $events, $trPath, $now) {
  $push = 0; $ptext = ''
  foreach ($l in $events) { if ($l -like '*|note_pushed|*' -and $l -notlike '*|note_pushed|raw|*') { $p = $l -split '\|', 4; $push = [long]$p[0]; $ptext = $(if ($p.Count -ge 4) { $p[3] } else { '' }) } }
  if (-not $push -or ($now - $push) -lt 90 -or -not $trPath) { return $null }
  try {
    if (-not [IO.File]::Exists($trPath)) { return $null }
    $fi = [IO.FileInfo]::new($trPath); $tm = Epoch $fi.LastWriteTime
    if (($now - $tm) -lt 90) { return $null }
    if (-not $script:nsCache) { $script:nsCache = @{} }
    $sig = "$push|$($fi.Length)"; $c = $script:nsCache[$sid]; if ($c -and $c.sig -eq $sig) { return $c.val }
    # last 512 KB is plenty: the enqueue is written the moment the note arrives and the transcript has been silent since
    $fs = [IO.FileStream]::new($trPath, 'Open', 'Read', 'ReadWrite,Delete')
    try { $n = [math]::Min($fs.Length, 524288); [void]$fs.Seek(-$n, 'End'); $buf = New-Object byte[] $n; $r = 0; while ($r -lt $n) { $k = $fs.Read($buf, $r, $n - $r); if ($k -le 0) { break }; $r += $k } } finally { $fs.Dispose() }
    $lines = [Text.Encoding]::UTF8.GetString($buf, 0, $r) -split "`n"
    # the watcher wraps every push in one of three labels (butler-note-watcher.cs): user note / console auto message / relayed
    $enq = -1; for ($i = $lines.Count - 1; $i -ge 0; $i--) { $ln = $lines[$i]; if ($ln -like '*"operation":"enqueue"*' -and ($ln -like '*`[PM 控制台留言*' -or $ln -like '*`[控制台自動訊息*' -or $ln -like '*`[控制台轉送*')) { $enq = $i; break } }
    $val = $null
    if ($enq -ge 0) {
      $taken = $false; for ($i = $enq + 1; $i -lt $lines.Count; $i++) { if ($lines[$i] -like '*"operation":"dequeue"*' -or $lines[$i] -like '*"operation":"remove"*') { $taken = $true; break } }
      if (-not $taken) { $val = @{ at = $push; text = $ptext } }
    }
    $script:nsCache[$sid] = @{ sig = $sig; val = $val }; return $val
  } catch { return $null }
}
# Which session is the manager: every session in the kit folder without a task id is task=<manager name>, so "the newest one" can be
#   a test window. The manager's own pipe wins: a line of coordination\manager-peer.txt holding "cc-msg-<hex>" (the manager writes
#   "pipe=<its sock>" there at /boot) is matched against each session's sock. No such line, or no live session on it -> newest one.
function ManagerSession($sessions) {
  $cand = @($sessions | Where-Object { $_.task -eq $MgrName }); if (-not $cand.Count) { return $null }
  try { $pf = "$PM\coordination\manager-peer.txt"
    if ([IO.File]::Exists($pf)) { foreach ($ln in (ReadText $pf) -split "\r?\n") { if ($ln -match '(cc-msg-[0-9a-fA-F]+)') { $pipe = $Matches[1]
      $hit = @($cand | Where-Object { [string]$_.sock -like "*$pipe" -and $_.state -notin 'closed', 'dead' }) | Select-Object -First 1; if ($hit) { return $hit } } } } } catch {}
  return (@($cand | Sort-Object updated -Descending) | Select-Object -First 1)
}
function LoadSessions {
  $now = NowEpoch; $list = @(); $script:pipeSet = $null   # pipe listing is rebuilt once per LoadSessions
  $seen = ReadSeen
  $script:procStarts = @(); try { foreach ($pp in [Diagnostics.Process]::GetProcessesByName('claude')) { $script:procStarts += (Epoch $pp.StartTime) } } catch {}
  # hooks are bash, and on this machine one hook run blows the 10 s
  # timeout whenever a heavy app saturates the CPU (5 manual UserPromptSubmit runs took > 120 s at 90 % CPU), so prompt / Stop
  # events are simply lost. Hook-independent truth: CPU burned by the claude process TREE (claude + its tool / MCP
  # children) between two ticks. Idle window ~5 ms/s, thinking / streaming / running tools 40..300 ms/s.
  $script:procInfo = @{}   # claude pid -> @{ started; rate } (rate = ms of CPU per wall second over the last tick, -1 = no sample yet)
  try {
    $claude = @{}; foreach ($pp in [Diagnostics.Process]::GetProcessesByName('claude')) { $claude[[int]$pp.Id] = $pp }
    # the parent map (CIM, ~0.9 s at high load) is refreshed every 15 s; CPU totals are sampled every tick with the cached map
    if (-not $script:ownerAt -or ($now - $script:ownerAt) -ge 15 -or -not $script:owner) {
      $cim = @{}; foreach ($w in (Get-CimInstance Win32_Process -Property ProcessId, ParentProcessId)) { $cim[[int]$w.ProcessId] = [int]$w.ParentProcessId }
      $script:owner = @{}
      foreach ($pid0 in @($cim.Keys)) { $p = $pid0; $hops = 0; while ($p -and $hops -lt 8) { if ($claude.ContainsKey($p)) { $script:owner[$pid0] = $p; break }; if (-not $cim.ContainsKey($p)) { break }; $p = $cim[$p]; $hops++ } }
      $script:ownerAt = $now
    }
    $owner = $script:owner
    $tot = @{}; foreach ($k in $claude.Keys) { $tot[$k] = 0.0 }
    foreach ($pr in [Diagnostics.Process]::GetProcesses()) { if ($owner.ContainsKey([int]$pr.Id)) { try { $tot[$owner[[int]$pr.Id]] += $pr.TotalProcessorTime.TotalMilliseconds } catch {} } }
    if (-not $script:cpuPrev) { $script:cpuPrev = @{} }
    foreach ($k in $claude.Keys) {
      $rate = -1; if ($script:cpuPrev.ContainsKey($k)) { $pv = $script:cpuPrev[$k]; $dt = $now - $pv.at; if ($dt -ge 2) { $rate = ($tot[$k] - $pv.ms) / $dt } }
      $script:cpuPrev[$k] = @{ ms = $tot[$k]; at = $now }
      $script:procInfo[$k] = @{ started = (Epoch $claude[$k].StartTime); rate = $rate }
    }
  } catch {}
  if (-not $script:actMem) { $script:actMem = @{} }   # sid -> @{ last = last active sample; first = start of this active run; quietSince }
  # Claude Code's own per-process status (~/.claude/sessions/<pid>.json; the .key files are never read) keyed by sessionId
  $script:ccStatus = @{}
  # windows on a protected account run from ~\.claude-special\<name>\ and write their status file there, not in ~\.claude\sessions.
  # Without it the panel fell back to transcript-mtime / CPU guesses and showed as 執行中 while it waited for the user.
  $ccDirs = @($BUTLER.claude_sessions); try { $spRoot = $BUTLER.special_root; if ([IO.Directory]::Exists($spRoot)) { foreach ($d in [IO.Directory]::GetDirectories($spRoot)) { $ccDirs += (Join-Path $d 'sessions') } } } catch {}
  foreach ($sd in $ccDirs) {
  try { if ([IO.Directory]::Exists($sd)) { foreach ($jf in [IO.Directory]::GetFiles($sd, '*.json')) { try { $j = (ReadText $jf) | ConvertFrom-Json; if ($j.sessionId) { $script:ccStatus[[string]$j.sessionId] = @{ status = [string]$j.status; waitingFor = [string]$j.waitingFor; at = [long]([double]$j.statusUpdatedAt / 1000); pid = $j.pid; former = [string](@(@($j.formerNames) | Where-Object { $_ -and [string]$_.name -match '^T-[A-Za-z0-9]+$' } | Sort-Object { [double]$_.until }) | Select-Object -Last 1).name } } } catch {} } } } catch {}
  }
  # a window resumed with --resume <sid> --name T-xxx may come up as a
  #   fork that Claude Code renames "Branched session (Branch)"; the statusline then writes task=<that name>, the card lost its T id,
  #   docking searched for that name (the terminal title still says T-xxx) and the old session looked unsuperseded.
  #   A session whose name is not a T id inherits one from (1) Claude Code's own record: the newest T-xxx in formerNames,
  #   (2) the ACTIVE_WINDOWS row whose 📮 address holds this session's pipe (cc-msg-<hex>).
  $awPipe = @{}; try { if ([IO.File]::Exists("$PM\ACTIVE_WINDOWS.md")) { foreach ($l in [IO.File]::ReadAllLines("$PM\ACTIVE_WINDOWS.md", [Text.Encoding]::UTF8)) { if ($l -match '^\|\s*(T-[A-Za-z0-9]+)\s*\|') { $tk0 = $Matches[1]; foreach ($pm0 in [regex]::Matches($l, 'cc-msg-([0-9a-fA-F]+)')) { $awPipe[$pm0.Groups[1].Value.ToLower()] = $tk0 } } } } } catch {}
  # resumed and forked more than once, no session record, its 📮 address never written back: (3) the launch record's "resume" session id -> that session's .session (SessionStart source=resume rewrites it with
  #   the NEW process's pipe) -> every session on that pipe is this task. Only when the .session was written after the launch.
  $lrPipe = @{}; try { foreach ($lf in Files "$LIVE\launch" 'T-*.json') { $tk1 = [IO.Path]::GetFileNameWithoutExtension($lf); $li1 = LaunchInfo $tk1
      if (-not $li1 -or -not $li1.resume -or [string]$li1.resume -notmatch '^[0-9a-f-]{36}$') { continue }
      $sf1 = "$LIVE\$([string]$li1.resume).session"; if (-not [IO.File]::Exists($sf1)) { continue }
      if (([DateTimeOffset][IO.File]::GetLastWriteTimeUtc($sf1)).ToUnixTimeSeconds() -lt ([long]$li1.at - 60)) { continue }
      $se1 = ReadKv $sf1; if ([string]$se1.sock -match 'cc-msg-([0-9a-fA-F]+)') { $lrPipe[$Matches[1].ToLower()] = $tk1 } } } catch {}
  foreach ($fp in Files $LIVE '*.usage') {
    $sid = [IO.Path]::GetFileNameWithoutExtension($fp)
    $u = ReadKv $fp; $st = ReadKv "$LIVE\$sid.state"; $se = ReadKv "$LIVE\$sid.session"
    $inhWhy = ''
    if ([string]$u.task -notmatch '^T-') {
      $inh = ''; $c0 = $null; if ($script:ccStatus) { $c0 = $script:ccStatus[$sid] }
      if ($c0 -and $c0.former) { $inh = $c0.former; $inhWhy = "名稱「$($u.task)」不是 T 號,Claude 紀錄的舊名 $inh → 沿用" }
      elseif ($se.sock -and ([string]$se.sock -match 'cc-msg-([0-9a-fA-F]+)') -and $awPipe.ContainsKey($Matches[1].ToLower())) { $inh = $awPipe[$Matches[1].ToLower()]; $inhWhy = "名稱「$($u.task)」不是 T 號,ACTIVE_WINDOWS 的 pipe 對到 $inh → 沿用" }
      elseif ($se.sock -and ([string]$se.sock -match 'cc-msg-([0-9a-fA-F]+)') -and $lrPipe.ContainsKey($Matches[1].ToLower())) { $inh = $lrPipe[$Matches[1].ToLower()]; $inhWhy = "名稱「$($u.task)」不是 T 號,$inh 開窗紀錄接回的對話用同一條 pipe → 沿用" }
      if ($inh) { $u.task = $inh }
    }
    $events = @(); if ([IO.File]::Exists("$LIVE\$sid.events")) { $events = @(ReadLinesShared "$LIVE\$sid.events" | Where-Object { $_ }) }
    $upd = $u.updated_at -as [long]; $age = $now - $upd
    $state = $st.state; if (-not $state) { $state = 'unknown' }
    $stateAt = $st.state_at -as [long]; if (-not $stateAt) { $stateAt = $upd }
    $notifT = $st.notif_type
    $why = @("hook $(Clock $stateAt) 寫 $state$(if ($notifT) { "($notifT)" })")   # 判斷依據: one line per re-classification, shown in the card tooltip
    if ($inhWhy) { $why += $inhWhy }
    # follow-up: a window resumed by a cross-session message never passes UserPromptSubmit, so hooks can leave
    # state=waiting/idle while it works. The transcript grows with every turn: modified well after state_at => busy.
    # when Claude Code's own status file exists for a LIVE process, it is the authority; the two guesses
    # below (transcript mtime, process-tree CPU => busy) are then skipped. They flipped waiting windows to busy whenever a
    # background subagent / Monitor / MCP child burned CPU or the transcript got a post-turn write. Windows without the
    # status file keep the old fallbacks. CPU-silence => idle (lost Stop hook) stays for everyone.
    $cc = $null; if ($script:ccStatus) { $cc = $script:ccStatus[$sid] }
    $ccLive = $false; try { $ccLive = [bool]($cc -and $cc.status -and $cc.pid -and $script:procInfo.ContainsKey([int]$cc.pid)) } catch {}
    if (-not $ccLive -and ($state -eq 'waiting' -or $state -eq 'idle') -and $se.transcript) {
      try { $tp = $se.transcript -replace '\\\\', '\'; if ([IO.File]::Exists($tp)) { $tm = Epoch ([IO.File]::GetLastWriteTime($tp)); if ($tm -gt ($stateAt + 10)) { $state = 'busy'; $notifT = ''; $stateAt = $tm; $why += "對話紀錄 $(Clock $tm) 還在增加 → 執行中" } } } catch {}
    }
    # Claude Code 自己寫 ~/.claude/sessions/<pid>.json
    # (status / waitingFor / statusUpdatedAt),不經 hook。有這個檔且比 hook 的 state_at 新,就以它為準。只有部分版本/視窗會寫,沒有就照舊。
    $cc = $null; if ($script:ccStatus) { $cc = $script:ccStatus[$sid] }
    if ($cc -and $cc.at -ge ($stateAt - 2)) {
      $why += "Claude 狀態檔 $(Clock $cc.at) = $($cc.status)$(if ($cc.waitingFor) { "($($cc.waitingFor))" })"
      switch -Regex ([string]$cc.status) {
        # 'shell' is NOT busy: Claude Code 2.1.33x writes (idle && a background shell task alive) ? 'shell' : status,
        # i.e. the window waits for the user while a Monitor / run_in_background command keeps running.
        '^(working|busy|running|tool)'       { $state = 'busy'; $notifT = ''; $stateAt = $cc.at }
        '^(idle|shell)'                       { if ($state -ne 'waiting' -or $cc.at -gt $stateAt) { $state = 'idle'; $notifT = ''; $stateAt = $cc.at } }
        '^(waiting|requires_action)'          { $state = 'waiting'; $stateAt = $cc.at; if ([string]$cc.waitingFor -match 'permission') { $notifT = 'permission_prompt' } elseif (-not $notifT) { $notifT = 'idle_prompt' } }
      }
    }
    $startedAt = ($se.started_at -as [long]); $procAlive = $false
    if ($startedAt -and $script:procStarts) { foreach ($ps in $script:procStarts) { if ([math]::Abs($ps - $startedAt) -le 120) { $procAlive = $true; break } } }
    # process-tree activity override (see top of LoadSessions). pid = Claude Code's own sessions json when present,
    # else the claude process whose start time is nearest to started_at (two windows opened the same minute may share).
    $actSrc = ''
    try {
      $ppid = 0; if ($cc -and $cc.pid) { $ppid = [int]$cc.pid }
      elseif ($startedAt -and $script:procInfo.Count) { $best = 999999; foreach ($k in $script:procInfo.Keys) { $d = [math]::Abs($script:procInfo[$k].started - $startedAt); if ($d -le 120 -and $d -lt $best) { $best = $d; $ppid = $k } } }
      if ($ppid -and $script:procInfo.ContainsKey($ppid)) {
        $rate = $script:procInfo[$ppid].rate
        $am = $script:actMem[$sid]; if (-not $am) { $am = @{ last = 0; first = 0; quietSince = 0 }; $script:actMem[$sid] = $am }
        if ($rate -ge 40) { if (($now - $am.last) -gt 45) { $am.first = $now }; $am.last = $now; $am.quietSince = 0 }
        elseif ($rate -ge 0 -and $rate -lt 15) { if (-not $am.quietSince) { $am.quietSince = $now } }   # idle band is 0..11 ms/s (a cut at 5 never let the clock run); 15..40 = unclear, clock untouched
        if (-not $ccLive -and $state -in 'waiting', 'idle' -and $am.last -and ($now - $am.last) -le 45 -and $am.last -gt $stateAt) { $state = 'busy'; $notifT = ''; $stateAt = $am.first; $actSrc = 'cpu'; $why += "程序 CPU 45 秒內有動 → 執行中" }
        elseif ($state -eq 'busy' -and $am.quietSince -and ($now - $am.quietSince) -ge 300 -and $am.quietSince -gt $stateAt) { $state = 'idle'; $notifT = ''; $stateAt = $am.quietSince; $actSrc = 'cpu'; $why += "程序 CPU 從 $(Clock $am.quietSince) 安靜滿 5 分 → 閒置(Stop hook 遺失)" }   # hook said busy but the whole tree has been silent 5 min: the Stop hook was lost
      }
    } catch {}
    # pipe-based liveness. sock= comes from .session (hook) or the live .watcher file; the pipe vanishes the moment
    # the claude process ends, even when the tab was closed without SessionEnd. Start-time matching stays as the fallback
    # (it cannot tell two windows opened the same minute apart: vs ).
    # prefer the live .watcher sock (rewritten every 10 s by the current process). A session resumed with
    # `claude --resume` keeps its sid, so .session still holds the pre-crash pipe name => window wrongly judged dead.
    $sock = ''; $wk = ReadKv "$LIVE\$sid.watcher"; if ($wk.sock -and $wk.beat -and ($now - ($wk.beat -as [long])) -le 120) { $sock = [string]$wk.sock }
    if (-not $sock) { $sock = [string]$se.sock; if (-not $sock -and $wk.sock) { $sock = [string]$wk.sock } }
    if ($sock) {
      $pn = $sock.Substring($sock.LastIndexOf('\') + 1); if ($sock -match 'LOCAL\\') { $pn = 'LOCAL\' + $pn }
      if ($null -eq $script:pipeSet) { $script:pipeSet = @{}; try { foreach ($pp in [IO.Directory]::GetFiles('\\.\pipe\')) { $script:pipeSet[$pp.Substring(9)] = $true } } catch { $script:pipeSet = $null } }
      if ($script:pipeSet -and -not $script:pipeSet.ContainsKey($pn) -and $state -ne 'closed') { $state = 'dead'; $procAlive = $false; $why += '視窗的通訊管道已消失 → 沒心跳' }
      elseif ($script:pipeSet -and $script:pipeSet.ContainsKey($pn)) { $procAlive = $true }
    }
    if ($state -ne 'closed' -and $state -ne 'dead' -and $age -gt $DEAD_AFTER -and -not $procAlive) { $state = 'dead'; $why += "心跳 $(Clock $upd) 後超過 $DEAD_AFTER 秒且找不到程序 → 沒心跳" }
    if ($state -eq 'closed' -and ($now - $stateAt) -gt 7200) { continue }
    if ($state -eq 'dead' -and $age -gt 3 * 86400) { continue }
    $lim = $null
    if ($state -ne 'closed' -and $state -ne 'dead' -and $se.transcript) { $lim = TranscriptLimit ($se.transcript -replace '\\\\', '\')
      # a stop older than 6 h is still kept while its reset is ahead (or passed < 1 h ago): with every account full the wait can
      # exceed 6 h, and a window dropped from tracking never got the resume note once an account came back
      if ($lim -and -not $lim.model -and (-not $lim.at -or (($now - $lim.at) -gt 6 * 3600 -and -not ($lim.resets -and $now -le ([long]$lim.resets + 3600) -and ($now - $lim.at) -le 8 * 86400)))) { $lim = $null } }
    # only subagents refused = the main thread may still be working; keep its own state then (LimitWatch notes it once it stops)
    # the login refused this window's MODEL (not a usage limit): not a limit stop, the window waits for the user
    $mref = $null; if ($lim -and $lim.model) { $mref = $lim; $lim = $null; $state = 'idle'; $notifT = ''; $stateAt = $mref.at; $why += "對話紀錄 $(Clock $mref.at) 最後一筆是「這個帳號不能用此模型」→ 等你換模型 / 換帳號(不算額度上限)" }
    if ($lim -and $lim.sub) { if ($state -in 'waiting', 'idle') { $why += "對話紀錄 $(Clock $lim.at) 子代理因額度被拒,主窗已停 → 上限停下" } else { $why += "對話紀錄 $(Clock $lim.at) 子代理因額度被拒(主窗還在執行)" } }
    elseif ($lim) { $state = 'idle'; $notifT = ''; $stateAt = $lim.at; $why += "對話紀錄 $(Clock $lim.at) 最後一筆是額度被拒 → 上限停下" }
    $cost = 0.0; if ($u.cost_usd) { $cost = [double]$u.cost_usd }
    $ctx = 0; if ($u.ctx_pct) { $ctx = [int]$u.ctx_pct }
    # level / waitType / aging / unread ----
    $msgText = ([string]$st.message -replace '\\n', ' '); $lastText = ([string]$st.last_msg -replace '\\n', ' ')
    $waitText = $msgText; if (-not $waitText -or $waitText -like 'Claude is waiting*') { $waitText = $lastText }
    # the card shows this text: drop markdown marks (bold, inline code, heading #) so it reads as plain words
    $waitText = ($waitText -replace '\*\*|__|`', '' -replace '(^|\s)#{1,6}\s+', '$1' -replace '\\"', '"').Trim()
    if ($lim) { $waitText = "⛔ 因帳號上限被拒,已停下:$($lim.text)" }
    elseif ($mref) { $mnm = $(if ($mref.modelName) { $mref.modelName } else { '這個模型' }); $waitText = "⛔ 目前帳號不能用 $mnm(要另購用量額度,不是額度用完):請在窗內 /model 換模型,或換回一般帳號;共用登入換到別的帳號時控制台會自動通知它接續" }
    $waitType = ''   # perm | decide | external | ''
    $dueText = ''; $dueAt = 0; $extKind = ''; $plugWhy = ''
    if ($state -in 'waiting', 'idle') {
      if ($notifT -eq 'permission_prompt') { $waitType = 'perm' }
      elseif ($waitText -match '^\s*(⏳|\[⏳\])') {   # ⏳ convention — waiting for time / others, NOT for the user
        $waitType = 'external'; $extKind = 'external'
        if ($waitText -match '(\d{1,2}):(\d{2})') { $hh = [int]$Matches[1]; $mm = [int]$Matches[2]; $d = (Get-Date).Date.AddHours($hh).AddMinutes($mm); if ($d -lt (Get-Date).AddMinutes(-30)) { $d = $d.AddDays(1) }; $dueAt = Epoch $d; $dueText = $d.ToString('HH:mm') }
        elseif ($waitText -match '(\d+)\s*小時後') { $dueAt = $now + [int]$Matches[1] * 3600; $dueText = "$($Matches[1]) 小時後" }
        elseif ($waitText -match '(\d+)\s*分(鐘)?後') { $dueAt = $now + [int]$Matches[1] * 60; $dueText = "$($Matches[1]) 分後" }
      }
      else {
        $waitType = 'decide'
        # plugins may name a more specific wait (first answer wins): @{ waitType; extKind; dueAt; dueText }.
        # waitType 'external' = not waiting for the user (listed under 等時間); anything else is shown as waiting for the user.
        if ($script:BPData.Count) {
          $cx = @{ sid = $sid; task = [string]$u.task; project = [string]$u.project; cwd = ([string]$u.cwd -replace '\\\\', '\'); state = $state; notif = $notifT; waitText = $waitText; now = $now }
          foreach ($r in (Invoke-ButlerHook $script:BPData 'classify' @($cx))) {
            $c = $r.value; if (-not ($c -is [hashtable]) -or -not $c.waitType) { continue }
            $waitType = [string]$c.waitType; if ($c.extKind) { $extKind = [string]$c.extKind } elseif ($waitType -eq 'external') { $extKind = 'external' }
            if ($c.dueAt) { $dueAt = [long]$c.dueAt }; if ($c.dueText) { $dueText = [string]$c.dueText }
            $plugWhy = $(if ($c.why) { [string]$c.why } else { "插件 $($r.name) 判為 $waitType" })
            break
          }
        }
      }
      $why += $(if ($plugWhy) { $plugWhy } else { switch ($waitType) { 'perm' { '通知類型是權限詢問 → 等權限' } 'external' { '訊息開頭 ⏳ → 等時間 / 等外部' } default { '停下等回覆,訊息沒有 ⏳ 標記 → 需你決定' } } })
    }
    $level = 'blue'
    if ($state -eq 'dead' -or $waitType -eq 'perm' -or $ctx -ge 85 -or $lim -or $mref) { $level = 'red' } elseif ($state -in 'waiting', 'idle' -and $waitType -ne 'external') { $level = 'yellow' }
    $waitMin = 0; if ($state -in 'waiting', 'idle' -and $stateAt) { $waitMin = [int][math]::Floor(($now - $stateAt) / 60) }
    $ageBucket = ''; if ($level -eq 'yellow') { $ageBucket = 'y'; if ($waitMin -gt 60) { $ageBucket = 'r' } elseif ($waitMin -gt 30) { $ageBucket = 'o' } }
    $taskId = ''; if ($u.task -match '^T-') { $taskId = $u.task }
    $lastNew = 0; if ($state -in 'waiting', 'idle') { $lastNew = $stateAt }
    foreach ($l in $events) { if ($l -like '*|note_pushed|*' -or $l -like '*|note_delivered|*') { $p = $l -split '\|', 3; if (([long]$p[0]) -gt $lastNew) { $lastNew = [long]$p[0] } } }
    if ($taskId) { foreach ($t in @((LatestMtime "$PM\reports\inbox" "$taskId-*.md"), (LatestMtime "$PM\reports\processed" "$taskId-*.md"), (LatestMtime "$PM\coordination\replies" "$taskId-*.md"))) { if ($t -gt $lastNew -and $t -gt ($now - 7 * 86400)) { $lastNew = $t } } }
    $seenAt = 0; if ($seen.ContainsKey($sid)) { $seenAt = [long]$seen[$sid] }
    $unread = ($lastNew -gt $seenAt) -and ($lastNew -gt 0)
    $list += [pscustomobject]@{
      sid = $sid; short = $sid.Substring(0, 8); task = $u.task; sock = $sock; name = $u.name; project = $u.project; model = $u.model
      ctx = $ctx; cost = $cost; rl5 = $u.rl_5h; rl7 = $u.rl_7d; cfg = $(if ($u.ContainsKey('cfg')) { [string]$u.cfg } else { $null }); rl5Reset = (ResetText $u.rl_5h_reset); rl7Reset = (ResetText $u.rl_7d_reset); rl7At = ($u.rl_7d_reset -as [long]); rl5At = ($u.rl_5h_reset -as [long])
      cwd = ($u.cwd -replace '\\\\', '\'); updated = $upd; age = $age; state = $state; stateAt = $stateAt
      notif = $notifT; message = ([string]$st.message -replace '\\n', ' ' -replace '\\"', '"' -replace '\*\*', '' -replace '�', ''); lastMsg = ([string]$st.last_msg -replace '\\n', ' ' -replace '\\"', '"' -replace '\*\*', '' -replace '�', ''); closedReason = $st.closed_reason
      modelStop = [bool]$mref; modelAt = $(if ($mref) { [long]$mref.at } else { 0 }); modelName = $(if ($mref) { [string]$mref.modelName } else { '' })
      limitStop = [bool]$lim; limitAt = $(if ($lim) { [long]$lim.at } else { 0 }); limitResets = $(if ($lim) { [long]$lim.resets } else { 0 }); limitErr = $(if ($lim) { [string]$lim.err } else { '' }); limitSub = [bool]($lim -and $lim.sub); limitArmed = [bool]($lim -and $lim.armed); limitTrAt = $(if ($lim -and $se.transcript) { try { Epoch ([IO.File]::GetLastWriteTime(($se.transcript -replace '\\\\', '\'))) } catch { 0 } } else { 0 })
      started = $startedAt; events = $events; actSrc = $actSrc; pid = $ppid; noteStuck = $(if ($state -notin 'dead', 'closed') { NoteStuckOf $sid $events ($se.transcript -replace '\\\\', '\') $now } else { $null })  # 'cpu' when the state came from process-tree activity, not a hook
      level = $level; waitType = $waitType; waitMin = $waitMin; ageBucket = $ageBucket; unread = $unread; seenAt = $seenAt; lastNew = $lastNew; waitText = $waitText; dueAt = $dueAt; dueText = $dueText; extKind = $extKind   # + ⏳ 等時間 / 🔁 等 MCP
      notes = $(if ([IO.File]::Exists("$LIVE\$sid.note")) { @(ReadLinesShared "$LIVE\$sid.note" | Where-Object { $_ }) } else { @() })   # panel -> window notes, delivered by UserPromptSubmit hook
      why = ($why -join "`n→ ")   # 判斷依據 (card / row tooltip)
      watcher = $(if ([IO.File]::Exists("$LIVE\$sid.watcher")) { $w = ReadKv "$LIVE\$sid.watcher"; if ($w.status -eq 'watching' -and ($now - ($w.beat -as [long])) -lt 120) { 'live' } else { [string]$w.status } } else { '' })   # 'live' = butler-note-watcher.exe pushes notes in at once
    }
  }
  return $list
}

# ---------------- collector (slow, detached) ----------------
function GitQ($dir, $gitArgs) {   # was named $args — PowerShell's automatic $args shadowed it, so git ran with no command and returned its usage text
  try {
    $psi = New-Object Diagnostics.ProcessStartInfo; $psi.FileName = 'git'; $psi.Arguments = "-C `"$dir`" $gitArgs"
    $psi.UseShellExecute = $false; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.CreateNoWindow = $true
    $p = [Diagnostics.Process]::Start($psi)
    if (-not $p.WaitForExit($GIT_TIMEOUT_MS)) { try { $p.Kill() } catch {}; return '' }
    $o = $p.StandardOutput.ReadToEnd(); if ($o) { return ($o -split "`n")[0].Trim() }; return ''
  } catch { return '' }
}
function RunCollector {
  $t0 = Get-Date
  [IO.File]::WriteAllText($LOCK, "$PID $(NowEpoch)")
  try {
    $sessions = @(LoadSessions)
    $cpu = 100; try { $cpu = [int](Get-Counter '\Processor(_Total)\% Processor Time' -ErrorAction Stop).CounterSamples[0].CookedValue } catch {}
    $dirs = @{}
    foreach ($s in $sessions) { if ($s.state -notin 'closed', 'dead' -and $s.cwd -and [IO.Directory]::Exists((Join-Path $s.cwd '.git'))) { $dirs[$s.cwd] = $true } }
    foreach ($gk in $projectDirs.Keys) { if ($gk -eq 'PM') { continue }; $d = $projectDirs[$gk]; $used = $false; foreach ($s in $sessions) { if ($s.project -eq $gk -and $s.state -notin 'closed') { $used = $true } }; if ($used -and [IO.Directory]::Exists((Join-Path $d '.git'))) { $dirs[$d] = $true } }
    $git = @{}
    if ($cpu -lt $CPU_GATE) {
      foreach ($d in $dirs.Keys) {
        $r = @{ branch = ''; unpushed = $null; sub = '' }
        $r.branch = (GitQ $d 'branch --show-current'); if (-not $r.branch) { $r.branch = 'detached ' + (GitQ $d 'rev-parse --short HEAD') }
        $c = (GitQ $d 'rev-list --count @{u}..HEAD'); if ($c -ne $null -and "$c" -ne '') { $r.unpushed = ($c -as [int]) }
        $subs = @()
        foreach ($sx in $SUBPROBE) {
          $sd = Join-Path $d $sx
          if ([IO.File]::Exists((Join-Path $sd '.git')) -or [IO.Directory]::Exists((Join-Path $sd '.git'))) { $sb = (GitQ $sd 'branch --show-current'); if (-not $sb) { $sb = 'detached' }; $su = (GitQ $sd 'rev-list --count @{u}..HEAD'); $tag = $sx.Split('\')[-1]; if ($su -and ($su -as [int]) -gt 0) { $subs += "$tag=$sb(+$su)" } else { $subs += "$tag=$sb" } }
        }
        $r.sub = ($subs -join ' '); $git[$d] = $r
      }
    }
    $procs = @()
    try { foreach ($p in [Diagnostics.Process]::GetProcessesByName('claude')) { $procs += @{ pid = $p.Id; started = (Epoch $p.StartTime) } } } catch {}
    # plugins' slow probes: whatever collect returns is kept under env.plugins.<name> (the CPU gate is theirs to honour)
    $plug = @{}; foreach ($r in (Invoke-ButlerHook $script:BPData 'collect' @(@{ sessions = $sessions; cpu = $cpu; cpuGate = $CPU_GATE }))) { $plug[$r.name] = $r.value }
    $env = @{ at = (NowEpoch); took_s = [int]((Get-Date) - $t0).TotalSeconds; cpu = $cpu; git_skipped = ($cpu -ge $CPU_GATE); git = $git; claude = $procs; plugins = $plug }
    WriteAtomic $ENVF ($env | ConvertTo-Json -Depth 7)
  } finally { if ([IO.File]::Exists($LOCK)) { [IO.File]::Delete($LOCK) } }
}
# RUNTIME_RULES §5 auto-close — mechanical checks (runs in the background worker) ----------------
# Contract: the manager writes coordination/close/<T>.md after its review:  report=<path>  ok=yes  [keep=yes]  [note=...]
#   keep=yes means the report explains deliberately uncommitted changes, so the git-dirty check is skipped.
# The panel keeps countdown state in the same folder: <T>.countdown (epoch) / <T>.cancel / <T>.closing / <T>.closed.md
$CLOSEDIR = "$PM\coordination\close"
$script:dirtyCache = @{}
function GitStatusDirty($dir, $now) {   # $true dirty / $false clean / $null unknown (timeout or error); cached 60 s per dir
  if (-not $dir -or -not [IO.Directory]::Exists($dir)) { return $null }
  $c = $script:dirtyCache[$dir]; if ($c -and ($now - $c.at) -lt 60) { return $c.val }
  $val = $null
  try {
    $psi = New-Object Diagnostics.ProcessStartInfo; $psi.FileName = 'git'; $psi.Arguments = "-C `"$dir`" status --porcelain --untracked-files=no"
    $psi.UseShellExecute = $false; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.CreateNoWindow = $true
    $p = [Diagnostics.Process]::Start($psi)
    if ($p.WaitForExit($GIT_TIMEOUT_MS)) { $o = $p.StandardOutput.ReadToEnd(); if ($p.ExitCode -eq 0) { $val = ($o.Trim().Length -gt 0) } } else { try { $p.Kill() } catch {} }
  } catch { $val = $null }
  $script:dirtyCache[$dir] = @{ at = $now; val = $val }; return $val
}
function ReportsFor($task, $started) {   # reports of this task written after the window started: inbox + processed
  $r = @{ inbox = @(); processed = @() }
  foreach ($fp in Files "$PM\reports\inbox" "$task-*.md") { if (-not $started -or [IO.File]::GetLastWriteTime($fp) -gt [DateTimeOffset]::FromUnixTimeSeconds([long]$started).LocalDateTime) { $r.inbox += $fp } }
  foreach ($fp in Files "$PM\reports\processed" "$task-*.md") { if (-not $started -or [IO.File]::GetLastWriteTime($fp) -gt [DateTimeOffset]::FromUnixTimeSeconds([long]$started).LocalDateTime) { $r.processed += $fp } }
  return $r
}
function CloseRows($active, $unread, $now) {
  # one row per active T- window: light checks for everyone (manual close popup), git-dirty only when a close file exists
  $rows = @()
  foreach ($s in $active) {
    if ($s.task -notmatch '^T-') { continue }
    $rf = Join-Path $CLOSEDIR "$($s.task).md"; $mf = Join-Path $CLOSEDIR "$($s.task).manual"
    # a window that already ended still needs a row while a close flow is pending, so the flow can finalise
    if ($s.state -in 'closed', 'dead' -and -not [IO.File]::Exists($mf) -and -not [IO.File]::Exists((Join-Path $CLOSEDIR "$($s.task).closing"))) { continue }
    $kv = @{}; if ([IO.File]::Exists($rf)) { $kv = ReadKv $rf }
    $manual = $null; if ([IO.File]::Exists($mf)) { $manual = ReadKv $mf }
    $reviewed = ([string]$kv.ok).Trim() -eq 'yes'
    $reps = ReportsFor $s.task $s.started
    $rep = ([string]$kv.report).Trim(); if (-not $rep -and $reps.processed.Count) { $rep = ($reps.processed | Sort-Object -Descending | Select-Object -First 1) -replace [regex]::Escape("$PM\"), '' }
    # a report still waiting in reports\inbox was left out, so the close record said report= (blank) for a window that had filed one
    if (-not $rep -and $reps.inbox.Count) { $rep = (($reps.inbox | Sort-Object -Descending | Select-Object -First 1) -replace [regex]::Escape("$PM\"), '') + '(未歸檔)' }
    $gaps = @(); $missing = @()
    if (-not $reps.processed.Count -and -not $reps.inbox.Count) { $missing += '沒有報告' } elseif (-not $reps.processed.Count) { $missing += '報告在 inbox 尚未歸檔' }
    if (-not $reviewed) { $missing += "$($MgrName)複核未過" }
    $ur = @($unread | Where-Object { $_.task -eq $s.task }).Count; if ($ur) { $gaps += "reply 未確認讀取 $ur" }
    $openReq = 0; foreach ($fp in Files "$PM\coordination\requests" "$($s.task)-*.md") { if ($fp -notlike '*.DONE.md') { $openReq++ } }; if ($openReq) { $gaps += "request 未結 $openReq" }
    $mcpRecent = $false; foreach ($l in $s.events) { if ($l -like '*|mcp|*') { $p = $l -split '\|', 3; if (([long]$p[0]) -gt ($now - 120)) { $mcpRecent = $true } } }
    if ($mcpRecent) { $gaps += 'MCP 兩分鐘內使用中' }
    $dirty = 'unchecked'
    if (([IO.File]::Exists($rf) -or $manual) -and ([string]$kv.keep).Trim() -ne 'yes') {
      $d = GitStatusDirty $s.cwd $now
      if ($d -eq $true) { $dirty = 'dirty'; $gaps += '有未 commit 改動(報告未交代)' } elseif ($null -eq $d) { $dirty = 'unknown'; $gaps += 'git 狀態未知(逾時)' } else { $dirty = 'clean' }
    }
    $cdAt = 0; $cdf = Join-Path $CLOSEDIR "$($s.task).countdown"; if ([IO.File]::Exists($cdf)) { $cdAt = (((ReadText $cdf) -as [string]).Trim() -as [long]) }
    $cancelled = ''; $cf = Join-Path $CLOSEDIR "$($s.task).cancel"; if ([IO.File]::Exists($cf)) { $cancelled = ((ReadText $cf) -as [string]).Trim(); if (-not $cancelled) { $cancelled = 'cancelled' } }
    $typed = $false; if ($cdAt) { foreach ($l in $s.events) { if ($l -like '*|prompt|*') { $p = $l -split '\|', 3; if (([long]$p[0]) -gt $cdAt) { $typed = $true } } } }
    $lastPush = 0; foreach ($l in $s.events) { if ($l -like '*|note_pushed|*' -or $l -like '*|note_delivered|*') { $p = $l -split '\|', 3; $lastPush = [long]$p[0] } }
    $rows += [pscustomobject]@{ task = $s.task; sid = $s.sid; state = $s.state; stateAt = $s.stateAt; started = $s.started; reviewed = $reviewed; ready = ($reviewed -and $missing.Count -eq 0 -and $gaps.Count -eq 0); missing = $missing; gaps = $gaps; report = $rep; reports = $reps; dirty = $dirty
                                 cdAt = $cdAt; cancelled = $cancelled; typed = $typed; mcpRecent = $mcpRecent; closing = [IO.File]::Exists((Join-Path $CLOSEDIR "$($s.task).closing")); manual = $manual; lastPush = $lastPush; note = [string]$kv.note }
  }
  return $rows
}

# Codex quota ----------------
# Source: %USERPROFILE%\.codex\sessions\**\rollout-*.jsonl, event_msg/token_count lines carry
# "rate_limits":{"limit_id":"codex","primary":{used_percent,window_minutes:300,resets_at},"secondary":{...10080...}}.
# Records with limit_id "premium" have null windows and are skipped. Newest valid record wins; cached on the newest file's
# length + mtime so the 5 s loop does not re-read megabytes. Returns $null (UI shows 無資料) when nothing reliable is found.
$script:codexCache = $null
function CodexQuota {
  try {
    # every Codex login folder (Get-CodexHomes); the most recently used login is shown, with its folder name when there is more than one
    $homes = @(Get-CodexHomes); $acctOf = @{}; $all = @()
    foreach ($h in $homes) {
      $root = Join-Path $h.dir 'sessions'; if (-not [IO.Directory]::Exists($root)) { continue }
      foreach ($f in [IO.Directory]::GetFiles($root, '*.jsonl', [IO.SearchOption]::AllDirectories)) { $acctOf[$f] = $h.name; $all += [IO.FileInfo]$f }
    }
    $files = @($all | Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 6)
    if (-not $files.Count) { return $null }
    $key = "$($files[0].FullName)|$($files[0].Length)|$($files[0].LastWriteTimeUtc.Ticks)"
    if ($script:codexCache -and $script:codexCache.key -eq $key) { return $script:codexCache.val }
    $val = $null
    foreach ($fi in $files) {
      $fs = $null
      try {
        $fs = [IO.File]::Open($fi.FullName, [IO.FileMode]::Open, [IO.FileAccess]::Read, ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
        $take = [math]::Min($fs.Length, 400000); $fs.Seek(-$take, [IO.SeekOrigin]::End) | Out-Null
        $buf = New-Object byte[] $take; $n = $fs.Read($buf, 0, $take); $txt = [Text.Encoding]::UTF8.GetString($buf, 0, $n)
      } catch { $txt = '' } finally { if ($fs) { $fs.Dispose() } }
      if (-not $txt) { continue }
      $lines = $txt -split "`n"
      for ($i = $lines.Count - 1; $i -ge 1; $i--) {   # skip index 0: it may be a cut line
        $l = $lines[$i]
        if ($l.IndexOf('"limit_id":"codex"') -lt 0 -or $l.IndexOf('"primary":{"used_percent"') -lt 0) { continue }
        try {
          $j = $l | ConvertFrom-Json; $rl = $j.payload.rate_limits; if (-not $rl -or -not $rl.primary) { continue }
          $ts = 0; try { $ts = [DateTimeOffset]::Parse($j.timestamp).ToUnixTimeSeconds() } catch {}
          $val = @{ p5 = [double]$rl.primary.used_percent; r5 = [long]$rl.primary.resets_at; w5 = [int]$rl.primary.window_minutes
                    p7 = $(if ($rl.secondary) { [double]$rl.secondary.used_percent } else { $null }); r7 = $(if ($rl.secondary) { [long]$rl.secondary.resets_at } else { 0 }); w7 = $(if ($rl.secondary) { [int]$rl.secondary.window_minutes } else { 0 })
                    plan = [string]$rl.plan_type; at = $ts; file = $fi.Name; acct = $(if ($homes.Count -gt 1) { [string]$acctOf[$fi.FullName] } else { '' }) }
          break
        } catch { continue }
      }
      if ($val) { break }
    }
    $script:codexCache = @{ key = $key; val = $val }
    return $val
  } catch { return $null }
}

# background model worker ----------------
# Build used to run on the WPF UI thread every 5 s; on a saturated machine one Build takes seconds, so the window
# stopped repainting. Now a background runspace builds the model (and the window map used by 切過去) and hands it over
# through a synchronized hashtable; the UI thread only renders, and only when something changed.
function WindowMap {
  # title -> @{ hwnd; tab } for every Windows Terminal window and every tab inside it (UI Automation from this thread)
  $map = @{}
  try {
    foreach ($kv in [PmWin]::Find('.')) { $map[[string]$kv.Value] = @{ hwnd = [long]$kv.Key; tab = $false } }
    $tabCond = New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::ControlTypeProperty, [Windows.Automation.ControlType]::TabItem)
    foreach ($hw in [PmWin]::FindClass('CASCADIA_HOSTING_WINDOW_CLASS')) {
      try { $ae = [Windows.Automation.AutomationElement]::FromHandle([IntPtr]$hw); foreach ($tb in $ae.FindAll([Windows.Automation.TreeScope]::Descendants, $tabCond)) { $nm = [string]$tb.Current.Name; if ($nm -and -not $map.ContainsKey($nm)) { $map[$nm] = @{ hwnd = [long]$hw; tab = $true } } } } catch {}
    }
  } catch {}
  return $map
}
function Start-ModelWorker([int]$interval = 5) {
  $shared = [hashtable]::Synchronized(@{ Model = $null; WinMap = @{}; Seq = 0; At = 0; Err = ''; Stop = $false; TookMs = 0 })
  $rs = [runspacefactory]::CreateRunspace(); $rs.ApartmentState = 'MTA'; $rs.ThreadOptions = 'ReuseThread'; $rs.Open()
  $ps = [powershell]::Create(); $ps.Runspace = $rs
  [void]$ps.AddScript({
    param($Shared, $ToolsDir, $Interval)
    . "$ToolsDir\butler-live.ps1"
    while (-not $Shared.Stop) {
      $sw = [Diagnostics.Stopwatch]::StartNew()
      try { [void](Build); $Shared.Model = $script:Model; $Shared.WinMap = (WindowMap); $Shared.Err = ''; $Shared.Seq = $Shared.Seq + 1; $Shared.At = (NowEpoch) }
      catch { $Shared.Err = "$($_.Exception.Message) @ L$($_.InvocationInfo.ScriptLineNumber)" }
      $Shared.TookMs = $sw.ElapsedMilliseconds
      $wait = $Interval * 1000 - $sw.ElapsedMilliseconds; if ($wait -lt 500) { $wait = 500 }
      $slept = 0; while ($slept -lt $wait -and -not $Shared.Stop) { Start-Sleep -Milliseconds 250; $slept += 250 }
    }
  }).AddArgument($shared).AddArgument("$PM\core\tools").AddArgument($interval)
  $handle = $ps.BeginInvoke()
  return @{ Shared = $shared; PS = $ps; Runspace = $rs; Handle = $handle }
}
function Stop-ModelWorker($w) { if (-not $w) { return }; try { $w.Shared.Stop = $true } catch {}; try { $w.PS.Stop() } catch {}; try { $w.PS.Dispose() } catch {}; try { $w.Runspace.Dispose() } catch {} }

function MaybeSpawnCollector {
  $now = NowEpoch
  if ([IO.File]::Exists($LOCK)) { $l = ([IO.File]::ReadAllText($LOCK) -split ' '); if ($l.Count -ge 2 -and ($now - [long]$l[1]) -lt $LOCK_STALE) { return } }
  $at = 0; if ([IO.File]::Exists($ENVF)) { try { $at = ([IO.File]::ReadAllText($ENVF) | ConvertFrom-Json).at } catch { $at = 0 } }
  if (($now - $at) -lt $COLLECT_EVERY) { return }
  Start-Process powershell -WindowStyle Hidden -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $PSCommandPath, '-Collect' | Out-Null
}
function LoadEnv { $e = $null; if ([IO.File]::Exists($ENVF)) { try { $e = [IO.File]::ReadAllText($ENVF, [Text.Encoding]::UTF8) | ConvertFrom-Json } catch { $e = $null } }; return $e }
function GitOf($env, $dir) { if ($env -and $env.git) { $p = $env.git.PSObject.Properties[$dir]; if ($p) { return $p.Value } }; return $null }
function LastEvent($s, $kind, $match) { $r = $null; foreach ($l in $s.events) { if ($l -like "*|$kind|*" -and ($match -eq $null -or $l -like "*$match*")) { $r = $l } }; return $r }
function Chip($g) { $c = ProjectColor $g; $n = $projects[$g]; if ($n -eq '待填') { $n = '' }; $t = Esc $g; if ($n) { $t += " <i>$(Esc $n)</i>" }; return "<span class=`"chip`" style=`"--c:$c`">$t</span>" }

# ---------------- panel ----------------
function Build {
  $script:T = [Diagnostics.Stopwatch]::StartNew()
  $now = NowEpoch; $sessions = @(LoadSessions); $env = LoadEnv
  $envAt = '尚無'; if ($env) { $envAt = "$(Clock $env.at)"; if ($env.git_skipped) { $envAt += '(CPU 高,略過 git)' } }
  $active = @($sessions | Where-Object { $_.state -notin 'closed', 'dead' })
  $gone = @($sessions | Where-Object { $_.state -in 'closed', 'dead' })
  # (manager report: 註銷 list named / 管家 while those windows were alive): a dead record whose task has a
  # live session is an OLD session of the same window (/clear, resume, relaunch) — superseded, never a 註銷 candidate or an alarm
  $liveTasks = @{}; foreach ($s in $active) { $liveTasks[[string]$s.task] = $true }
  foreach ($s in $gone) { $s | Add-Member -NotePropertyName superseded -NotePropertyValue ([bool]$liveTasks.ContainsKey([string]$s.task)) -Force }
  # A2: red level first (permission), then by how long they have waited (oldest first)
  $wait = @($sessions | Where-Object { $_.state -in 'waiting', 'idle' -and $_.waitType -ne 'external' } | Sort-Object -Property @{Expression = { if ($_.level -eq 'red') { 0 } elseif ($_.state -eq 'waiting') { 1 } else { 2 } } }, @{Expression = 'stateAt' })
  $waitExt = @($sessions | Where-Object { $_.state -in 'waiting', 'idle' -and $_.waitType -eq 'external' } | Sort-Object -Property @{Expression = { if ($_.dueAt) { $_.dueAt } else { [long]::MaxValue } } })   # ⏳ 等時間 / 等外部: never counted as 等你
  $perm = @($wait | Where-Object { $_.notif -eq 'permission_prompt' }).Count
  $costSum = 0.0; foreach ($s in $active) { $costSum += $s.cost }
  $rl5 = ''; $rl7 = ''; $rl5Reset = ''; $rl7Reset = ''
  # after an account switch an idle window keeps showing the previous account's figures until its next request.
  # Its reset times give it away: skip windows whose 5h AND 7d reset both match the saved snapshot of an account that is not the
  # active login (7d alone is not enough: resets are rounded to the hour and two accounts shared one on ).
  $foreignR7 = @(); $rl5RefAt = 0; $rl7RefAt = 0
  try {
    $ak = ''
    # 12-01 fix: the recorded owner of the live login first (.claude.json can be rewritten by a running window)
    $ofp = "$LIVE\accounts\live-owner.cfg"; if ([IO.File]::Exists($ofp)) { $km = [regex]::Match([IO.File]::ReadAllText($ofp), '(?m)^key=(\S+)'); if ($km.Success) { $ak = $km.Groups[1].Value } }
    if (-not $ak) { $mm = [regex]::Match([IO.File]::ReadAllText($BUTLER.claude_json), '"oauthAccount"\s*:\s*\{[^}]*\}')
    if ($mm.Success) { $uu = [regex]::Match($mm.Value, '"accountUuid"\s*:\s*"([^"]+)"').Groups[1].Value; if ($uu) { $ak = $uu.Substring(0, [math]::Min(8, $uu.Length)) } } }
    if ($ak -and [IO.Directory]::Exists("$LIVE\accounts")) {
      foreach ($fp in [IO.Directory]::GetFiles("$LIVE\accounts", 'claude-*.json')) { try { $sj = [IO.File]::ReadAllText($fp, $U8) | ConvertFrom-Json; if ($sj.r7 -and $sj.r5 -and "$($sj.key)" -ne $ak) { $foreignR7 += , @([long]$sj.r5, [long]$sj.r7) } } catch {} }
    }
  } catch {}
  # windows on a protected account's own login (special-windows.cfg) report THAT account's quota; keep them out of the
  # shared-login figures and collect them per account instead (spUsage) so the console shows each account's real state.
  $spWin = @{}; try { $swp = "$LIVE\accounts\special-windows.cfg"; if ([IO.File]::Exists($swp)) { foreach ($l in [IO.File]::ReadAllLines($swp, $U8)) { $i = $l.IndexOf('='); if ($i -gt 0) { $spWin[$l.Substring(0, $i).Trim()] = $l.Substring($i + 1).Trim() } } } } catch {}
  $spUsage = @{}
  # windows whose reading carries a live 5h figure first: idle windows re-stamp the reading of their last request every 30 s, so after
  #   a switch one last used on the previous account (7d figure only, which the foreign check cannot catch) could come first.
  $nowS = NowEpoch
  foreach ($s in ($active | Sort-Object @{ e = { [bool]("$($_.rl5)" -ne '' -and $_.rl5At -and [long]$_.rl5At -gt $nowS) }; Descending = $true }, @{ e = { $_.updated }; Descending = $true })) {
    # the window's own config dir (cfg=, butler-statusline.sh) decides; task name only for files written before cfg= existed
    #   (a resumed special window can come back as a branched session whose task is not its T id)
    $sa = $(if ($null -ne $s.cfg) { Butler-SpecialOf $s.cfg } else { $spWin["$($s.task)"] })
    if ($sa) {
      if ($s.rl5 -or $s.rl7) { $cu = $spUsage[$sa]; if (-not $cu -or ([double]$s.rl5 -gt [double]$cu.rl5)) { $spUsage[$sa] = @{ rl5 = $s.rl5; rl7 = $s.rl7; rl5At = $s.rl5At; rl7At = $s.rl7At; rl5Reset = $s.rl5Reset; rl7Reset = $s.rl7Reset; task = $s.task; updated = $s.updated } } }
      continue
    }
    if ($s.rl7At -and $s.rl5At) { $stale = $false; foreach ($fr in $foreignR7) { if ([math]::Abs($fr[0] - $s.rl5At) -le 120 -and [math]::Abs($fr[1] - $s.rl7At) -le 120) { $stale = $true; break } }; if ($stale) { continue } }
    # every window rewrites its file each 30 s, an idle one with
    # the reading of its last request. Newest file alone therefore flips between old and new readings. Within one window (same reset
    # time) usage only grows, so among windows that share the reset time of the first hit the largest figure is the current one.
    # (audit #5) an idle window keeps reporting the reading of its last request; once that reading's reset time has passed
    # it is history (the account has room again). AutoAcct at threshold 100 switched away from a just-reset account on such figures.
    $nowR = NowEpoch; $v5 = $s.rl5; $v7 = $s.rl7
    if ($s.rl5At -and [long]$s.rl5At -le $nowR) { $v5 = '' }; if ($s.rl7At -and [long]$s.rl7At -le $nowR) { $v7 = '' }
    if ($v5) { if (-not $rl5) { $rl5 = $v5; $rl5Reset = $s.rl5Reset; $rl5RefAt = $s.rl5At } elseif ($rl5RefAt -and $s.rl5At -and [math]::Abs($rl5RefAt - $s.rl5At) -le 120 -and [double]$v5 -gt [double]$rl5) { $rl5 = $v5 } }
    if ($v7) { if (-not $rl7) { $rl7 = $v7; $rl7Reset = $s.rl7Reset; $rl7RefAt = $s.rl7At } elseif ($rl7RefAt -and $s.rl7At -and [math]::Abs($rl7RefAt - $s.rl7At) -le 120 -and [double]$v7 -gt [double]$rl7) { $rl7 = $v7 } } }
  # schedule queue placeholder (future auto-dispatch): coordination/schedule/*.md, first line = text
  $schedule = @(); foreach ($fp in (Files "$PM\coordination\schedule" '*.md' | Sort-Object)) { $first = ''; try { $first = (ReadLinesShared $fp | Where-Object { $_.Trim() } | Select-Object -First 1) } catch {}; $schedule += [pscustomobject]@{ file = [IO.Path]::GetFileName($fp); text = ([string]$first -replace '^#+\s*', '') } }
  # coordination/previews/<T>-<n>.json, spec in that folder's README.md
  $previews = @{}; $prevLatest = [long]0; $prevCount = 0
  foreach ($fp in (Files "$PM\coordination\previews" '*.json')) {
    $j = $null; try { $j = (ReadText $fp) | ConvertFrom-Json } catch { continue }; if (-not $j) { continue }
    $pt = [string]$j.task; if (-not $pt) { $pt = ([IO.Path]::GetFileNameWithoutExtension($fp) -replace '-.*$', '') }
    $pat = ($j.at -as [long]); if (-not $pat) { try { $pat = Epoch ([IO.File]::GetLastWriteTime($fp)) } catch { $pat = 0 } }
    if ($pat -lt ($now - 14 * 86400)) { continue }
    $items = @(); foreach ($pth in (@($j.paths) + @($j.path) | Where-Object { $_ })) { $pp = ([string]$pth) -replace '/', '\'; $items += [pscustomobject]@{ path = $pp; name = [IO.Path]::GetFileName($pp); exists = [IO.File]::Exists($pp); kind = $(if ($pp -match '\.(html?|md|txt)$') { 'doc' } else { 'img' }) } }
    if (-not $items.Count) { continue }
    $pe = [pscustomobject]@{ task = $pt; file = [IO.Path]::GetFileName($fp); group = [string]$j.group; version = [string]$j.version; caption = [string]$j.caption; question = [string]$j.question; at = $pat; items = $items }
    if (-not $previews.ContainsKey($pt)) { $previews[$pt] = @() }; $previews[$pt] += $pe; $prevCount++; if ($pat -gt $prevLatest) { $prevLatest = $pat }
  }
  foreach ($k in @($previews.Keys)) { $previews[$k] = @($previews[$k] | Sort-Object at -Descending) }
  $hi = @($active | Where-Object { $_.ctx -ge 85 })
  $projectKeys = @(@($projects.Keys) + @($active | ForEach-Object { $_.project }) | Where-Object { $_ } | Sort-Object -Unique)
  # replies not confirmed read: only evidence counts = the window opened the file with the Read tool (hook event) AFTER the
  # file's last change, or someone pressed 「已處理」 in the console (coordination\live\reply-ack.txt: "<file>|<mtime epoch>").
  # A reply read some other way (shell, an earlier session id) shows here until acknowledged, so the wording is
  # 「未確認讀取」, not 「未讀」.
  $unread = @(); $ack = @{}
  try { if ([IO.File]::Exists("$LIVE\reply-ack.txt")) { foreach ($l in [IO.File]::ReadAllLines("$LIVE\reply-ack.txt", [Text.Encoding]::UTF8)) { $q = $l -split '\|'; if ($q.Count -ge 2) { $ack[$q[0]] = [long]$q[1] } } } } catch {}
  foreach ($s in $active) {
    if ($s.task -notmatch '^T-') { continue }
    $read = @{}; foreach ($l in $s.events) { if ($l -like '*|reply_read|*') { $q = $l -split '\|', 3; $t = 0L; [void][long]::TryParse($q[0], [ref]$t); if (-not $read.ContainsKey($q[2]) -or $t -gt $read[$q[2]]) { $read[$q[2]] = $t } } }
    foreach ($fp in Files "$PM\coordination\replies" "$($s.task)-*.md") {
      $fn = [IO.Path]::GetFileName($fp); $m = Epoch ([IO.File]::GetLastWriteTime($fp))
      $seen = ($read.ContainsKey($fn) -and ($read[$fn] -ge $m - 5 -or $read[$fn] -eq 0)) -or ($ack.ContainsKey($fn) -and $ack[$fn] -ge $m)
      if (-not $seen -and $m -gt ($now - 7 * 86400)) { $unread += [pscustomobject]@{ task = $s.task; file = $fn; age = Age $m; sec = ($now - $m); mtime = $m } }
    }
  }
  # common-layer parallel touches (3 h)
  $layers = @{}
  foreach ($s in $active) { foreach ($l in $s.events) { if ($l -like '*|touched|*') { $p = ($l -split '\|', 3); if (([long]$p[0]) -lt ($now - 3 * 3600)) { continue }
        $lay = ''; if ($p[2] -match '^([^|]+)\|') { $lay = $Matches[1] }   # butler-hook.sh writes "label|path" (labels from personal\shared-layer.txt)
        if ($lay) { if (-not $layers.ContainsKey($lay)) { $layers[$lay] = @{} }; $layers[$lay][$s.task] = $true } } } }
  # MCP
  $mcpRows = @()
  foreach ($s in $active) {
    $cx = LastEvent $s 'mcp' '|codex|'
    if ($cx) { $p = $cx -split '\|'; $d = ''; if ($p.Count -gt 5) { $d = $p[5] }; $mcpRows += [pscustomobject]@{ task = $s.task; srv = 'codex'; res = $p[2]; at = Clock $p[0]; detail = $d } }
  }
  $inbox = (Files "$PM\reports\inbox" '*.md').Count
  $reqs = 0; $cut = (Get-Date).AddDays(-14); foreach ($fp in Files "$PM\coordination\requests" '*.md') { if ($fp -notlike '*.DONE.md' -and [IO.File]::GetLastWriteTime($fp) -gt $cut) { $reqs++ } }
  $procs = ProcCount 'claude'; $nKill = ProcCount 'taskkill'; $nBash = ProcCount 'bash'; $nCon = ProcCount 'conhost'
  $storm = ($nKill -ge 10 -or $nBash -ge 40 -or $nCon -ge 80)
  # manager SoT files (pure file reads) + registry reconciliation ----
  $pendOpen = 0; if ([IO.File]::Exists("$PM\PENDING_DECISIONS.md")) { foreach ($l in [IO.File]::ReadAllLines("$PM\PENDING_DECISIONS.md", [Text.Encoding]::UTF8)) { if ($l -match '^\s*-\s*\*\*狀態:\*\*\s*Open') { $pendOpen++ } } }
  $valOpen = 0; if ([IO.File]::Exists("$PM\VALIDATION_QUEUE.md")) { foreach ($l in [IO.File]::ReadAllLines("$PM\VALIDATION_QUEUE.md", [Text.Encoding]::UTF8)) { if ($l -match '^\s*-\s*\[ \]') { $valOpen++ } } }
  $regOpen = @{}   # ACTIVE_WINDOWS rows whose status cell does not say closed/done
  # only rows opened in the last 21 days count (the table keeps history); date cell is "MM-DD"
  $regCut = (Get-Date).AddDays(-21).Date
  if ([IO.File]::Exists("$PM\ACTIVE_WINDOWS.md")) { foreach ($l in [IO.File]::ReadAllLines("$PM\ACTIVE_WINDOWS.md", [Text.Encoding]::UTF8)) { if ($l -match '^\|\s*(T-[A-Za-z0-9]+)\s*\|') { $tid = $Matches[1]; $cells = $l -split '\|'; $stc = ''; $dtc = ''; if ($cells.Count -gt 5) { $stc = $cells[5]; $dtc = $cells[4].Trim() }
        $dOk = $false; if ($dtc -match '^(\d{2})-(\d{2})') { $y = (Get-Date).Year; $d = $null; try { $d = Get-Date -Year $y -Month ([int]$Matches[1]) -Day ([int]$Matches[2]) } catch {}; if ($d -and $d -gt (Get-Date).AddDays(1)) { $d = $d.AddYears(-1) }; if ($d -and $d.Date -ge $regCut) { $dOk = $true } }
        if ($dOk -and $stc -notmatch 'CLOSED|Done|DONE|🔒|🔚|可關窗|結案|已關|註銷') { $regOpen[$tid] = $true } } } }
  $liveT = @{}; foreach ($a in $active) { if ($a.task -match '^T-') { $liveT[($a.task -replace '[A-Za-z]+$', '')] = $true; $liveT[$a.task] = $true } }
  $regNoHeart = @(); foreach ($k in ($regOpen.Keys | Sort-Object)) { if (-not $liveT.ContainsKey($k) -and -not $liveT.ContainsKey(($k -replace '[A-Za-z]+$', ''))) { $regNoHeart += $k } }
  $liveNoReg = @(); foreach ($a in $active) { if ($a.task -match '^T-' -and -not $regOpen.ContainsKey($a.task) -and -not $regOpen.ContainsKey(($a.task -replace '[A-Za-z]+$', ''))) { $liveNoReg += $a.task } }
  $liveNoReg = @($liveNoReg | Sort-Object -Unique)
  # reminders only, nothing automatic: a long-lived window (cost or days open, two levels) and an advisory-type window
  # on Opus ("Sonnet is enough"). Thresholds: coordination/live/reminders.cfg (optional, key=value):
  #   life1_usd=300  life1_days=7  life2_usd=500  life2_days=14  model_hint=on|off  model_hint_words=顧問|分析|...
  # Days open = the 開窗日 column (MM-dd) of ACTIVE_WINDOWS.md. Window type = "- 型態:" in tasks/<T>-*.md, else the
  # "## 型態:" heading of its newest primer in tmp/. Wrapped in try: a reminder bug must never break Build.
  try {
    $rc = @{ life1_usd = 300; life1_days = 7; life2_usd = 500; life2_days = 14; model_hint = 'on'; ctx_handover = 60; model_hint_words = '顧問|分析|盤點|查詢|驗證|測試|read-only' }
    try { if ([IO.File]::Exists("$LIVE\reminders.cfg")) { foreach ($l in [IO.File]::ReadAllLines("$LIVE\reminders.cfg", [Text.Encoding]::UTF8)) { if ($l -match '^\s*(\w+)\s*=\s*(\S+)') { $rc[$Matches[1]] = $Matches[2] } } } } catch {}
    $regDate = @{}
    if ([IO.File]::Exists("$PM\ACTIVE_WINDOWS.md")) { foreach ($l in [IO.File]::ReadAllLines("$PM\ACTIVE_WINDOWS.md", [Text.Encoding]::UTF8)) { if ($l -match '^\|\s*(T-[A-Za-z0-9]+)\s*\|') { $tid = $Matches[1]; $cells = $l -split '\|'
          if ($cells.Count -gt 4 -and $cells[4].Trim() -match '^(\d{2})-(\d{2})') { $d = $null; try { $d = Get-Date -Year (Get-Date).Year -Month ([int]$Matches[1]) -Day ([int]$Matches[2]) } catch {}; if ($d -and $d -gt (Get-Date).AddDays(1)) { $d = $d.AddYears(-1) }; if ($d) { $regDate[$tid] = $d.Date } } } } }
    if (-not $script:specType) { $script:specType = @{} }
    foreach ($a in $active) {
      $lv = 0; $parts = @(); $days = $null
      if ($regDate.ContainsKey([string]$a.task)) { $days = [int][math]::Floor(((Get-Date).Date - $regDate[[string]$a.task]).TotalDays) }
      $costV = [double]$a.cost
      if ($costV -ge [double]$rc.life2_usd -or ($null -ne $days -and $days -ge [int]$rc.life2_days)) { $lv = 2 } elseif ($costV -ge [double]$rc.life1_usd -or ($null -ne $days -and $days -ge [int]$rc.life1_days)) { $lv = 1 }
      # context >= ctx_handover percent (default 60, 0 = off) also asks for 換新窗(交接), at least yellow; nothing is switched automatically
      $ctxV = 0; try { $ctxV = [int]$a.ctx } catch {}; $ctxHit = ($a.task -match '^T-' -and [int]$rc.ctx_handover -gt 0 -and $ctxV -ge [int]$rc.ctx_handover)
      if ($ctxHit -and $lv -lt 1) { $lv = 1 }
      $lifeText = ''; if ($lv) { if ($ctxHit) { $parts += "內文 $ctxV%" }; $parts += "`$$([math]::Round($costV))"; if ($null -ne $days) { $parts += "開窗 $days 天" }; $lifeText = "$(if ($lv -eq 2) { '🔴' } else { '🟡' }) $($parts -join ' · ') · 建議按「換新窗…」交接" }
      $mh = ''
      if ($rc.model_hint -ne 'off' -and [string]$a.model -match 'Opus' -and [string]$a.task -match '^T-') {
        $ty = $script:specType[[string]$a.task]
        if (-not $ty -or ($now - $ty.at) -gt 600) {   # re-read at most every 10 min
          $val = ''
          try {
            $sf = @(Files "$PM\tasks" "$($a.task)-*.md") | Select-Object -First 1
            if ($sf) { foreach ($l in [IO.File]::ReadLines($sf, [Text.Encoding]::UTF8)) { if ($l -match '^\s*-\s*型態\s*[:：]\s*(.+)$') { $val = $Matches[1]; break } } }
            if (-not $val) { $pf = @(Files "$PM\tmp" "primer-$($a.task)*.md" | Sort-Object { [IO.File]::GetLastWriteTime($_) }) | Select-Object -Last 1; if ($pf) { foreach ($l in [IO.File]::ReadLines($pf, [Text.Encoding]::UTF8)) { if ($l -match '^##\s*型態\s*[:：]\s*(.+)$') { $val = $Matches[1]; break } } } }
          } catch {}
          $ty = @{ at = $now; val = $val }; $script:specType[[string]$a.task] = $ty
        }
        if ($ty.val -and $ty.val -match [string]$rc.model_hint_words) { $mh = "💡 型態「$(if ($ty.val.Length -gt 14) { $ty.val.Substring(0, 14) + '…' } else { $ty.val })」用 Opus;可改 Sonnet 省額度" }
      }
      $a | Add-Member -NotePropertyName lifeLevel -NotePropertyValue $lv -Force
      $a | Add-Member -NotePropertyName lifeText -NotePropertyValue $lifeText -Force
      $a | Add-Member -NotePropertyName modelHint -NotePropertyValue $mh -Force
    }
  } catch {}
  $mgr = ManagerSession $active
  $notesPending = 0; foreach ($a in $active) { $notesPending += $a.notes.Count }

  # ---- alerts (only shown when non-empty); $alertRows is the plain model used by the WPF UI ----
  $alerts = @(); $script:alertRows = @()
  function AddAlert($lvl, $head, $text) { $script:alertRows += [pscustomobject]@{ lvl = $lvl; head = $head; text = $text }; return "<div class=`"alert $lvl`"><b>$(Esc $head)</b> $(Esc $text)</div>" }
  if ($storm) { $alerts += AddAlert 'crit' '程序堆積' "taskkill $nKill · bash $nBash · conhost $nCon。機器可能正在卡頓;建議暫停面板並通知$($MgrName)。" }
  foreach ($s in $hi) { $alerts += AddAlert 'warn' $s.task "context $($s.ctx)%,快 compact,先寫 HANDOVER。" }
  foreach ($k in $layers.Keys) { $t = @($layers[$k].Keys); if ($t.Count -ge 2) { $alerts += AddAlert 'crit' '共用層並行' "${k}:$($t -join ' · ') 3 小時內都動過,Gate① 先協調。" } }
  $old = @($unread | Where-Object { $_.sec -gt 1800 }); if ($old.Count) { $alerts += AddAlert 'warn' 'reply 未確認讀取' "$($old.Count) 份超過 30 分鐘沒看到對應窗用 Read 開過(用別的方式讀過的,在詳情按「已處理」):$(($old | ForEach-Object { $_.task }) -join ' · ')。" }
  if ($inbox) { $alerts += AddAlert 'info' 'reports/inbox' "$inbox 份報告待收。" }
  $byProject = @{}; foreach ($a in $active) { if (-not $byProject.ContainsKey($a.project)) { $byProject[$a.project] = @() }; $byProject[$a.project] += $a }
  $codex = $null; if (Butler-CodexOn) { try { $codex = CodexQuota } catch { $codex = $null } }   # Codex is an addon: hidden unless setup -Addon codex
  $closeRows = @(); try { $closeRows = @(CloseRows $sessions $unread $now) } catch { $closeRows = @() }
  # 立刻處理 (red) items + wait-type counts + unread count ----
  $redItems = @()   # [pscustomobject] key / text / task — key is the toast/flash de-dup key (window + event)
  foreach ($s in $active) {
    if ($s.waitType -eq 'perm') { $redItems += [pscustomobject]@{ key = "perm|$($s.sid)|$($s.stateAt)"; task = $s.task; text = "$($s.task) 等權限"; kind = 'perm' } }
    if ($s.ctx -ge 85) { $redItems += [pscustomobject]@{ key = "ctx|$($s.sid)|$([int]($s.ctx / 5))"; task = $s.task; text = "$($s.task) ctx $($s.ctx)%"; kind = 'ctx' } }
  }
  foreach ($s in $sessions) {
    if ($s.state -ne 'dead' -or $s.task -notmatch "^T-|$($MgrName)" -or ($now - $s.updated) -ge 2 * 3600) { continue }
    if ($liveTasks.ContainsKey([string]$s.task)) { continue }   # old session of a window that is alive under a new sid: not a 窗死 alarm
    if ([IO.File]::Exists((Join-Path $CLOSEDIR "$($s.task).closed.md"))) { continue }   # closed on purpose through the close flow: not an alarm
    $redItems += [pscustomobject]@{ key = "dead|$($s.sid)"; task = $s.task; text = "$($s.task) 窗死(沒心跳)"; kind = 'dead' }
  }
  if ($rl5 -and ([int]$rl5) -ge 90) { $redItems += [pscustomobject]@{ key = "rl5|$([int]($rl5 / 5))"; task = ''; text = "Claude 5h 額度 $rl5%"; kind = 'quota' } }
  if ($codex -and $codex.p5 -ge 90 -and $codex.r5 -gt $now) { $redItems += [pscustomobject]@{ key = "codex5|$([int]($codex.p5 / 5))"; task = ''; text = "Codex 5h 額度 $([int]$codex.p5)%"; kind = 'quota' } }
  $waitTypes = @{ perm = 0; decide = 0 }; foreach ($s in $wait) { if ($s.waitType -and $waitTypes.ContainsKey($s.waitType)) { $waitTypes[$s.waitType]++ } }
  $unreadCount = @($active | Where-Object { $_.unread }).Count
  # ⏳ 等時間 / 等外部: quota resets, ⏳ windows, timed schedule entries — one list, soonest first
  $timers = @()
  if ($codex -and $codex.p5 -ge 80 -and $codex.r5 -gt $now) { $timers += [pscustomobject]@{ kind = 'quota'; task = ''; sid = ''; text = "Codex 5h 額度 $([int]$codex.p5)% → 重置"; dueAt = [long]$codex.r5; dueText = (ResetText $codex.r5) } }
  if ($rl5 -and ([int]$rl5) -ge 80) { $r5e = 0; foreach ($s in $active) { if ($s.rl5Reset) { $u2 = ReadKv "$LIVE\$($s.sid).usage"; if ($u2.rl_5h_reset) { $r5e = [long]$u2.rl_5h_reset; break } } }; if ($r5e -gt $now) { $timers += [pscustomobject]@{ kind = 'quota'; task = ''; sid = ''; text = "Claude 5h 額度 $rl5% → 重置"; dueAt = $r5e; dueText = (ResetText $r5e) } } }
  $listed = @{}
  foreach ($s in $waitExt) {
    $k = 'window'; if ($s.extKind -and $s.extKind -ne 'external') { $k = [string]$s.extKind }   # a plugin's own kind (e.g. a queue) keeps its icon
    $txt =(([string]$s.waitText) -replace '^\s*(⏳|\[⏳\])\s*', '')
    $timers += [pscustomobject]@{ kind = $k; task = $s.task; sid = $s.sid; text = $txt; dueAt = $s.dueAt; dueText = $(if ($s.dueText) { $s.dueText } else { '未定' }) }; $listed[$s.task] = $true
  }
  foreach ($q in $schedule) { $qd = 0; $qt = ''; if ($q.text -match '(\d{1,2}):(\d{2})') { $d = (Get-Date).Date.AddHours([int]$Matches[1]).AddMinutes([int]$Matches[2]); if ($d -lt (Get-Date).AddMinutes(-30)) { $d = $d.AddDays(1) }; $qd = Epoch $d; $qt = $d.ToString('HH:mm') }; $timers += [pscustomobject]@{ kind = 'schedule'; task = ''; sid = ''; text = ((([string]$q.text) -replace '^\s*(⏳|\[⏳\])\s*', '') -replace '^\s*\d{1,2}:\d{2}\s*', ''); dueAt = $qd; dueText = $(if ($qt) { $qt } else { '未定' }) } }
  $timers = @($timers | Sort-Object -Property @{Expression = { if ($_.dueAt) { $_.dueAt } else { [long]::MaxValue } } })
  $script:Model = @{ now = $now; active = $active; wait = $wait; gone = $gone; previews = $previews; prevLatest = $prevLatest; prevCount = $prevCount; perm = $perm; costSum = $costSum; rl5 = $rl5; rl7 = $rl7; spUsage = $spUsage; spWin = $spWin; rl5Reset = $rl5Reset; rl7Reset = $rl7Reset; schedule = $schedule; codex = $codex; close = $closeRows; redItems = $redItems; waitTypes = $waitTypes; unreadCount = $unreadCount; waitExt = $waitExt; timers = $timers; regDiff = ($regNoHeart.Count + $liveNoReg.Count); hi = $hi; alerts = $script:alertRows
    unread = $unread; layers = $layers; mcpRows = $mcpRows; inbox = $inbox; reqs = $reqs; procs = $procs; nKill = $nKill; nBash = $nBash; nCon = $nCon
    storm = $storm; env = $env; envAt = $envAt; projectKeys = $projectKeys; byProject = $byProject; sessions = $sessions
    pendOpen = $pendOpen; valOpen = $valOpen; regOpen = $regOpen; regNoHeart = $regNoHeart; liveNoReg = $liveNoReg; mgr = $mgr; notesPending = $notesPending
    plugins = @{}; pluginErr = @{} }
  # plugins add to the model: plugins.<name> (their own data), redItems, timers, waitTypes. Data only — the model crosses runspaces.
  if ($script:BPData.Count) {
    [void](Invoke-ButlerHook $script:BPData 'build' @($script:Model))
    $script:Model.timers = @($script:Model.timers | Sort-Object -Property @{Expression = { if ($_.dueAt) { $_.dueAt } else { [long]::MaxValue } } })
  }
  foreach ($k in @($script:BPErr.Keys)) { $script:Model.pluginErr[$k] = [string]$script:BPErr[$k] }

  $sb = New-Object Text.StringBuilder
  [void]$sb.Append(@"
<!doctype html><html lang="zh-Hant"><head><meta charset="utf-8"><meta http-equiv="refresh" content="$Interval"><title>$($MgrName)控制台</title>
<style>
:root{--bg:#0f1116;--sur:#161922;--line:#262a34;--fg:#e2e4ea;--dim:#8a909e;--ok:#4bc477;--warn:#e0a53a;--crit:#f0655a;--info:#6e9bf0}
*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--fg);font-family:"Noto Sans TC","Microsoft JhengHei",system-ui,sans-serif;font-size:14px;line-height:1.5}
.top{display:flex;justify-content:space-between;align-items:center;padding:12px 20px;border-bottom:1px solid var(--line);background:#13161d;position:sticky;top:0;flex-wrap:wrap;gap:8px;z-index:2}
.top h1{font-size:17px;margin:0;font-weight:600}.kpis{display:flex;gap:10px;flex-wrap:wrap}.kpi{background:var(--sur);border:1px solid var(--line);border-radius:8px;padding:6px 12px;min-width:76px;text-align:center}.kpi b{display:block;font-size:20px;line-height:1.1;font-variant-numeric:tabular-nums}.kpi span{font-size:11px;color:var(--dim)}
.kpi.warn b{color:var(--warn)}.kpi.crit b{color:var(--crit)}
.wrap{padding:16px 20px;display:grid;grid-template-columns:1.25fr 1fr;gap:16px}@media(max-width:1100px){.wrap{grid-template-columns:1fr}}
h2{font-size:12px;letter-spacing:.08em;text-transform:uppercase;color:var(--dim);margin:18px 0 8px;font-weight:600}h2:first-child{margin-top:0}h2 small{text-transform:none;letter-spacing:0;font-weight:400;margin-left:8px}
.alert{border-radius:8px;padding:9px 12px;margin-bottom:8px;border:1px solid;background:#1a1d25}.alert.crit{border-color:var(--crit)}.alert.warn{border-color:var(--warn)}.alert.info{border-color:var(--info)}.alert b{margin-right:6px}
.cards{display:grid;gap:10px}.card{display:grid;grid-template-columns:auto 1fr auto;gap:12px;align-items:center;background:var(--sur);border:1px solid var(--line);border-left:5px solid var(--warn);border-radius:10px;padding:12px 14px}.card.perm{border-left-color:var(--crit)}.card .t{font-size:22px;font-weight:700;letter-spacing:.01em}.card .w{color:var(--fg)}.card .w small{display:block;color:var(--dim);font-size:12px;margin-top:2px}.card .a{font-size:13px;color:var(--dim);white-space:nowrap;text-align:right}.card .a b{display:block;font-size:18px;color:var(--fg);font-variant-numeric:tabular-nums}
.chip{display:inline-block;padding:1px 8px;border-radius:999px;font-size:12px;border:1px solid var(--c);color:var(--c);vertical-align:1px;white-space:nowrap}.chip i{font-style:normal;color:var(--fg);opacity:.8;margin-left:4px}
.tiles{display:grid;grid-template-columns:repeat(auto-fill,minmax(180px,1fr));gap:10px}.tile{background:var(--sur);border:1px solid var(--line);border-radius:10px;padding:10px 12px;min-width:0}.tile.hot{border-color:var(--crit)}.tile .h{display:flex;justify-content:space-between;align-items:center;gap:6px}.tile .t{font-size:18px;font-weight:700}.tile .m{color:var(--dim);font-size:12px;margin:4px 0 6px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}.tile .bar{height:6px;background:#262a34;border-radius:3px;overflow:hidden}.tile .bar i{display:block;height:100%;background:var(--info)}.tile .bar i.hi{background:var(--warn)}.tile .bar i.vh{background:var(--crit)}.tile .f{display:flex;justify-content:space-between;font-size:12px;color:var(--dim);margin-top:4px;font-variant-numeric:tabular-nums}
.dot{width:9px;height:9px;border-radius:50%;display:inline-block;flex:none}.d-busy{background:var(--info)}.d-waiting{background:var(--warn);box-shadow:0 0 6px var(--warn)}.d-idle{background:var(--warn)}.d-unknown{background:#4a5160}.d-closed,.d-dead{background:#4a5160}
.occ{display:grid;grid-template-columns:repeat(auto-fill,minmax(150px,1fr));gap:8px}.occ div{background:var(--sur);border:1px solid var(--line);border-radius:8px;padding:8px 10px;font-size:12px;line-height:1.5;min-width:0;overflow:hidden}.occ b{display:block;font-size:13px;margin-bottom:2px}.occ .held{border-color:var(--warn)}.occ .multi{border-color:var(--crit);background:#241717}.occ .free{color:var(--dim)}.occ .free b{color:var(--dim)}
.kv{display:grid;grid-template-columns:auto 1fr;gap:4px 14px;font-size:13px;background:var(--sur);border:1px solid var(--line);border-radius:8px;padding:10px 12px}.kv span:nth-child(odd){color:var(--dim)}
.ok{color:var(--ok)}.warn{color:var(--warn)}.crit{color:var(--crit)}.dim{color:var(--dim)}
details{background:var(--sur);border:1px solid var(--line);border-radius:8px;padding:8px 12px;margin-top:8px}summary{cursor:pointer;color:var(--dim);font-size:13px}details ul{margin:8px 0 0;padding-left:18px;font-size:13px}details li{margin:3px 0}
code{background:#1b1f27;border:1px solid var(--line);border-radius:3px;padding:1px 5px;font-size:11px;user-select:all}
.empty{color:var(--dim);background:var(--sur);border:1px dashed var(--line);border-radius:10px;padding:14px;text-align:center}
.foot{padding:8px 20px 20px;color:var(--dim);font-size:11.5px}
</style></head><body>
<div class="top"><h1>$($MgrName)控制台 <small class="dim" style="font-weight:400">$((Get-Date).ToString('HH:mm:ss'))</small></h1>
<div class="kpis"><div class="kpi"><b>$($active.Count)</b><span>在飛</span></div><div class="kpi $(if($wait.Count){'warn'})"><b>$($wait.Count)</b><span>等你</span></div><div class="kpi $(if($perm){'crit'})"><b>$perm</b><span>等權限</span></div><div class="kpi $(if($hi.Count){'crit'})"><b>$($hi.Count)</b><span>快 compact</span></div><div class="kpi"><b>`$$([math]::Round($costSum))</b><span>估算合計</span></div><div class="kpi"><b>$(if($rl5){"$rl5%"}else{'-'})</b><span>5h 額度</span></div><div class="kpi $(if($storm){'crit'})"><b>$procs</b><span>claude 程序</span></div></div></div>
<div class="wrap"><div>
"@)
  if ($alerts.Count) { [void]$sb.Append('<h2>要注意</h2>'); foreach ($a in $alerts) { [void]$sb.Append($a) } }
  [void]$sb.Append('<h2>等你處理<small>依等待時間</small></h2>')
  if ($wait.Count -eq 0) { [void]$sb.Append('<div class="empty">沒有窗在等你</div>') }
  else {
    [void]$sb.Append('<div class="cards">')
    foreach ($s in $wait) {
      $cls = ''; if ($s.notif -eq 'permission_prompt') { $cls = 'perm' }
      $what = $s.message; if ($s.notif -eq 'permission_prompt') { $what = '等權限:' + $s.message } elseif (-not $what -or $what -like 'Claude is waiting*') { $what = $s.lastMsg }; if (-not $what) { $what = '停下等輸入' }
      $sub = "$($s.model) · $($s.state)"; if ($s.notif) { $sub += " / $($s.notif)" }
      [void]$sb.Append("<div class=`"card $cls`"><div class=`"t`">$(Esc $s.task)</div><div class=`"w`">$(Chip $s.project) $(Esc $what)<small>$(Esc $sub)</small></div><div class=`"a`"><b>$(Age $s.stateAt)</b>等待</div></div>")
    }
    [void]$sb.Append('</div>')
  }
  [void]$sb.Append("<h2>在飛視窗<small>$($active.Count) 個</small></h2>")
  if ($active.Count -eq 0) { [void]$sb.Append('<div class="empty">沒有在飛的視窗</div>') }
  else {
    [void]$sb.Append('<div class="tiles">')
    foreach ($s in ($active | Sort-Object -Property @{Expression = { if ($_.task -eq $MgrName) { 0 } else { 1 } }}, @{Expression = 'task'})) {
      $bc = ''; if ($s.ctx -ge 85) { $bc = 'vh' } elseif ($s.ctx -ge 60) { $bc = 'hi' }
      $hot = ''; if ($s.ctx -ge 85) { $hot = 'hot' }
      $cx = LastEvent $s 'mcp' '|codex|'; $cxs = ''; if ($cx) { $p = $cx -split '\|'; $cxs = " · codex $($p[2])" }
      [void]$sb.Append("<div class=`"tile $hot`" title=`"$($s.sid) · $(Esc $s.cwd)`"><div class=`"h`"><span class=`"t`">$(Esc $s.task)</span>$(Chip $s.project)</div><div class=`"m`"><span class=`"dot d-$($s.state)`"></span> $(Esc $s.state) $(Age $s.stateAt) · $(Esc $s.model)$cxs</div><div class=`"bar`"><i class=`"$bc`" style=`"width:$($s.ctx)%`"></i></div><div class=`"f`"><span>ctx $($s.ctx)%</span><span>`$$([math]::Round($s.cost,1))</span></div></div>")
    }
    [void]$sb.Append('</div>')
  }
  # details: closed/dead, unread, layers
  if ($gone.Count) {
    [void]$sb.Append("<details><summary>已關或沒心跳的窗($($gone.Count))— 未經 /exit 關掉的窗會留在這裡;確認已交接後可 butler-live -Prune</summary><ul>")
    foreach ($s in ($gone | Sort-Object -Property @{Expression = 'updated'; Descending = $true })) {
      $g = GitOf $env $s.cwd; $extra = ''; if ($g -and $g.unpushed -ne $null -and $g.unpushed -gt 0) { $extra = " · <span class=crit>未 push $($g.unpushed)</span>" }
      $pl = @(Files "$PM\tmp" "primer-$($s.task)*.md" | Sort-Object { [IO.File]::GetLastWriteTime($_) }); $cc = ''
      if ($pl.Count -and $s.task -match '^T-') { $cc = " · <code>$(Esc "powershell -File $PM\core\tools\butler-launch.ps1 -Task $($s.task) -Project $($s.project) -Model $($BUTLER.default_model) -Primer $($pl[-1])")</code>" }
      $how = '沒心跳'; if ($s.state -eq 'closed') { $how = "closed($($s.closedReason))" }
      [void]$sb.Append("<li><b>$(Esc $s.task)</b> $(Chip $s.project) $how · 最後 $(Clock $s.updated)$extra$cc</li>")
    }
    [void]$sb.Append('</ul></details>')
  }
  if ($unread.Count) {
    [void]$sb.Append("<details><summary>reply 未確認讀取($($unread.Count))— $($MgrName)寫了、還沒看到對應窗用 Read 開過</summary><ul>")
    foreach ($r in ($unread | Sort-Object sec -Descending)) { $c = ''; if ($r.sec -gt 1800) { $c = 'crit' }; [void]$sb.Append("<li><b>$(Esc $r.task)</b> $(Esc $r.file) <span class=`"$c`">$($r.age)</span></li>") }
    [void]$sb.Append('</ul></details>')
  }
  if ($layers.Count) {
    [void]$sb.Append("<details><summary>共用層動檔(3 小時內)</summary><ul>")
    foreach ($k in $layers.Keys) { $t = @($layers[$k].Keys); [void]$sb.Append("<li><b>$(Esc $k)</b> $(Esc ($t -join ' · '))</li>") }
    [void]$sb.Append('</ul></details>')
  }
  [void]$sb.Append('</div><div>')
  # ---- right column ----
  [void]$sb.Append("<h2>checkout 占用<small>git 資料 $envAt</small></h2><div class=`"occ`">")
  foreach ($gk in $projectKeys) {
    $ss = @(); if ($byProject.ContainsKey($gk)) { $ss = $byProject[$gk] }; $cls = 'free'; if ($ss.Count -ge 2) { $cls = 'multi' } elseif ($ss.Count -eq 1) { $cls = 'held' }
    $gi = $null; if ($projectDirs.ContainsKey($gk)) { $gi = GitOf $env $projectDirs[$gk] }
    $names = @(); foreach ($a in $ss) { $names += $a.task }; $line2 = '空'; if ($names.Count) { $line2 = ($names -join ' · ') }
    $line4 = ''; if ($gi -and $gi.branch) { $line4 = (Esc $gi.branch); if ($gi.unpushed -ne $null -and $gi.unpushed -gt 0) { $line4 += " <span class=crit>+$($gi.unpushed) 未推</span>" } }
    $multi = ''; if ($ss.Count -ge 2) { $multi = ' <span class=crit>同專案多窗</span>' }
    [void]$sb.Append("<div class=`"$cls`" style=`"border-left:4px solid $(ProjectColor $gk)`"><b>$(Esc $gk) <span class=dim style=`"font-weight:400`">$(Esc $(if($projects[$gk] -and $projects[$gk] -ne '待填'){$projects[$gk]}else{''}))</span></b>$(Esc $line2)$multi<br><span class=dim>$line4</span></div>")
  }
  [void]$sb.Append('</div>')
  [void]$sb.Append("<h2>閘門 / 收件</h2><div class=`"kv`"><span>reports/inbox</span><span class=`"$(if($inbox){'warn'})`">$inbox 份未收</span><span>requests 未結(14 天內)</span><span>$reqs</span><span>程序</span><span class=`"$(if($storm){'crit'})`">claude $procs · bash $nBash · taskkill $nKill · conhost $nCon</span></div>")
  [void]$sb.Append('<h2>MCP / codex<small>最後一次呼叫</small></h2><div class="kv">')
  if ($mcpRows.Count -eq 0) { [void]$sb.Append('<span class=dim>無</span><span class=dim>尚無 MCP 呼叫紀錄</span>') }
  foreach ($m in $mcpRows) { $c = 'ok'; if ($m.res -eq 'err') { $c = 'crit' }; [void]$sb.Append("<span>$(Esc $m.task) $(Esc $m.srv)</span><span class=`"$c`">$($m.res) $($m.at) <span class=dim>$(Esc $m.detail)</span></span>") }
  [void]$sb.Append('</div>')
  [void]$sb.Append("</div></div><div class=`"foot`">live/ $($sessions.Count) 窗 · 心跳逾 $DEAD_AFTER s 且對不到 claude 程序 = 沒心跳 · 面板每 $Interval s · git 每 $COLLECT_EVERY s 背景收集(CPU>$CPU_GATE% 略過 git)· 停止:建立 tmp\butler-live.stop</div></body></html>")
  WriteAtomic $OUT $sb.ToString()
  return "$((Get-Date).ToString('HH:mm:ss')) 在飛 $($active.Count) 等你 $($wait.Count) 等權限 $perm 沒心跳 $($gone.Count) 快compact $($hi.Count) 未讀reply $($unread.Count) storm=$storm env $envAt build $($script:T.ElapsedMilliseconds)ms"
}

# ---------------- snapshots (P4): recovery list at startup, wrap-up at 17:30 ----------------
function Snapshot($kind) {
  $sessions = @(LoadSessions); $env = LoadEnv; $now = NowEpoch
  $dead = @($sessions | Where-Object { $_.state -eq 'dead' }); $wait = @($sessions | Where-Object { $_.state -in 'waiting', 'idle' })
  $lines = @("# PM $kind 快照 $((Get-Date).ToString('yyyy-MM-dd HH:mm'))", '')
  $lines += "## 等 user($($wait.Count))"; foreach ($s in $wait) { $w = $s.message; if (-not $w -or $w -like 'Claude is waiting*') { $w = $s.lastMsg }; $lines += "- $($s.task) $($s.project) · $($s.state)/$($s.notif) $(Age $s.stateAt) · $w" }
  $lines += ''; $lines += "## 沒心跳的窗($($dead.Count))"
  foreach ($s in $dead) {
    $g = GitOf $env $s.cwd; $gi = ''; if ($g) { $gi = " · $($g.branch) 未 push $($g.unpushed) · $($g.sub)" }
    $pl = @(Files "$PM\tmp" "primer-$($s.task)*.md"); $pr = ''; if ($pl.Count) { $pr = " · primer $($pl[-1])" }
    $rep = @(); foreach ($fp in Files "$PM\coordination\replies" "$($s.task)-*.md") { $rep += [IO.Path]::GetFileName($fp) }
    $lines += "- $($s.task) $($s.project) · cwd $($s.cwd) · 最後心跳 $(Clock $s.updated)$gi$pr"
    if ($rep.Count) { $lines += "  - replies:" + ($rep -join ', ') }
    $stf = "$PM\coordination\status\$($s.task).status.md"; if ([IO.File]::Exists($stf)) { $sl = [IO.File]::ReadAllLines($stf, [Text.Encoding]::UTF8); if ($sl.Count) { $lines += "  - status 末行:" + $sl[-1] } }
  }
  $lines += ''; $lines += "## 全部視窗($($sessions.Count))"; foreach ($s in ($sessions | Sort-Object task)) { $lines += "- $($s.task) $($s.project) $($s.model) ctx $($s.ctx)% `$$([math]::Round($s.cost,2)) $($s.state)" }
  $f = "$PM\tmp\$kind-$((Get-Date).ToString('yyyy-MM-dd')).md"
  [IO.File]::WriteAllText($f, ($lines -join "`n") + "`n", $U8); return $f
}

# plugins (personal\plugins\*\data.ps1 + plugin_dirs): loaded here so they can use every function above; script scope on purpose
foreach ($bpf in (Get-ButlerPluginFiles 'data.ps1' $PM)) { try { . $bpf } catch { Set-ButlerPluginError $bpf $_ } }
if ($MyInvocation.InvocationName -eq '.') { return }   # dot-sourced for testing: load functions only
if (-not [IO.Directory]::Exists("$PM\tmp")) { [IO.Directory]::CreateDirectory("$PM\tmp") | Out-Null }
if ($Collect) { RunCollector; exit 0 }
if ($Prune) { $n = 0; $now = NowEpoch; foreach ($fp in Files $LIVE '*.usage') { $u = ReadKv $fp; $sid = [IO.Path]::GetFileNameWithoutExtension($fp); $st = ReadKv "$LIVE\$sid.state"; $upd = $u.updated_at -as [long]; if (($now - $upd) -gt 86400 -or ($st.state -eq 'closed' -and ($now - ($st.state_at -as [long])) -gt 7200)) { foreach ($x in 'usage', 'state', 'session', 'events') { if ([IO.File]::Exists("$LIVE\$sid.$x")) { [IO.File]::Delete("$LIVE\$sid.$x") } }; $n++; Write-Output "pruned $($u.task) $sid" } }; Write-Output "pruned $n sessions"; exit 0 }
if ($Open) { Start-Process $OUT -ErrorAction SilentlyContinue }
if ($Loop) {
  $host.UI.RawUI.WindowTitle = 'PM live'
  if ([IO.File]::Exists($STOP)) { [IO.File]::Delete($STOP) }
  try { $rf = Snapshot 'recovery'; Write-Host "recovery snapshot: $rf" } catch { Write-Host "snapshot error: $($_.Exception.Message)" -ForegroundColor Red }
  $wrapDone = ''
  while ($true) {
    if ([IO.File]::Exists($STOP)) { [IO.File]::Delete($STOP); Write-Host 'stop file seen, exiting'; break }
    $t0 = Get-Date
    $hm = $t0.ToString('HH:mm'); $dy = $t0.ToString('yyyy-MM-dd')
    if ($hm -ge '17:30' -and $hm -lt '17:40' -and $wrapDone -ne $dy) { try { $wf = Snapshot 'wrapup'; Write-Host "wrap-up snapshot: $wf" } catch {}; $wrapDone = $dy }
    try { Write-Host (Build); if (-not $NoCollector) { MaybeSpawnCollector } } catch { Write-Host "butler-live error: $($_.Exception.Message) @ $($_.InvocationInfo.ScriptLineNumber)" -ForegroundColor Red }
    $sl = $Interval - [int]((Get-Date) - $t0).TotalSeconds; if ($sl -lt 2) { $sl = 2 }
    Start-Sleep -Seconds $sl
  }
} else { Write-Output (Build); Write-Output "written: $OUT" }
