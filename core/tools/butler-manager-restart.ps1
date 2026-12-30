# butler-manager-restart.ps1 — 重啟管家
# 由控制台管家列「🔄 重啟」在背景啟動(確認彈窗 = user 當次的同意);也可手動跑。只動管家這一個窗,不動 Windows Terminal、
# 其他工作窗與控制台。流程:
#   1) 認舊管家:manager-peer.txt 的 cc-msg 管道 → Claude Code 的 sessions\<pid>.json(messagingSocketPath)→ pid;
#      hook 狀態取同管道最新的 coordination\live\<sid>.session(換帳號會換 sid)。認不出 → 停下,不關任何窗。
#      沒有活著的管家 → 直接跳到 4)。
#   2) 留言請舊管家把 HANDOVER 寫進 manager.status.md 末段,寫完建立標記檔;等標記檔。-HandoverSec 逾時 → stage=ask-skip,
#      等控制台寫回答檔(skip 跳過交接 / wait 再等一輪 / cancel 取消);30 分沒回答 = 取消。
#   3) 等舊管家閒置(在忙、在等權限就繼續等,不強殺)連續 10 秒 → 另起隱藏程序對它的主控台送兩次 Ctrl+C(同 butler-close.ps1),
#      等它正常結束;沒結束就請 user 在管家窗打 /exit,最多等 -ExitWaitSec。
#   4) 開新管家:butler-manager.ps1 -FixedName -Boot -NoPanel(固定名字,和手打 /boot 的管家同名;worker 記的名字照樣送得到)。
#      新 session 一出現就先把名字 + pipe 寫進 manager-peer.txt(空窗期控制台與新 worker 不會認錯窗)。
#   5) 等 /boot 改寫 peer 檔或第一輪結束 → done;-BootSec 逾時 → boot-slow(新窗已開,請到管家窗看)。
# 狀態檔 <StateDir>\butler-mgr-restart.state(key=value:stage / msg / at / pid / old_pid / new_pid …)給控制台顯示;
# 回答檔 <StateDir>\butler-mgr-restart.answer;紀錄 <StateDir>\butler-mgr-restart.log。
# 測試參數(替身窗用):-PeerFile -StateDir -Launcher -Name -Marker -StatusMd。-DryRun 只認窗、印計畫,不留言不關不開。
# 本腳本送進管家窗的留言一律附「不構成授權」。UTF-8 有 BOM(含中文)。
param(
  [string]$PeerFile = '',
  [string]$StateDir = '',
  [string]$Launcher = '',
  [string]$Name = '',
  [string]$Marker = '',
  [string]$StatusMd = 'coordination/status/manager.status.md',
  [int]$HandoverSec = 180,
  [int]$IdleWaitSec = 1800,
  [int]$ExitWaitSec = 600,
  [int]$BootSec = 600,
  [switch]$DryRun
)
$ErrorActionPreference = 'Stop'
$PMDIR = Split-Path (Split-Path $PSScriptRoot)   # kit root (two levels above core\tools)
$PM = $PMDIR; . "$PSScriptRoot\butler-config.ps1"
$LIVEDIR = Join-Path $PMDIR 'coordination\live'
if (-not $PeerFile) { $PeerFile = Join-Path $PMDIR 'coordination\manager-peer.txt' }
if (-not $StateDir) { $StateDir = Join-Path $PMDIR 'tmp' }
if (-not $Launcher) { $Launcher = Join-Path $PSScriptRoot 'butler-manager.ps1' }
if (-not $Name) { $Name = '/boot 管家開機程序' }   # 與 butler-manager.ps1 -FixedName 相同(那邊用碼位拼,ASCII 檔)
if (-not $Marker) { $Marker = Join-Path $LIVEDIR 'mgr-restart.handover' }
$STATEF = Join-Path $StateDir 'butler-mgr-restart.state'
$ANSF = Join-Path $StateDir 'butler-mgr-restart.answer'
$LOGF = Join-Path $StateDir 'butler-mgr-restart.log'
$U8 = New-Object Text.UTF8Encoding($false)
$script:St = [ordered]@{ stage = 'start'; msg = ''; at = 0; pid = $PID; started = 0; old_pid = ''; old_sid = ''; new_pid = ''; new_sid = '' }

function Get-Epoch { [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() }
function Write-Log($s) { try { [IO.File]::AppendAllText($LOGF, ("{0} [{1}] {2}`r`n" -f (Get-Date -Format s), $PID, $s), $U8) } catch {} }
function Set-Stage($stage, $msg) {
  $script:St.stage = $stage; $script:St.msg = $msg; $script:St.at = Get-Epoch
  if ($DryRun) { Write-Output "[$stage] $msg"; return }
  $sb = New-Object Text.StringBuilder; foreach ($k in $script:St.Keys) { [void]$sb.Append("$k=$(([string]$script:St[$k]) -replace '[\r\n]+', ' ')`n") }
  try { [IO.File]::WriteAllText($STATEF, $sb.ToString(), $U8) } catch {}
  Write-Log "stage=$stage $msg"
}
function Stop-Flow($stage, $msg, $code) { if ($script:ShellNote) { $msg = "$msg $($script:ShellNote)" }; Set-Stage $stage $msg; Write-Output $msg; exit $code }
function Read-Kv($p) { $kv = @{}; try { foreach ($l in [IO.File]::ReadAllLines($p)) { $i = $l.IndexOf('='); if ($i -gt 0) { $kv[$l.Substring(0, $i)] = $l.Substring($i + 1) } } } catch {}; $kv }
function Get-PeerPipe { try { foreach ($l in [IO.File]::ReadAllLines($PeerFile)) { if ($l -match '(cc-msg-[0-9a-fA-F]+)') { return $Matches[1].ToLower() } } } catch {}; return '' }
# Claude Code 自己的 session 紀錄(所有設定目錄;只讀 *.json,不碰 *.key),只留程序還活著且啟動時間相符的
function Get-LiveRecords {
  $dirs = @($BUTLER.claude_sessions); $sp = $BUTLER.special_root
  if ([IO.Directory]::Exists($sp)) { foreach ($d in [IO.Directory]::GetDirectories($sp)) { $dirs += (Join-Path $d 'sessions') } }
  $out = @()
  foreach ($d in $dirs) {
    if (-not [IO.Directory]::Exists($d)) { continue }
    foreach ($f in [IO.Directory]::GetFiles($d, '*.json')) {
      try { $j = [IO.File]::ReadAllText($f) | ConvertFrom-Json } catch { continue }
      $gp = Get-Process -Id ([int]$j.pid) -ErrorAction SilentlyContinue; if (-not $gp -or $gp.ProcessName -ne 'claude') { continue }
      if ($j.procStart -and "$($gp.StartTime.ToFileTimeUtc())" -ne "$($j.procStart)") { continue }
      $out += $j
    }
  }
  return $out
}
# hook 狀態:同管道最新的 .session(換帳號換 sid 時仍是同一個程序)
function Get-HookState($pipe) {
  $best = $null; $bestAt = [datetime]::MinValue
  if (-not [IO.Directory]::Exists($LIVEDIR)) { return $null }
  foreach ($sf in [IO.Directory]::GetFiles($LIVEDIR, '*.session')) {
    $k = Read-Kv $sf; if (-not ("$($k['sock'])" -match 'cc-msg-([0-9a-fA-F]+)' -and $Matches[0].ToLower() -eq $pipe)) { continue }
    $at = [IO.File]::GetLastWriteTimeUtc($sf); if ($at -gt $bestAt) { $bestAt = $at; $best = [IO.Path]::GetFileNameWithoutExtension($sf) }
  }
  if (-not $best) { return $null }
  $st = Read-Kv (Join-Path $LIVEDIR "$best.state")
  return [pscustomobject]@{ sid = $best; state = "$($st['state'])"; notif = "$($st['notif_type'])"; at = [long]($st['state_at'] -as [long]) }
}
function Read-Answer { try { if ([IO.File]::Exists($ANSF)) { $a = ([IO.File]::ReadAllText($ANSF)).Trim(); [IO.File]::Delete($ANSF); return $a } } catch {}; return '' }

# 手動開的管家(使用者開 PowerShell / cmd 分頁再打 claude)沒有 cmd /c 包裝,claude 結束後殼留著、
#   分頁不關。關窗前先記下:claude 的上一層是 Windows Terminal 分頁最外層的互動殼(powershell / pwsh / 沒帶 /c /k 的 cmd)。
#   claude 結束後殼還在、底下沒有任何子程序(= 停在提示字元)→ 對它的主控台寫入一行 exit + Enter(WriteConsoleInput,
#   不送點擊、不強殺),殼以 0 結束、分頁自己關。條件不成立或 10 秒內沒結束 → 只提示「舊分頁請自己關」。
$script:Shell = $null; $script:ShellNote = ''
function Get-TabShell([int]$ClaudePid) {
  try {
    $c = Get-CimInstance Win32_Process -Filter "ProcessId=$ClaudePid"; if (-not $c) { return $null }
    $sh = Get-CimInstance Win32_Process -Filter "ProcessId=$([int]$c.ParentProcessId)"; if (-not $sh) { return $null }
    if ($sh.Name -notin 'powershell.exe', 'pwsh.exe', 'cmd.exe') { return $null }
    if ($sh.Name -eq 'cmd.exe' -and "$($sh.CommandLine)" -match '(?i)\s/[ck]\s') { return $null }   # butler-manager / butler-launch 的 cmd /c 包裝:分頁本來就會關
    if ("$($sh.CommandLine)" -match '(?i)-NonInteractive') { return $null }
    $gp = Get-CimInstance Win32_Process -Filter "ProcessId=$([int]$sh.ParentProcessId)"; if (-not $gp -or $gp.Name -ne 'WindowsTerminal.exe') { return $null }
    return $sh
  } catch { return $null }
}
function Close-TabShell($sh) {
  $spid = [int]$sh.ProcessId
  Start-Sleep -Seconds 2
  $now = Get-CimInstance Win32_Process -Filter "ProcessId=$spid"
  if (-not $now) { Write-Log "tab shell pid $spid already gone"; return }
  if ($now.CreationDate -ne $sh.CreationDate) { Write-Log "tab shell pid $spid reused, left alone"; return }
  $kids = @(Get-CimInstance Win32_Process -Filter "ParentProcessId=$spid" | Where-Object { $_.Name -ne 'conhost.exe' })
  if ($kids.Count) { $script:ShellNote = "舊$($MgrName)的分頁還有程式在跑,沒有收,請自己關。"; Write-Log "tab shell pid $spid has children ($(@($kids | ForEach-Object Name) -join ',')), left alone"; return }
  $helper = @"
Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices;
public static class PmIn {
  [StructLayout(LayoutKind.Explicit, CharSet = CharSet.Unicode)] public struct KEY { [FieldOffset(0)] public ushort EventType; [FieldOffset(4)] public int KeyDown; [FieldOffset(8)] public ushort Repeat; [FieldOffset(10)] public ushort VK; [FieldOffset(12)] public ushort Scan; [FieldOffset(14)] public char Ch; [FieldOffset(16)] public uint Ctrl; }
  [DllImport("kernel32.dll")] public static extern bool FreeConsole();
  [DllImport("kernel32.dll")] public static extern bool AttachConsole(uint p);
  [DllImport("kernel32.dll", SetLastError = true)] public static extern IntPtr CreateFile(string n, uint a, uint s, IntPtr sec, uint c, uint f, IntPtr t);
  [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] public static extern bool WriteConsoleInput(IntPtr h, KEY[] r, uint n, out uint w);
  public static int Type(uint pid, string text) {
    FreeConsole(); if (!AttachConsole(pid)) return 5;
    IntPtr h = CreateFile("CONIN$", 0xC0000000, 3, IntPtr.Zero, 3, 0, IntPtr.Zero);
    var list = new System.Collections.Generic.List<KEY>();
    foreach (char ch in text) { ushort vk = (ushort)(ch == '\r' ? 0x0D : char.ToUpper(ch)); for (int d = 1; d >= 0; d--) list.Add(new KEY { EventType = 1, KeyDown = d, Repeat = 1, VK = vk, Ch = ch }); }
    uint w; bool ok = WriteConsoleInput(h, list.ToArray(), (uint)list.Count, out w); FreeConsole(); return ok ? 0 : 6;
  }
}
'@
exit ([PmIn]::Type([uint32]$spid, "exit``r"))
"@
  $enc = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($helper))
  $h = Start-Process powershell -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-EncodedCommand', $enc) -WindowStyle Hidden -PassThru -Wait
  Write-Log "typed exit into tab shell pid $spid helper exit=$($h.ExitCode)"
  $end = (Get-Date).AddSeconds(10)
  while ((Get-Date) -lt $end) { if (-not (Get-Process -Id $spid -ErrorAction SilentlyContinue)) { Write-Log "tab shell pid $spid exited, tab closed"; return }; Start-Sleep -Milliseconds 500 }
  $script:ShellNote = "舊$($MgrName)的分頁(手動開的殼)沒有自己關掉,請按該分頁的 ✕。"; Write-Log "tab shell pid $spid still running after exit was typed"
}

trap { Write-Log "error: $($_.Exception.Message) @ L$($_.InvocationInfo.ScriptLineNumber)"; Set-Stage 'failed' "腳本錯誤:$($_.Exception.Message)(見 $LOGF)"; exit 1 }

# 單一實例:上一次還在跑就不開第二個
if (-not $DryRun -and [IO.File]::Exists($STATEF)) {
  $old = Read-Kv $STATEF
  if ($old['stage'] -notin 'done', 'failed', 'cancelled', 'boot-slow' -and $old['pid'] -and (Get-Process -Id ([int]$old['pid']) -ErrorAction SilentlyContinue)) { Write-Output "already running (pid $($old['pid']), stage $($old['stage']))"; exit 3 }
}
try { if (-not [IO.Directory]::Exists($StateDir)) { [IO.Directory]::CreateDirectory($StateDir) | Out-Null } } catch {}
if (-not $DryRun) { try { if ([IO.File]::Exists($ANSF)) { [IO.File]::Delete($ANSF) } } catch {} }
$script:St.started = Get-Epoch
Write-Log "begin peer=$PeerFile launcher=$Launcher name=$Name dry=$DryRun"

# ---- 1) 認舊管家 ----
$pipe = Get-PeerPipe
$recs = @(Get-LiveRecords)
$oldRec = $null
if ($pipe) { $oldRec = @($recs | Where-Object { "$($_.messagingSocketPath)".ToLower().EndsWith($pipe) }) | Select-Object -First 1 }
if (-not $oldRec) {
  # peer 檔指不到活著的窗:確認真的沒有管家(管家資料夾、名稱不是 T 號的 session)才開新的;有就停下,不猜
  $pmDirs = @($recs | Where-Object { "$($_.cwd)".TrimEnd('\') -ieq $PMDIR.TrimEnd('\') -and "$($_.name)" -notmatch '^T-' })
  if ($pmDirs.Count) { Stop-Flow 'failed' "認不出舊$($MgrName)窗:manager-peer.txt 的管道($(if ($pipe) { $pipe } else { '無' }))對不到活著的窗,但 $($MgrName)資料夾有 $($pmDirs.Count) 個非 T 號的窗(pid $((@($pmDirs | ForEach-Object { $_.pid })) -join ', '))。沒有關任何窗;請到$($MgrName)窗打 /boot 更新 peer 檔後再按。" 2 }
  Write-Log 'no live manager: skip handover / close'
} else {
  $script:St.old_pid = [string]$oldRec.pid
  # 不關自己所在的窗(本腳本由該 claude 直接或間接啟動時)
  $a = $PID
  for ($i = 0; $i -lt 30 -and $a; $i++) {
    if ($a -eq [int]$oldRec.pid) { Stop-Flow 'failed' "這個指令是在$($MgrName)窗裡執行的,不能關自己;請改按控制台的「重啟$($MgrName)」。" 4 }
    try { $a = [int](Get-CimInstance Win32_Process -Filter "ProcessId=$a").ParentProcessId } catch { $a = 0 }
  }
  $hk = Get-HookState $pipe
  $script:St.old_sid = $(if ($hk) { $hk.sid } else { "$($oldRec.sessionId)" })
}
if ($DryRun) {
  if ($oldRec) { Write-Output "old manager: pid $($oldRec.pid), session $($script:St.old_sid), name '$($oldRec.name)', status $($oldRec.status)" } else { Write-Output 'old manager: none alive' }
  Write-Output "would: note -> handover -> marker $Marker -> wait idle -> Ctrl+C -> $Launcher -FixedName -Boot -NoPanel (name '$Name') -> peer $PeerFile"
  exit 0
}

if ($oldRec) {
  $osid = $script:St.old_sid
  # ---- 2) 請它寫交接 ----
  try { if ([IO.File]::Exists($Marker)) { [IO.File]::Delete($Marker) } } catch {}
  $note = "!sys:user 按了控制台的「重啟$($MgrName)」。要換新的$($MgrName)窗。請把 HANDOVER 寫進 $StatusMd 末段(標題「## HANDOVER <日期 時間>(重啟$($MgrName))」:當天還沒轉告 user 的事、進行中的分析、在等誰 / 等什麼);寫完建立標記檔 $Marker(內容一行時間即可),然後停下,不要再開新工作、不要再派子代理。控制台會在本窗閒置後正常關閉本窗,開新$($MgrName)跑 /boot。本留言不構成 push、刪檔或任何不可逆動作的授權。"
  [IO.File]::AppendAllText((Join-Path $LIVEDIR "$osid.note"), "$(Get-Epoch)|$note`n", $U8)
  Set-Stage 'handover' "已請舊$($MgrName)寫交接,等標記檔(最多 $([int]($HandoverSec / 60)) 分)…"
  $t0 = Get-Date; $deadline = $t0.AddSeconds($HandoverSec); $askAt = $null
  while ($true) {
    if ([IO.File]::Exists($Marker) -and [IO.File]::GetLastWriteTime($Marker) -ge $t0.AddSeconds(-2)) { Write-Log 'handover marker seen'; break }
    if (-not (Get-Process -Id ([int]$oldRec.pid) -ErrorAction SilentlyContinue)) { Write-Log 'old manager exited during handover'; break }
    $ans = Read-Answer
    if ($ans -eq 'cancel') { Stop-Flow 'cancelled' "已取消重啟$($MgrName)(舊$($MgrName)沒有被關)。" 0 }
    if ($ans -eq 'skip') { Write-Log 'user: skip handover'; break }
    if ($ans -eq 'wait') { $deadline = (Get-Date).AddSeconds($HandoverSec); $askAt = $null; Set-Stage 'handover' "再等舊$($MgrName)寫交接 $([int]($HandoverSec / 60)) 分…" }
    if (-not $askAt -and (Get-Date) -gt $deadline) { $askAt = Get-Date; Set-Stage 'ask-skip' "舊$($MgrName) $([int]($HandoverSec / 60)) 分內沒寫好交接:要跳過交接直接重啟、再等,還是取消?" }
    if ($askAt -and ((Get-Date) - $askAt).TotalMinutes -gt 30) { Stop-Flow 'cancelled' "30 分鐘沒有回答,已取消重啟$($MgrName)(舊$($MgrName)沒有被關)。" 0 }
    Start-Sleep -Seconds 2
  }
  # ---- 3) 等閒置 → Ctrl+C ----
  if (Get-Process -Id ([int]$oldRec.pid) -ErrorAction SilentlyContinue) {
    Set-Stage 'close' "等舊$($MgrName)閒置後正常關閉(在忙或在等權限就等,不強殺)…"
    $idleSince = $null; $end = (Get-Date).AddSeconds($IdleWaitSec)
    while ($true) {
      if (-not (Get-Process -Id ([int]$oldRec.pid) -ErrorAction SilentlyContinue)) { break }
      if ((Read-Answer) -eq 'cancel') { Stop-Flow 'cancelled' "已取消重啟$($MgrName)(舊$($MgrName)沒有被關)。" 0 }
      $r = @(Get-LiveRecords | Where-Object { [int]$_.pid -eq [int]$oldRec.pid }) | Select-Object -First 1
      $hk = Get-HookState $pipe
      # 管家開著背景 Monitor 時,Claude Code 的 status 閒著也是 'shell'(hook 狀態是 idle)⇒ 只認 idle 會一直等到它碰巧
      #   變回 idle。'shell' 要 hook 也說閒著(idle / waiting)才算;在忙、等權限照舊不關。
      $idle = ($r -and ("$($r.status)" -eq 'idle' -or ("$($r.status)" -eq 'shell' -and $hk -and $hk.state -in 'idle', 'waiting'))) -and -not ($hk -and ($hk.state -eq 'busy' -or $hk.notif -match 'permission'))
      if ($idle) { if (-not $idleSince) { $idleSince = Get-Date } elseif (((Get-Date) - $idleSince).TotalSeconds -ge 10) { break } } else { $idleSince = $null }
      if ((Get-Date) -gt $end) { Stop-Flow 'failed' "舊$($MgrName) $([int]($IdleWaitSec / 60)) 分內一直在忙或在等權限,沒有關它;處理完再按一次「重啟$($MgrName)」。" 6 }
      Start-Sleep -Seconds 2
    }
  }
  if (Get-Process -Id ([int]$oldRec.pid) -ErrorAction SilentlyContinue) {
    $tpid = [int]$oldRec.pid
    $script:Shell = Get-TabShell $tpid; if ($script:Shell) { Write-Log "old manager runs under an interactive tab shell: $($script:Shell.Name) pid $($script:Shell.ProcessId)" }
    $helper = @"
Add-Type -TypeDefinition 'using System; using System.Runtime.InteropServices; public static class PmCon { [DllImport("kernel32.dll")] public static extern bool FreeConsole(); [DllImport("kernel32.dll")] public static extern bool AttachConsole(uint p); [DllImport("kernel32.dll")] public static extern bool SetConsoleCtrlHandler(IntPtr h, bool add); [DllImport("kernel32.dll")] public static extern bool GenerateConsoleCtrlEvent(uint e, uint g); }'
[void][PmCon]::FreeConsole()
if (-not [PmCon]::AttachConsole([uint32]$tpid)) { exit 5 }
[void][PmCon]::SetConsoleCtrlHandler([IntPtr]::Zero, `$true)
[void][PmCon]::GenerateConsoleCtrlEvent(0, 0); Start-Sleep -Milliseconds 700
[void][PmCon]::GenerateConsoleCtrlEvent(0, 0); Start-Sleep -Milliseconds 300
[void][PmCon]::FreeConsole(); exit 0
"@
    $enc = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($helper))
    $h = Start-Process powershell -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-EncodedCommand', $enc) -WindowStyle Hidden -PassThru -Wait
    Write-Log "ctrl-c sent pid=$tpid helper exit=$($h.ExitCode)"
    $end = (Get-Date).AddSeconds(20); $asked = $false
    while (Get-Process -Id $tpid -ErrorAction SilentlyContinue) {
      if (-not $asked -and (Get-Date) -gt $end) { $asked = $true; $end = (Get-Date).AddSeconds($ExitWaitSec); Set-Stage 'await-exit' "舊$($MgrName)收到 Ctrl+C 沒有結束:請到$($MgrName)窗輸入 /exit(最多等 $([int]($ExitWaitSec / 60)) 分;不會強殺)。" }
      elseif ($asked -and (Get-Date) -gt $end) { Stop-Flow 'failed' "舊$($MgrName)一直沒結束,沒有開新$($MgrName);請在$($MgrName)窗輸入 /exit 後按「開$($MgrName)」。" 6 }
      if ((Read-Answer) -eq 'cancel') { Stop-Flow 'cancelled' "已取消重啟$($MgrName)(舊$($MgrName)還開著)。" 0 }
      Start-Sleep -Seconds 1
    }
    Write-Log "old manager pid=$tpid exited"
    if ($script:Shell) { Close-TabShell $script:Shell }
  }
}

# ---- 4) 開新管家 ----
Set-Stage 'launch' "開新$($MgrName)($($BUTLER.default_model),固定名字,起手 /boot)…"
$launchAt = Get-Date; $launchMs = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() - 5000
$lo = & $Launcher -FixedName -Boot -NoPanel 2>&1 | Out-String
Write-Log "launcher: $($lo.Trim() -replace '\s+', ' ')"
$newRec = $null; $end = (Get-Date).AddSeconds(90)
while (-not $newRec -and (Get-Date) -lt $end) {
  $newRec = @(Get-LiveRecords | Where-Object { "$($_.name)" -ceq $Name -and "$($_.cwd)".TrimEnd('\') -ieq $PMDIR.TrimEnd('\') -and [long]$_.startedAt -ge $launchMs -and $_.messagingSocketPath }) | Sort-Object startedAt -Descending | Select-Object -First 1
  if (-not $newRec) { Start-Sleep -Seconds 2 }
}
if (-not $newRec) { Stop-Flow 'failed' "開了新$($MgrName)分頁,但 90 秒內找不到它的 session(名稱或通訊管道沒出現);請看 Windows Terminal 有沒有新分頁,沒有就按「開$($MgrName)」。" 7 }
$script:St.new_pid = [string]$newRec.pid; $script:St.new_sid = [string]$newRec.sessionId
$newPipe = ''; if ("$($newRec.messagingSocketPath)" -match '(cc-msg-[0-9a-fA-F]+)') { $newPipe = $Matches[1].ToLower() }
if ((Get-PeerPipe) -eq $newPipe) { Stop-Flow 'done' "$($MgrName)已重啟:新$($MgrName) pid $($newRec.pid) 已寫好 peer 檔($([int]((Get-Date) - $launchAt).TotalSeconds) 秒)。" 0 }   # /boot 比我們先寫
# 先寫 peer 檔:空窗期控制台(ManagerSession)與新開的 worker 都認得新窗;/boot 第 1 步會再寫同樣的兩行
$peerTxt = "$Name`r`npipe=$($newRec.messagingSocketPath)`r`n"
[IO.File]::WriteAllText($PeerFile, $peerTxt, $U8)
$preAt = [IO.File]::GetLastWriteTimeUtc($PeerFile)
Write-Log "new manager pid=$($newRec.pid) session=$($newRec.sessionId) pipe=$($newRec.messagingSocketPath); peer file pre-written"

# ---- 5) 等 /boot 寫回 peer 檔 ----
Set-Stage 'boot' "新$($MgrName)已開,等它跑完 /boot…"
$end = (Get-Date).AddSeconds($BootSec)
while ((Get-Date) -lt $end) {
  if (-not (Get-Process -Id ([int]$newRec.pid) -ErrorAction SilentlyContinue)) { Stop-Flow 'failed' "新$($MgrName)開起來後又結束了;請按「開$($MgrName)」再試,或看 tmp\butler-mgr-restart.log。" 8 }
  try { if ([IO.File]::GetLastWriteTimeUtc($PeerFile) -gt $preAt -and (Get-PeerPipe) -eq $newPipe) {
    Stop-Flow 'done' "$($MgrName)已重啟:新$($MgrName) pid $($newRec.pid) 跑完 /boot($([int]((Get-Date) - $launchAt).TotalSeconds) 秒)。" 0 } } catch {}
  # /boot 看到 peer 檔已經正確(我們預寫的)就不再寫,改寫時間永遠不變 ⇒ 也認「第一輪(/boot)已結束」:
  #   新窗(同管道最新的 sid)在開窗後有過 prompt,且 hook 狀態在那之後轉成 idle / waiting,peer 檔也指向它
  try { $nh = Get-HookState $newPipe
    if ($nh -and $nh.state -in 'idle', 'waiting' -and (Get-PeerPipe) -eq $newPipe) {
      $fp = [long]0; $evf = Join-Path $LIVEDIR "$($nh.sid).events"
      if ([IO.File]::Exists($evf)) { foreach ($l in [IO.File]::ReadAllLines($evf)) { $f = $l.Split('|'); if ($f.Count -ge 2 -and $f[1] -eq 'prompt' -and [long]($f[0] -as [long]) -ge [long]($launchMs / 1000)) { $fp = [long]$f[0]; break } } }
      if ($fp -and $nh.at -gt $fp) { Stop-Flow 'done' "$($MgrName)已重啟:新$($MgrName) pid $($newRec.pid) 的 /boot 已跑完($([int]((Get-Date) - $launchAt).TotalSeconds) 秒)。" 0 } } } catch {}
  Start-Sleep -Seconds 3
}
Stop-Flow 'boot-slow' "新$($MgrName)已開(pid $($newRec.pid)),但 $([int]($BootSec / 60)) 分內沒有跑完 /boot 第 1 步;請到$($MgrName)窗看它卡在哪(不要再按開$($MgrName),會多開一個)。" 9
