# butler-nudge.ps1 - wake a Claude Code window whose command queue holds a panel note without running it.
# Writes two harmless console input records into the window's console (FOCUS_EVENT set-focus, WINDOW_BUFFER_SIZE_EVENT with
# the current size) - the same thing a user clicking into / resizing the window produces. NO key events: nothing is typed,
# no Enter, no Esc. The note itself is not sent again (it already sits in the queue; a resend would arrive twice).
# Experimental: whether this releases the queue is unproven; the caller logs the outcome in <sid>.events.
# Usage: butler-nudge.ps1 -TargetPid <claude.exe pid>   exit 0 ok / 2 bad pid / 5 attach failed / 6 open console failed / 7 write failed
# ASCII only (PS 5.1).
param([int]$TargetPid = 0)
if ($TargetPid -le 0) { exit 2 }
try { $p = Get-Process -Id $TargetPid -ErrorAction Stop; if ($p.ProcessName -notmatch '^claude') { exit 2 } } catch { exit 2 }

$helper = @"
Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices;
public static class ButlerNudge {
  [StructLayout(LayoutKind.Explicit, Size = 20)] public struct REC {
    [FieldOffset(0)] public ushort EventType;
    [FieldOffset(4)] public int Focus;
    [FieldOffset(4)] public short X;
    [FieldOffset(6)] public short Y;
  }
  [StructLayout(LayoutKind.Sequential)] public struct CSBI { public short bx, by, cx, cy; public ushort attr; public short l, t, r, b; public short mx, my; }
  [DllImport("kernel32.dll")] public static extern bool FreeConsole();
  [DllImport("kernel32.dll")] public static extern bool AttachConsole(uint p);
  [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] public static extern IntPtr CreateFileW(string n, uint a, uint s, IntPtr sa, uint c, uint f, IntPtr t);
  [DllImport("kernel32.dll")] public static extern bool CloseHandle(IntPtr h);
  [DllImport("kernel32.dll", SetLastError = true)] public static extern bool WriteConsoleInputW(IntPtr h, REC[] r, uint n, out uint w);
  [DllImport("kernel32.dll")] public static extern bool GetConsoleScreenBufferInfo(IntPtr h, out CSBI i);
  public static int Run(uint pid) {
    FreeConsole();
    if (!AttachConsole(pid)) return 5;
    IntPtr inp = CreateFileW("CONIN$", 0xC0000000, 3, IntPtr.Zero, 3, 0, IntPtr.Zero);
    IntPtr outp = CreateFileW("CONOUT$", 0xC0000000, 3, IntPtr.Zero, 3, 0, IntPtr.Zero);
    if (inp == new IntPtr(-1)) { FreeConsole(); return 6; }
    short x = 120, y = 30; CSBI ci;
    if (outp != new IntPtr(-1) && GetConsoleScreenBufferInfo(outp, out ci)) { x = (short)(ci.r - ci.l + 1); y = (short)(ci.b - ci.t + 1); }
    REC[] r = new REC[2];
    r[0].EventType = 0x10; r[0].Focus = 1;              // FOCUS_EVENT, set focus
    r[1].EventType = 0x04; r[1].X = x; r[1].Y = y;      // WINDOW_BUFFER_SIZE_EVENT, current size
    uint w; bool ok = WriteConsoleInputW(inp, r, 2, out w);
    CloseHandle(inp); if (outp != new IntPtr(-1)) CloseHandle(outp);
    FreeConsole();
    return ok ? 0 : 7;
  }
}
'@
exit [ButlerNudge]::Run([uint32]$TargetPid)
"@
$enc = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($helper))
$h = Start-Process powershell -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-EncodedCommand', $enc) -WindowStyle Hidden -PassThru -Wait
exit $h.ExitCode
