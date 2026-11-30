# butler-plugins.ps1 - optional plugins: features a person adds on top of the kit without editing core files.
# A plugin is a folder that holds any of these files (each one is optional):
#   data.ps1    loaded by the data layer (butler-live.ps1, also inside its background worker)
#               -> Register-ButlerData @{ name = 'x'; collect = {..}; classify = {..}; build = {..} }
#   ui.ps1      loaded by the console (butler-live-ui.ps1)
#               -> Register-ButlerUi @{ name = 'x'; init = {..}; tick = {..}; kpis = {..}; pills = {..}; occupy = {..};
#                                       foot = {..}; sig = {..}; close = {..}; status = @{ <waitType> = @{ icon; text; color } } }
#   listen.ps1  loaded by the Slack listener addon (addons\slack\butler-slack-listen.ps1)
#               -> Register-ButlerListen @{ name = 'x'; event = {..}; action = {..}; poll = {..} }
# The hook contracts are in docs\reference\plugins.md.
# Where plugins are looked for, in this order:
#   1. every folder under <kit>\personal\plugins\
#   2. each path in plugin_dirs of personal\butler.cfg (';' separated). A path is either one plugin folder
#      or a folder of plugin folders.
# plugins=off in personal\butler.cfg turns every plugin off. A failing hook is caught and recorded in
# $script:BPErr[<name>]; it never stops the console, the data layer or the listener.
# Files are dot-sourced at script scope by the caller (a function scope would hide the plugin's own functions):
#   foreach ($f in (Get-ButlerPluginFiles 'data.ps1' $PM)) { try { . $f } catch { Set-ButlerPluginError $f $_ } }
# Kept ASCII-only so PowerShell 5.1 reads it with any encoding.

if (-not $script:BPData) { $script:BPData = New-Object Collections.ArrayList }
if (-not $script:BPUi) { $script:BPUi = New-Object Collections.ArrayList }
if (-not $script:BPListen) { $script:BPListen = New-Object Collections.ArrayList }
if (-not $script:BPErr) { $script:BPErr = @{} }

function Get-ButlerPluginCfg([string]$root) {
  # $BUTLER exists when butler-config.ps1 was loaded; the Slack listener does not load it, so read the two keys directly
  $h = @{ plugins = 'on'; plugin_dirs = '' }
  if ($BUTLER) { if ($BUTLER.plugins) { $h.plugins = [string]$BUTLER.plugins }; if ($BUTLER.plugin_dirs) { $h.plugin_dirs = [string]$BUTLER.plugin_dirs }; return $h }
  $f = Join-Path $root 'personal\butler.cfg'
  try { if ([IO.File]::Exists($f)) { foreach ($ln in [IO.File]::ReadAllLines($f, [Text.Encoding]::UTF8)) { $l = ($ln -replace '(^|\s)#.*$', '').Trim(); if ($l -match '^(plugins|plugin_dirs)\s*=\s*(.*)$') { $h[$Matches[1]] = $Matches[2].Trim() } } } } catch {}
  return $h
}

function Get-ButlerPluginFiles([string]$file, [string]$root) {
  $out = @(); $cfg = Get-ButlerPluginCfg $root
  if ($cfg.plugins -eq 'off') { return $out }
  $roots = @(Join-Path $root 'personal\plugins') + @(([string]$cfg.plugin_dirs).Split(';') | ForEach-Object { [Environment]::ExpandEnvironmentVariables($_.Trim()) } | Where-Object { $_ })
  $seen = @{}
  foreach ($r in $roots) {
    if (-not [IO.Directory]::Exists($r)) { continue }
    $dirs = @(); if ([IO.File]::Exists((Join-Path $r $file))) { $dirs = @($r) } else { $dirs = @([IO.Directory]::GetDirectories($r) | Sort-Object) }
    foreach ($d in $dirs) {
      if ([IO.Path]::GetFileName($d).StartsWith('_') -or [IO.Path]::GetFileName($d).StartsWith('.')) { continue }   # _off / .git: skipped
      $f = Join-Path $d $file; $k = $f.ToLowerInvariant()
      if ([IO.File]::Exists($f) -and -not $seen.ContainsKey($k)) { $seen[$k] = $true; $out += $f }
    }
  }
  return $out
}

# Plugin packs for the version label: one entry per folder that holds plugins (personal\plugins, each plugin_dirs path).
# A pack's version is the first line of a VERSION file in that folder or its parent (a repository that keeps its plugins
# in <repo>\plugins\ puts VERSION at the repository root). name = that repository / folder name.
function Get-ButlerPluginPacks([string]$root) {
  $out = @(); $cfg = Get-ButlerPluginCfg $root
  if ($cfg.plugins -eq 'off') { return $out }
  $roots = @(Join-Path $root 'personal\plugins') + @(([string]$cfg.plugin_dirs).Split(';') | ForEach-Object { [Environment]::ExpandEnvironmentVariables($_.Trim()) } | Where-Object { $_ })
  foreach ($r in $roots) {
    if (-not [IO.Directory]::Exists($r)) { continue }
    $names = @(); foreach ($f in @('data.ps1', 'ui.ps1', 'listen.ps1')) { foreach ($p in (Get-ButlerPluginFilesIn $r $f)) { $names += [IO.Path]::GetFileName([IO.Path]::GetDirectoryName($p)) } }
    $names = @($names | Sort-Object -Unique); if (-not $names.Count) { continue }
    $ver = ''; $nm = [IO.Path]::GetFileName($r.TrimEnd('\'))
    foreach ($vd in @($r, [IO.Path]::GetDirectoryName($r.TrimEnd('\')))) {
      if ($vd -and [IO.File]::Exists((Join-Path $vd 'VERSION'))) { try { $ver = ([IO.File]::ReadAllLines((Join-Path $vd 'VERSION'))[0]).Trim(); $nm = [IO.Path]::GetFileName($vd.TrimEnd('\')) } catch {}; break }
    }
    $out += [pscustomobject]@{ name = $nm; version = $ver; dir = $r; plugins = $names }
  }
  return $out
}
function Get-ButlerPluginFilesIn([string]$r, [string]$file) {   # same folder rules as Get-ButlerPluginFiles, for one root
  $dirs = @(); if ([IO.File]::Exists((Join-Path $r $file))) { $dirs = @($r) } else { $dirs = @([IO.Directory]::GetDirectories($r) | Sort-Object) }
  return @($dirs | Where-Object { -not ([IO.Path]::GetFileName($_).StartsWith('_') -or [IO.Path]::GetFileName($_).StartsWith('.')) -and [IO.File]::Exists((Join-Path $_ $file)) } | ForEach-Object { Join-Path $_ $file })
}

function Set-ButlerPluginError($name, $err) {
  $n = [string]$name; if ($n -match '[\\/]') { $n = [IO.Path]::GetFileName([IO.Path]::GetDirectoryName($n)) }
  $msg = $(if ($err -is [Management.Automation.ErrorRecord]) { "$($err.Exception.Message) @ L$($err.InvocationInfo.ScriptLineNumber)" } else { [string]$err })
  $script:BPErr[$n] = $msg
}

function Register-ButlerData([hashtable]$p) { if ($p -and $p.name) { [void]$script:BPData.Add($p) } }
function Register-ButlerUi([hashtable]$p) { if ($p -and $p.name) { [void]$script:BPUi.Add($p) } }
function Register-ButlerListen([hashtable]$p) { if ($p -and $p.name) { [void]$script:BPListen.Add($p) } }

# Calls one hook of every registered plugin in the list. Returns one @{ name; value } per plugin that has the hook
# and did not throw. A throw is recorded in $script:BPErr and skipped.
function Invoke-ButlerHook($list, [string]$hook, [object[]]$hookArgs = @()) {
  $res = New-Object Collections.ArrayList
  if (-not $list -or -not $list.Count) { return ,$res }
  foreach ($p in @($list)) {
    $sb = $p[$hook]; if (-not ($sb -is [scriptblock])) { continue }
    try { $v = & $sb @hookArgs; [void]$res.Add(@{ name = [string]$p.name; value = $v }) }
    catch { Set-ButlerPluginError $p.name "${hook}: $($_.Exception.Message) @ L$($_.InvocationInfo.ScriptLineNumber)" }
  }
  return ,$res
}
