# butler-manager.ps1 - launch the Manager (Orchestrator) window with a fixed title.
# Usage: powershell -File butler-manager.ps1 [-Model <model>]   (default: default_model in personal\butler.cfg)
# Identification is by TITLE only ("Manager"); colors inherit the default Windows Terminal profile
# (same look as worker windows, per ).
param([string]$Model='')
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
Set-ButlerClaudeEnv   # the manager uses the configured Claude config folder too
$claudeCmd = @(Butler-ClaudeCommand | ForEach-Object { '"' + $_ + '"' })   # claude.exe, or cmd.exe /c claude.cmd (npm install)
$wtArgs = @('new-tab', '--title', ('"' + $title + '"'), '--suppressApplicationTitle', '--tabColor', '#e8903f', '--startingDirectory', ('"' + $dir + '"')) + $claudeCmd + @('--model', $Model)   # one flat array (a nested array cannot be converted to a string)
Start-Process wt.exe -ArgumentList $wtArgs
Write-Output "launched Manager window ($Model)"
# also open the live control panel (native window, single instance; see core/docs/console-manual.md)
$panel = Join-Path $PSScriptRoot 'butler-live.exe'
if (Test-Path $panel) { Start-Process $panel; Write-Output "launched PM live panel" }
