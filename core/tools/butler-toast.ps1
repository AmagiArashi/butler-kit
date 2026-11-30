# butler-toast.ps1 - Windows toast notification used by butler-hook.sh.
# Usage: powershell -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File butler-toast.ps1 -Title "..." -Body "..."
# ASCII-only source (PS 5.1 reads .ps1 as system codepage without BOM); CJK arrives via runtime args.
param([string]$Title = 'Claude Code', [string]$Body = '')
# while the control panel runs with its desktop mascot, hand the notice to the mascot instead of
# a Windows toast. tmp\butler-live-mascot.on is the mascot heartbeat (rewritten every 10 s); missing or older than 45 s = native toast.
try {
  $pm = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
  $on = Join-Path $pm 'tmp\butler-live-mascot.on'
  if ([IO.File]::Exists($on) -and ([DateTime]::UtcNow - [IO.File]::GetLastWriteTimeUtc($on)).TotalSeconds -lt 45) {
    $qd = Join-Path $pm 'coordination\live\mascot'
    if (-not [IO.Directory]::Exists($qd)) { [void][IO.Directory]::CreateDirectory($qd) }
    $mgr = [string][char]0x7BA1 + [char]0x5BB6
    $tk = ''; $first = ($Title -replace '^!\s*', '').Split(' ')[0]; if ($first -match '^T-' -or $first -eq $mgr) { $tk = $first }
    $lvl = 'yellow'; if ($Title.StartsWith('!')) { $lvl = 'red' }
    $o = [ordered]@{ lvl = $lvl; title = ($Title -replace '^!\s*', ''); body = $Body; task = $tk; at = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() }
    $name = '{0}-{1}' -f [DateTime]::UtcNow.ToString('yyyyMMddHHmmssfff'), [Guid]::NewGuid().ToString('N').Substring(0, 6)
    $tmp = Join-Path $qd "$name.tmp"
    [IO.File]::WriteAllText($tmp, ($o | ConvertTo-Json -Compress), (New-Object Text.UTF8Encoding $false))
    [IO.File]::Move($tmp, (Join-Path $qd "$name.json"))
    exit 0
  }
} catch {}
# the panel's "Windows notice" switch. tmp\butler-toast.off exists = native toast off (the panel still shows everything).
try { if ([IO.File]::Exists((Join-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) 'tmp\butler-toast.off'))) { exit 0 } } catch {}
try {
  [Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime] | Out-Null
  [Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime] | Out-Null
  $t = [System.Security.SecurityElement]::Escape($Title)
  $b = [System.Security.SecurityElement]::Escape($Body)
  $xml = "<toast duration='long'><visual><binding template='ToastGeneric'><text>$t</text><text>$b</text></binding></visual><audio src='ms-winsoundevent:Notification.Default'/></toast>"
  $doc = New-Object Windows.Data.Xml.Dom.XmlDocument
  $doc.LoadXml($xml)
  $toast = New-Object Windows.UI.Notifications.ToastNotification $doc
  $appId = '{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\WindowsPowerShell\v1.0\powershell.exe'
  [Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier($appId).Show($toast)
} catch {
  # Fallback: tray balloon (older/locked-down hosts)
  Add-Type -AssemblyName System.Windows.Forms
  Add-Type -AssemblyName System.Drawing
  $n = New-Object System.Windows.Forms.NotifyIcon
  $n.Icon = [System.Drawing.SystemIcons]::Information
  $n.Visible = $true
  $n.ShowBalloonTip(8000, $Title, $Body, [System.Windows.Forms.ToolTipIcon]::Info)
  Start-Sleep -Seconds 9
  $n.Dispose()
}
