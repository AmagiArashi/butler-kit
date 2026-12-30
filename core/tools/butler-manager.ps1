# butler-manager.ps1 - launch the Manager (Orchestrator) window with a fixed title.
# Usage: powershell -File butler-manager.ps1 [-Model <model>] [-FixedName] [-Boot] [-NoPanel]   (default: default_model in personal\butler.cfg)
#   -FixedName  start claude with --name "/boot <manager boot in CJK>", the same name a manager gets when the user types /boot by hand.
#               Workers hold the manager's NAME and it is resolved at send time, so a restarted manager stays reachable without
#               touching the windows in flight (while two are alive, the old one keeps getting the messages).
#   -Boot       pass /boot as the first prompt (the skill runs at once).   -NoPanel  do not start butler-live.exe.
# Identification is by TITLE only ("Manager"); colors inherit the default Windows Terminal profile
# (same look as worker windows).
param([string]$Model='',[switch]$FixedName,[switch]$Boot,[switch]$NoPanel)
$dir   = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent   # kit root (two levels above core\tools)
$PM = $dir; . "$PSScriptRoot\butler-config.ps1"
if (-not $Model) { $Model = $BUTLER.default_model }
$title = Butler-Title $MgrName   # manager window name (personal\butler.cfg manager_name; the panel finds the window by this title)
# --suppressApplicationTitle locks our title; no --tabColor/--colorScheme so it matches worker windows / default profile.
# tabs are coloured by project; the Manager gets the panel's PM colour so it matches the "PM" chip.
# if launched from inside a claude session, strip inherited child-session env (transcript OFF / NO_COLOR). Same list as butler-launch.ps1.
# the tab now runs claude.exe DIRECTLY (no `powershell -NoExit` host in between). The Manager died twice on
# with a clean transcript end, and WER shows the powershell.exe host crashing repeatedly (/19/20/23:
#   Win32Exception in ConsoleControl, once OutOfMemory) - when the host dies it takes claude with it.
#   Env stripping therefore happens HERE, in this process: a wt.exe tab inherits the caller's environment (verified
# a var set here appears in the new tab, removed vars do not). Strips every CLAUDE_CODE_* (found
#   CLAUDE_CODE_CHILD_NOTES_DIR leaking, it was not in the old list) + CLAUDECODE / CLAUDE_PID / NO_COLOR /
#   GIT_TERMINAL_PROMPT. No persistent user/machine CLAUDE_* vars exist, so nothing intentional is lost.
#   Side effect: when claude exits, the tab closes (no powershell prompt left behind).
foreach ($v in @(Get-ChildItem Env: | Where-Object { $_.Name -like 'CLAUDE_CODE_*' } | ForEach-Object Name) + @('CLAUDECODE','CLAUDE_PID','NO_COLOR','GIT_TERMINAL_PROMPT')) {
  Remove-Item ('Env:' + $v) -ErrorAction SilentlyContinue
}
# The manager never works in a Unity editor, but an unpinned Unity MCP relay connects to the first editor it finds and takes one of its
#   few connections. Point the relay at a placeholder path with no editor; butler-launch.ps1 drops the placeholder for worker windows.
$env:UNITY_PROJECT_PATH = Join-Path $dir 'tmp\butler-no-unity-project'
Remove-Item Env:UNITY_INSTANCE_ID -ErrorAction SilentlyContinue
Set-ButlerClaudeEnv   # the manager uses the configured Claude config folder too
# "/boot " + U+7BA1 U+5BB6 U+958B U+6A5F U+7A0B U+5E8F (ASCII-safe source); keep in step with $Name in butler-manager-restart.ps1
$fixed = '/boot ' + (-join (@(0x7BA1, 0x5BB6, 0x958B, 0x6A5F, 0x7A0B, 0x5E8F) | ForEach-Object { [char]$_ }))
$claudeArgs = @(Butler-ClaudeCommand) + @('--model', $Model)   # claude.exe, or cmd.exe /c claude.cmd (npm install)
if ($FixedName) { $claudeArgs += @('--name', $fixed) }
if ($Boot) { $claudeArgs += '/boot' }
# claude runs under a short-lived cmd.exe that returns 0, so the tab closes when claude ends with a non-zero code (Ctrl+C), same as
# butler-launch.ps1; embedded quotes are escaped for wt.exe's own command-line parsing
$cmd = ($claudeArgs | ForEach-Object { if ($_ -match '\s') { '"' + $_ + '"' } else { $_ } }) -join ' '
$cmd = 'cmd.exe /d /s /c "' + $cmd.Replace('"', '\"') + ' & exit /b 0"'
Start-Process wt.exe -ArgumentList @('new-tab', '--title', ('"' + $title + '"'), '--suppressApplicationTitle', '--tabColor', '#e8903f', '--startingDirectory', ('"' + $dir + '"'), $cmd)
Write-Output "launched Manager window ($Model)"
# also open the live control panel (native window, single instance; see core/docs/console-manual.md)
$panel = Join-Path $PSScriptRoot 'butler-live.exe'
if (-not $NoPanel -and (Test-Path $panel)) { Start-Process $panel; Write-Output "launched PM live panel" }
