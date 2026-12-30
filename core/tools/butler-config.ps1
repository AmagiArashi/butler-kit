# butler-config.ps1 - one place for the personal settings every butler-kit tool reads.
# Dot-source it after $PM is set:   . "$PM\core\tools\butler-config.ps1"
# Gives $BUTLER (hashtable) and $MgrName (the manager window name = its title and task id).
# Settings file: <kit root>\personal\butler.cfg, one "key=value" per line, '#' starts a comment. Written by setup.ps1.
#   manager_name       manager window name (default: the two CJK characters for "manager")
#   default_model      model for new windows when nobody picks one (default: opus)
#   claude_config_dir  Claude Code settings folder (default: %USERPROFILE%\.claude); windows get CLAUDE_CONFIG_DIR
#   projects_root      folder that holds your projects (used by setup / open-worker)
#   auto_switch        on | off: swap accounts automatically when one is used up (default: on)
#   switch_at          percent of the 5h / 7d window that counts as used up (default: 100)
#   approve_moves      on | off: when the login changes between regular accounts, answer Claude Code's "This session belongs to another
#                      account" beforehand so open windows go on by themselves; never for protected accounts (default: on)
#   show_codex         auto | on | off: Codex usage and the Codex account button in the console (default: auto = on when this
#                      computer has a Codex login, i.e. an auth.json in the Codex folder or in codex_slots_dir; setup -Addon codex sets on).
#                      auto with no login: only a "+ Codex" entry that sets Codex up from the console; off hides everything Codex
#   codex_slots_dir    extra Codex logins, one CODEX_HOME folder each (default: %USERPROFILE%\.codex-slots; addons\codex\codex-account.ps1)
#   accounts_dir       saved account slots (default: %USERPROFILE%\.claude-accounts, or <claude_config_dir>-accounts when that is not the default)
#   special_root       config folders of protected accounts (default: %USERPROFILE%\.claude-special, or <claude_config_dir>-special)
#   update_check       on | off: the console looks for a newer butler-kit release once a day and only shows a notice (default: on)
#   update_repo        owner/name of the repository the zip-install check asks GitHub about (default: the official repository)
#   update_api         GitHub API base for the zip-install check and update (default https://api.github.com; tests point it elsewhere)
#   update_install     on | off: the notice offers an update button (butler-update.ps1) that runs only when pressed (default: on)
#   plugins            on | off: load plugins from personal\plugins\ and plugin_dirs (default: on; see docs\reference\plugins.md)
#   plugin_dirs        extra plugin folders, ';' separated (default: none)
#   window_tag         tag added to window titles, " [tag]" (default: none for the default config folder, else its name, e.g. butlertest;
#                      "none" turns it off)
# Kept ASCII-only so PowerShell 5.1 reads it with any encoding; CJK defaults are built from code points.
if (-not $PM) { $PM = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent }
function Read-ButlerCfg([string]$root) {
  $c = [ordered]@{
    manager_name      = [string]([char]0x7BA1) + [string]([char]0x5BB6)
    default_model     = 'opus'
    claude_config_dir = ''
    projects_root     = ''
    auto_switch       = 'on'
    switch_at         = '100'
    approve_moves     = 'on'
    show_codex        = 'auto'
    update_check      = 'on'
    update_repo       = 'AmagiArashi/butler-kit'
    update_install    = 'on'
    update_api        = 'https://api.github.com'
    plugins           = 'on'
    plugin_dirs       = ''
  }
  $p = Join-Path $root 'personal\butler.cfg'
  try {
    if ([IO.File]::Exists($p)) {
      foreach ($l in [IO.File]::ReadAllLines($p, [Text.Encoding]::UTF8)) {
        $l = ($l -replace '^\s*#.*$', '').Trim(); $i = $l.IndexOf('='); if ($i -le 0) { continue }
        $k = $l.Substring(0, $i).Trim(); $v = $l.Substring($i + 1).Trim()
        if ($v) { $c[$k] = $v }
      }
    }
  } catch {}
  $home0 = Join-Path $env:USERPROFILE '.claude'
  if (-not $c.claude_config_dir) { $c.claude_config_dir = $home0 }
  $d = ([Environment]::ExpandEnvironmentVariables([string]$c.claude_config_dir)).TrimEnd('\', '/')
  try { $d = [IO.Path]::GetFullPath($d) } catch {}
  $c.claude_config_dir = $d
  # Claude Code keeps .claude.json in the home folder only when CLAUDE_CONFIG_DIR is unset; with it set, everything is inside that folder.
  $c.claude_default = ($d -ieq $home0)
  $c.claude_json = $(if ($c.claude_default) { Join-Path $env:USERPROFILE '.claude.json' } else { Join-Path $d '.claude.json' })
  $c.claude_cred = Join-Path $d '.credentials.json'
  $c.claude_sessions = Join-Path $d 'sessions'
  $c.claude_settings = Join-Path $d 'settings.json'
  # saved account slots and protected-account config dirs sit next to the config folder, so a test install never touches the real ones
  if (-not $c.accounts_dir) { $c.accounts_dir = $(if ($c.claude_default) { Join-Path $env:USERPROFILE '.claude-accounts' } else { "$d-accounts" }) }
  if (-not $c.special_root) { $c.special_root = $(if ($c.claude_default) { Join-Path $env:USERPROFILE '.claude-special' } else { "$d-special" }) }
  $c.codex_slots_dir = $(if ($c.codex_slots_dir) { ([Environment]::ExpandEnvironmentVariables([string]$c.codex_slots_dir)).TrimEnd('\', '/') } else { Join-Path $env:USERPROFILE '.codex-slots' })
  # window_tag: two installs on one machine (e.g. a test install) both have a manager window with the same name; the console finds
  # windows by title, so a non-default install tags its window titles " [tag]" and only looks for its own tag
  if (-not $c.Contains('window_tag') -or $null -eq $c.window_tag) { $c.window_tag = '' }
  if (-not $c.window_tag -and -not $c.claude_default) { $c.window_tag = ((Split-Path $d -Leaf) -replace '^\.?claude-?', '' -replace '[^A-Za-z0-9_-]', '') ; if (-not $c.window_tag) { $c.window_tag = 'alt' } }
  if ($c.window_tag -eq 'none') { $c.window_tag = '' }
  # show_codex=auto: a Codex login on this computer turns the Codex cells on (checks files only, no codex command is run);
  #   with no login yet the console shows a "+ Codex" entry instead (codex_entry), so Codex can be set up from the console
  $c.codex_entry = ([string]$c.show_codex -notmatch '^(on|off)$')
  if ($c.codex_entry) { $c.show_codex = $(if (Test-CodexLogin $c.codex_slots_dir) { 'on' } else { 'off' }) }
  return $c
}
# true when this computer has a Codex login: auth.json in the normal Codex folder or in any folder under codex_slots_dir (files only)
function Test-CodexLogin([string]$slotsDir) {
  $c0 = $(if ($env:CODEX_HOME -and -not $env:BUTLER_CODEX_SLOT) { $env:CODEX_HOME } else { Join-Path $env:USERPROFILE '.codex' })
  if ([IO.File]::Exists((Join-Path $c0 'auth.json'))) { return $true }
  if ($slotsDir -and [IO.Directory]::Exists($slotsDir)) { foreach ($s in [IO.Directory]::GetDirectories($slotsDir)) { if ([IO.File]::Exists((Join-Path $s 'auth.json'))) { return $true } } }
  return $false
}
# show_codex=auto re-checked on every console refresh, so a login made after the console started turns the Codex cells on
function Butler-CodexOn {
  if ([string]$BUTLER.show_codex -eq 'on') { return $true }
  if ($BUTLER.codex_entry -and (Test-CodexLogin $BUTLER.codex_slots_dir)) { $BUTLER.show_codex = 'on'; return $true }
  return $false
}
# Name of the protected account a window runs on, told by its own config folder (cfg= in the .usage file, written by the statusline):
# <special_root>\<name> -> <name>; '' = the shared login. Accepts C:\x, C:/x and /c/x forms.
function Butler-SpecialOf([string]$cfg) {
  if (-not $cfg) { return '' }
  $a = $cfg.Replace('/', '\') -replace '^\\([A-Za-z])\\', '$1:\'; $r = ([string]$BUTLER.special_root).Replace('/', '\').TrimEnd('\') + '\'
  if ($a.StartsWith($r, [StringComparison]::OrdinalIgnoreCase)) { return ($a.Substring($r.Length).Split('\')[0]) }
  return ''
}
# Windows opened by butler-* must use the same config folder: set CLAUDE_CONFIG_DIR only when it is not the default one.
function Set-ButlerClaudeEnv { if ($BUTLER.claude_default) { Remove-Item Env:CLAUDE_CONFIG_DIR -ErrorAction SilentlyContinue } else { $env:CLAUDE_CONFIG_DIR = $BUTLER.claude_config_dir } }
# Codex logins: 'default' = the normal Codex folder (CODEX_HOME of this process, else %USERPROFILE%\.codex); every sub-folder of
# codex_slots_dir is one more login (name = folder name). One CODEX_HOME folder holds exactly one login; a window picks one with
# butler-launch -CodexAccount <name>, and its codex mcp-server inherits CODEX_HOME from claude.
function Get-CodexHomes {
  $out = @()
  $d0 = $(if ($env:CODEX_HOME -and -not $env:BUTLER_CODEX_SLOT) { $env:CODEX_HOME } else { Join-Path $env:USERPROFILE '.codex' })
  $out += [pscustomobject]@{ name = 'default'; dir = $d0 }
  if ([IO.Directory]::Exists($BUTLER.codex_slots_dir)) {
    foreach ($s in [IO.Directory]::GetDirectories($BUTLER.codex_slots_dir)) { $n = Split-Path $s -Leaf; if ($n -match '^[A-Za-z0-9_.-]{1,40}$' -and $n -ne 'default') { $out += [pscustomobject]@{ name = $n; dir = $s } } }
  }
  $out
}
# Window titles this install sets, and the regex the console uses to find one of its windows by task (or the manager name).
function Butler-Title([string]$t) { if ($BUTLER.window_tag) { return "$t [$($BUTLER.window_tag)]" }; return $t }
function Butler-TitlePattern([string]$task) {
  $console = [string]([char]0x63A7) + [string]([char]0x5236) + [string]([char]0x53F0)   # the console's own windows are never targets
  $core = if ($task -eq $MgrName) { '(?!.*' + $console + ')(^|.*\s)' + [regex]::Escape($MgrName) } else { '(^|.*\s)' + [regex]::Escape($task) + '(\s|$)' }
  $own = if ($BUTLER.window_tag) { '(?=.*\[' + [regex]::Escape($BUTLER.window_tag) + '\]\s*$)' } else { '(?!.*\[[A-Za-z0-9_-]+\]\s*$)' }
  return '^' + $own + $core
}
# Claude Code: the native claude.exe first (PATH, then %USERPROFILE%\.local\bin), else the npm claude.cmd. A .cmd needs cmd.exe /c
# when Windows Terminal starts it; the console's close / liveness checks only recognise claude.exe processes.
function Find-ClaudeExe {
  $e = (Get-Command claude.exe -ErrorAction SilentlyContinue | Select-Object -First 1).Source
  if (-not $e) { $p = Join-Path $env:USERPROFILE '.local\bin\claude.exe'; if (Test-Path $p) { $e = $p } }
  if (-not $e) { $e = (Get-Command claude.cmd -ErrorAction SilentlyContinue | Select-Object -First 1).Source }
  return $e
}
function Butler-ClaudeCommand { $e = Find-ClaudeExe; if (-not $e) { $e = Join-Path $env:USERPROFILE '.local\bin\claude.exe' }; if ($e -like '*.cmd') { return @('cmd.exe', '/c', $e) }; return @($e) }
$BUTLER = Read-ButlerCfg $PM
$MgrName = [string]$BUTLER.manager_name
