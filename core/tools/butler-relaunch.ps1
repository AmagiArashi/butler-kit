# butler-relaunch.ps1 - close a worker window cleanly and open it again with the parameters it was launched with.
#   powershell -NoProfile -ExecutionPolicy Bypass -File core\tools\butler-relaunch.ps1 -Task T-001 -Handover <file> [-DryRun]
#   -Handover <file> : fresh window (used by the console's "new window" button). The old window has written
#                      coordination\handover\<task>-<time>.md and the user reviewed it; the new window starts from the primer + that
#                      handover, not from the old conversation. Primer: -Primer, else the launch record's primer, else the newest
#                      tmp\primer-<task>-*.md, else a generic one made from core\templates\handover\primer-generic.md. On success the
#                      console's coordination\handover\<task>.pending is removed.
#   -SameSession     : resume the same conversation in a new process (to apply launch settings). Not offered by the console.
#   overrides (only when a value cannot be read back): -Project <id|PM> -Model <m> -Dir <path> -CodexAccount <name|default>
# Steps: 1) read session id / model / working dir / project / account flags  2) butler-close.ps1 (refuses a busy window, never kills)
#        3) butler-launch.ps1 with the same parameters  4) wait until the window is back, then write its new message address (uds:...)
#        into its ACTIVE_WINDOWS.md row (the pipe name changes with every process).
# Where each value comes from (nothing is guessed; a value that cannot be read stops the script with the reason):
#   session id, working dir, message address : Claude Code's own record <claude config dir>\sessions\<pid>.json (name = task)
#   model                                    : the running claude.exe command line (--model), else the launch record
#   project, Codex account, desc             : coordination\live\launch\<task>.json (written by butler-launch at every launch), else
#                                              the project from the ACTIVE_WINDOWS row (**<id>**) and the Codex login from codex-windows.cfg
#   protected account (-Account)             : coordination\live\accounts\special-windows.cfg (<task>=<name>)
# Exit codes: 0 done (or dry run ok) | 1 bad input | 2 cannot read a parameter | 4 close refused (busy / prompt) | 5 launch failed
#             | 6 reopened but no new address within -WaitSec (the window may still be starting; check it, then fix the row by hand)
# ASCII only (PS 5.1, no BOM).
param([Parameter(Mandatory)][string]$Task, [Alias('Game')][string]$Project = '', [string]$Model = '', [string]$Dir = '', [string]$CodexAccount = '',
      [switch]$DryRun, [int]$WaitSec = 120, [string]$RegFile = '', [string]$Handover = '', [string]$Primer = '', [switch]$SameSession)
$ErrorActionPreference = 'Continue'   # native calls below write to stderr; every failure is checked by exit code / output instead
$pmRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path   # kit root = two levels above core\tools
$PM = $pmRoot; . (Join-Path $PSScriptRoot 'butler-config.ps1')   # config folder, protected accounts
$regPath = if ($RegFile) { $RegFile } else { Join-Path $pmRoot 'ACTIVE_WINDOWS.md' }
$U8 = New-Object System.Text.UTF8Encoding($false)
$LOGF = Join-Path $pmRoot 'tmp\butler-live-close.log'
function Write-Log($s) { try { [IO.File]::AppendAllText($LOGF, ("{0} butler-relaunch {1} {2}`r`n" -f (Get-Date -Format s), $Task, $s)) } catch {} }
function Stop-With($code, $msg) { Write-Log "exit=$code $msg"; Write-Output $msg; exit $code }
if ($Task -notmatch '^T-\d+[A-Za-z]?$') { Stop-With 1 "refused: '$Task' is not a worker task id (the manager window is not relaunched by this tool)" }
if (-not $Handover -and -not $SameSession) { Stop-With 1 "need -Handover <file> (fresh window from a handover) or -SameSession (resume the same conversation)" }
if ($Handover -and $SameSession) { Stop-With 1 'give either -Handover or -SameSession, not both' }
if ($Handover -and -not [IO.File]::Exists($Handover)) { Stop-With 1 "handover file not found: $Handover" }
if ($CodexAccount -and $CodexAccount -notmatch '^[A-Za-z0-9_.-]{1,40}$') { Stop-With 1 "bad -CodexAccount: $CodexAccount" }

# ---- 1) running window + Claude Code's own record ----
$pat = '--name\s+"?' + [regex]::Escape($Task) + '("|\s|$)'
$procs = @(Get-CimInstance Win32_Process -Filter "Name='claude.exe'" | Where-Object { $_.CommandLine -match $pat })
if ($procs.Count -eq 0) { Stop-With 2 "not found: no running window named $Task (to reopen a dead window use butler-launch -Resume, see /resume-workers)" }
if ($procs.Count -gt 1) { Stop-With 2 "ambiguous: $($procs.Count) running windows named $Task ($(($procs | ForEach-Object { $_.ProcessId }) -join ', ')); close the extra one first" }
$proc = $procs[0]; $oldPid = [int]$proc.ProcessId; $cl = [string]$proc.CommandLine
$recDirs = @($BUTLER.claude_sessions); $sp = $BUTLER.special_root
if ([IO.Directory]::Exists($sp)) { foreach ($d in [IO.Directory]::GetDirectories($sp)) { $recDirs += (Join-Path $d 'sessions') } }
$rec = $null
foreach ($d in $recDirs) { $f = Join-Path $d "$oldPid.json"; if ([IO.File]::Exists($f)) { try { $rec = [IO.File]::ReadAllText($f) | ConvertFrom-Json } catch {} } }
$why = @()
$sid = ''; if ($rec -and $rec.sessionId) { $sid = [string]$rec.sessionId } elseif ($cl -match '--resume\s+"?([0-9a-f-]{36})') { $sid = $Matches[1] }
if (-not $sid) { $why += 'session id: no Claude Code record for pid ' + $oldPid + ' and no --resume on its command line' }
$wd = $Dir; if (-not $wd -and $rec -and $rec.cwd) { $wd = [string]$rec.cwd }
if (-not $wd) { $why += 'working dir: not in the Claude Code record (pass -Dir)' }
$lr = $null; $lrf = Join-Path $pmRoot "coordination\live\launch\$Task.json"; if ([IO.File]::Exists($lrf)) { try { $lr = [IO.File]::ReadAllText($lrf, $U8) | ConvertFrom-Json } catch {} }
# a window launched against a sandbox registry (-RegFile, tests) keeps it on relaunch, so a test never touches ACTIVE_WINDOWS.md
if (-not $RegFile -and $lr -and $lr.regFile) { $RegFile = [string]$lr.regFile; $regPath = $RegFile }
$md = $Model; if (-not $md -and $cl -match '--model\s+"?([^\s"]+)') { $md = $Matches[1] }; if (-not $md -and $lr -and $lr.model) { $md = [string]$lr.model }
if (-not $md) { $why += 'model: no --model on the command line and no launch record (pass -Model)' }
$gm = $Project; $gmSrc = 'given'
if (-not $gm -and $lr -and $lr.project) { $gm = [string]$lr.project; $gmSrc = 'launch record' }
if (-not $gm -and [IO.File]::Exists($regPath)) {
  foreach ($l in [IO.File]::ReadAllLines($regPath, $U8)) { if ($l -match ('^\|\s*' + [regex]::Escape($Task) + '\s*\|([^|]*)\|')) { $c = $Matches[1]; if ($c -match '\*\*([^*|]+)\*\*') { $gm = $Matches[1].Trim(); $gmSrc = 'ACTIVE_WINDOWS row' } } }
}
if (-not $gm) { $why += "project id: no launch record and the ACTIVE_WINDOWS row of $Task names no project (**<id>**) (pass -Project)" }
$acct = ''; $swf = Join-Path $pmRoot 'coordination\live\accounts\special-windows.cfg'
if ([IO.File]::Exists($swf)) { foreach ($l in [IO.File]::ReadAllLines($swf, $U8)) { if ($l -match ('^' + [regex]::Escape($Task) + '=(.+)$')) { $acct = $Matches[1].Trim() } } }
$cxa = $CodexAccount; $cxSrc = 'given'
if (-not $cxa -and $lr -and $lr.codexAccount) { $cxa = [string]$lr.codexAccount; $cxSrc = 'launch record' }
if (-not $cxa) {
  # no launch record (window opened before v0.4.1): codex-windows.cfg lists every window on an extra Codex login, all others use the normal one
  $cxa = 'default'; $cxSrc = 'not in codex-windows.cfg'; $cwf = Join-Path $pmRoot 'coordination\live\accounts\codex-windows.cfg'
  if ([IO.File]::Exists($cwf)) { foreach ($l in [IO.File]::ReadAllLines($cwf, $U8)) { if ($l -match ('^' + [regex]::Escape($Task) + '=(.+)$')) { $cxa = $Matches[1].Trim(); $cxSrc = 'codex-windows.cfg' } } }
}
$pr = ''; $prGen = $false
if ($Handover) {
  $pr = $Primer; $prSrc = 'given'
  if (-not $pr -and $lr -and $lr.primer -and [IO.File]::Exists([string]$lr.primer)) { $pr = [string]$lr.primer; $prSrc = 'launch record' }
  if (-not $pr) { $pf = @(Get-ChildItem -LiteralPath (Join-Path $pmRoot 'tmp') -Filter "primer-$Task-*.md" -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime | Select-Object -Last 1); if ($pf.Count) { $pr = $pf[0].FullName; $prSrc = 'newest tmp\primer-' + $Task + '-*.md' } }
  # no primer anywhere (a window the user opened by hand) -> fill core\templates\handover\primer-generic.md (fixed places + rules; the work itself comes from the handover). Written only on a real run.
  $genTpl = Join-Path $pmRoot 'core\templates\handover\primer-generic.md'
  if (-not $pr -and [IO.File]::Exists($genTpl)) { $pr = Join-Path $pmRoot ("tmp\primer-$Task-generic-" + (Get-Date).ToString('yyyyMMdd-HHmm') + '.md'); $prSrc = 'generic, generated from core\templates\handover\primer-generic.md'; $prGen = $true }
  if (-not $pr -or (-not $prGen -and -not [IO.File]::Exists($pr))) { $why += "primer: none given, none in the launch record, no tmp\primer-$Task-*.md, no core\templates\handover\primer-generic.md (pass -Primer)" }
}
$desc = ''; if ($lr -and $lr.desc) { $desc = [string]$lr.desc }
if ($why.Count) { Stop-With 2 ("cannot relaunch $Task safely, nothing was closed:`n - " + ($why -join "`n - ")) }
$plan = "plan: $(if ($Handover) { 'fresh window from handover' } else { 'same session' }) | $Task pid $oldPid session $sid | model $md | dir $wd | project $gm ($gmSrc) | codex $cxa ($cxSrc)$(if ($acct) { " | special account $acct" })$(if ($desc) { " | desc $desc" })$(if ($Handover) { " | primer $pr ($prSrc) | handover $Handover" })"
Write-Output $plan; Write-Log $plan
if ($DryRun) {
  $c = (& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'butler-close.ps1') -Task $Task -SessionId $sid -DryRun | Out-String).Trim()
  Write-Output "close check: $c"; exit 0
}

# ---- 2) close cleanly (butler-close refuses busy / permission prompt; never kills) ----
$c = (& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'butler-close.ps1') -Task $Task -SessionId $sid -WaitSec 20 | Out-String).Trim(); $cc0 = $LASTEXITCODE
if ($cc0 -ne 0) { Stop-With 4 "not relaunched: butler-close said: $c" }
Write-Output $c

# ---- 3a) generic primer (only when no primer existed): fill the template now that the old window is closed ----
if ($prGen) {
  $spec = @(Get-ChildItem -LiteralPath (Join-Path $pmRoot 'tasks') -Filter "$Task-*.md" -File -ErrorAction SilentlyContinue | Select-Object -First 1)
  $specTxt = $(if ($spec.Count) { [char]96 + $spec[0].FullName + [char]96 } else { "(tasks\$Task-*.md not found)" })
  $g = [IO.File]::ReadAllText($genTpl, $U8)
  $g = $g.Replace('{TASK_ID}', $Task).Replace('{DATE}', (Get-Date).ToString('yyyy-MM-dd HH:mm')).Replace('{SPEC}', $specTxt).Replace('{DIR}', $wd).Replace('{DESC}', $(if ($desc) { $desc } else { '-' }))
  [IO.File]::WriteAllText($pr, $g, $U8); Write-Output "generic primer written: $pr"; Write-Log "generic primer written: $pr"
}

# ---- 3) reopen the same session ----
$la = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $PSScriptRoot 'butler-launch.ps1'), '-Task', $Task, '-Project', $gm, '-Model', $md, '-Dir', $wd)
if ($Handover) { $la += @('-Primer', $pr, '-Handover', $Handover) } else { $la += @('-Resume', $sid) }
if ($cxa -and $cxa -ne 'default') { $la += @('-CodexAccount', $cxa) }
if ($acct) { $la += @('-Account', $acct) }
if ($desc) { $la += @('-Desc', $desc) }
# keep the window type (registration) across a relaunch; '?' = not recorded, pass nothing
if ($lr -and $lr.kind -and [string]$lr.kind -ne '?') { $la += @('-Kind', [string]$lr.kind) }
if ($RegFile) { $la += @('-RegFile', $RegFile) }
$lo = (& powershell.exe @la 2>&1 | Out-String).Trim(); $lc = $LASTEXITCODE
if ($lc -ne 0 -or $lo -notmatch 'launched') { Stop-With 5 "closed, but reopening failed (exit $lc): $lo`nreopen by hand: butler-launch.ps1 -Task $Task -Project $gm -Model $md -Resume $sid -Dir `"$wd`"" }
Write-Output ($lo -split "`r?`n" | Where-Object { $_ -match 'launched' } | Select-Object -First 1)

# ---- 4) wait for the new process + its message address, then update the ACTIVE_WINDOWS row ----
$end = (Get-Date).AddSeconds($WaitSec); $addr = ''; $newPid = 0
while ((Get-Date) -lt $end -and -not $addr) {
  Start-Sleep -Seconds 2
  foreach ($d in $recDirs) {
    if (-not [IO.Directory]::Exists($d)) { continue }
    foreach ($f in [IO.Directory]::GetFiles($d, '*.json')) {
      try { $j = [IO.File]::ReadAllText($f) | ConvertFrom-Json } catch { continue }
      if ("$($j.name)" -eq $Task -and ($Handover -or "$($j.sessionId)" -eq $sid) -and [int]$j.pid -ne $oldPid -and $j.messagingSocketPath -and (Get-Process -Id ([int]$j.pid) -ErrorAction SilentlyContinue)) { $addr = 'uds:' + [string]$j.messagingSocketPath; $newPid = [int]$j.pid }
    }
  }
}
if (-not $addr) { Stop-With 6 "reopened $Task (session $sid) but no new message address within $WaitSec s; check the window, then update its ACTIVE_WINDOWS row when it reports online" }
$regMsg = 'ACTIVE_WINDOWS row not changed'
if ([IO.File]::Exists($regPath)) {
  $raw = [IO.File]::ReadAllText($regPath, $U8); $nl = if ($raw.Contains("`r`n")) { "`r`n" } else { "`n" }
  $lines = $raw -split "\r?\n"; $hit = $false
  for ($i = 0; $i -lt $lines.Count; $i++) {
    if ($lines[$i] -notmatch ('^\|\s*' + [regex]::Escape($Task) + '\s*\|')) { continue }
    if ($lines[$i] -match 'uds:\\\\\.\\pipe\\[^`\s|]+') { $lines[$i] = $lines[$i].Replace($Matches[0], $addr) }
    else { $mbox = [char]::ConvertFromUtf32(0x1F4EE); $lines[$i] = $lines[$i] -replace ([regex]::Escape($mbox) + ' pending online'), "$mbox ``$addr``" }
    $hit = $true; break
  }
  if ($hit) { [IO.File]::WriteAllText($regPath, ($lines -join $nl), $U8); $regMsg = "ACTIVE_WINDOWS row of $Task -> $addr" } else { $regMsg = "no ACTIVE_WINDOWS row for $Task; address is $addr" }
}
if ($Handover) { try { $pend = Join-Path $pmRoot "coordination\handover\$Task.pending"; if ([IO.File]::Exists($pend)) { [IO.File]::Delete($pend) } } catch {} }
Stop-With 0 "relaunched $Task ($(if ($Handover) { 'new window from handover, old ' } )session $sid, pid $oldPid -> $newPid); $regMsg"
