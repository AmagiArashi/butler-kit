# butler-live-alerts.ps1 - reminder plumbing for the PM control panel . Logic owned by Claude.
# Rules (manager proposal, ): red = toast once per event key + flash the taskbar ONCE; yellow = toast once
# when the wait starts; blue = nothing but the unread dot. Never loop a flash, never play a continuous sound.
#   Alert-Init $win                       once (after the window has a handle; call from Loaded)
#   Alert-Red  $key $title $body          toast + single taskbar flash, de-duplicated by $key (persisted in tmp\butler-live-toasted.txt)
#   Alert-Yellow $key $title $body        toast only, de-duplicated by $key
#   Alert-Overlay $count                  taskbar overlay badge with the "等你" count (0 removes it); call on every render
# Saved as UTF-8 WITH BOM (PowerShell 5.1).

Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices;
public static class PmFlash {
  [StructLayout(LayoutKind.Sequential)] public struct FLASHWINFO { public uint cbSize; public IntPtr hwnd; public uint dwFlags; public uint uCount; public uint dwTimeout; }
  [DllImport("user32.dll")] static extern bool FlashWindowEx(ref FLASHWINFO pwfi);
  public static bool Once(IntPtr hwnd) {   // FLASHW_ALL (caption + tray), exactly one flash, no timer loop
    var f = new FLASHWINFO(); f.cbSize = (uint)Marshal.SizeOf(typeof(FLASHWINFO)); f.hwnd = hwnd; f.dwFlags = 3; f.uCount = 1; f.dwTimeout = 0;
    return FlashWindowEx(ref f);
  }
}
'@

$script:AlertWin = $null
$script:ToastedF = "$PM\tmp\butler-live-toasted.txt"
$script:Toasted = $null

function Alert-Init($win) { $script:AlertWin = $win }
# Global hotkey (batch 2): Ctrl+Alt+M brings the panel up (restores from mini / minimised) and docks the first waiting window.
Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices;
public static class PmHotkey {
  [DllImport("user32.dll")] public static extern bool RegisterHotKey(IntPtr hWnd, int id, uint fsModifiers, uint vk);
  [DllImport("user32.dll")] public static extern bool UnregisterHotKey(IntPtr hWnd, int id);
}
'@
$script:HotkeyId = 0x5381
function Alert-RegisterHotkey($win, $onPress) {
  try {
    $src = [Windows.Interop.HwndSource]::FromHwnd(([Windows.Interop.WindowInteropHelper]::new($win)).Handle)
    if (-not $src) { return $false }
    $script:HotkeyAction = $onPress
    $hook = [Windows.Interop.HwndSourceHook]{ param($hwnd, $msg, $wParam, $lParam, [ref]$handled) if ($msg -eq 0x0312 -and [int]$wParam -eq $script:HotkeyId) { try { & $script:HotkeyAction } catch {}; $handled = $true }; return [IntPtr]::Zero }
    $src.AddHook($hook); $script:HotkeyHook = $hook
    return [PmHotkey]::RegisterHotKey($src.Handle, $script:HotkeyId, 0x0002 -bor 0x0001, 0x4D)   # MOD_CONTROL | MOD_ALT, 'M'
  } catch { return $false }
}
function Alert-LoadKeys {
  if ($null -ne $script:Toasted) { return }
  $script:Toasted = @{}
  try { if ([IO.File]::Exists($script:ToastedF)) { foreach ($l in [IO.File]::ReadAllLines($script:ToastedF)) { $i = $l.IndexOf('|'); if ($i -gt 0) { $script:Toasted[$l.Substring($i + 1)] = ($l.Substring(0, $i) -as [long]) } } } } catch {}
}
function Alert-Seen($key) { Alert-LoadKeys; return $script:Toasted.ContainsKey($key) }
function Alert-Remember($key) {
  Alert-LoadKeys; $now = NowEpoch; $script:Toasted[$key] = $now
  # keep the file small: drop keys older than 2 days
  $sb = New-Object Text.StringBuilder; foreach ($k in @($script:Toasted.Keys)) { if (($now - $script:Toasted[$k]) -gt 2 * 86400) { $script:Toasted.Remove($k); continue }; [void]$sb.Append("$($script:Toasted[$k])|$k`n") }
  try { [IO.File]::WriteAllText($script:ToastedF, $sb.ToString(), $U8) } catch {}
}
# debounce: event keys carry state_at, which moves every time a window flaps waiting->busy->waiting, so
# one wait used to toast again and again. Alert-Cool returns $true (= suppress) when the same window was toasted for the
# same kind less than $sec ago; otherwise it starts a new cooling period. In-memory only (a restart may toast once more).
$script:CoolAt = @{}
function Alert-Cool($ckey, $sec) {
  $now = NowEpoch
  if ($script:CoolAt.ContainsKey($ckey) -and ($now - $script:CoolAt[$ckey]) -lt $sec) { return $true }
  $script:CoolAt[$ckey] = $now; return $false
}
function Alert-ToastNow($title, $body, $lvl = 'yellow', $task = '') {
  # the desktop mascot takes the notice while the panel runs; the native toast is the fallback (mascot hidden / failed)
  try { if ((Get-Command Mascot-Say -ErrorAction SilentlyContinue) -and (Mascot-Say $lvl ($title -replace '^! ', '') $body $task)) { return } } catch {}
  try { Start-Process powershell -ArgumentList '-NoProfile','-NonInteractive','-WindowStyle','Hidden','-ExecutionPolicy','Bypass','-File',"$PM\core\tools\butler-toast.ps1",'-Title',$title,'-Body',$body -WindowStyle Hidden } catch {}
}
function Alert-Red($key, $title, $body, $task = '') {
  if (-not $key -or (Alert-Seen $key)) { return $false }
  Alert-Remember $key; Alert-ToastNow "! $title" $body 'red' $task
  try { if ($script:AlertWin) { $h = ([Windows.Interop.WindowInteropHelper]::new($script:AlertWin)).Handle; if ($h -ne [IntPtr]::Zero) { [void][PmFlash]::Once($h) } } } catch {}
  return $true
}
function Alert-Yellow($key, $title, $body, $task = '') {
  if (-not $key -or (Alert-Seen $key)) { return $false }
  Alert-Remember $key; Alert-ToastNow $title $body 'yellow' $task; return $true
}
function Alert-Overlay($count) {
  # taskbar badge: a small rounded square with the number, drawn as a DrawingImage (no icon files needed)
  try {
    if (-not $script:AlertWin) { return }
    if (-not $script:AlertWin.TaskbarItemInfo) { $script:AlertWin.TaskbarItemInfo = New-Object System.Windows.Shell.TaskbarItemInfo }
    $n = [int]$count
    if ($n -le 0) { $script:AlertWin.TaskbarItemInfo.Overlay = $null; $script:AlertWin.TaskbarItemInfo.Description = ''; return }
    $dv = New-Object Windows.Media.DrawingVisual; $dc = $dv.RenderOpen()
    $bg = New-Object Windows.Media.SolidColorBrush ([Windows.Media.ColorConverter]::ConvertFromString('#e0a53a'))
    $dc.DrawRoundedRectangle($bg, $null, (New-Object Windows.Rect 0, 0, 16, 16), 4, 4)
    $txt = New-Object Windows.Media.FormattedText (("$n"), [Globalization.CultureInfo]::InvariantCulture, 'LeftToRight', (New-Object Windows.Media.Typeface 'Segoe UI'), $(if ($n -ge 10) { 9.0 } else { 11.0 }), [Windows.Media.Brushes]::Black, 1.0)
    $txt.TextAlignment = 'Center'; $dc.DrawText($txt, (New-Object Windows.Point 8, $(if ($n -ge 10) { 2.0 } else { 1.0 })))
    $dc.Close()
    $rt = New-Object Windows.Media.Imaging.RenderTargetBitmap 16, 16, 96, 96, ([Windows.Media.PixelFormats]::Pbgra32); $rt.Render($dv)
    $script:AlertWin.TaskbarItemInfo.Overlay = $rt; $script:AlertWin.TaskbarItemInfo.Description = "等你 $n"
  } catch {}
}
