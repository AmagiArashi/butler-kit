# butler-plugin-new.ps1 - create a starter plugin in personal\plugins\<Name>\ (never overwritten by kit updates).
#   powershell -NoProfile -ExecutionPolicy Bypass -File core\tools\butler-plugin-new.ps1 -Name my-tweaks [-Data] [-Listen]
# Always writes ui.ps1 (a small console example) and README.md; -Data adds data.ps1, -Listen adds listen.ps1.
# Refuses when the folder already exists. Files are written as UTF-8 with BOM (they may hold Chinese text).
# Plugin API: docs\reference\plugins.md. ASCII only.
param([Parameter(Mandatory = $true)][string]$Name, [switch]$Data, [switch]$Listen)
$ErrorActionPreference = 'Stop'
$PM = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
if ($Name -notmatch '^[A-Za-z0-9][A-Za-z0-9_-]{0,40}$') { "plugin name must be letters, digits, - or _ (got '$Name')"; exit 1 }
$dir = Join-Path $PM "personal\plugins\$Name"
if (Test-Path -LiteralPath $dir) { "already exists: $dir (nothing written)"; exit 1 }
[void](New-Item -ItemType Directory -Path $dir -Force)
$bom = New-Object Text.UTF8Encoding($true)
function Put($file, $text) { [IO.File]::WriteAllText((Join-Path $dir $file), ($text -replace '__NAME__', $Name).Replace("`r`n", "`n").Replace("`n", "`r`n"), $bom) }

Put 'ui.ps1' @'
# __NAME__ / ui.ps1 - loaded by the console (core\tools\butler-live-ui.ps1). API: docs\reference\plugins.md
# Example: one button in the top bar. Delete what you do not need; restart the console after editing.
Register-ButlerUi @{
  name = '__NAME__'
  init = { param($win)
    # $win.Width = 1500; $win.Height = 900          # e.g. your preferred window size
    [void]$win.FindName('TopActions').Children.Add((Btn '__NAME__' { Flash '__NAME__: hello' }))
  }
  # foot = { param($m) "__NAME__: $($m.sessions.Count) windows" }   # footer text
}
'@
Put 'README.md' @'
# __NAME__

Personal plugin (lives in personal\plugins\, so kit updates never overwrite it).

- ui.ps1: console additions. Other optional files: data.ps1 (window state / data), listen.ps1 (Slack commands).
- API and examples: docs\reference\plugins.md
- Turn it off for a while: rename the folder to ___NAME__ (a leading _ is skipped).
'@
if ($Data) {
  Put 'data.ps1' @'
# __NAME__ / data.ps1 - loaded by the data layer (core\tools\butler-live.ps1), also on a background thread.
# Return plain data only (strings, numbers, arrays, hashtables). API: docs\reference\plugins.md
Register-ButlerData @{
  name  = '__NAME__'
  build = { param($m) $m.plugins.'__NAME__' = @{ at = (Get-Date).ToString('HH:mm') } }
}
'@
}
if ($Listen) {
  Put 'listen.ps1' @'
# __NAME__ / listen.ps1 - loaded by the Slack relay (addons\slack\butler-slack-listen.ps1). API: docs\reference\plugins.md
Register-ButlerListen @{
  name  = '__NAME__'
  event = { param($cx) return $false }   # a message from the owner; return $true when this plugin handled it
}
'@
}
"created $dir"
Get-ChildItem -LiteralPath $dir | ForEach-Object { "  $($_.Name)" }
"restart the console to load it"
