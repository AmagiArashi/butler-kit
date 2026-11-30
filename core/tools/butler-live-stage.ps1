# butler-live-stage.ps1 - docking stage for the PM control panel (route 1 "停靠舞台", ).
# Dot-sourced by butler-live-ui.ps1 after $win and the $Stage Border exist. Logic owned by Claude ; UI by Codex.
# Nothing here types into a window, opens one, or closes one. It only MOVES an existing Windows Terminal window
# (title = T id) onto the stage rectangle and keeps it there while the panel moves or resizes.
#   Stage-Init $win $stageBorder   once
#   Stage-Dock <task>              find that window, place it on the stage, remember it ($script:StageTask)
#   Stage-Undock                   release it and put it back where it was before docking
#   Stage-Next                     dock the first waiting window that is not the current one
# Z-order: when the panel is activated it re-raises the docked window (SWP HWND_TOP, no activate). It is NOT made an
# owned window any more: an owned window is hidden when its owner minimises and destroyed when the owner closes —
# that is what made every docked window "disappear".
# Position: the window's original rect is remembered at dock time and restored on undock / dock-switch / panel
# minimise / panel close, so windows no longer pile up on the stage coordinates.
# Saved as UTF-8 WITH BOM (PowerShell 5.1).

Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices;
public static class PmStage {
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
  [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr h);
  [StructLayout(LayoutKind.Sequential)] public struct LASTINPUTINFO { public uint cbSize; public uint dwTime; }
  [DllImport("user32.dll")] static extern bool GetLastInputInfo(ref LASTINPUTINFO p);
  public static double IdleSeconds() { var li = new LASTINPUTINFO(); li.cbSize = (uint)Marshal.SizeOf(li); if (!GetLastInputInfo(ref li)) return 9999; return (Environment.TickCount - (int)li.dwTime) / 1000.0; }   // 11-08: seconds since the user last touched keyboard / mouse
  [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int cmd);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int w, int hgt, uint flags);
  [DllImport("user32.dll", EntryPoint="SetWindowLongPtrW")] static extern IntPtr SetWindowLongPtr64(IntPtr h, int idx, IntPtr v);
  [DllImport("user32.dll", EntryPoint="GetWindowLongPtrW")] static extern IntPtr GetWindowLongPtr64(IntPtr h, int idx);
  [DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(IntPtr h, int attr, out RECT r, int size);
  const int GWLP_HWNDPARENT = -8; const int DWMWA_EXTENDED_FRAME_BOUNDS = 9;
  public const uint SWP_NOZORDER = 0x0004, SWP_NOACTIVATE = 0x0010, SWP_SHOWWINDOW = 0x0040, SWP_NOOWNERZORDER = 0x0200;
  // (owner helpers removed on purpose: owned windows vanish with the owner — see header)
  // Visible frame (what the user sees) vs. the window rect Windows positions (includes invisible resize borders).
  public static int[] FrameDelta(IntPtr h) {
    RECT w, f; GetWindowRect(h, out w);
    if (DwmGetWindowAttribute(h, DWMWA_EXTENDED_FRAME_BOUNDS, out f, Marshal.SizeOf(typeof(RECT))) != 0) return new int[] { 0, 0, 0, 0 };
    return new int[] { f.L - w.L, f.T - w.T, w.R - f.R, w.B - f.B };   // left, top, right, bottom (>= 0)
  }
  public static int[] VisibleRect(IntPtr h) {
    RECT f; if (DwmGetWindowAttribute(h, DWMWA_EXTENDED_FRAME_BOUNDS, out f, Marshal.SizeOf(typeof(RECT))) != 0) GetWindowRect(h, out f);
    return new int[] { f.L, f.T, f.R - f.L, f.B - f.T };
  }
  // Place so that the VISIBLE frame fills (x, y, w, h) in physical pixels.
  public static bool Place(IntPtr h, int x, int y, int w, int hgt, bool activate) {
    if (IsIconic(h)) ShowWindow(h, 9);
    int[] d = FrameDelta(h);
    uint f = SWP_SHOWWINDOW | SWP_NOOWNERZORDER; if (!activate) f |= SWP_NOACTIVATE;
    return SetWindowPos(h, IntPtr.Zero, x - d[0], y - d[1], w + d[0] + d[2], hgt + d[1] + d[3], f | SWP_NOZORDER);
  }
  public static bool Raise(IntPtr h) {   // bring above the panel without stealing focus
    return SetWindowPos(h, IntPtr.Zero, 0, 0, 0, 0, 0x0001 | 0x0002 | SWP_NOACTIVATE | SWP_SHOWWINDOW);   // NOSIZE|NOMOVE, HWND_TOP
  }
  public static bool Topmost(IntPtr h, bool on) {   // pin / unpin (manager window), keeps position and size
    return SetWindowPos(h, on ? new IntPtr(-1) : new IntPtr(-2), 0, 0, 0, 0, 0x0001 | 0x0002 | SWP_NOACTIVATE);
  }
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] static extern int GetWindowLongW(IntPtr h, int idx);
  public static bool IsTopmost(IntPtr h) { return (GetWindowLongW(h, -20) & 0x00000008) != 0; }   // GWL_EXSTYLE, WS_EX_TOPMOST
}
'@

$script:StageTask = ''
$script:StageHwnd = [IntPtr]::Zero
$script:StageOrigRect = $null   # visible rect (x, y, w, h) before docking; restored on release
$script:StageWin = $null
$script:StageEl = $null
$script:StageLast = @(0, 0, 0, 0)
$script:StageTimer = $null
$script:StageDebounce = $null

function Stage-Rect {
  # physical-pixel rectangle of the stage Border: PointToScreen already applies the DPI transform
  try {
    if (-not $script:StageEl -or -not $script:StageEl.IsVisible) { return $null }
    $p = $script:StageEl.PointToScreen([Windows.Point]::new(0, 0))
    $src = [Windows.PresentationSource]::FromVisual($script:StageEl); $sx = 1.0; $sy = 1.0
    if ($src -and $src.CompositionTarget) { $sx = $src.CompositionTarget.TransformToDevice.M11; $sy = $src.CompositionTarget.TransformToDevice.M22 }
    $pad = 6   # keep the terminal inside the stage border
    $w = [int]([math]::Floor($script:StageEl.ActualWidth * $sx)) - 2 * $pad; $h = [int]([math]::Floor($script:StageEl.ActualHeight * $sy)) - 2 * $pad
    if ($w -lt 200 -or $h -lt 120) { $script:StageErr = "stage too small ($w x $h)"; return $null }
    $script:StageErr = ''
    return @(([int]$p.X + $pad), ([int]$p.Y + $pad), $w, $h)   # parenthesised: in PowerShell the comma binds tighter than +
  } catch { $script:StageErr = $_.Exception.Message; return $null }
}

function Stage-FindHwnd($task) {
  $pat = Butler-TitlePattern $task   # only this install's windows (window_tag), see butler-config.ps1
  $hits = [PmWin]::Find($pat)
  if ($hits.Count) { return [IntPtr]$hits[0].Key }
  # the task may be a non-selected tab inside a Windows Terminal window (share one, ): the background
  # worker's title->hwnd/tab map knows the hosting window; select the tab (FocusTask does) and dock that window
  try { $map = $script:Worker.Shared.WinMap; if ($map) { foreach ($k in @($map.Keys)) { if ($k -match $pat) { if (Get-Command FocusTask -ErrorAction SilentlyContinue) { FocusTask $task }; return [IntPtr][long]$map[$k].hwnd } } } } catch {}
  if (Get-Command FocusTask -ErrorAction SilentlyContinue) { FocusTask $task; foreach ($i in 1..8) { $hits = [PmWin]::Find($pat); if ($hits.Count) { return [IntPtr]$hits[0].Key }; Start-Sleep -Milliseconds 150 } }
  return [IntPtr]::Zero
}

function Stage-Apply($activate = $false) {
  if ($script:StageHwnd -eq [IntPtr]::Zero) { return }
  if (-not [PmStage]::IsWindow($script:StageHwnd)) { Stage-Undock '視窗已關閉'; return }
  $r = Stage-Rect; if (-not $r) { return }
  if ($script:StageWin -and $script:StageWin.WindowState -eq 'Minimized') { return }
  [void][PmStage]::Place($script:StageHwnd, $r[0], $r[1], $r[2], $r[3], $activate)
  $script:StageLast = $r
}

function Stage-Dock($task) {
  if (-not $task) { return }
  $h = Stage-FindHwnd $task
  if ($h -eq [IntPtr]::Zero) { if (Get-Command Flash -ErrorAction SilentlyContinue) { Flash "找不到標題含「$task」的視窗,無法停靠(可能已關閉)。" $true }; return }
  if ($script:StageHwnd -eq $h) { Stage-Apply $true; [void][PmWin]::Focus([long]$h); return }
  if ($script:StageHwnd -ne [IntPtr]::Zero) { Stage-Release }   # puts the previous window back where it was
  $script:StageHwnd = $h; $script:StageTask = $task
  try { $script:StageOrigRect = [PmStage]::VisibleRect($h) } catch { $script:StageOrigRect = $null }
  Stage-Apply $true
  [void][PmWin]::Focus([long]$h)
  if (Get-Command Flash -ErrorAction SilentlyContinue) {
    if ($script:StageLast[2] -gt 0) { Flash "已把「$task」停靠到舞台。要移開就按「取消停靠」,或直接把它拖走。" }
    else { Flash "「$task」已標記停靠,但舞台尺寸取不到($script:StageErr);視窗沒有移動。" $true }
  }
}

function Stage-Release([bool]$restore = $true) {
  if ($script:StageHwnd -ne [IntPtr]::Zero -and $restore) {
    try {
      $r = $script:StageOrigRect
      if ([PmStage]::IsWindow($script:StageHwnd) -and $r -and $r[2] -gt 50 -and $r[3] -gt 50) { [void][PmStage]::Place($script:StageHwnd, $r[0], $r[1], $r[2], $r[3], $false) }
    } catch {}
  }
  $script:StageHwnd = [IntPtr]::Zero; $script:StageTask = ''; $script:StageOrigRect = $null; $script:StageLast = @(0, 0, 0, 0)
}

function Stage-Undock($why = '') {
  $t = $script:StageTask
  Stage-Release
  if ($t -and (Get-Command Flash -ErrorAction SilentlyContinue)) { if ($why) { Flash "「$t」已解除停靠($why),視窗放回原位置。" } else { Flash "「$t」已解除停靠,視窗放回停靠前的位置。" } }
}

function Stage-Next {
  $m = $script:Model; if (-not $m -or -not $m.wait -or -not $m.wait.Count) { if (Get-Command Flash -ErrorAction SilentlyContinue) { Flash '目前沒有在等你的窗。' }; return }
  foreach ($s in $m.wait) { if ($s.task -eq $MgrName) { continue }; if ($s.task -ne $script:StageTask) { Stage-Dock $s.task; return } }   # the manager window never joins the rotation
  if (Get-Command Flash -ErrorAction SilentlyContinue) { Flash "只有目前停靠的這個窗在等你($($MgrName)窗不進輪替)。" }
}

# 管家窗釘住置頂。回傳 $true = 現在已置頂。
$script:MgrPinned = $false
function Stage-PinManager {
  $h = Stage-FindHwnd $MgrName
  if ($h -eq [IntPtr]::Zero) { if (Get-Command Flash -ErrorAction SilentlyContinue) { Flash "找不到$($MgrName)視窗,無法釘住。" $true }; return $false }
  $on = -not [PmStage]::IsTopmost($h)
  [void][PmStage]::Topmost($h, $on); $script:MgrPinned = $on
  if (Get-Command Flash -ErrorAction SilentlyContinue) { if ($on) { Flash "$($MgrName)視窗已釘住(永遠在最上層);再按一次取消。" } else { Flash "$($MgrName)視窗已取消釘住。" } }
  return $on
}
# RUNTIME_RULES §5 last step, mechanism A: type "/exit" + Enter INTO the window.
# This is the ONE place the panel ever sends keystrokes. Guards: caller ensures the user pressed 關閉, HANDOVER was requested,
# the window is idle and not at a permission prompt; here we bring it to the foreground and verify the foreground window is
# that very window before typing; otherwise nothing is typed and the caller falls back to "please type /exit yourself".
function Stage-TypeExit($task) {
  # ): typing /exit kept failing ( typed-no-effect, focuslost).
  # The last step now TERMINATES the worker process instead of typing. Same guards upstream (user pressed 關閉, HANDOVER
  # written, idle, not at a permission prompt). Returns 'typed' on success so the existing closing/FinishClose path is unchanged.
  # The old keystroke path below is kept only as a fallback when the process cannot be identified.
  # no forced kill any more (taskkill left a dead "process exited" tab). core\tools\butler-close.ps1 sends Ctrl+C
  # twice so Claude Code exits normally (SessionEnd -> closed, the WT tab closes). No keystroke fallback either: anything but
  # a clean exit goes back to the caller, which asks the user to type /exit ('busy' = retry on a later tick).
  $k = Stage-KillWorker $task
  if ($k -eq 'killed') { return 'typed' }
  return $k
}
# thin wrapper over core\tools\butler-close.ps1 (guards there: exactly one live window named <task>, start time matches the
# session record, never a non T-number name such as the manager, not busy, not at a permission prompt). Logs to
# tmp\butler-live-close.log. Waits at most 6 s for the exit so the panel is not frozen long; a later exit still finalises
# through the closed/dead branch of CloseTick.
function Stage-KillWorker($task) {
  if (-not $task -or $task -notmatch '^T-') { return 'skip' }
  try {
    $out = (& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'butler-close.ps1') -Task $task -WaitSec 6 | Out-String).Trim(); $code = $LASTEXITCODE
    switch ($code) {
      0 { return 'killed' }
      2 { return 'noproc' }
      3 { return 'ambiguous' }
      4 { if ($out -like 'busy*') { return 'busy' } else { return 'refused' } }
      5 { return 'attachfail' }
      6 { return 'stillalive' }
      default { return "error:$out" }
    }
  } catch { return "error:$($_.Exception.Message)" }
}
function Stage-ManagerPinned { try { $h = Stage-FindHwnd $MgrName; if ($h -ne [IntPtr]::Zero) { return [PmStage]::IsTopmost($h) } } catch {}; return $false }

function Stage-Check {
  # every 2 s: docked window gone -> undock; user dragged it well away from the stage -> treat as undocked
  if ($script:StageHwnd -eq [IntPtr]::Zero) { return }
  if (-not [PmStage]::IsWindow($script:StageHwnd)) { Stage-Undock '視窗已關閉'; return }
  if ($script:StageLast[2] -le 0) { return }
  try {
    $v = [PmStage]::VisibleRect($script:StageHwnd)
    $dx = [math]::Abs($v[0] - $script:StageLast[0]); $dy = [math]::Abs($v[1] - $script:StageLast[1])
    if ($dx -gt 60 -or $dy -gt 60) { Stage-Release $false; if (Get-Command Flash -ErrorAction SilentlyContinue) { Flash '停靠的視窗被你拖走了,已解除停靠(留在你放的位置)。' } }
  } catch {}
}

function Stage-Init($win, $stageEl) {
  $script:StageWin = $win; $script:StageEl = $stageEl
  $script:StageDebounce = New-Object Windows.Threading.DispatcherTimer; $script:StageDebounce.Interval = [TimeSpan]::FromMilliseconds(120)
  $script:StageDebounce.Add_Tick({ $script:StageDebounce.Stop(); Stage-Apply $false })
  $kick = { $script:StageDebounce.Stop(); $script:StageDebounce.Start() }
  $win.Add_LocationChanged($kick); $win.Add_SizeChanged($kick); $stageEl.Add_SizeChanged($kick)
  # panel minimised => docking makes no sense: put the window back and release
  $win.Add_StateChanged({ if ($script:StageWin.WindowState -eq 'Minimized') { if ($script:StageHwnd -ne [IntPtr]::Zero) { Stage-Undock '控制台縮小' } } else { Stage-Apply $false } })
  # when the panel is clicked it would cover the stage: re-raise the docked window above the panel without stealing focus
  $win.Add_Activated({ if ($script:StageHwnd -ne [IntPtr]::Zero -and [PmStage]::IsWindow($script:StageHwnd)) { [void][PmStage]::Raise($script:StageHwnd) } })
  $win.Add_Closing({ Stage-Release; if ($script:StageTimer) { $script:StageTimer.Stop() } })   # Closing (not Closed): restore while we still can
  $script:StageTimer = New-Object Windows.Threading.DispatcherTimer; $script:StageTimer.Interval = [TimeSpan]::FromSeconds(2)
  $script:StageTimer.Add_Tick({ Stage-Check }); $script:StageTimer.Start()
}
