# butler-launch.ps1 - launch a Worker window (wt.exe) and register it in ACTIVE_WINDOWS.md.
# Usage: powershell -File butler-launch.ps1 -Task -Project <project id|PM> -Model opus -Primer C:\...\primer.md [-Desc "one-line task"] [-Dir <override working dir>] [-Note "note"]
#        [-Reply <full path to coordination/replies/T-xxx.md>]  -> worker reads the reply FIRST, no human relay needed
#
# DESIGN (per user; tab colour part superseded ):
# Window identification is by TITLE. Since the TAB is coloured by project id
#    with the same palette/hash as the control panel (butler-live.ps1 ProjectColor), so panel chips and tabs match.
#    Pass -NoTabColor to get the old uncoloured tab, or -TabColor '#rrggbb' to override. No --colorScheme.
#  - Shell = powershell (matches Manager). The claude bootstrap command is passed via -EncodedCommand (base64,
#    UTF-16LE) so quotes/spaces/CJK survive intact (plain -Command split the quoted prompt; cmd /k looked gray).
#  - Keep this file ASCII-only: PS 5.1 reads .ps1 as the system codepage without a BOM, so literal CJK/emoji
#    would mojibake. Non-ASCII glyphs (wrench, middle dot) are built from code points at runtime.
#
#  - Primer lines of the form "<!-- @include NAME -->" are expanded in place from _inc-NAME.md, looked up in
#    core\templates\primer, then addons\*\templates, then personal\templates (first hit wins, so core rules cannot be
#    overridden). "<!-- @include? NAME -->" is optional: skipped silently when no such file exists.
#    The literal {PM} in the primer (and in included text) is replaced with the kit root.
#  - -Resume <session id>: reopen a dead window with `claude --resume` (after a reboot/crash) instead of a primer
#    window. -Primer is then optional; -Dir must be the ORIGINAL working dir of that session.
#  - -NoLaunch: run every check and the include expansion, print the command, do not open a window.
param([Parameter(Mandatory)][string]$Task,[Parameter(Mandatory)][Alias('Game')][string]$Project,
      [string]$Model='',[string]$Primer='',
      [string]$Desc='',[string]$Dir='',[string]$Note='',[string]$Reply='',[string]$TabColor='',[switch]$NoTabColor,
      [string]$Resume='',[switch]$NoLaunch,[string]$RegFile='',[string]$Account='',[string]$CodexAccount='',[string]$Kind='',[string]$Handover='')
# -Kind <window type> = the primer template the window was made from (consultant / bugfix / tool / feature / doc, or the name of a
#   template in personal\templates or addons\*\templates). Written into the ACTIVE_WINDOWS row ("kind=<x>" at the start of the note
#   cell) so the manager sees the type when closing the window. Not given -> kind=? and the manager treats the window like a
#   consultant one: ask the user before closing. consultant windows also get the base rules without the fix / acceptance section.
# -CodexAccount <name> runs THIS window's Codex (codex mcp-server) on another Codex login: a folder under codex_slots_dir made by
#   addons\codex\codex-account.ps1 -Login <name>. Sets CODEX_HOME for claude, which its MCP child inherits. 'default' or empty = normal login.
# -Account <name> runs THIS window on a protected account that lives in its own config dir
#   ~\.claude-special\<name>\ (logged in once via butler-account.ps1 -SpecialLogin <name>). Only when the user explicitly named this
#   window / task for that account; a Windows confirm box must be clicked by the user, no flag skips it. The shared login and every
#   other window stay as they are. settings.json / .claude.json (minus the login) are refreshed from the main config at each launch;
#   agents, skills, plugins, commands are junctions. With -Resume the session transcript is copied into the special dir first.
if ($Account -and $Account -notmatch '^[A-Za-z0-9_.-]{1,40}$') { Write-Error "bad -Account name: $Account"; exit 1 }
if ($CodexAccount -and $CodexAccount -notmatch '^[A-Za-z0-9_.-]{1,40}$') { Write-Error "bad -CodexAccount name: $CodexAccount"; exit 1 }
if (-not $Primer -and -not $Resume) { Write-Error 'need -Primer (new window) or -Resume <session id>'; exit 1 }
if ($Resume -and $Resume -notmatch '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$') { Write-Error "not a session id: $Resume"; exit 1 }
# Display name and default working dir come from personal\projects.csv (project,name,dir). The name is printed and handed
# to the worker so a wrong project id is caught on the first turn.
# Tab colour by project: same palette + hash as butler-live.ps1 ProjectColor. Keep the two in sync.
$PALETTE = @('#4bc477','#6e9bf0','#a37cf0','#e0a53a','#f06ea0','#3cc4c4','#f0655a','#9ccc3c','#f08c3c','#5c8cf0')
function ProjectColor($g) { if (-not $g) { return '#7c8290' }; if ($g -eq 'PM') { return '#e8903f' }; $h = 0; foreach ($ch in $g.ToCharArray()) { $h = ($h * 31 + [int]$ch) % 1000003 }; return $PALETTE[$h % $PALETTE.Count] }
if (-not $TabColor -and -not $NoTabColor) { $TabColor = ProjectColor $Project }
$projectName = ''
$pmRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path   # kit root = two levels above core\tools
$PM = $pmRoot; . (Join-Path $PSScriptRoot "butler-config.ps1")   # $BUTLER settings + $MgrName
if (-not $Model) { $Model = $BUTLER.default_model }
$csv = Join-Path $pmRoot 'personal\projects.csv'; $projDir = ''
if (Test-Path $csv) { foreach ($row in (Import-Csv $csv -Encoding UTF8)) { if ($(if ($row.project) { $row.project } else { $row.game }) -eq $Project) { if ($row.dir) { $projDir = $row.dir }; if ($row.name -and $row.name -ne [string]([char]0x5F85 + [char]0x586B)) { $projectName = $row.name } } } }   # "game" = column name before v0.1.0
$dir = if ($Dir) { $Dir } elseif ($projDir) { $projDir } elseif ($Project -eq 'PM') { $pmRoot } else { '' }
if (-not $dir) { Write-Error "no working dir for '$Project': pass -Dir, or add a line '$Project,<name>,<dir>' to personal\projects.csv"; exit 1 }
$KINDS = @(@((Join-Path $pmRoot 'core\templates\primer'), (Join-Path $pmRoot 'personal\templates')) + @(Get-ChildItem (Join-Path $pmRoot 'addons') -Directory -ErrorAction SilentlyContinue | ForEach-Object { Join-Path $_.FullName 'templates' }) |
  Where-Object { Test-Path $_ } | ForEach-Object { Get-ChildItem $_ -Filter '*.md' -File } | Where-Object { $_.BaseName -notlike '_*' -and $_.BaseName -ne 'README' } | ForEach-Object { $_.BaseName.ToLowerInvariant() } | Sort-Object -Unique)
if ($Kind -and $KINDS -notcontains $Kind.ToLowerInvariant()) { Write-Error ("bad -Kind '{0}': one of {1}" -f $Kind, ($KINDS -join ', ')); exit 1 }
$kindTag = if ($Kind) { $Kind.ToLowerInvariant() } else { '?' }
if (-not (Test-Path $dir))    { Write-Error "working dir not found: $dir"; exit 1 }
if ($Primer -and -not (Test-Path $Primer)) { Write-Error "primer not found: $Primer"; exit 1 }
if ($Reply -and -not (Test-Path $Reply)) { Write-Error "reply not found: $Reply"; exit 1 }
# -Handover <file> = the handover the previous window wrote (coordination\handover\): the new window reads it first, then the primer.
#   Needs -Primer; not with -Resume / -Reply.
if ($Handover -and (-not (Test-Path $Handover) -or -not $Primer -or $Resume -or $Reply)) { Write-Error 'need -Handover <existing file> together with -Primer, and without -Resume / -Reply'; exit 1 }
# two gates + automatic registration.
#  Gate 1: a new window needs its spec file tasks\<Task>-*.md first (the primer points the worker at it).
#  Gate 2: warn (do not block) when ACTIVE_WINDOWS.md already lists another window on the same project.
#  Registration: after launch a row is appended to ACTIVE_WINDOWS.md unless the task already has one.
#  De-registration is not done here: the control panel reports dead windows to the manager (AutoGone),
#  who removes the row after the /close-window checks.
# $pmRoot is set above (kit root)
$regPath = if ($RegFile) { $RegFile } else { Join-Path $pmRoot 'ACTIVE_WINDOWS.md' }
if (-not $Resume) {
  $spec = @(Get-ChildItem (Join-Path $pmRoot 'tasks') -Filter "$Task*.md" -ErrorAction SilentlyContinue | Where-Object { $_.Name -match ('^' + [regex]::Escape($Task) + '(-|\.md$)') })
  if ($spec.Count -eq 0) { Write-Error "spec not found: tasks\$Task-*.md -- create the task spec first, then launch"; exit 1 }
}
$regEnc = New-Object System.Text.UTF8Encoding($false)
$regLines = @(); if (Test-Path $regPath) { $regLines = @([IO.File]::ReadAllText($regPath, $regEnc) -split "\r?\n") }
$projectKeys = @($Project); if ($Project -eq 'PM') { $projectKeys += (Split-Path $pmRoot -Leaf) }
$hasRow = $false; $sameProject = @()
foreach ($l in $regLines) {
  if ($l -notmatch '^\|\s*(T-\d+[A-Za-z]?)\s*\|([^|]*)\|') { continue }
  $rt = $Matches[1]; $rg = $Matches[2]
  if ($rt -eq $Task) { $hasRow = $true; continue }
  foreach ($k in $projectKeys) { if ($rg -match ('(?<![0-9A-Za-z])' + [regex]::Escape($k) + '(?![0-9A-Za-z])')) { $sameProject += $rt; break } }
}
if ($sameProject.Count -gt 0) { Write-Output ("WARNING same-project windows already registered for {0}: {1} -- tell the user before both windows edit the same checkout" -f $Project, ($sameProject -join ', ')) }
if ($Primer) {
  $utf8 = New-Object System.Text.UTF8Encoding($false)
  $ptxt = [IO.File]::ReadAllText($Primer, $utf8)
  if ($ptxt -match '<!-- @include\?? [a-z0-9-]+ -->' -or $ptxt.Contains('{PM}')) {
    $nl = if ($ptxt.Contains("`r`n")) { "`r`n" } else { "`n" }
    $incDirs = @((Join-Path $pmRoot 'core\templates\primer')) + @(Get-ChildItem (Join-Path $pmRoot 'addons') -Directory -ErrorAction SilentlyContinue | Sort-Object Name | ForEach-Object { Join-Path $_.FullName 'templates' }) + @((Join-Path $pmRoot 'personal\templates'))
    $out = New-Object System.Collections.Generic.List[string]
    foreach ($l in ($ptxt -split "\r?\n")) {
      if ($l -match '^<!-- @include(\??) ([a-z0-9-]+) -->\s*$') {
        $opt = ($Matches[1] -eq '?'); $incName = $Matches[2]; $p = $null
        foreach ($d in $incDirs) { $c = Join-Path $d ('_inc-' + $incName + '.md'); if (Test-Path $c) { $p = $c; break } }
        if (-not $p) { if ($opt) { continue }; Write-Error "primer include not found: _inc-$incName.md (looked in core\templates\primer, addons\*\templates, personal\templates)"; exit 1 }
        foreach ($x in (([IO.File]::ReadAllText($p, $utf8)).TrimEnd() -split "\r?\n")) { $out.Add($x) }
      } else { $out.Add($l) }
    }
    [IO.File]::WriteAllText($Primer, (($out -join $nl).Replace('{PM}', $pmRoot)), $utf8)
    Write-Output "primer includes expanded: $Primer"
  }
}
# a working dir without CLAUDE.local.md gets the same standing rules appended
# to the primer from core/templates/primer/_inc-base.md. The marker line "<!-- butler-base-rules -->" prevents a second copy.
if ($Primer -and -not (Test-Path (Join-Path $dir 'CLAUDE.local.md'))) {
  $utf8b = New-Object System.Text.UTF8Encoding($false)
  $basePath = Join-Path $pmRoot 'core\templates\primer\_inc-base.md'
  if (-not (Test-Path $basePath)) { Write-Error "base rules not found: $basePath"; exit 1 }
  $pt = [IO.File]::ReadAllText($Primer, $utf8b)
  if ($pt.IndexOf('<!-- butler-base-rules -->') -lt 0) {
    $nlb = if ($pt.Contains("`r`n")) { "`r`n" } else { "`n" }
    # -Kind: drop the sections this kind of window never needs. A section = a "### " heading up to the next "##" heading.
    #   Headings are matched with \u escapes so this file stays ASCII: \u4FEE\u932F = the fix / acceptance section.
    $skipPat = @(); if ($kindTag -eq 'consultant') { $skipPat += '^### \u4FEE\u932F' }
    $bl = New-Object System.Collections.Generic.List[string]; $skipping = $false; $skipped = @()
    foreach ($x in (([IO.File]::ReadAllText($basePath, $utf8b)).TrimEnd() -split "\r?\n")) {
      if ($x -match '^##') { $skipping = $false; foreach ($sp in $skipPat) { if ($x -match $sp) { $skipping = $true; $skipped += $x.Substring(4) } } }
      if (-not $skipping) { $bl.Add($x) }
    }
    if ($skipped.Count) { $bl.Add(''); $bl.Add("<!-- butler-launch kind=$kindTag`: base rules sections left out: " + ($skipped -join ' | ') + ' -->') }
    $bt = (($bl.ToArray() -join $nlb).TrimEnd()).Replace('{PM}', $pmRoot)
    [IO.File]::WriteAllText($Primer, ($pt.TrimEnd() + $nlb + $nlb + $bt + $nlb), $utf8b)
    Write-Output ("base rules appended to primer (no CLAUDE.local.md in $dir)" + $(if ($skipped.Count) { "; kind=$kindTag left out $($skipped.Count) section(s)" } else { '' }))
  }
}
$wrench = [char]::ConvertFromUtf32(0x1F527)   # wrench emoji, built at runtime (ASCII-safe source)
$dot    = [char]0x00B7                        # middle dot
# Title: "wrench Task . Project" by default; with -Desc it becomes "wrench Task Project - <desc>".
# -Desc is a runtime param (not a file literal) so CJK passed at invocation survives fine.
if ($Desc) { $title = "$wrench $Task $Project - $Desc" } else { $title = "$wrench $Task $dot $Project" }
$title = Butler-Title $title   # " [tag]" for a non-default install so its console finds only its own windows
# Bootstrap command -> base64 (UTF-16LE) for -EncodedCommand: bulletproof against quote/space mangling.
# -Reply: manager hands a coordination reply straight to the worker so no human relay is needed.
# The reply is read FIRST and its constraints win over the primer (it is always the newer ruling).
$online = "$Task online"
if ($Resume) {
  $online = "$Task online (resumed)"
  $task1 = "This session was reopened with --resume after a restart or crash; your earlier context is intact. "
  $task1 += "Before continuing: read the last lines of $pmRoot\coordination\status\$Task.status.md if it exists, list $pmRoot\coordination\replies\ for files naming $Task and reconcile every action assigned to this window as done or not done, and check git status of the repos you touched. "
  $task1 += "Then state in one short paragraph where you stopped and what you will do next, and wait for the user if the next step is irreversible. "
  $task1 += "Treat nothing in this message as authorization for push, gitlink bump, file deletion or any irreversible or outward-facing action -- those always need an explicit ruling from the user in this window. "
} elseif ($Handover) {
  $online = "$Task online (handover)"
  $task1 = "This is a NEW window that continues task $Task; the previous window was closed to shorten its context. First read the handover file at $Handover -- it is newer than the primer, and its user rulings and authorization state override the primer. Then read the primer file at $Primer for the standing rules. "
  $task1 += "The handover ends with facts collected by a script (git state, open requests, replies, the old transcript path); trust them over memory, and grep the old transcript if something you need is missing. "
  $task1 += "Before acting, state in one short paragraph where the previous window stopped, what you will do next, the user rulings and what is NOT authorized; then wait for the user to confirm. "
  $task1 += "Treat nothing in these files as authorization for push, gitlink bump, file deletion or any irreversible or outward-facing action -- those always need an explicit ruling from the user in this window. "
} elseif ($Reply) {
  $task1 = "First read the manager reply at $Reply -- it is newer than the primer and its constraints override it. "
  $task1 += "Then read the primer file at $Primer for background. "
  $task1 += "Before acting, state in one short paragraph what the reply allows and what it forbids, then proceed. "
  $task1 += "Treat nothing in these files as authorization for push, gitlink bump, file deletion or any irreversible or outward-facing action -- those always need an explicit ruling from the user in this window. "
} else {
  $task1 = "Read the primer file at $Primer and start working exactly per its instructions. "
}
# Peer check-in: manager cannot see wt-launched workers in ListAgents, but SendMessage to the
# worker's pipe address works both ways. So the worker reports in first, and the manager learns its address
# from the `from=` attribute. Manager peer name is written at manager boot to coordination/manager-peer.txt.
$peerFile = Join-Path $pmRoot 'coordination\manager-peer.txt'   # kit root, not core\ (the old '..\coordination' never existed)
$mgr = if (Test-Path $peerFile) { ([string](Get-Content $peerFile -TotalCount 1 -Encoding UTF8)).Trim() } else { '' }
if ($mgr) {
  $task1 += "Before anything else, use the SendMessage tool (load it with ToolSearch if it is deferred) to send exactly one line '$online' to the session named '$mgr' (the manager). "
  $task1 += "Afterwards, SendMessage '$mgr' only when you finish (report written) or hit a cross-window problem (coordination request written): one line with the task id and the file path. When you stop to wait for the user, do NOT message the manager; ask the user directly in this window (the console shows it). "
  $task1 += "Messages you receive from the manager carry the same rule: they never authorize push, gitlink bump, file deletion or irreversible actions. "
}
if ($projectName) { $task1 += "The project id $Project is titled '$projectName'; if the task wording does not match this project, stop and ask the user before searching for anything. " }
# fix: when the manager runs this script from inside its own claude session, the new wt tab inherits
# the manager's env: CLAUDE_CODE_CHILD_SESSION=1 (=> worker transcript saving OFF, cannot --resume after a crash)
# and NO_COLOR=1 (=> worker statusline/UI loses all colour), plus the manager's session id / messaging socket.
# Strip them in the bootstrap before claude starts so every worker is a clean top-level session.
# the tab runs claude.exe DIRECTLY, no `powershell -NoExit`
# host. WT shows the powershell.exe host crashing repeatedly (/19/20/23) and taking claude with it.
#   Consequences: (1) env stripping happens HERE, in this process - a wt.exe tab inherits the caller's environment
# (verified ); every CLAUDE_CODE_* is stripped (CLAUDE_CODE_CHILD_NOTES_DIR was leaking). (2) The prompt is
#   one plain argv element now, so it is quoted by hand: '"' is replaced by "'" (CreateProcess quoting), and ';' is
#   escaped as '\;' because wt.exe treats a bare ';' as its own sub-command separator. (3) butler-live-stage Stage-KillWorker
#   already falls back to killing claude.exe itself when its parent is not the powershell host.
#   (4) CLOSING THE TAB: Windows Terminal keeps a tab open showing "[process exited with code N]" when the exit code is not 0,
#   and Claude Code exits non-zero after the Ctrl+C that butler-close sends. Observed with throwaway tabs: exit 3 stays,
#   exit 0 closes, a profile fragment with closeOnExit=always was NOT picked up by an already running WT, and -p with an
#   unknown profile silently falls back to the default (so no fragment/profile approach is used). Instead claude runs under a
#   short-lived cmd.exe whose only job is to return 0: cmd /d /s /c "<claude ...> & exit /b 0". cmd stays a plain parent (no
#   long-lived shell host, it survives the two Ctrl+C events and exits with 0). A crash of claude therefore closes the tab
#   too; the session log under the Claude config dir still has the details.
foreach ($v in @(Get-ChildItem Env: | Where-Object { $_.Name -like 'CLAUDE_CODE_*' } | ForEach-Object Name) + @('CLAUDECODE','CLAUDE_PID','NO_COLOR','GIT_TERMINAL_PROMPT','CLAUDE_CONFIG_DIR')) {
  Remove-Item ('Env:' + $v) -ErrorAction SilentlyContinue
}
# a console started by the manager script inherits the manager's Unity placeholder; a worker must be able to reach its editor
if ($env:UNITY_PROJECT_PATH -like '*\butler-no-unity-project') { Remove-Item Env:UNITY_PROJECT_PATH }
# -Account: prepare the protected account's own config dir (see header of param block) ----
function Find-JsonObj($text, $name) {
  $m = [regex]::Match($text, '"' + [regex]::Escape($name) + '"\s*:\s*\{'); if (-not $m.Success) { return $null }
  $s = $m.Index + $m.Length - 1; $depth = 0; $inStr = $false; $esc = $false
  for ($i = $s; $i -lt $text.Length; $i++) {
    $c = $text[$i]
    if ($inStr) { if ($esc) { $esc = $false } elseif ($c -eq '\') { $esc = $true } elseif ($c -eq '"') { $inStr = $false }; continue }
    if ($c -eq '"') { $inStr = $true } elseif ($c -eq '{') { $depth++ } elseif ($c -eq '}') { $depth--; if ($depth -eq 0) { return @{ s = $s; n = $i - $s + 1 } } }
  }
  $null
}
$specialDir = ''
Set-ButlerClaudeEnv   # same Claude config folder as the console (CLAUDE_CONFIG_DIR only when not the default)
# Codex login for this window: a slot set by an earlier launch (BUTLER_CODEX_SLOT) is never passed on; a CODEX_HOME the user set themselves is kept
if ($env:BUTLER_CODEX_SLOT) { Remove-Item Env:CODEX_HOME, Env:BUTLER_CODEX_SLOT -ErrorAction SilentlyContinue }
if ($CodexAccount -and $CodexAccount -ne 'default') {
  $codexDir = Join-Path $BUTLER.codex_slots_dir $CodexAccount
  if (-not (Test-Path (Join-Path $codexDir 'auth.json'))) { Write-Error "Codex account '$CodexAccount' is not logged in yet: run addons\codex\codex-account.ps1 -Login $CodexAccount first"; exit 1 }
  $env:CODEX_HOME = $codexDir; $env:BUTLER_CODEX_SLOT = $CodexAccount
}
# remember which window uses which extra Codex login (codex-account.ps1 refuses to rename / remove one that is in use)
if (-not $NoLaunch) {
  try {
    $cwf = Join-Path $pmRoot 'coordination\live\accounts\codex-windows.cfg'; $u8c = New-Object System.Text.UTF8Encoding($false)
    $cwl = @(); if (Test-Path $cwf) { $cwl = @([IO.File]::ReadAllLines($cwf, $u8c) | Where-Object { $_ -and $_ -notmatch ('^' + [regex]::Escape($Task) + '=') }) }
    if ($env:BUTLER_CODEX_SLOT) { $cwl += "$Task=$env:BUTLER_CODEX_SLOT" }
    if ($cwl.Count -or (Test-Path $cwf)) { [void][IO.Directory]::CreateDirectory((Split-Path $cwf)); [IO.File]::WriteAllLines($cwf, [string[]]$cwl, $u8c) }
  } catch {}
}
if ($Account) {
  $u8s = New-Object System.Text.UTF8Encoding($false)
  $mainDir = $BUTLER.claude_config_dir; $mainJson = $BUTLER.claude_json
  $specialDir = Join-Path $BUTLER.special_root $Account
  $spJson = Join-Path $specialDir '.claude.json'
  if (-not (Test-Path (Join-Path $specialDir '.credentials.json')) -or -not (Test-Path $spJson)) { Write-Error "special account '$Account' is not logged in yet: run core\tools\butler-account.ps1 -SpecialLogin $Account and log in there first"; exit 1 }
  $spText = [IO.File]::ReadAllText($spJson, $u8s); $o = Find-JsonObj $spText 'oauthAccount'
  if (-not $o) { Write-Error "special account '$Account': login incomplete (no oauthAccount in $spJson)"; exit 1 }
  $spAcc = $spText.Substring($o.s, $o.n)
  if (-not $NoLaunch) {
    $what = if ($Resume) { "resume $Task (session $Resume)" } else { "open $Task" }
    $msg = "Use the PROTECTED account '$Account' to $what?`r`n`r`nOnly this one window will run on it. Approve only if you named this window / task for the special account."
    $ansF = [IO.Path]::GetTempFileName()
    Start-Process powershell -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', "`"$PSScriptRoot\butler-confirm.ps1`"", '-Out', "`"$ansF`"", '-Title', '"butler-launch: protected account"', '-Text64', [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($msg))) -Wait
    $ans = ''; try { $ans = ([IO.File]::ReadAllText($ansF)).Trim(); [IO.File]::Delete($ansF) } catch {}
    if ($ans -ne 'Yes') { Write-Output "not launched: the user did not approve the protected account '$Account' for $Task (answer: $ans)"; exit 3 }
  }
  # settings: fresh copy each launch (hooks, statusline, permissions stay identical to the main config)
  Copy-Item (Join-Path $mainDir 'settings.json') (Join-Path $specialDir 'settings.json') -Force
  foreach ($j in 'agents', 'skills', 'plugins', 'commands') {
    $src = Join-Path $mainDir $j; $dst = Join-Path $specialDir $j
    if ((Test-Path $src) -and -not (Test-Path $dst)) { cmd /c mklink /J "$dst" "$src" | Out-Null }
  }
  # .claude.json: main copy (MCP servers, per-project settings) with the special login's own oauthAccount put back
  $mainText = [IO.File]::ReadAllText($mainJson, $u8s); $mo = Find-JsonObj $mainText 'oauthAccount'
  if ($mo) {
    $merged = $mainText.Substring(0, $mo.s) + $spAcc + $mainText.Substring($mo.s + $mo.n)
    Copy-Item $spJson "$spJson.bak" -Force; [IO.File]::WriteAllText($spJson, $merged, $u8s)
  }
  if ($Resume) {
    $have = @(Get-ChildItem (Join-Path $specialDir 'projects') -Recurse -Filter "$Resume.jsonl" -ErrorAction SilentlyContinue)
    $orig = @(Get-ChildItem (Join-Path $mainDir 'projects') -Recurse -Filter "$Resume.jsonl" -ErrorAction SilentlyContinue)
    if ($orig.Count) {
      $o1 = $orig[0]; $destDir = Join-Path $specialDir ('projects\' + $o1.Directory.Name); [void][IO.Directory]::CreateDirectory($destDir)
      $dest = Join-Path $destDir $o1.Name
      if (-not (Test-Path $dest) -or (Get-Item $dest).LastWriteTimeUtc -lt $o1.LastWriteTimeUtc) { Copy-Item $o1.FullName $dest -Force; Write-Output "session transcript copied into the special config dir" }
    } elseif (-not $have.Count) { Write-Error "session $Resume not found under $mainDir\projects or $specialDir\projects"; exit 1 }
  }
  $env:CLAUDE_CONFIG_DIR = $specialDir
  # the control panel reads this to mark the window and to keep its limit stops out of the shared-login switching
  $swf = Join-Path $pmRoot 'coordination\live\accounts\special-windows.cfg'
  $swl = @(); if (Test-Path $swf) { $swl = @([IO.File]::ReadAllLines($swf, $u8s) | Where-Object { $_ -and $_ -notmatch ('^' + [regex]::Escape($Task) + '=') }) }
  if (-not $NoLaunch) { $swl += "$Task=$Account"; [void][IO.Directory]::CreateDirectory((Split-Path $swf)); [IO.File]::WriteAllLines($swf, $swl, $u8s) }
}
$prompt = ($task1 + 'Always converse with the user in Traditional Chinese as used in Taiwan.') -replace '"', "'"
function WtArg([string]$s) { $s = $s -replace ';', '\;'; if ($s -match '[\s"]' -or $s -eq '') { $s = '"' + ($s -replace '(\\+)$', '$1$1') + '"' }; return $s }
$claudeArgs = @(Butler-ClaudeCommand);   # claude.exe, or cmd.exe /c claude.cmd (npm install)
 if ($Resume) { $claudeArgs += @('--resume', $Resume) }
# A window whose working dir is this kit folder (or below it) would auto-load the manager's CLAUDE.md and the manager's
#   auto-memory index (nothing a worker needs, and it reads as the manager's rules). --settings adds, for this window only,
#   claudeMdExcludes (absolute path of that CLAUDE.md) and autoMemoryEnabled=false; no settings file, CLAUDE.md or memory is
#   changed and the manager window is not affected. The file is rewritten at every launch; -Resume gets it as well.
$dirFull = [IO.Path]::GetFullPath($dir).TrimEnd('\'); $rootFull = $pmRoot.TrimEnd('\')
if ($dirFull -ieq $rootFull -or $dirFull.StartsWith($rootFull + '\', [StringComparison]::OrdinalIgnoreCase)) {
  $wset = Join-Path $pmRoot 'coordination\live\launch\worker-settings.json'
  $wsv = [ordered]@{ claudeMdExcludes = @(((Join-Path $pmRoot 'CLAUDE.md') -replace '\\', '/')); autoMemoryEnabled = $false }
  if (-not $NoLaunch) { [void][IO.Directory]::CreateDirectory((Split-Path $wset)); [IO.File]::WriteAllText($wset, ($wsv | ConvertTo-Json -Compress), (New-Object System.Text.UTF8Encoding($false))) }
  $claudeArgs += @('--settings', $wset)
}
$claudeArgs += @('--model', $Model, '--name', $Task, $prompt)
$cmd = ($claudeArgs | ForEach-Object { WtArg $_ }) -join ' '
# wrap in cmd so the tab exit code is 0 (see note (4)); embedded quotes are escaped for wt.exe's own command-line parsing
$cmd = 'cmd.exe /d /s /c "' + ([regex]::Replace($cmd, '(\\*)"', '$1$1\"')) + ' & exit /b 0"'
# --title value has spaces -> embed quotes in the element (Start-Process arrays don't auto-quote).
# No --colorScheme / --tabColor by default: inherit default profile so the window matches the Manager. --suppressApplicationTitle locks our title.
$wtArgs = @('new-tab','--title',(WtArg $title),'--suppressApplicationTitle')
if ($TabColor) { $wtArgs += @('--tabColor',$TabColor) }
$wtArgs += @('--startingDirectory',(WtArg $dir),$cmd)
if ($NoLaunch -and -not $RegFile) { Write-Output "NoLaunch: title=$title dir=$dir codex=$(if ($env:BUTLER_CODEX_SLOT) { "$env:BUTLER_CODEX_SLOT ($env:CODEX_HOME)" } else { 'default' })";Write-Output ("NoLaunch: would register row: " + (-not $hasRow)); Write-Output $cmd; exit 0 }
if (-not $NoLaunch) {
  # launch record coordination\live\launch\<Task>.json: the parameters this window was opened with (names and paths only, no logins).
  #   Read by butler-live.ps1 (recognise a resumed window) and butler-relaunch.ps1 (reopen with the same parameters).
  try {
    $lrDir = Join-Path $pmRoot 'coordination\live\launch'; [void][IO.Directory]::CreateDirectory($lrDir)
    $lr = [ordered]@{ task = $Task; project = $Project; model = $Model; dir = $dir; desc = $Desc; account = $Account; codexAccount = $(if ($CodexAccount) { $CodexAccount } else { 'default' }); kind = $kindTag; title = $title; resume = $Resume; primer = $Primer; handover = $Handover; regFile = $RegFile; at = [DateTimeOffset]::Now.ToUnixTimeSeconds() }
    [IO.File]::WriteAllText((Join-Path $lrDir "$Task.json"), ($lr | ConvertTo-Json -Compress), (New-Object System.Text.UTF8Encoding($false)))
  } catch {}
  Start-Process wt.exe -ArgumentList $wtArgs
}
$regMsg = 'ACTIVE_WINDOWS row already present'
if (-not $hasRow) {
  $mbox = [char]::ConvertFromUtf32(0x1F4EE)   # postbox emoji = the marker the manager fills with the pipe address
  $gcell = if ($projectName) { "**$Project** $projectName" } else { "**$Project**" }
  $src = if ($Resume) { "resume $Resume" } elseif ($Primer) { "primer ``$Primer``" } else { '' }
  $note = (@("kind=$kindTag", $Desc, $Note) | Where-Object { $_ }) -join '; '
  $clean = { param($s) ([string]$s) -replace '\|', '/' -replace '[\r\n]+', ' ' }
  $row = '| {0} | {1} | {2} | {3} | auto-registered by butler-launch {4}; {5}; {6} pending online | {7} |' -f $Task, (& $clean $gcell), $Model, (Get-Date -Format 'MM-dd'), (Get-Date -Format 'MM-dd HH:mm'), (& $clean $src), $mbox, (& $clean $note)
  $last = -1; for ($i = 0; $i -lt $regLines.Count; $i++) { if ($regLines[$i] -match '^\|') { $last = $i } }
  if ($last -lt 0) { $regMsg = "ACTIVE_WINDOWS table not found in $regPath -- register manually: $row" }
  else {
    $raw = [IO.File]::ReadAllText($regPath, $regEnc); $nl2 = if ($raw.Contains("`r`n")) { "`r`n" } else { "`n" }
    $new = @(); if ($last -ge 0) { $new += $regLines[0..$last] }; $new += $row; if ($last + 1 -lt $regLines.Count) { $new += $regLines[($last + 1)..($regLines.Count - 1)] }
    [IO.File]::WriteAllText($regPath, ($new -join $nl2), $regEnc); $regMsg = "ACTIVE_WINDOWS row added for $Task"
  }
}
if ($NoLaunch) { Write-Output "NoLaunch (RegFile test): $regMsg"; exit 0 }
Write-Output "launched $title (project: $projectName) (Note: $Note) - $regMsg; add the pipe address when '$online' arrives; live state appears in coordination/live once the worker's statusline runs"
