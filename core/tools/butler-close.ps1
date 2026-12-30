# butler-close.ps1 -: close a worker window cleanly. Sends Ctrl+C twice to the console of that window's
# claude.exe (AttachConsole + GenerateConsoleCtrlEvent from a separate hidden process), so Claude Code exits normally: the
# SessionEnd hook writes state=closed and Windows Terminal closes the tab. No forced kill (taskkill leaves a dead
# "process exited" tab); if the window does not exit within -WaitSec, it reports so and the user types /exit there.
# Use ONLY after the manager's /close-window checks all passed (manager closes the window itself, then tells the user in one line) or
# the user asked to close it (the console's close button press is that agreement). ASCII only (PS 5.1, no BOM).
# Why the tab really disappears: butler-launch runs claude under a short-lived `cmd /d /s /c "claude ... & exit /b 0"`, so the tab's
# exit code is 0 and Windows Terminal closes it (a non-zero exit would leave a "[process exited with code N]" tab). The Ctrl+C events
# reach cmd too; tested: cmd survives them and still returns 0. Windows opened before this change have no wrapper and may leave a tab.
#   -Task T-xxx        required; matched against the session name Claude Code records (butler-launch passes --name <task>)
#   -SessionId <uuid>  optional; also require this exact session
#   -DryRun            identify and check only, send nothing
# Guards: exactly one live match; the process start time equals the recorded procStart (PID reuse); name must be T-<n>
# (the manager window has none); never this script's own ancestor; refuses while the window is busy or at a permission prompt.
# Exit codes: 0 closed (or dry run ok) | 1 error | 2 not found | 3 ambiguous | 4 busy / refused | 5 attach failed | 6 still running
param([Parameter(Mandatory)][string]$Task, [string]$SessionId = '', [switch]$DryRun, [int]$WaitSec = 15)
$ErrorActionPreference = 'Stop'
$LOGF = Join-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) 'tmp\butler-live-close.log'
$LIVEDIR = Join-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) 'coordination\live'
function Log($s) { try { [IO.File]::AppendAllText($LOGF, ("{0} butler-close {1} {2}`r`n" -f (Get-Date -Format s), $Task, $s)) } catch {} }
function Done($code, $msg) { Log "exit=$code $msg"; $msg; exit $code }
trap { Done 1 "error: $($_.Exception.Message)" }

if ($Task -notmatch '^T-\d+[A-Za-z]?$') { Done 4 "refused: '$Task' is not a worker task id (T-<number>); the manager window is never closed by this tool" }
if ($SessionId -and $SessionId -notmatch '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$') { Done 4 "refused: not a session id: $SessionId" }

# 1) running claude.exe launched with --name <task> (butler-launch always passes it; the manager window has no T-number name)
$pat = '--name\s+"?' + [regex]::Escape($Task) + '("|\s|$)'
$procs = @(Get-CimInstance Win32_Process -Filter "Name='claude.exe'" | Where-Object { $_.CommandLine -match $pat })
# 2) Claude Code's own session record (only some sessions have one; *.json only, never the *.key files), all config dirs
$PM = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent; . "$PSScriptRoot\butler-config.ps1"
$dirs = @($BUTLER.claude_sessions)
$sp = $BUTLER.special_root
if ([IO.Directory]::Exists($sp)) { foreach ($d in [IO.Directory]::GetDirectories($sp)) { $dirs += (Join-Path $d 'sessions') } }
$rec = @{}
foreach ($d in $dirs) {
  if (-not [IO.Directory]::Exists($d)) { continue }
  foreach ($f in [IO.Directory]::GetFiles($d, '*.json')) { try { $j = [IO.File]::ReadAllText($f) | ConvertFrom-Json; if ("$($j.name)" -eq $Task -or ("$($j.name)" -notmatch '^T-' -and "$((@(@($j.formerNames) | Where-Object { $_ -and "$($_.name)" -match '^T-' } | Sort-Object { [double]$_.until }) | Select-Object -Last 1).name)" -eq $Task)) { $rec["$($j.pid)"] = $j } } catch {} }
}
# a resumed window can come up as a fork that Claude Code renames (e.g. "Branched session (Branch)"); its record then
#   keeps the T id only in formerNames, and its statusline writes the new name as task=. Both are accepted above (record) and below
#   (hook state of the recorded session id), so the close flow still finds it.
# hook state files of this task that are not closed (coordination\live\<sid>.usage carries task=, <sid>.state carries state=)
function ReadKv($p) { $kv = @{}; try { foreach ($l in [IO.File]::ReadAllLines($p)) { $k = $l.IndexOf('='); if ($k -gt 0) { $kv[$l.Substring(0, $k)] = $l.Substring($k + 1) } } } catch {}; $kv }
$hooks = @()
if ([IO.Directory]::Exists($LIVEDIR)) {
  foreach ($u in [IO.Directory]::GetFiles($LIVEDIR, '*.usage')) {
    $s = [IO.Path]::GetFileNameWithoutExtension($u)
    if ((ReadKv $u)['task'] -ne $Task -and -not (@($rec.Values | Where-Object { "$($_.sessionId)" -eq $s }).Count)) { continue }
    $st = ReadKv (Join-Path $LIVEDIR "$s.state")
    if ($st['state'] -in 'closed', 'dead') { continue }
    $hooks += [pscustomobject]@{ sid = $s; state = "$($st['state'])"; notif = "$($st['notif_type'])" }
  }
}
$cands = @()
foreach ($p in $procs) {
  $gp = Get-Process -Id $p.ProcessId -ErrorAction SilentlyContinue; if (-not $gp) { continue }
  $j = $rec["$($p.ProcessId)"]
  if ($j) {
    if ("$($gp.StartTime.ToFileTimeUtc())" -ne "$($j.procStart)") { continue }   # PID reused by another process
    if ($SessionId -and "$($j.sessionId)" -ne $SessionId) { continue }
  }
  $cands += [pscustomobject]@{ pid = [int]$p.ProcessId; rec = $j }
}
if ($cands.Count -eq 0) { Done 2 "not found: no running window named $Task$(if ($SessionId) { " with session $SessionId" })" }
if ($cands.Count -gt 1) { Done 3 "ambiguous: $($cands.Count) running windows named $Task (pass -SessionId): $((@($cands | ForEach-Object { "$($_.pid)/$($_.rec.sessionId)" })) -join ', ')" }
$t = $cands[0]; $tpid = $t.pid
# session id + state: from the record when there is one, else from the single live hook state of this task
$hk = $null
if ($t.rec) { $sid = "$($t.rec.sessionId)"; $hk = @($hooks | Where-Object { $_.sid -eq $sid }) | Select-Object -First 1 }
else {
  $hs = @($hooks | Where-Object { -not $SessionId -or $_.sid -eq $SessionId })
  if ($hs.Count -ne 1) {
    # resumed and forked more than once: no session record and no T id in any name. Follow the window's messaging pipe. Pipes of this process = the .session of the
    #   --resume id on its command line (SessionStart source=resume rewrites it with the new process's pipe) + the pipe in the
    #   ACTIVE_WINDOWS row of this task. Every session on those pipes belongs to this one process; the newest SessionStart
    #   (.session write time) is the one running now.
    $pipes = @()
    $cl = [string](@($procs | Where-Object { [int]$_.ProcessId -eq $tpid } | Select-Object -First 1).CommandLine)
    if ($cl -match '--resume\s+"?([0-9a-f-]{36})') { $k0 = ReadKv (Join-Path $LIVEDIR "$($Matches[1]).session"); if ("$($k0['sock'])" -match 'cc-msg-([0-9a-fA-F]+)') { $pipes += $Matches[1].ToLower() } }
    $awf = Join-Path $PM 'ACTIVE_WINDOWS.md'
    if ([IO.File]::Exists($awf)) { foreach ($l in [IO.File]::ReadAllLines($awf)) { if ($l -match ('^\|\s*' + [regex]::Escape($Task) + '\s*\|')) { foreach ($m0 in [regex]::Matches($l, 'cc-msg-([0-9a-fA-F]+)')) { $pipes += $m0.Groups[1].Value.ToLower() } } } }
    $chain = @()
    if ($pipes.Count -and [IO.Directory]::Exists($LIVEDIR)) {
      foreach ($sf in [IO.Directory]::GetFiles($LIVEDIR, '*.session')) {
        $k1 = ReadKv $sf; if (-not ("$($k1['sock'])" -match 'cc-msg-([0-9a-fA-F]+)' -and $pipes -contains $Matches[1].ToLower())) { continue }
        $s1 = [IO.Path]::GetFileNameWithoutExtension($sf); $st1 = ReadKv (Join-Path $LIVEDIR "$s1.state")
        $chain += [pscustomobject]@{ sid = $s1; state = "$($st1['state'])"; notif = "$($st1['notif_type'])"; at = [IO.File]::GetLastWriteTimeUtc($sf) }
      }
    }
    $cur = @($chain | Sort-Object at | Select-Object -Last 1)
    if (-not $cur.Count -or $cur[0].state -in 'closed', 'dead' -or ($SessionId -and -not @($chain | Where-Object { $_.sid -eq $SessionId }).Count)) {
      Done 4 "refused: cannot tell the state of $Task ($($hs.Count) live hook states, no session record, $($chain.Count) sessions on its pipe); close it by typing /exit there"
    }
    $hs = @($cur[0]); Log "state via pipe: session $($cur[0].sid) is the newest of $($chain.Count) on the pipe of $Task"
  }
  $hk = $hs[0]; $sid = $hk.sid
}

# 3) never close our own window (this script running inside the target, directly or through child processes)
$a = $PID
for ($i = 0; $i -lt 30 -and $a; $i++) {
  if ($a -eq $tpid) { Done 4 "refused: $Task is the window running this command" }
  try { $a = [int](Get-CimInstance Win32_Process -Filter "ProcessId=$a").ParentProcessId } catch { $a = 0 }
}

# 4) not while it is working or waiting at a permission prompt (Claude Code's own status + the hook's state file)
if ($t.rec -and "$($t.rec.status)" -ne 'idle') { Done 4 "busy: $Task status is '$($t.rec.status)'; close it after it goes idle" }
if ($hk) {
  if ($hk.state -eq 'busy') { Done 4 "busy: hook state of $Task is busy; close it after it goes idle" }
  if ($hk.notif -match 'permission') { Done 4 "refused: $Task is waiting at a permission prompt" }
} elseif (-not $t.rec) { Done 4 "refused: no state known for $Task" }
if ($DryRun) { Done 0 "dry run ok: would close $Task (pid $tpid, session $sid)" }

# 5) Ctrl+C twice from a separate hidden process (a process can attach to only one console)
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
if ($h.ExitCode -eq 5) { Done 5 "attach failed: could not attach to the console of $Task (pid $tpid); type /exit in that window" }
Log "ctrl-c sent pid=$tpid session=$sid"

# 6) wait for a normal exit
$end = (Get-Date).AddSeconds($WaitSec)
while ((Get-Date) -lt $end) { if (-not (Get-Process -Id $tpid -ErrorAction SilentlyContinue)) { Done 0 "closed: $Task (pid $tpid, session $sid)" }; Start-Sleep -Milliseconds 500 }
Done 6 "still running: $Task did not exit within $WaitSec s after Ctrl+C; type /exit in that window (not killed)"
