# butler-live-ui.ps1 - PM live control panel as a native WPF window . No browser.
# v4 direction A; actions retained from v3: the panel is an OPERATING surface for three actions only —
#   切到該窗 (Win32 SetForegroundWindow by window title), notes to a window (coordination/live/<sid>.note, delivered by the
#   UserPromptSubmit hook on the window's next prompt; written by the preview / close flows and the Slack addon). No 留言 / 交辦 buttons (v0.1.0). It never types into a window and never opens a new task window (manager gate stays).
# Reuses the data layer of butler-live.ps1 (dot-sourced: functions only); Build fills $script:Model every tick.
# Launched by core/tools/butler-live.exe (csc-compiled stub) or directly:
#   powershell -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -STA -File butler-live-ui.ps1
# Saved as UTF-8 WITH BOM (PowerShell 5.1).
param([int]$Interval = 5)
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, UIAutomationClient, UIAutomationTypes
. "$PSScriptRoot\butler-live.ps1"
$PIDF = "$PM\tmp\butler-live-ui.pid"; $MODEF = "$PM\tmp\butler-live-ui.mode"; $REQDIR = "$PM\coordination\requests"
if ([IO.File]::Exists($PIDF)) { $op = ([IO.File]::ReadAllText($PIDF).Trim()) -as [int]; if ($op -and $op -ne $PID) { try { $null = [Diagnostics.Process]::GetProcessById($op); exit 0 } catch {} } }   # single instance
[IO.File]::WriteAllText($PIDF, "$PID")

# ---- Win32: find a top-level window by title and bring it to front (each wt worker is its own window, title = T id) ----
Add-Type -TypeDefinition @'
using System; using System.Text; using System.Collections.Generic; using System.Runtime.InteropServices; using System.Text.RegularExpressions;
public static class PmWin {
  public delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc p, IntPtr l);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] static extern int GetWindowTextLength(IntPtr h);
  [DllImport("user32.dll")] static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] static extern bool IsIconic(IntPtr h);
  [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr h, int cmd);
  [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
  [DllImport("user32.dll")] static extern int GetClassName(IntPtr h, StringBuilder s, int n);
  public static List<KeyValuePair<long,string>> Find(string pattern) {
    var re = new Regex(pattern); var o = new List<KeyValuePair<long,string>>();
    EnumWindows((h, l) => { if (!IsWindowVisible(h)) return true; int n = GetWindowTextLength(h); if (n == 0) return true;
      var sb = new StringBuilder(n + 1); GetWindowText(h, sb, n + 1); var t = sb.ToString();
      if (re.IsMatch(t)) o.Add(new KeyValuePair<long,string>(h.ToInt64(), t)); return true; }, IntPtr.Zero);
    return o; }
  public static List<long> FindClass(string cls) {   // e.g. CASCADIA_HOSTING_WINDOW_CLASS = Windows Terminal
    var o = new List<long>();
    EnumWindows((h, l) => { if (!IsWindowVisible(h)) return true; var sb = new StringBuilder(256); GetClassName(h, sb, 256); if (sb.ToString() == cls) o.Add(h.ToInt64()); return true; }, IntPtr.Zero);
    return o; }
  public static bool Focus(long hwnd) {
    var h = new IntPtr(hwnd); if (IsIconic(h)) ShowWindow(h, 9);
    keybd_event(0x12, 0, 0, UIntPtr.Zero); keybd_event(0x12, 0, 2, UIntPtr.Zero);   // Alt tap: lets a non-foreground process take the foreground
    return SetForegroundWindow(h); }
}
'@

# palette and shapes follow the layout mock-up
$C = @{ bg = '#14171c'; sur = '#1c2128'; sur2 = '#232a33'; line = '#2e3640'; fg = '#e6e9ee'; dim = '#8a93a2'; orange = '#e08a3a'; ok = '#57b97a'; warn = '#e0b341'; crit = '#e8634f'; info = '#5aa9e6'; top = '#14171c'; btn = '#232a33'; btnH = '#2e3742'; pri = '#5aa9e6'; priH = '#7dbdf0'; mgr = '#1c2128'; mgrL = '#2e3640' }
function Br($hex) { return [Windows.Media.BrushConverter]::new().ConvertFromString($hex) }
function TB($text, $size = 13, $color = $C.fg, $bold = $false, $wrap = $true) {
  $t = New-Object Windows.Controls.TextBlock; $t.Text = [string]$text; $t.FontSize = $size; $t.Foreground = (Br $color); if ($bold) { $t.FontWeight = 'Bold' }
  if ($wrap) { $t.TextWrapping = 'Wrap' } else { $t.TextTrimming = 'CharacterEllipsis' }; return $t
}
function Box($bg, $border, $radius = 8, $pad = '10,8') {
  $b = New-Object Windows.Controls.Border; $b.Background = (Br $bg); $b.BorderBrush = (Br $border); $b.BorderThickness = [Windows.Thickness]::new(1); $b.CornerRadius = [Windows.CornerRadius]::new([double]$radius)
  $pp = $pad -split ','; $b.Padding = [Windows.Thickness]::new([double]$pp[0], [double]$pp[1], [double]$pp[0], [double]$pp[1]); return $b
}
function Col($g, $star) { $cd = New-Object Windows.Controls.ColumnDefinition; if ($star) { $cd.Width = [Windows.GridLength]::new(1, [Windows.GridUnitType]::Star) } else { $cd.Width = [Windows.GridLength]::Auto }; [void]$g.ColumnDefinitions.Add($cd) }
function VStack() { $s = New-Object Windows.Controls.StackPanel; $s.Orientation = 'Vertical'; return $s }
function HStack() { $s = New-Object Windows.Controls.StackPanel; $s.Orientation = 'Horizontal'; return $s }
function Wrap() { $w = New-Object Windows.Controls.WrapPanel; $w.Orientation = 'Horizontal'; return $w }
function M($el, $l, $t, $r, $b) { $el.Margin = [Windows.Thickness]::new($l, $t, $r, $b); return $el }
function H2($text, $sub = '') { $s = HStack; [void]$s.Children.Add((M (TB $text.ToUpper() 13 $C.fg $true) 0 14 0 6)); if ($sub) { [void]$s.Children.Add((M (TB $sub 12 $C.dim) 8 15 0 6)) }; return $s }   # A2: section headers readable
function Chip($g) {
  $c = ProjectColor $g; $n = $projects[$g]; if ($n -eq '待填') { $n = '' }; $txt = $g; if ($n) { $txt += "  $n" }
  $b = Box 'Transparent' $c 3 '6,0'; $b.Child = (TB $txt 11 $c $false $false); $b.VerticalAlignment = 'Center'; return $b
}
function Pill($text, $color) { $b = Box 'Transparent' $color 3 '6,0'; $b.Child = (TB $text 11 $color $false $false); $b.VerticalAlignment = 'Center'; $b.Margin = [Windows.Thickness]::new(0, 0, 6, 0); return $b }
function Dot($color, $glow = $false) { $e = New-Object Windows.Shapes.Ellipse; $e.Width = 9; $e.Height = 9; $e.Fill = (Br $color); $e.VerticalAlignment = 'Center'; if ($glow) { $g = New-Object Windows.Media.Effects.DropShadowEffect; $g.Color = [Windows.Media.ColorConverter]::ConvertFromString($color); $g.BlurRadius = 8; $g.ShadowDepth = 0; $e.Effect = $g }; return $e }
function StateColor($st) { switch ($st) { 'busy' { $C.info } 'waiting' { $C.warn } 'idle' { $C.warn } default { '#4a5160' } } }
function Kpi($val, $label, $color = $C.fg, $sub = '') {
  $b = Box $C.sur $C.line 8 '10,4'; $b.MinWidth = 72; $b.Margin = [Windows.Thickness]::new(6, 0, 0, 0)
  $v = VStack; $t1 = TB $val 22 $color $true; $t1.HorizontalAlignment = 'Center'; $t2 = TB $label 12 $C.dim; $t2.HorizontalAlignment = 'Center'; [void]$v.Children.Add($t1); [void]$v.Children.Add($t2)
  if ($sub) { $t3 = TB $sub 10 $C.dim $false $false; $t3.HorizontalAlignment = 'Center'; [void]$v.Children.Add($t3) }
  $b.Child = $v; return $b
}
function Bar($pct) {
  $bg = Box '#262a34' '#262a34' 3 '0,0'; $bg.Height = 6; $bg.Margin = [Windows.Thickness]::new(0, 6, 0, 2)
  $col = $C.info; if ($pct -ge 85) { $col = $C.crit } elseif ($pct -ge 60) { $col = $C.warn }
  $g = New-Object Windows.Controls.Grid; $fg = Box $col $col 3 '0,0'; $fg.HorizontalAlignment = 'Left'; $fg.Height = 6
  $g.Add_SizeChanged({ param($s, $e) $s.Children[0].Width = [math]::Max(0, $s.ActualWidth * ([math]::Min(100, $pct) / 100.0)) }.GetNewClosure())
  [void]$g.Children.Add($fg); $bg.Child = $g; return $bg
}
# Border-based button (consistent dark look; WPF Button's hover chrome is light). $click is a scriptblock.
function Btn($text, $click, $primary = $false, $size = 11) {
  $bg = $C.btn; $hb = $C.btnH; $bd = $C.line; $tc = $C.fg; if ($primary) { $bg = $C.pri; $hb = $C.priH; $bd = $C.pri; $tc = '#0c1622' }
  $pad = '9,2'; if ($size -ge 12) { $pad = '10,3' }
  $b = Box $bg $bd 4 $pad; $b.Child = (TB $text $size $tc $primary $false); $b.Cursor = [Windows.Input.Cursors]::Hand; $b.Margin = [Windows.Thickness]::new(6, 0, 0, 0); $b.VerticalAlignment = 'Center'
  $b.Add_MouseEnter({ param($s, $e) $s.Background = (Br $hb) }.GetNewClosure()); $b.Add_MouseLeave({ param($s, $e) $s.Background = (Br $bg) }.GetNewClosure())
  $b.Add_MouseLeftButtonDown({ param($sender, $e) $e.Handled = $true }.GetNewClosure())
  $b.Add_MouseLeftButtonUp({ param($sender, $e) $e.Handled = $true; try { & $click } catch { Flash "error: $($_.Exception.Message)" $true } }.GetNewClosure()); return $b
}
# ---- 頂列開關(整顆變色 + 撥桿)----
# 綠 = 開、暗灰 = 關、黃 = 只開一部分 / 隱藏中、紅 = 連不上。文字一律「圖示 名稱:狀態」,改狀態只呼叫 Tog-Set,不要直接改 Child
function Tog-State([string]$v) {
  if ($v -eq '開') { return 'on' }; if ($v -eq '關') { return 'off' }; if ($v -eq '連不上') { return 'bad' }
  if ($v -match '^(\d+)/(\d+)$') { if ([int]$Matches[1] -eq 0) { return 'off' }; if ($Matches[1] -eq $Matches[2]) { return 'on' } }
  return 'mid'
}
function Tog-Set($b, [string]$text) {
  if (-not $b -or [string]$b.Tag.text -eq $text) { return }
  $i = $text.LastIndexOf(':'); $nm = $text; $v = ''; if ($i -gt 0) { $nm = $text.Substring(0, $i); $v = $text.Substring($i + 1) }
  $st = Tog-State $v
  $p = @{ on = @('#2f7d4b', '#398f58', '#57b97a', '#ffffff'); mid = @('#6b5416', '#7d631d', '#e0b341', '#ffffff'); bad = @('#8f3324', '#a33d2c', '#e8634f', '#ffffff'); off = @('#181c22', '#232a33', '#2e3640', '#8a93a2') }[$st]
  $row = HStack; $t1 = TB $nm 11 $p[3] ($st -ne 'off') $false; $t1.VerticalAlignment = 'Center'; [void]$row.Children.Add($t1)
  if ($v -eq '開' -or $v -eq '關') {
    $k = New-Object Windows.Shapes.Ellipse; $k.Width = 8; $k.Height = 8; $k.Margin = [Windows.Thickness]::new(2); $k.Fill = (Br $(if ($st -eq 'on') { '#ffffff' } else { '#8a93a2' })); $k.HorizontalAlignment = $(if ($st -eq 'on') { 'Right' } else { 'Left' })
    $sw = New-Object Windows.Controls.Border; $sw.Width = 22; $sw.Height = 12; $sw.CornerRadius = [Windows.CornerRadius]::new(6); $sw.Background = (Br $(if ($st -eq 'on') { '#57b97a' } else { '#343c47' })); $sw.Child = $k; $sw.VerticalAlignment = 'Center'; $sw.Margin = [Windows.Thickness]::new(5, 0, 0, 0); [void]$row.Children.Add($sw)
  } elseif ($v) { $t2 = TB $v 11 $p[3] ($st -ne 'off') $false; $t2.VerticalAlignment = 'Center'; $t2.Margin = [Windows.Thickness]::new(5, 0, 0, 0); [void]$row.Children.Add($t2) }
  $b.Tag = @{ text = $text; state = $st; bg = $p[0]; hb = $p[1] }; $b.Child = $row; $b.BorderBrush = (Br $p[2]); $b.Background = (Br $(if ($b.IsMouseOver) { $p[1] } else { $p[0] }))
}
function Tog-Btn($text, $click) {   # Btn 自己的滑鼠進出會還原成一般底色,後掛的這兩個再蓋回開關的顏色
  $b = Btn $text $click; $b.Padding = [Windows.Thickness]::new(7, 2, 7, 2); $b.Margin = [Windows.Thickness]::new(4, 0, 0, 0); Tog-Set $b $text
  $b.Add_MouseEnter({ param($s, $e) $s.Background = (Br $s.Tag.hb) }.GetNewClosure()); $b.Add_MouseLeave({ param($s, $e) $s.Background = (Br $s.Tag.bg) }.GetNewClosure()); return $b
}
function Flash($text, $bad = $false) { $script:flash = $text; $script:flashAt = Get-Date; $script:flashBad = $bad
  if ($bad) { try { EvAdd 'err' $text } catch {} }   # red messages vanish after 40 s: keep them in the event list and the log
  if ($bad) { try { [IO.File]::AppendAllText("$PM\tmp\butler-live-ui.log", "$((Get-Date).ToString('MM-dd HH:mm:ss')) msg: $text`r`n", $U8) } catch {} }
  if ($Msg) { $Msg.Text = $text; $Msg.Foreground = (Br $(if ($bad) { $C.crit } else { $C.ok })) } }

# ---- the three actions ----
function FocusTry($hwnd) {   # Windows sometimes refuses the first SetForegroundWindow; one retry fixes most cases
  $ok = [PmWin]::Focus($hwnd); if (-not $ok) { Start-Sleep -Milliseconds 150; $ok = [PmWin]::Focus($hwnd) }; return $ok
}
function FocusTask($task) {
  $pat = Butler-TitlePattern $task   # only this install's windows (window_tag), see butler-config.ps1
  # 0) the background worker keeps a title -> hwnd/tab map, so even a non-selected tab is found without scanning here
  $map = $null; try { $map = $script:Worker.Shared.WinMap } catch {}
  if ($map) {
    foreach ($k in @($map.Keys)) {
      if ($k -notmatch $pat) { continue }
      $e = $map[$k]
      if ($e.tab) {
        try { $tabCond = New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::NameProperty, $k)
          $ae = [Windows.Automation.AutomationElement]::FromHandle([IntPtr]$e.hwnd); $tb = $ae.FindFirst([Windows.Automation.TreeScope]::Descendants, $tabCond)
          if ($tb) { $tb.GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern).Select() } } catch {}
      }
      $ok = FocusTry $e.hwnd; if ($ok) { Flash "已切到「$k」" } else { Flash "Windows 拒絕把「$k」拉到前景(只閃工作列);再按一次。" $true }; return
    }
  }
  # 1) fast path: the task is the active tab, so it is the window title (each wt worker is usually its own window)
  $hits = [PmWin]::Find($pat)
  if ($hits.Count) { $ok = FocusTry $hits[0].Key; if ($ok) { Flash "已切到「$($hits[0].Value)」" } else { Flash "Windows 只閃了工作列(「$($hits[0].Value)」);再按一次。" $true }; return }
  # 2) slow path (~1 s/window): the task is a non-selected TAB inside some Windows Terminal window -> UI Automation selects it
  $tabCond = New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::ControlTypeProperty, [Windows.Automation.ControlType]::TabItem)
  foreach ($hw in [PmWin]::FindClass('CASCADIA_HOSTING_WINDOW_CLASS')) {
    try { $ae = [Windows.Automation.AutomationElement]::FromHandle([IntPtr]$hw) } catch { continue }
    foreach ($tb in $ae.FindAll([Windows.Automation.TreeScope]::Descendants, $tabCond)) {
      $nm = $tb.Current.Name; if ($nm -notmatch $pat) { continue }
      try { $tb.GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern).Select() } catch {}
      $ok = [PmWin]::Focus($hw); Flash "已切到分頁「$nm」$(if (-not $ok) { '(Windows 只閃了工作列,再按一次)' })" (-not $ok); return
    }
  }
  Flash "找不到標題或分頁含「$task」的視窗:可能已關閉。" $true
}
function WriteNote($s, $text) {
  $text = ([string]$text).Trim() -replace '[\r\n]+', ' '; if (-not $text) { return }
  [IO.File]::AppendAllText("$LIVE\$($s.sid).note", "$(NowEpoch)|$text`n", $U8)
  if ($s.watcher -eq 'live') { Flash "已即時送進 $($s.task):「$text」— 該窗的 watcher 幾秒內會把它推進對話(閒置中也會收到)。" }
  else { Flash "已留言給 $($s.task):「$text」— 該窗還沒有 watcher(舊窗要等它下一回合結束才會長出來),這則會在它下一句 prompt 帶入。" }
}
function Popup($title, $width = 560) {
  $p = New-Object Windows.Window; $p.Title = $title; $p.Width = $width; $p.SizeToContent = 'Height'; $p.Owner = $win; $p.WindowStartupLocation = 'CenterOwner'; $p.Background = (Br $C.bg); $p.Foreground = (Br $C.fg); $p.FontFamily = $win.FontFamily; $p.FontSize = 13; $p.ResizeMode = 'NoResize'; $p.ShowInTaskbar = $false
  $root = VStack; $root.Margin = [Windows.Thickness]::new(16, 12, 16, 14); $p.Content = $root; return @{ win = $p; root = $root }
}
function TextInput($placeholder) {
  $t = New-Object Windows.Controls.TextBox; $t.MinHeight = 56; $t.TextWrapping = 'Wrap'; $t.AcceptsReturn = $true; $t.Background = (Br '#0b0d12'); $t.Foreground = (Br $C.fg); $t.BorderBrush = (Br '#3a4654'); $t.Padding = [Windows.Thickness]::new(8, 6, 8, 6); $t.FontSize = 13; $t.CaretBrush = (Br $C.fg); $t.ToolTip = $placeholder; return $t
}

# ---- Persistent window skeleton: Stage is created exactly once. ----
$xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
 Title="$(Butler-Title "$($MgrName)控制台")" Width="1400" Height="860" MinWidth="1000" MinHeight="540" Background="$($C.bg)" Foreground="$($C.fg)" FontFamily="Microsoft JhengHei UI, Segoe UI" FontSize="13" WindowStartupLocation="CenterScreen">
 <DockPanel>
  <Border DockPanel.Dock="Top" Padding="14,5" BorderBrush="$($C.line)" BorderThickness="0,0,0,1">
   <DockPanel><StackPanel Name="TopActions" DockPanel.Dock="Right" Orientation="Horizontal" HorizontalAlignment="Right"/>
    <StackPanel Orientation="Horizontal" VerticalAlignment="Center"><TextBlock Text="$($MgrName)控制台" FontSize="14" FontWeight="Bold" VerticalAlignment="Center" Margin="0,0,4,0"/><TextBlock Name="KitVer" Foreground="$($C.dim)" FontSize="11" VerticalAlignment="Center" Margin="0,2,10,0"/><StackPanel Name="Kpis" Orientation="Horizontal" VerticalAlignment="Center"/><TextBlock Name="Clock" Foreground="$($C.dim)" FontSize="11" VerticalAlignment="Center" Margin="12,0,0,0"/></StackPanel>
   </DockPanel>
  </Border>
  <Border DockPanel.Dock="Bottom" Height="28" Background="$($C.sur)" BorderBrush="$($C.line)" BorderThickness="0,1,0,0" ToolTip="📡 即時送達；其餘留言於下一句帶入。留言不構成授權。">
   <DockPanel LastChildFill="True"><TextBlock Name="Foot" DockPanel.Dock="Right" FontSize="12" Foreground="$($C.dim)" Margin="12,0,14,0" VerticalAlignment="Center"/>
    <StackPanel Name="Pills" Orientation="Horizontal" ClipToBounds="True" Margin="6,0,0,0"/>
   </DockPanel>
  </Border>
  <Border DockPanel.Dock="Bottom" Background="$($C.sur)" BorderBrush="$($C.line)" BorderThickness="0,1,0,0"><WrapPanel Name="Accts" ItemHeight="32" Margin="4,0,4,0"/></Border>
  <TextBlock Name="Msg" DockPanel.Dock="Bottom" Foreground="$($C.ok)" FontSize="12" Margin="14,2" TextWrapping="Wrap"/>
  <Grid><Grid.ColumnDefinitions><ColumnDefinition Name="RailWidth" Width="320" MinWidth="300"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
   <Border BorderBrush="$($C.line)" BorderThickness="0,0,1,0"><ScrollViewer Name="RailScroll" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled"><StackPanel Name="Left" Margin="10,6,10,10"/></ScrollViewer></Border>
   <DockPanel Grid.Column="1" Margin="8,8,8,6">
    <Border DockPanel.Dock="Top" Height="72" Background="$($C.sur)" BorderBrush="$($C.line)" BorderThickness="1" Padding="14,0" Margin="0,0,0,6">
     <DockPanel LastChildFill="True">
      <StackPanel DockPanel.Dock="Right" VerticalAlignment="Center" Margin="14,0,0,0"><StackPanel Name="CtxBtns" Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,0,0,6"/><StackPanel Name="StageActions" Orientation="Horizontal" HorizontalAlignment="Right"/></StackPanel>
      <StackPanel Name="CtxWho" DockPanel.Dock="Left" VerticalAlignment="Center" Margin="0,0,16,0"/>
      <StackPanel VerticalAlignment="Center"><TextBlock Name="StageHeading" FontSize="14" TextWrapping="Wrap" MaxHeight="42" LineHeight="21" TextTrimming="CharacterEllipsis"/><TextBlock Name="CtxMeta" FontSize="11.5" Foreground="$($C.dim)" TextTrimming="CharacterEllipsis"/></StackPanel>
     </DockPanel>
    </Border>
    <StackPanel Name="Occupy" DockPanel.Dock="Top" Margin="0,0,0,4"/>
    <TextBlock Name="StageBelow" DockPanel.Dock="Bottom" Text="請在任務視窗內親自回覆。" FontSize="11" Foreground="$($C.dim)" Margin="0,3,0,0" TextTrimming="CharacterEllipsis"/>
    <Border Name="Stage" Background="#0b0d10" BorderBrush="$($C.line)" BorderThickness="1" MinHeight="180">
     <Grid IsHitTestVisible="False"><TextBlock Name="StageCorner" Text="點左側任一張卡，把那個視窗停靠到這裡" Foreground="$($C.dim)" Margin="18,16" VerticalAlignment="Top" TextWrapping="Wrap"/>
      <TextBlock Text="停靠範圍" Foreground="$($C.dim)" FontSize="12" HorizontalAlignment="Right" VerticalAlignment="Bottom" Margin="18,16"/>
     </Grid>
    </Border>
   </DockPanel>
  </Grid>
 </DockPanel>
</Window>
"@
$win = [Windows.Markup.XamlReader]::Parse($xaml)
$Left = $win.FindName('Left'); $Kpis = $win.FindName('Kpis'); $Foot = $win.FindName('Foot'); $ClockT = $win.FindName('Clock'); $Msg = $win.FindName('Msg')
$Stage = $win.FindName('Stage'); $StageHeading = $win.FindName('StageHeading'); $StageCorner = $win.FindName('StageCorner'); $StageBelow = $win.FindName('StageBelow')
$RailScroll = $win.FindName('RailScroll'); $RailWidth = $win.FindName('RailWidth')
$Pills = $win.FindName('Pills'); $Accts = $win.FindName('Accts'); $Occupy = $win.FindName('Occupy'); $CtxWho = $win.FindName('CtxWho'); $CtxMeta = $win.FindName('CtxMeta'); $CtxBtns = $win.FindName('CtxBtns')
$script:StageTask = ''; $script:Page = 0; $script:ReplyIndex = 0
$script:Expanded = @{ gone = $false; risk = $false; inbox = $false; env = $false; occupy = $false; sched = $true }
# user the occupancy strip is collapsed by default (open it when needed); the choice is remembered across restarts
$OCCF = "$PM\tmp\butler-live-ui.occupy"; if ([IO.File]::Exists($OCCF)) { $script:Expanded.occupy = ([IO.File]::ReadAllText($OCCF).Trim() -eq 'open') }
$script:Expanders = @{}; $script:Cards = @()
$win.Add_SizeChanged({ param($sender, $eventArgs) $RailWidth.Width = [Windows.GridLength]::new($(if ($win.ActualWidth -lt 1200) { 300 } else { 320 })) }.GetNewClosure())
# ---- mini mode: a topmost strip at the top-right of the primary work area (next to the second monitor where the task windows live) ----
$mini = New-Object Windows.Window; $mini.WindowStyle = 'None'; $mini.ResizeMode = 'NoResize'; $mini.Topmost = $true; $mini.ShowInTaskbar = $false; $mini.SizeToContent = 'WidthAndHeight'; $mini.Background = (Br $C.bg); $mini.FontFamily = $win.FontFamily; $mini.Title = "$($MgrName)控制台(迷你)"
$miniBox = Box $C.top $C.line 8 '10,5'; $miniRow = HStack; $miniBox.Child = $miniRow; $mini.Content = $miniBox; $script:miniDragged = $false
$mini.Add_MouseLeftButtonDown({ param($s, $e) if ($e.ClickCount -ge 2) { RestoreFull } else { try { $s.DragMove(); MarkMiniDragged } catch {} } }.GetNewClosure())
function PlaceMini { if ($script:miniDragged) { return }; $wa = [Windows.SystemParameters]::WorkArea; $mini.Left = $wa.Right - $mini.ActualWidth - 12; $mini.Top = $wa.Top + 12 }
function GoMini { [IO.File]::WriteAllText($MODEF, 'mini'); $win.Hide(); $mini.Show(); RenderMini; PlaceMini }
function RestoreFull { [IO.File]::WriteAllText($MODEF, 'full'); $mini.Hide(); Render; $win.Show(); $win.WindowState = 'Normal'; [void]$win.Activate() }
function MiniChip($val, $label, $color) { $h = HStack; $h.Margin = [Windows.Thickness]::new(0, 0, 12, 0); [void]$h.Children.Add((TB $val 15 $color $true)); [void]$h.Children.Add((M (TB $label 11 $C.dim) 4 0 0 0)); $h.VerticalAlignment = 'Center'; return $h }
function RenderMini {
  $m = $script:Model; if (-not $m -or -not $mini.IsVisible) { return }
  $miniRow.Children.Clear()
  # A2: counts (red items carry "!"), unread dot on the title, and the first-in-line window (skipping the manager) with its one-line question
  $outer = VStack
  $row1 = HStack
  $tt = HStack; [void]$tt.Children.Add((TB "$($MgrName)控制台" 12 $C.dim $true)); if ($m.unreadCount) { $d = Dot $C.crit; $d.Width = 7; $d.Height = 7; $d.Margin = [Windows.Thickness]::new(3, 0, 0, 6); $d.VerticalAlignment = 'Top'; [void]$tt.Children.Add($d) }; $tt.Margin = [Windows.Thickness]::new(0, 0, 12, 0); [void]$row1.Children.Add($tt)
  [void]$row1.Children.Add((MiniChip $m.wait.Count $(if (@($m.wait | Where-Object { $_.task -eq $MgrName }).Count) { "等你(含$($MgrName))" } else { '等你' }) $(if ($m.wait.Count) { $C.warn } else { $C.fg })))
  [void]$row1.Children.Add((MiniChip $(if ($m.perm) { "!$($m.perm)" } else { '0' }) '權限' $(if ($m.perm) { $C.crit } else { $C.fg })))
  [void]$row1.Children.Add((MiniChip $(if ($m.hi.Count) { "!$($m.hi.Count)" } else { '0' }) 'ctx 紅' $(if ($m.hi.Count) { $C.crit } else { $C.fg })))
  [void]$row1.Children.Add((MiniChip $m.pendOpen '待拍板' $C.fg))
  [void]$row1.Children.Add((MiniChip $m.inbox '未收報告' $(if ($m.inbox) { $C.warn } else { $C.fg })))
  [void]$row1.Children.Add((MiniChip $m.active.Count '在飛' $C.fg))
  if ($m.timers.Count) { [void]$row1.Children.Add((MiniChip $m.timers.Count '等時間' $C.info)) }
  if ($m.notesPending) { [void]$row1.Children.Add((MiniChip $m.notesPending '留言' $C.info)) }
  [void]$row1.Children.Add((Btn '⤢ 展開' { RestoreFull }.GetNewClosure()))
  [void]$outer.Children.Add($row1)
  $w = $m.wait | Where-Object { $_.task -ne $MgrName } | Select-Object -First 1
  if ($w) {
    $r2 = HStack; $r2.Margin = [Windows.Thickness]::new(0, 4, 0, 0)
    $lead = switch ($w.waitType) { 'perm' { "!  第一順位 $($w.task) · 等權限 $($w.waitMin) 分" } default { "◷ 第一順位 $($w.task) · 需你決定 $($w.waitMin) 分" } }
    [void]$r2.Children.Add((TB $lead 12 $(if ($w.level -eq 'red') { $C.crit } else { $C.warn }) $true $false))
    if ($w.unread) { $d2 = Dot $C.crit; $d2.Width = 7; $d2.Height = 7; $d2.Margin = [Windows.Thickness]::new(3, 0, 0, 6); $d2.VerticalAlignment = 'Top'; [void]$r2.Children.Add($d2) }
    $q = [string]$w.waitText; $q = $q ; if ($q.Length -gt 40) { $q = $q.Substring(0, 40) + '…' }
    [void]$r2.Children.Add((M (TB $q 12 $C.fg $false $false) 10 0 0 0))
    [void]$outer.Children.Add($r2)
  }
  [void]$miniRow.Children.Add($outer)
  $edge = $C.line; if ($m.redItems.Count) { $edge = $C.crit } elseif ($m.wait.Count) { $edge = $C.warn }; $miniBox.BorderBrush = (Br $edge)
  $mini.UpdateLayout(); PlaceMini
}

function ActionRow($s, $small = $false) {
  $h = HStack; $sz = 12; if ($small) { $sz = 11 }
  # clicking the row/card = dock (the one main path); jumping to the original window is a secondary button, no longer the primary one
  # 留言 button removed (talk in the window itself; phone notes go through Slack)
  # 換新窗… / 交接中… / 審閱交接… (coordination\handover\<T>.pending): a fresh window from a handover, not the old conversation
  if ($s.task -match '^T-' -and $s.state -notin 'dead', 'closed') {
    $hs = HandoverState $s.task
    if ($hs.pending -and $hs.exists) { $rb = Btn '審閱交接…' { HandoverPopup $s }.GetNewClosure() $true $sz; $rb.ToolTip = '交接已寫好:先看內容,再決定請它補寫或換新窗' }
    elseif ($hs.pending) { $rb = Btn '交接中…' { HandoverPopup $s }.GetNewClosure() $false $sz; $rb.ToolTip = "已在 $(Clock $hs.requested) 請它寫交接;寫好後這裡會變成「審閱交接…」" }
    else { $rb = Btn '換新窗…' { HandoverPopup $s }.GetNewClosure() ([int]$s.lifeLevel -ge 1) $sz; $rb.ToolTip = '內文太長時用:請它寫交接 → 你審閱 → 關掉舊窗、用原 primer + 交接檔開新窗(不接回舊對話)' }
    [void]$h.Children.Add($rb)
  }
  if ($s.task -match '^T-' -and $s.state -notin 'dead', 'closed') { [void]$h.Children.Add((Btn '關閉…' { ClosePopup $s }.GetNewClosure() $false $sz)) }   # RUNTIME_RULES §5 manual close . not on a dead window (got a second 關窗 PANEL that way) - 沒心跳 has 註銷 instead
  $fb = Btn '原視窗 ↗' { MarkSeen $s.sid; FocusTask $s.task }.GetNewClosure() $false $sz; $fb.ToolTip = '不停靠,直接跳到那個視窗'; [void]$h.Children.Add($fb)
  return $h
}
# RUNTIME_RULES §5 manual close: user presses 關閉 → report check → gaps (hint only) → HANDOVER note → /exit when idle ----
function StartManualClose($s, $mode, $reason) {
  if ($s.state -in 'dead', 'closed') { Flash "$($s.task) 的視窗已經結束,不需要關閉流程;要從清單移除請到「沒心跳」頁籤按「註銷」。" $true; return }   # a close on a dead window only produced a duplicate 關窗 PANEL (20:46)
  try { if (-not [IO.Directory]::Exists($CLOSEDIR)) { [IO.Directory]::CreateDirectory($CLOSEDIR) | Out-Null } } catch {}
  $stage = 'handover'; if ($mode -eq 'report') { $stage = 'report' }
  $txt = "requested=$(NowEpoch)`nmode=$mode`nstage=$stage`nstage_at=$(NowEpoch)`nreason=$(([string]$reason) -replace '[\r\n]+', ' ')`nby=user(控制台)`n"
  try { [IO.File]::WriteAllText((Join-Path $CLOSEDIR "$($s.task).manual"), $txt, $U8) } catch { Flash "寫入 manual 檔失敗:$($_.Exception.Message)" $true; return }
  try { if ([IO.File]::Exists((Join-Path $CLOSEDIR "$($s.task).cancel"))) { [IO.File]::Delete((Join-Path $CLOSEDIR "$($s.task).cancel")) } } catch {}
  if ($mode -eq 'report') {
    CloseNote $s.sid "控制台:user 要關閉本窗,但找不到本窗開工後的完成報告。請先把報告寫到 reports/inbox/$($s.task)-<日期>.md(附證據、寫明失敗時長什麼樣),$($MgrName)歸檔後控制台會接續關閉流程。(不構成 push、bump、刪檔等授權)"
    Flash "$($s.task):已留言請它寫報告;報告歸檔到 processed 後自動接續關閉。"
  } else {
    CloseNote $s.sid "控制台:user 已決定關閉本窗$(if ($reason) { "(原因:$reason)" })。請把 HANDOVER 寫進 coordination/status/$($s.task).status.md,然後停下不要再動檔案;控制台會在本窗閒置後直接結束本窗。(不構成 push、bump、刪檔等授權)"
    Flash "$($s.task):已留言請它寫 HANDOVER;閒置後送 /exit。"
  }
  ForceRender
}
function CancelManual($task) { try { $f = Join-Path $CLOSEDIR "$task.manual"; if ([IO.File]::Exists($f)) { [IO.File]::Delete($f) }; $f2 = Join-Path $CLOSEDIR "$task.closing"; if ([IO.File]::Exists($f2)) { [IO.File]::Delete($f2) } } catch {}; Flash "已取消 $task 的關閉流程。"; ForceRender }
# 換新窗(交接): shortens a long conversation. The window writes a handover, the user reviews it, a fresh window takes over. Steps:
#   1) 換新窗… → 請它寫交接: coordination\handover\<T>.pending (file / sid / requested) + a note asking the window to fill the template
#   2) the file appears → 審閱交接…: butler-handover.ps1 appends the script-collected facts, the popup shows the whole file,
#      the user can ask for additions (note) or cancel (pending removed, file kept)
#   3) 換新窗 → butler-relaunch.ps1 -Handover <file> in the background: butler-close (refuses busy / permission prompt), butler-launch
#      -Primer <original primer> -Handover <file> (no --resume), new 📮 address into ACTIVE_WINDOWS, pending removed.
#   Pressing 換新窗 in the popup is this-time consent; nothing here authorizes push / bump / deleting files.
$HODIR = "$PM\coordination\handover"
function HandoverState($task) {
  $r = @{ pending = $false; file = ''; exists = $false; requested = [long]0; sid = '' }
  try { $pf = Join-Path $HODIR "$task.pending"; if ([IO.File]::Exists($pf)) { $kv = ReadKv $pf; $r.pending = $true; $r.file = [string]$kv.file; $r.requested = [long]($kv.requested -as [long]); $r.sid = [string]$kv.sid; $r.exists = [bool]($r.file -and [IO.File]::Exists($r.file)) } } catch {}
  return $r
}
function HandoverCancel($task) { try { $pf = Join-Path $HODIR "$task.pending"; if ([IO.File]::Exists($pf)) { [IO.File]::Delete($pf) } } catch {}; Flash "已取消 $task 的換新窗流程(交接檔保留)。"; ForceRender }
function HandoverAsk($s) {
  $task = [string]$s.task
  try { if (-not [IO.Directory]::Exists($HODIR)) { [IO.Directory]::CreateDirectory($HODIR) | Out-Null } } catch {}
  $hf = Join-Path $HODIR ("$task-" + (Get-Date).ToString('yyyyMMdd-HHmm') + '.md')
  try { [IO.File]::WriteAllText((Join-Path $HODIR "$task.pending"), "file=$hf`nsid=$($s.sid)`nrequested=$(NowEpoch)`n", $U8) } catch { Flash "寫入 $task.pending 失敗:$($_.Exception.Message)" $true; return }
  CloseNote $s.sid "控制台:user 按了「換新窗(交接)」——本窗內文太長,要換一個新窗接手。請照 $PM\core\templates\handover\handover.md 的格式,把交接寫到 $hf(新建檔;1~9 段都要填,沒有就寫「無」;最後的「自動附加的事實」不用寫,控制台會補)。在跑的子代理先等它們回來,或在第 3 段寫明狀態。寫完回一句「交接已寫好」就停下,不要再做其他工作或改其他檔。user 會先審閱再換窗。(不構成 push、bump、刪檔等授權)"
  Flash "${task}:已留言請它寫交接;寫好後卡片按鈕會變成「審閱交接…」。"
  ForceRender
}
function HandoverPopup($s) {
  $task = [string]$s.task; $hs = HandoverState $task
  if ($hs.pending -and $hs.exists) { HandoverReview $s $hs; return }
  $pp = Popup "換新窗(交接)$task" 600; $p = $pp.win; $root = $pp.root
  $row = Wrap; $row.Margin = [Windows.Thickness]::new(0, 12, 0, 0)
  if ($hs.pending) {
    [void]$root.Children.Add((TB "已在 $(Clock $hs.requested) 請它寫交接到:`n$($hs.file)`n它寫好後,卡片上的按鈕會變成「審閱交接…」。" 12.5 $C.fg))
    [void]$row.Children.Add((Btn '關閉' { $p.Close() }.GetNewClosure()))
    [void]$row.Children.Add((Btn '再提醒一次' { CloseNote $s.sid "控制台:提醒——user 在等本窗的交接檔 $($hs.file)(格式見 $PM\core\templates\handover\handover.md)。寫完回一句「交接已寫好」就停下。(不構成 push、bump、刪檔等授權)"; Flash "${task}:已再提醒一次寫交接。"; $p.Close() }.GetNewClosure()))
    [void]$row.Children.Add((Btn '取消換窗' { HandoverCancel $task; $p.Close() }.GetNewClosure()))
  } else {
    [void]$root.Children.Add((TB '內文太長、要換一個乾淨的窗接手時用。不接回舊對話,新窗從 primer + 交接檔重新開始。' 12.5 $C.fg))
    [void]$root.Children.Add((M (TB "① 留言請它照模板寫交接(做到哪、下一步、你的裁示原話、授權狀態、踩過的坑…)`n② 你審閱:控制台先補上 git 狀態、未結 request、reply、舊對話紀錄路徑等事實,再顯示全文;不夠可以請它補寫`n③ 按「換新窗」:正常關掉舊窗(在忙或在等權限就不關),用原 primer + 交接檔開新窗;新窗先用一段話對帳,等你確認" 12 $C.dim) 0 8 0 0))
    if ($s.state -eq 'busy') { [void]$root.Children.Add((M (TB '它正在執行中:留言會等它這一輪結束後才處理。' 12 $C.warn) 0 8 0 0)) }
    if ($s.lifeText) { [void]$root.Children.Add((M (TB $s.lifeText 12 $C.warn) 0 8 0 0)) }
    [void]$row.Children.Add((Btn '取消' { $p.Close() }.GetNewClosure()))
    [void]$row.Children.Add((Btn '請它寫交接' { HandoverAsk $s; $p.Close() }.GetNewClosure() $true))
  }
  [void]$root.Children.Add($row); [void]$p.ShowDialog()
}
# Every reason line of butler-relaunch / butler-close in plain Chinese, with what to do; unknown lines are shown as they are.
function HandoverWhy($dry) {
  $out = @()
  foreach ($l in ($dry -split "`r?`n")) {
    $t = $l.Trim() -replace '^-\s*', ''
    if (-not $t -or $t -match '^plan:' -or $t -match '^cannot relaunch .* nothing was closed') { continue }
    $zh = switch -regex ($t) {
      '^primer:' { '・找不到 primer,也找不到通用 primer 模板(core\templates\handover\primer-generic.md)→ 請管家補一份 primer 再按'; break }
      '^session id:' { '・讀不到這個窗的對話編號(Claude Code 沒留紀錄,命令列也沒有 --resume)→ 請管家處理'; break }
      '^working dir:' { '・讀不到工作目錄 → 請管家處理(butler-relaunch -Dir)'; break }
      '^model:' { '・讀不到 model → 請管家處理(butler-relaunch -Model)'; break }
      '^project id:' { '・開窗紀錄和登記表都沒有專案代號 → 請管家處理(butler-relaunch -Project)'; break }
      '^Codex account:' { '・讀不到 Codex 帳號 → 請管家處理(butler-relaunch -CodexAccount)'; break }
      '^not found:' { '・找不到這個名稱的執行中視窗(可能已關,或名稱不是 T 號)'; break }
      '^ambiguous:' { '・有不只一個同名視窗,先關掉多的那個'; break }
      '^close check: .*(busy|permission|prompt)' { "・它正在執行或在等權限,等它停下再按(原文:$($t -replace '^close check:\s*', ''))"; break }
      '^close check: dry run ok' { $null; break }
      '^close check: .*cannot tell the state' { '・認不出它現在是閒著還是在忙(接回後名稱沒有 T 號、Claude Code 也沒留紀錄)→ 到窗內輸入 /exit 自己關,或交辦管家'; break }
      '^close check:' { "・關窗檢查沒過:$($t -replace '^close check:\s*', '')"; break }
      default { "・$t" }
    }
    if ($zh) { $out += $zh }
  }
  if (-not $out.Count) { $out = @('・試跑沒有回報原因,請看 tmp\butler-live-close.log 或交辦管家') }
  return @($out | ForEach-Object { $_.Replace('管家', [string]$MgrName) })
}
function HandoverReview($s, $hs) {
  $task = [string]$s.task; $hf = [string]$hs.file
  $fo = ''; try { $fo = (& powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$PM\core\tools\butler-handover.ps1" -Task $task -File $hf -SessionId $hs.sid 2>&1 | Out-String).Trim() } catch { $fo = "error: $($_.Exception.Message)" }
  $body = ''; try { $body = [IO.File]::ReadAllText($hf, [Text.Encoding]::UTF8) } catch { $body = "(讀不到交接檔:$($_.Exception.Message))" }
  $dry = ''; try { $dry = (& powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$PM\core\tools\butler-relaunch.ps1" -Task $task -Handover $hf -DryRun 2>&1 | Out-String).Trim() } catch { $dry = "error: $($_.Exception.Message)" }
  $ok = ($dry -match '^plan:' -and $dry -match 'close check: dry run ok')
  $pp = Popup "審閱交接 $task" 780; $p = $pp.win; $root = $pp.root
  [void]$root.Children.Add((TB "交接檔:$hf" 11.5 $C.dim))
  $tb = New-Object Windows.Controls.TextBox; $tb.Text = $body; $tb.IsReadOnly = $true; $tb.TextWrapping = 'Wrap'; $tb.VerticalScrollBarVisibility = 'Auto'
  $tb.MinHeight = 220; $tb.MaxHeight = 440   # a fixed max height: inside the popup's StackPanel a TextBox would otherwise grow without limit
  $tb.Background = (Br '#0b0d12'); $tb.Foreground = (Br $C.fg); $tb.BorderBrush = (Br '#3a4654'); $tb.Padding = [Windows.Thickness]::new(8, 6, 8, 6); $tb.FontSize = 12.5; $tb.Margin = [Windows.Thickness]::new(0, 6, 0, 0)
  [void]$root.Children.Add($tb)
  if ($fo -notmatch '^facts written') { [void]$root.Children.Add((M (TB "自動事實沒有補上:$fo" 12 $C.warn) 0 6 0 0)) }
  $plan = (($dry -split "`r?`n" | Select-Object -First 1) -replace '^plan:\s*', '') -replace '\s*\|\s*', ' · '
  [void]$root.Children.Add((M (TB "換新窗計畫:$plan" 11.5 $C.dim) 0 8 0 0))
  if ($ok -and $dry -match 'primer \S+ \(generic') { [void]$root.Children.Add((M (TB '這個窗沒有 primer(例:你自己開的窗):換窗時會自動產生一份通用 primer(只有報告 / status / spec 位置和固定規則),工作內容全靠這份交接檔,請確認交接寫得夠完整。' 12 $C.warn) 0 6 0 0)) }
  if (-not $ok) { [void]$root.Children.Add((M (TB ("現在還不能換窗,原因:`n" + ((HandoverWhy $dry) -join "`n")) 12 $C.warn) 0 6 0 0)) }
  [void]$root.Children.Add((M (TB '要它補寫什麼(選填)' 11 $C.dim $true) 0 10 0 4)); $tx = TextInput '例如:第 4 段補上你昨天的裁示原話;第 3 段寫清楚下一步要跑哪支腳本'; [void]$root.Children.Add($tx)
  $row = Wrap; $row.Margin = [Windows.Thickness]::new(0, 12, 0, 0)
  [void]$row.Children.Add((Btn '稍後再說' { $p.Close() }.GetNewClosure()))
  [void]$row.Children.Add((Btn '取消換窗' { HandoverCancel $task; $p.Close() }.GetNewClosure()))
  [void]$row.Children.Add((Btn '請它補寫' {
    $ask = ([string]$tx.Text).Trim() -replace '[\r\n]+', ' '; if (-not $ask) { Flash '請先寫要它補什麼。' $true; return }
    CloseNote $s.sid "控制台:user 審閱交接後要你補寫:$ask。請直接修改 $hf 的 1~9 段(不要動最後的「自動附加的事實」段,控制台會重新產生),改完回一句「交接已補好」就停下。(不構成 push、bump、刪檔等授權)"
    Flash "${task}:已請它補寫交接;補好後再按「審閱交接…」。"; $p.Close() }.GetNewClosure()))
  if ($ok) {
    [void]$row.Children.Add((Btn '換新窗' {
      $out = "$PM\tmp\butler-relaunch-$task.txt"; try { [IO.File]::WriteAllText($out, '') } catch {}
      Start-Process powershell.exe -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PM\core\tools\butler-relaunch.ps1`"", '-Task', $task, '-Handover', "`"$hf`"") -WindowStyle Hidden -RedirectStandardOutput $out
      Flash "$task 換新窗中(約 20 秒):先正常關掉舊窗,再用 primer + 交接檔開新窗…"
      $t0 = Get-Date; $tm = New-Object Windows.Threading.DispatcherTimer; $tm.Interval = [TimeSpan]::FromSeconds(3)
      $tm.Add_Tick({ $txt = ''; try { $txt = [IO.File]::ReadAllText($out).Trim() } catch {}
        $last = ($txt -split "`r?`n" | Where-Object { $_ } | Select-Object -Last 1)
        if ($last -match '^(relaunched|not relaunched|closed, but|reopened .* but|cannot relaunch|not found|ambiguous|refused|need |handover file)') { $tm.Stop(); Flash "${task}:$last" ($last -notmatch '^relaunched'); ForceRender }
        elseif (((Get-Date) - $t0).TotalSeconds -gt 200) { $tm.Stop(); Flash "$task 換新窗沒有在 200 秒內回報結果,請看 tmp\butler-relaunch-$task.txt" $true } }.GetNewClosure())
      $tm.Start(); $p.Close()
    }.GetNewClosure() $true))
  }
  [void]$root.Children.Add($row); [void]$p.ShowDialog()
}
function ClosePopup($s) {
  $ci = $null; if ($script:Model -and $script:Model.close) { $ci = $script:Model.close | Where-Object { $_.task -eq $s.task } | Select-Object -First 1 }
  # one-click close: report on file and no gaps => nothing left to ask, start the flow at once (取消 stays on the card)
  if ($ci -and ($ci.reports.processed.Count -or $ci.reports.inbox.Count) -and -not $ci.gaps.Count) { StartManualClose $s 'close' ''; Flash "$($s.task):報告齊、無缺口,已直接開始關閉流程(請它寫 HANDOVER,閒置後送 /exit)。要反悔請按該窗的「取消關閉」。"; return }
  $pp = Popup "關閉 $($s.task)($($s.project))" 600; $p = $pp.win; $root = $pp.root
  [void]$root.Children.Add((TB "你按下關閉 = 這一次的授權。流程:確認報告 → 提示缺口(不擋)→ 留言請它寫 HANDOVER → 閒置後送 /exit → SessionEnd 後通知$($MgrName)與你。" 12 $C.dim))
  $hasRep = $ci -and ($ci.reports.processed.Count -or $ci.reports.inbox.Count)
  if ($ci) {
    $rt = if ($ci.reports.processed.Count) { "報告:已歸檔 $([IO.Path]::GetFileName($ci.reports.processed[-1]))$(if ($ci.reviewed) { ' · $($MgrName)複核通過' })" } elseif ($ci.reports.inbox.Count) { "報告:在 inbox 尚未歸檔 $([IO.Path]::GetFileName($ci.reports.inbox[-1]))" } else { '報告:找不到本窗開工後的報告' }
    [void]$root.Children.Add((M (TB $rt 13 $(if ($hasRep) { $C.ok } else { $C.crit }) $true) 0 10 0 2))
    if ($ci.gaps.Count) { [void]$root.Children.Add((TB "缺口(只提示,不擋):$($ci.gaps -join ';')" 12 $C.warn)) } else { [void]$root.Children.Add((TB '缺口:無(git 未檢查者以「未 commit」為準請自行確認)' 12 $C.dim)) }
  } else { [void]$root.Children.Add((TB '尚無檢查資料(背景下一輪才有);仍可直接關閉。' 12 $C.warn)) }
  [void]$root.Children.Add((M (TB '原因(直接關閉時必填;其餘選填)' 11 $C.dim $true) 0 10 0 4)); $tx = TextInput '例如:工作已轉交 / 不用了 / 重開續作窗'; [void]$root.Children.Add($tx)
  $row = Wrap; $row.Margin = [Windows.Thickness]::new(0, 10, 0, 0)
  [void]$row.Children.Add((Btn '取消' { $p.Close() }.GetNewClosure()))
  if (-not $hasRep) {
    [void]$row.Children.Add((Btn '請它寫報告再關' { StartManualClose $s 'report' $tx.Text; $p.Close() }.GetNewClosure() $true))
    [void]$row.Children.Add((Btn '直接關閉(填原因)' { if (-not ([string]$tx.Text).Trim()) { Flash '直接關閉要填原因。' $true; return }; StartManualClose $s 'direct' $tx.Text; $p.Close() }.GetNewClosure()))
  } else {
    [void]$row.Children.Add((Btn $(if ($ci -and $ci.gaps.Count) { '仍要關閉' } else { '關閉' }) { StartManualClose $s 'close' $tx.Text; $p.Close() }.GetNewClosure() $true))
  }
  [void]$root.Children.Add($row); $p.Add_Loaded({ $tx.Focus() }.GetNewClosure()); [void]$p.ShowDialog()
}

# Detail collections use multiline TextBlocks, not a control per data row.
# Budget: skeleton ~35, KPIs 24, cards ~15 each (10 windows = 150), details <65,
# mini ~30, largest popup ~35: ~300 authored FrameworkElements at 10 windows (theme internals excluded).
function SessionState($session) {
  if ($session.state -in 'dead', 'closed') { return '沒心跳' }
  if ($session.notif -eq 'permission_prompt' -and $session.state -in 'waiting', 'idle') { return '等權限' }
  $byProc = ($session.actSrc -eq 'cpu')   # state inferred from process-tree CPU because the hook event was lost
  switch ($session.state) { 'waiting' { '等輸入' } 'idle' { if ($byProc) { '閒置(程序判定)' } else { '閒置' } } 'busy' { if ($byProc) { '執行中(程序判定)' } else { '執行中' } } default { '狀態未知' } }
}
function UpdateStageLabels {
  $task = [string]$script:StageTask
  $session = $script:Model.sessions | Where-Object { $_.task -eq $task } | Select-Object -First 1
  # context strip above the stage: who / what it waits for / meta / actions of the docked window (fixed height, the stage rect never moves)
  $CtxWho.Children.Clear(); $CtxBtns.Children.Clear(); $CtxMeta.Text = ''
  $StageHeading.Foreground = Br $C.dim; $StageHeading.Text = '目前沒有停靠的視窗。點左側任一列,把那個視窗停靠到下方。'
  $StageCorner.Text = '點左側任一列，把那個視窗停靠到這裡'
  if ($task) {
    $StageCorner.Text = "$task 目前停靠"
    $wh = HStack; $tt = TB $task 18 $C.fg $true $false; $tt.FontFamily = 'Consolas'; $tt.VerticalAlignment = 'Center'; [void]$wh.Children.Add($tt)
    if ($session -and $session.project) { $cc = Chip $session.project; $cc.Margin = [Windows.Thickness]::new(8, 0, 0, 0); [void]$wh.Children.Add($cc) }
    [void]$CtxWho.Children.Add($wh)
    if ($session) {
      $ext = $null; if (-not $session.waitType -and $session.state -ne 'busy') { $ext = $script:Model.timers | Where-Object { $_.sid -eq $session.sid } | Select-Object -First 1 }
      $sl = StatusLine $session $ext; [void]$CtxWho.Children.Add((M (TB $sl[0] 13 $sl[1] $true $false) 0 3 0 0))
      $what = ([string]$session.waitText) ; if (-not $what) { $what = '尚無訊息' }
      $StageHeading.Foreground = Br $C.fg; $StageHeading.Text = $what
      $delivery = '下一句帶入'; if ($session.watcher -eq 'live') { $delivery = '📡 即時' }; if ($session.notes.Count) { $delivery += " · 留言 $($session.notes.Count) 待帶入" }
      $CtxMeta.Text = "$(SpecialTag $session.task)$($session.model) · ctx $($session.ctx)% · $(ShareText $session.sid) · $delivery · 心跳 $(Clock $session.updated)"
      if ($task -eq $MgrName) {
        # 留言 / 交辦 removed (talk to the manager window directly)
        [void]$CtxBtns.Children.Add((Btn '原視窗 ↗' { MarkSeen $session.sid; FocusTask $MgrName }.GetNewClosure() $false 12))
      } else { [void]$CtxBtns.Children.Add((ActionRow $session)) }
    } else { $StageHeading.Text = '尚無心跳資料' }
  }
  # selection = outline + background; the severity stripe inside the card keeps its own colour (was overwritten by the selection colour)
  foreach ($entry in $script:Cards) {
    $selected = $task -and $entry.task -eq $task
    $entry.border.BorderBrush = Br $(if ($selected) { $C.info } else { $entry.edge })
    $entry.border.Background = Br $(if ($selected) { $C.sur2 } else { $entry.bg })
  }
  $next = $script:Model.wait | Where-Object { $_.task -ne $task } | Select-Object -First 1
  $StageBelow.Text = '請在任務視窗內親自回覆。'
  if ($next) { $StageBelow.Text += "    下一個：$($next.task) · $(SessionState $next) $(Age $next.stateAt)" }
}
function SessionCard($session, $ext = $null) {
  # border = level / aging, big status line, two-line "what", one meta line
  # $ext (bug: 等外部的窗按不回來): the timer entry for a window in ⏳ 等時間 / 🔁 等 MCP — same full card, status line shows what/when
  # outer border = selection, inner left stripe = severity (two separate channels); sizes follow the layout mock-up
  $edge = EdgeOf $session
  $body = VStack; $body.Margin = [Windows.Thickness]::new(12, 8, 12, 8)
  $card = Shell $edge $C.sur 4 $body; $card.Margin = [Windows.Thickness]::new(0,0,0,6)
  $card.ToolTip = "$($session.task) · $($session.sid) · 點卡片本體 = 停靠進舞台$(if ($session.why) { "`n判斷依據:`n$($session.why)" })"
  $head = New-Object Windows.Controls.DockPanel
  $ageText = TB $(if ($session.waitMin -gt 0) { "已等 $(Age $session.stateAt)" } else { (Age $session.stateAt) }) 12 $C.dim $false $false; [Windows.Controls.DockPanel]::SetDock($ageText, 'Right'); $ageText.VerticalAlignment = 'Center'; [void]$head.Children.Add($ageText)
  $tl = HStack; $tl.VerticalAlignment = 'Center'
  $taskText = TB $session.task 16 $C.fg $true $false; $taskText.FontFamily = 'Consolas'; [void]$tl.Children.Add($taskText)
  if ($session.unread) { $d = Dot $C.crit; $d.Width = 7; $d.Height = 7; $d.Margin = [Windows.Thickness]::new(4, 0, 0, 7); $d.VerticalAlignment = 'Top'; $d.ToolTip = '你上次看過之後有新東西;停靠即消'; [void]$tl.Children.Add($d) }
  $chip = Chip $session.project; $chip.Margin = [Windows.Thickness]::new(8, 0, 0, 0); [void]$tl.Children.Add($chip)
  [Windows.Controls.DockPanel]::SetDock($tl, 'Left'); $head.LastChildFill = $false; [void]$head.Children.Add($tl); [void]$body.Children.Add($head)
  # status line: icon + type + waited (colour + icon + text, never colour alone)
  $sl = StatusLine $session $ext
  $st = TB $sl[0] 13 $sl[1] $true $false; $st.Margin = [Windows.Thickness]::new(0, 4, 0, 1); [void]$body.Children.Add($st)
  # what it waits for / last line: up to two lines
  $what = [string]$session.waitText; if (-not $what) { $what = '尚無訊息' }; $what = $what 
  $message = TB $what 13.5 $C.fg; $message.MaxHeight = 42; $message.ClipToBounds = $true; $message.LineHeight = 21; $message.Margin = [Windows.Thickness]::new(0, 0, 0, 3); [void]$body.Children.Add($message)
  $delivery = '下一句帶入'; if ($session.watcher -eq 'live') { $delivery = '📡 即時' }; if ($session.notes.Count) { $delivery += " · 留言 $($session.notes.Count) 待帶入" }
  $metaTB = TB "$(SpecialTag $session.task)$($session.model) · ctx $($session.ctx)% · $(ShareText $session.sid) · $delivery · 心跳 $(Clock $session.updated)" 11.5 $C.dim $false $false
  # the preview strip is one line / expanded / hidden; hidden leaves a small 🖼 chip at the end of this line
  $prevList = $null; $prevMode = ''; try { $prevList = PreviewListOf $session; if ($prevList) { $prevMode = PreviewModeOf $session $prevList } } catch { $prevList = $null }
  if ($prevMode -eq 'hidden') {
    $metaRow = New-Object Windows.Controls.DockPanel
    $pchip = Box '#10243a' $C.info 9 '6,0'; $pchip.Child = (TB "🖼 $($prevList.Count)" 10.5 $C.info $false $false); $pchip.Margin = [Windows.Thickness]::new(6, 0, 0, 0); $pchip.VerticalAlignment = 'Center'; $pchip.Cursor = [Windows.Input.Cursors]::Hand
    $pchip.ToolTip = "預覽已藏起來($($prevList.Count) 組)。點一下叫回來;這個窗再寫新的一組時也會自動出現。"
    $ptask = [string]$session.task
    $pchip.Add_MouseLeftButtonDown({ param($s0, $e0) $e0.Handled = $true }.GetNewClosure())
    $pchip.Add_MouseLeftButtonUp({ param($s0, $e0) $e0.Handled = $true; try { SetPreviewMode $ptask 'open' } catch { Flash "預覽切換失敗:$($_.Exception.Message)" $true } }.GetNewClosure())
    [Windows.Controls.DockPanel]::SetDock($pchip, 'Right'); [void]$metaRow.Children.Add($pchip); [void]$metaRow.Children.Add($metaTB); [void]$body.Children.Add($metaRow)
  } else { [void]$body.Children.Add($metaTB) }
  # a console note stuck in the window's queue (NoteStuckWatch nudges it once, then asks the user to click into the window)
  if ($session.noteStuck) {
    $nsMin = [int](((NowEpoch) - [long]$session.noteStuck.at) / 60)
    $nsWhat = $(if ([string]$session.noteStuck.text -like '*用量上限*') { '換號後沒接續' } else { '控制台留言沒進窗' })
    $nt = TB "⚠ $($nsWhat):留言 $nsMin 分前送出,卡在佇列沒執行 → 請到窗內點一下(點這張卡片停靠過去)" 12.5 $C.crit $true; $nt.Margin = [Windows.Thickness]::new(0, 3, 0, 0)
    $nt.ToolTip = 'Claude Code 已收下留言(對話紀錄有 enqueue)卻沒開始處理。控制台已自動送一次焦點/視窗大小事件(不送按鍵);還卡著就需要你到窗內點一下。'
    [void]$body.Children.Add($nt)
  }
  # reminders only: long-lived window (yellow / red) and Opus on an advisory-type window (butler-live.ps1 Build)
  try {
    if ($session.lifeText) { $lt = TB $session.lifeText 11.5 $(if ($session.lifeLevel -ge 2) { $C.crit } else { $C.warn }) $false $false; $lt.ToolTip = '只是提醒:長時間或高費用的窗,每次叫醒都要重讀很長的對話。建議請它寫 HANDOVER,再開新窗接手。門檻在 coordination\live\reminders.cfg'; [void]$body.Children.Add($lt) }
    if ($session.modelHint) { $mt = TB $session.modelHint 11.5 $C.dim $false $false; $mt.ToolTip = '只是提醒:依任務單或 primer 的「型態」判斷。要不要換 model 由你決定(reminders.cfg 寫 model_hint=off 可關)'; [void]$body.Children.Add($mt) }
  } catch {}
  $ps = $null; if ($prevList -and $prevMode -ne 'hidden') { try { $ps = PreviewStrip $session $prevList ($prevMode -eq 'open') } catch { $ps = $null } }; if ($ps) { [void]$body.Children.Add($ps) }   # 圖片預覽縮圖列(可收合 / 藏起)
  # RUNTIME_RULES §5: close readiness / countdown / cancel
  $ci = $null; if ($script:Model -and $script:Model.close) { $ci = $script:Model.close | Where-Object { $_.task -eq $session.task } | Select-Object -First 1 }
  if ($ci) {
    $cl = HStack; $cl.Margin = [Windows.Thickness]::new(0, 5, 0, 0)
    if ($ci.closing) { [void]$cl.Children.Add((TB '⏏ 關閉中(已結束程序,等收尾)' 11 $C.warn)) }
    elseif ($ci.manual) {
      $st = [string]$ci.manual.stage
      $txt = switch ($st) { 'report' { '⏳ 等它寫報告並歸檔後再關' } 'handover' { '⏳ 已請它寫 HANDOVER,等它閒置' } 'await-exit' { if ([string]$ci.manual.why -eq 'typed-no-effect') { '⏏ 控制台輸入 /exit 3 次都沒結束:請切過去手動輸入 /exit,結束後自動收尾' } else { '⏏ 已停下:請切過去輸入 /exit,結束後自動收尾' } } default { "⏳ 關閉流程:$st" } }
      [void]$cl.Children.Add((TB $txt 11 $C.warn)); [void]$cl.Children.Add((Btn '取消關閉' { CancelManual $session.task }.GetNewClosure() $false 10))
    }
    elseif ($script:AutoClose -and $ci.cancelled) { [void]$cl.Children.Add((TB "自動關窗已取消($($ci.cancelled))" 11 $C.dim)) }
    elseif ($script:AutoClose -and $ci.cdAt) {
      $left = [math]::Max(0, [int][math]::Ceiling((($ci.cdAt + 600) - (NowEpoch)) / 60.0))
      $txt = "✅ 可關窗 · 約 $left 分後自動關閉"; if ($ci.mcpRecent) { $txt += '(MCP 使用中,延後)' }; if (-not $ci.ready) { $txt += '(檢查未過,暫停倒數)' }
      [void]$cl.Children.Add((TB $txt 11 $C.ok)); [void]$cl.Children.Add((Btn '取消關窗' { CancelClose $session.task }.GetNewClosure() $false 10))
    }
    elseif ($ci.reviewed) { $t2 = "✅ $($MgrName)複核通過,可關窗"; if ($ci.gaps.Count) { $t2 += "(提示:$($ci.gaps -join ';'))" }; [void]$cl.Children.Add((TB $t2 11 $C.ok)) }
    elseif ($ci.reports.processed.Count) { [void]$cl.Children.Add((TB "🧾 報告已歸檔,等$($MgrName)複核$(if ($ci.gaps.Count) { ';' + ($ci.gaps -join ';') })" 11 $C.dim)) }
    [void]$body.Children.Add($cl)
  }
  $foot = New-Object Windows.Controls.DockPanel; $foot.Margin = [Windows.Thickness]::new(0, 5, 0, 0)
  $hint = TB $(if ($script:StageTask -eq $session.task) { '■ 停靠中' } else { '' }) 11 $(if ($script:StageTask -eq $session.task) { $C.info } else { $C.dim }) $false $false; $hint.VerticalAlignment = 'Center'
  [Windows.Controls.DockPanel]::SetDock($hint, 'Left'); [void]$foot.Children.Add($hint)
  $actions = ActionRow $session; $actions.HorizontalAlignment = 'Right'; [void]$foot.Children.Add($actions); [void]$body.Children.Add($foot)
  $card.Add_MouseLeftButtonUp({ param($sender, $eventArgs)
    $eventArgs.Handled = $true
    try { MarkSeen $session.sid; if (Get-Command Stage-Dock -ErrorAction SilentlyContinue) { Stage-Dock $session.task } else { FocusTask $session.task }; UpdateStageLabels }
    catch { Flash $_.Exception.Message $true }
  }.GetNewClosure())
  $script:Cards += @{ task = $session.task; border = $card; edge = $C.line; bg = $C.sur }
  return $card
}
# layout A pieces ----
function EdgeOf($session) { if ($session.noteStuck -or $session.level -eq 'red' -or $session.ageBucket -eq 'r') { return $C.crit }; if ($session.ageBucket -eq 'o') { return $C.orange }; if ($session.level -eq 'yellow') { return $C.warn }; return $C.line }
function StatusLine($session, $ext = $null) {
  $sline = ''; $scol = $C.info
  if ($ext) {
    $icon = switch ($ext.kind) { 'mcp' { '🔁' } default { '⏳' } }
    if ($script:BPExtIcon -and $script:BPExtIcon[[string]$ext.kind]) { $icon = [string]$script:BPExtIcon[[string]$ext.kind] }   # a plugin's own timer kind
    $sline = "$icon $($ext.text) · $($ext.dueText) · 不是等你"
  } else { switch ($session.waitType) {
    'perm'   { $sline = "! 等權限 · $($session.waitMin) 分"; $scol = $C.crit }
    'decide' { $sline = "◷ 需你決定 · $($session.waitMin) 分"; $scol = $C.warn }
    default  { $ps = $null; if ($session.waitType -and $script:BPStatus) { $ps = $script:BPStatus[[string]$session.waitType] }
      if ($ps) { $sline = "$($ps.icon) $($ps.text) · $($session.waitMin) 分"; $scol = $(if ($ps.color -and $C[[string]$ps.color]) { $C[[string]$ps.color] } elseif ($ps.color) { [string]$ps.color } else { $C.warn }) }   # a plugin's own wait type
      elseif ($session.state -in 'dead', 'closed') { $sline = '✕ 沒心跳'; $scol = $C.dim } elseif ($session.state -eq 'busy') { $sline = '↻ 執行中'; $scol = $C.info } else { $sline = '? 狀態未知'; $scol = $C.dim } }
  } }
  if ($session.ctx -ge 85) { $sline += "   ! ctx $($session.ctx)%"; $scol = $C.crit }
  return @($sline, $scol)
}
# outer border (1px; becomes the selection outline) + inner left stripe (severity) + content
function Shell($edge, $bg, $stripe, $content) {
  $outer = Box $bg $(if ($bg -eq 'Transparent') { 'Transparent' } else { $C.line }) 5 '0,0'; $outer.Cursor = [Windows.Input.Cursors]::Hand
  $dp = New-Object Windows.Controls.DockPanel
  $sb = New-Object Windows.Controls.Border; $sb.Width = $stripe; $sb.Background = (Br $(if ($edge -eq $C.line -and $bg -eq 'Transparent') { 'Transparent' } else { $edge })); $sb.CornerRadius = [Windows.CornerRadius]::new(4, 0, 0, 4)
  [Windows.Controls.DockPanel]::SetDock($sb, 'Left'); [void]$dp.Children.Add($sb); [void]$dp.Children.Add($content); $outer.Child = $dp; return $outer
}
function Sec($title, $n, $sub = '') {
  # full-width band, colour bar per section, count in the section colour
  $ac = switch ($title) { '等你' { $C.warn } '執行中' { $C.info } '等時間' { '#8fa3c0' } '警示' { $C.crit } default { $C.dim } }
  $on = ("$n" -eq '' -or [int]$n -gt 0)
  $s = HStack; $s.Margin = [Windows.Thickness]::new(0, 12, 0, 6); $s.Background = (Br $C.sur2); $s.MinHeight = 28
  $bar = New-Object Windows.Controls.Border; $bar.Width = 4; $bar.Background = (Br $(if ($on) { $ac } else { $C.line })); [void]$s.Children.Add($bar)
  $tt = TB $title 14 $(if ($on) { $C.fg } else { $C.dim }) $true $false; $tt.VerticalAlignment = 'Center'; $tt.Margin = [Windows.Thickness]::new(9, 0, 0, 0); [void]$s.Children.Add($tt)
  if ("$n" -ne '') { $ct = TB "$n" 15 $(if ($on) { $ac } else { $C.dim }) $true $false; $ct.FontFamily = 'Consolas'; $ct.VerticalAlignment = 'Center'; $ct.Margin = [Windows.Thickness]::new(8, 0, 0, 0); [void]$s.Children.Add($ct) }
  if ($sub) { $t = TB $sub 12 $C.dim $false $false; $t.VerticalAlignment = 'Center'; $t.Margin = [Windows.Thickness]::new(10, 0, 0, 0); [void]$s.Children.Add($t) }
  return $s
}
# one-line row for windows that do not need the user (執行中 / 等時間): glyph, task, project, last line, age. Click = dock, same as a card.
function SessionRow($session, $ext = $null) {
  $sl = StatusLine $session $ext
  $dp = New-Object Windows.Controls.DockPanel; $dp.Margin = [Windows.Thickness]::new(7, 5, 8, 5)
  $age = TB (Age $session.stateAt) 12 $C.dim $false $false; $age.VerticalAlignment = 'Center'; $age.Margin = [Windows.Thickness]::new(6, 0, 0, 0); [Windows.Controls.DockPanel]::SetDock($age, 'Right'); [void]$dp.Children.Add($age)
  $g = TB (($sl[0] -split ' ')[0]) 13 $sl[1] $true $false; $g.VerticalAlignment = 'Center'; $g.Width = 18; [Windows.Controls.DockPanel]::SetDock($g, 'Left'); [void]$dp.Children.Add($g)
  $id = TB $session.task 13 $C.fg $true $false; $id.FontFamily = 'Consolas'; $id.VerticalAlignment = 'Center'; [Windows.Controls.DockPanel]::SetDock($id, 'Left'); [void]$dp.Children.Add($id)
  if ($session.unread) { $d = Dot $C.crit; $d.Width = 6; $d.Height = 6; $d.Margin = [Windows.Thickness]::new(3, 0, 0, 6); $d.VerticalAlignment = 'Top'; [Windows.Controls.DockPanel]::SetDock($d, 'Left'); [void]$dp.Children.Add($d) }
  if ((SpecialWins)["$($session.task)"]) { $lk = TB '🔒特殊帳號' 11 $C.warn $false $false; $lk.VerticalAlignment = 'Center'; $lk.Margin = [Windows.Thickness]::new(3, 0, 0, 0); $lk.ToolTip = "特殊帳號 $((SpecialWins)["$($session.task)"])"; [Windows.Controls.DockPanel]::SetDock($lk, 'Left'); [void]$dp.Children.Add($lk) }
  $chip = Chip $session.project; $chip.Margin = [Windows.Thickness]::new(7, 0, 7, 0); [Windows.Controls.DockPanel]::SetDock($chip, 'Left'); [void]$dp.Children.Add($chip)
  $what = ([string]$session.waitText)  -replace '\s+', ' '
  $txt = $what; if ($ext) { $txt = "$($ext.text) · $($ext.dueText)" } elseif (-not $txt) { $txt = ($sl[0] -replace '^\S+\s*', '') }
  $t = TB $txt 12.5 $C.dim $false $false; $t.VerticalAlignment = 'Center'; [void]$dp.Children.Add($t)
  $row = Shell (EdgeOf $session) 'Transparent' 3 $dp; $row.Margin = [Windows.Thickness]::new(0, 0, 0, 2)
  $row.ToolTip = "$($session.task) · $($sl[0])`n$what`n$(SpecialTag $session.task)$($session.model) · ctx $($session.ctx)% · $(ShareText $session.sid) · 心跳 $(Clock $session.updated)$(if ($session.why) { "`n判斷依據:$($session.why)" })`n點這一列 = 停靠"
  $row.Add_MouseLeftButtonUp({ param($sender, $eventArgs)
    $eventArgs.Handled = $true
    try { MarkSeen $session.sid; if (Get-Command Stage-Dock -ErrorAction SilentlyContinue) { Stage-Dock $session.task } else { FocusTask $session.task }; UpdateStageLabels }
    catch { Flash $_.Exception.Message $true }
  }.GetNewClosure())
  $script:Cards += @{ task = $session.task; border = $row; edge = 'Transparent'; bg = 'Transparent' }
  return $row
}
function DetailSection($key, $title, $content) {
  $ex = New-Object Windows.Controls.Expander; $ex.Header = $title; $ex.Foreground = Br $C.dim; $ex.Margin = [Windows.Thickness]::new(0,10,0,0)
  $ex.IsExpanded = [bool]$script:Expanded[$key]; $ex.Content = $content; $script:Expanders[$key] = $ex
  $states = $script:Expanded
  $ex.Add_Expanded({ param($sender, $eventArgs) $states[$key] = $true }.GetNewClosure())
  $ex.Add_Collapsed({ param($sender, $eventArgs) $states[$key] = $false }.GetNewClosure())
  [void]$Left.Children.Add($ex)
  return $ex
}
function SetGoneExpanded($value) { $script:Expanded.gone = $value; Render }
function ForceRender { $script:RenderedSig = ''; Render }
# 固定頁籤: 等你 / ⏳ 等時間 / 執行中 / 沒心跳 / 詳情. Self-drawn Border tabs (WPF TabControl chrome
# is light). $script:TabPick = the user's explicit choice ('' = auto: first non-empty group in order, else 詳情). Scroll offset is
# remembered per tab. Clicking calls PickTab (a main-scope function: $script: assignment inside a closure would not reach here).
$script:TabPick = ''; $script:TabScroll = @{}; $script:RenderedTab = ''
$script:TabDefs = @(@('wait', '等你'), @('ext', '等時間'), @('run', '執行中'), @('gone', '沒心跳'), @('detail', '詳情'))
function ResolveTab($counts) {
  if ($script:TabPick) { return $script:TabPick }
  foreach ($k in 'wait', 'ext', 'run', 'gone') { if ($counts[$k]) { return $k } }
  return 'detail'
}
function PickTab($k) { if ($k -eq $script:TabPick) { return }; $script:TabPick = $k; ForceRender }
function TabBar($counts, $redIn, $sel) {
  $bar = New-Object Windows.Controls.Grid; $bar.Margin = [Windows.Thickness]::new(0, 4, 0, 4)
  foreach ($w in 70, 84, 80, 80) { $cd = New-Object Windows.Controls.ColumnDefinition; $cd.Width = [Windows.GridLength]::new($w, 'Star'); [void]$bar.ColumnDefinitions.Add($cd) }
  $cd = New-Object Windows.Controls.ColumnDefinition; $cd.Width = [Windows.GridLength]::Auto; [void]$bar.ColumnDefinitions.Add($cd)
  $i = 0
  foreach ($d in $script:TabDefs) {
    $k = $d[0]; $label = $d[1]; $n = [int]$counts[$k]; $isSel = ($k -eq $sel); $red = [bool]$redIn[$k]
    $txt = $label; if ($k -ne 'detail') { $txt = "$label $n" }; if ($red) { $txt = "! $txt" }
    $col = $C.dim; if ($red) { $col = $C.crit } elseif ($isSel) { $col = $C.fg } elseif ($n -gt 0) { $col = $C.fg }
    $bg = 'Transparent'; if ($isSel) { $bg = $C.sur }
    $b = Box $bg $(if ($isSel) { $C.info } else { $C.line }) 5 '3,5'; $b.BorderThickness = [Windows.Thickness]::new(0, 0, 0, $(if ($isSel) { 3 } else { 1 })); $b.Margin = [Windows.Thickness]::new(0, 0, 3, 0)
    $b.Cursor = [Windows.Input.Cursors]::Hand; $b.ToolTip = $(if ($k -eq 'detail') { "警示 / 協作風險 / $($MgrName)收件 / 環境對帳 / 排程佇列" } else { "切到「$label」;數字是該類視窗數" })
    $t = TB $txt 12 $col $isSel $false; $t.HorizontalAlignment = 'Center'; $t.TextTrimming = 'CharacterEllipsis'; $b.Child = $t
    if ($k -eq 'detail') { $b.HorizontalAlignment = 'Right'; $b.Margin = [Windows.Thickness]::new(0, 0, 0, 0); $b.Padding = [Windows.Thickness]::new(8, 5, 8, 5) }
    $b.Add_MouseLeftButtonDown({ param($s, $e) $e.Handled = $true }.GetNewClosure())
    $b.Add_MouseLeftButtonUp({ param($s, $e) $e.Handled = $true; try { PickTab $k } catch { Flash "error: $($_.Exception.Message)" $true } }.GetNewClosure())
    [Windows.Controls.Grid]::SetColumn($b, $i); [void]$bar.Children.Add($b); $i++
  }
  return $bar
}
# RUNTIME_RULES §5 auto-close (standing user authorisation, limited to this exact path) ----
function Toast($title, $body, $lvl = 'info') {   # the desktop mascot first (task = first word of the title when it is a T id), native toast as fallback
  try { if (Get-Command Mascot-Say -ErrorAction SilentlyContinue) { $tk = ''; if ($title -match '^(T-\S+)\s') { $tk = $Matches[1] }; if (Mascot-Say $lvl $title $body $tk) { return } } } catch {}
  try { Start-Process powershell -ArgumentList '-NoProfile','-NonInteractive','-WindowStyle','Hidden','-ExecutionPolicy','Bypass','-File',"$PM\core\tools\butler-toast.ps1",'-Title',$title,'-Body',$body -WindowStyle Hidden } catch {} }
function CloseNote($sid, $text) { try { [IO.File]::AppendAllText("$LIVE\$sid.note", "$(NowEpoch)|$text`n", $U8) } catch {} }
function CancelClose($task) {
  try { if (-not [IO.Directory]::Exists($CLOSEDIR)) { [IO.Directory]::CreateDirectory($CLOSEDIR) | Out-Null }; [IO.File]::WriteAllText((Join-Path $CLOSEDIR "$task.cancel"), "user 於控制台取消 $((Get-Date).ToString('HH:mm'))", $U8) } catch {}
  Flash "已取消 $task 的自動關窗。要重新啟動倒數,請$($MgrName)刪除 coordination/close/$task.cancel。"; ForceRender
}
# Auto countdown (§5b) is OFF by default . Turn on: tmp\butler-live-ui.autoclose containing "on".
$script:AutoClose = $false; try { $acf = "$PM\tmp\butler-live-ui.autoclose"; if ([IO.File]::Exists($acf) -and ([IO.File]::ReadAllText($acf).Trim() -eq 'on')) { $script:AutoClose = $true } } catch {}
function FinishClose($ci, $how) {
  $closingf = Join-Path $CLOSEDIR "$($ci.task).closing"; $cdf = Join-Path $CLOSEDIR "$($ci.task).countdown"; $mf = Join-Path $CLOSEDIR "$($ci.task).manual"
  $rep = $ci.report; if (-not $rep -and $ci.reports.processed.Count) { $rep = $ci.reports.processed[-1] }
  # idempotent. A closed.md written after this session started means the close already went through (and the
  # manager was already told): just drop the flow files, never send a second 關窗 PANEL (got two on ).
  $closedf = Join-Path $CLOSEDIR "$($ci.task).closed.md"
  $dup = $false
  try {
    if ([IO.File]::Exists($closedf)) {
      $okv = ReadKv $closedf; $ca = [datetime]::ParseExact(([string]$okv.closed_at).Trim(), 'yyyy-MM-dd HH:mm', $null)
      $st = $ci.started -as [long]
      if ($st -gt 0) { $dup = ($ca -ge [DateTimeOffset]::FromUnixTimeSeconds($st).LocalDateTime.AddMinutes(-1)) } else { $dup = ($ca -ge (Get-Date).AddHours(-12)) }
    }
  } catch { $dup = $false }
  foreach ($f in @($closingf, $cdf, $mf)) { try { if ([IO.File]::Exists($f)) { [IO.File]::Delete($f) } } catch {} }
  if ($dup) { Flash "$($ci.task) 已於 $($okv.closed_at) 關閉過($($okv.how)),不再通知$($MgrName)。"; return }
  try { [IO.File]::WriteAllText($closedf, "closed_at=$((Get-Date).ToString('yyyy-MM-dd HH:mm'))`nhow=$how`nreport=$rep`nstate=$($ci.state)`n", $U8) } catch {}
  # deregister by itself when every check passes; only a gap writes the PANEL request (butler-live-dereg.ps1)
  if (Get-Command Dereg-Start -ErrorAction SilentlyContinue) { Toast "$($ci.task) 已關閉" "報告:$rep"; Dereg-Start $ci $how $rep; return }
  # fallback (module missing): tell the manager (its background watch sees coordination/requests): it owns ACTIVE_WINDOWS / board / Prune
  try { $rq =Join-Path $REQDIR "PANEL-$((Get-Date).ToString('yyyyMMdd-HHmmss'))-關窗-$($ci.task).md"
    [IO.File]::WriteAllText($rq, "# PANEL — $($ci.task) 已關窗($how)`n- 需要:登記`n- 內容:$($ci.task) 視窗已由控制台關閉流程結束(SessionEnd)。報告:$rep。請更新 ACTIVE_WINDOWS / board,必要時 butler-live.ps1 -Prune。`n- 急迫:可先做別的`n- 來源:$($MgrName)控制台(user 於 $((Get-Date).ToString('yyyy-MM-dd HH:mm')) 按「關閉」)。視同 user 口頭交辦;不構成 push、gitlink bump、刪檔或對外動作的授權。`n", $U8) } catch {}
  Toast "$($ci.task) 已關閉" "報告:$rep"; Flash "$($ci.task) 已關閉(報告 $rep);已通知$($MgrName)。"
}
function CloseTick($m) {
  if (-not $m -or -not $m.close) { return }
  $now = NowEpoch
  foreach ($ci in $m.close) {
    $cdf = Join-Path $CLOSEDIR "$($ci.task).countdown"; $closingf = Join-Path $CLOSEDIR "$($ci.task).closing"; $mf = Join-Path $CLOSEDIR "$($ci.task).manual"
    if ($ci.closing) {
      if ($ci.state -in 'closed', 'dead') { FinishClose $ci $(if ($ci.manual) { 'manual' } else { 'auto' }); continue }
      # ( /exit typed 19:59, window stayed, flow sat in "closing" for ever): while the window is alive and idle,
      # retry /exit once a minute, three attempts in all; then hand over to the user (await-exit, why=typed-no-effect).
      try {
        $cl = ReadKv $closingf; $t0 = $cl.typed_at -as [long]; $n = $cl.attempts -as [int]
        if (-not $t0) { $t0 = (((ReadText $closingf) -as [string]).Trim() -as [long]); $n = 1 }   # old one-line format (epoch only)
        if ($ci.state -in 'idle', 'waiting' -and ($now - $t0) -ge 60) {
          if ($n -ge 3) {
            try { [IO.File]::WriteAllText($mf, "requested=$($ci.manual.requested)`nmode=$($ci.manual.mode)`nstage=await-exit`nstage_at=$now`nreason=$($ci.manual.reason)`nby=$($ci.manual.by)`nwhy=typed-no-effect`n", $U8) } catch {}
            try { [IO.File]::Delete($closingf) } catch {}
            Toast "$($ci.task) 關不掉" '已在該窗輸入 /exit 3 次都沒結束;請切過去手動輸入 /exit,結束後控制台自動收尾。' 'yellow'; Flash "$($ci.task):/exit 送了 3 次沒反應,請手動輸入 /exit。" $true
          } else {
            $sess = $m.sessions | Where-Object { $_.sid -eq $ci.sid } | Select-Object -First 1
            $r = 'manual'
            if ($sess -and $sess.waitType -ne 'perm' -and (Get-Command Stage-TypeExit -ErrorAction SilentlyContinue)) { try { $r = Stage-TypeExit $ci.task } catch { $r = "error:$($_.Exception.Message)" } }
            if ($r -notin 'userbusy', 'busy') {   # 'userbusy' / 'busy' (butler-close: window working): not an attempt, retry on a later tick
              try { [IO.File]::WriteAllText($closingf, "typed_at=$now`nattempts=$($n + 1)`nlast=$r`n", $U8) } catch {}
              Flash "$($ci.task):再送一次 /exit(第 $($n + 1) 次,$r)。"
            }
          }
        }
      } catch {}
      continue
    }
    # ---- manual flow (§5) ----
    if ($ci.manual) {
      if ($ci.state -in 'closed', 'dead') { FinishClose $ci 'manual(視窗已自行結束)'; continue }   # window already gone: just finalise
      $stage = [string]$ci.manual.stage; $stageAt = ($ci.manual.stage_at -as [long])
      if ($stage -eq 'report') {
        if ($ci.reports.processed.Count) {   # archived: continue with the handover stage
          try { [IO.File]::WriteAllText($mf, "requested=$($ci.manual.requested)`nmode=$($ci.manual.mode)`nstage=handover`nstage_at=$now`nreason=$($ci.manual.reason)`nby=$($ci.manual.by)`n", $U8) } catch {}
          CloseNote $ci.sid "!sys:報告已歸檔,接續關閉流程。請把 HANDOVER 寫進 coordination/status/$($ci.task).status.md,然後停下不要再動檔案;控制台會在本窗閒置後直接結束本窗。(不構成任何授權)"
          Flash "$($ci.task):報告已歸檔,已請它寫 HANDOVER。"
        }
        continue
      }
      if ($stage -eq 'await-exit') { continue }   # waiting for the user to type /exit; finalises via the closed/dead branch above
      if ($stage -eq 'handover') {
        # wait until the window went idle after our note was delivered (>= 20 s), then send /exit as raw input
        $idle = ($ci.state -in 'idle', 'waiting') -and $ci.lastPush -ge $stageAt -and ($now - $ci.lastPush) -ge 20 -and $ci.stateAt -ge $ci.lastPush
        if (-not $idle -and ($now - $stageAt) -gt 900 -and ($ci.state -in 'idle', 'waiting')) { $idle = $true }   # 15 min safety: idle anyway
        if ($idle -and -not $ci.mcpRecent) {
          # an injected "/exit" is only chat (proved it). user chose mechanism A: type "/exit"+Enter into the window,
          # guarded.
          $sess = $m.sessions | Where-Object { $_.sid -eq $ci.sid } | Select-Object -First 1
          $r = 'manual'
          if ($sess -and $sess.waitType -ne 'perm' -and (Get-Command Stage-TypeExit -ErrorAction SilentlyContinue)) { try { $r = Stage-TypeExit $ci.task } catch { $r = "error:$($_.Exception.Message)" } }
          if ($r -eq 'typed') {
            try { [IO.File]::WriteAllText($closingf, "typed_at=$now`nattempts=1`nlast=$r`n", $U8) } catch {}
            Toast "正在關閉 $($ci.task)" '已結束該窗程序;收尾後會通知並附報告路徑。'; Flash "$($ci.task):已結束程序。"
          } elseif ($r -in 'userbusy', 'busy') {
            # the window is working again (butler-close 'busy'): leave the stage as is and try again on a later tick (no file write, no toast)
          } else {
            try { [IO.File]::WriteAllText($mf, "requested=$($ci.manual.requested)`nmode=$($ci.manual.mode)`nstage=await-exit`nstage_at=$now`nreason=$($ci.manual.reason)`nby=$($ci.manual.by)`nwhy=$r`n", $U8) } catch {}
            Toast "$($ci.task) 可以關了" "它已寫 HANDOVER 並停下,但控制台沒能正常關閉它($r)。請切到該窗輸入 /exit;結束後會自動收尾。" 'yellow'; Flash "$($ci.task):請到該窗輸入 /exit(正常關閉未成:$r)。"
          }
        }
        continue
      }
      continue
    }
    # ---- auto countdown (§5b) — only when enabled ----
    if (-not $script:AutoClose) { continue }
    if ($ci.cancelled) { continue }
    if ($ci.cdAt -eq 0) {
      if (-not $ci.ready) { continue }
      try { [IO.File]::WriteAllText($cdf, "$now", $U8) } catch { continue }
      Toast "$($ci.task) 將於 10 分後關閉" '報告已複核通過。要阻止就到控制台按「取消關窗」,或直接在該窗打字。'
      CloseNote $ci.sid "!sys:本窗的完成報告已複核通過,10 分鐘後會自動關閉。請現在把 HANDOVER 寫進 status 檔(已寫可忽略),然後停下不要再動檔案。要阻止關閉請 user 在控制台按「取消關窗」。(不構成任何授權)"
      Flash "$($ci.task) 可關窗:10 分鐘倒數已開始。"
      continue
    }
    if ($ci.typed) { try { [IO.File]::WriteAllText((Join-Path $CLOSEDIR "$($ci.task).cancel"), "倒數中該窗有人打字 $((Get-Date).ToString('HH:mm'))", $U8) } catch {}; Toast "$($ci.task) 關窗已取消" '倒數期間該窗有輸入。'; continue }
    if (-not $ci.ready -or $ci.mcpRecent) { continue }   # checks regressed or MCP busy: wait
    if (($now - $ci.cdAt) -ge 600) {
      try { [IO.File]::WriteAllText($closingf, "$now", $U8) } catch { continue }
      CloseNote $ci.sid '!raw:/exit'
      Toast "正在關閉 $($ci.task)" '已送出 /exit;SessionEnd 後會再通知並附報告路徑。'; Flash "$($ci.task):已送出 /exit。"
    }
  }
}
function ToggleOccupy { $script:Expanded.occupy = -not $script:Expanded.occupy; try { [IO.File]::WriteAllText($OCCF, $(if ($script:Expanded.occupy) { 'open' } else { 'closed' })) } catch {}; ForceRender }
function TogglePinManager { if (Get-Command Stage-PinManager -ErrorAction SilentlyContinue) { [void](Stage-PinManager) }; ForceRender }
# . coordination\live\console-maint.cfg (written by the
# manager when it opens that window): task=T-xxx, project=PM, model=<default_model>, dir=<working dir>, primer=<primer path>.
# Window alive -> dock it. Not alive but a past session of that task exists -> reopen it with claude --resume (keeps its context).
# Never ran -> open a new window from the primer. Both go through butler-launch.ps1 (spec gate + ACTIVE_WINDOWS registration).
function MaintWindow {
  $p = "$LIVE\console-maint.cfg"; $cfg = @{}
  if ([IO.File]::Exists($p)) { foreach ($l in [IO.File]::ReadAllLines($p, $U8)) { $i = $l.IndexOf('='); if ($i -gt 0) { $cfg[$l.Substring(0, $i).Trim()] = $l.Substring($i + 1).Trim() } } }
  if (-not $cfg.task) { Flash "控制台維護窗還沒設定:等$($MgrName)開好這個窗並寫入 coordination\live\console-maint.cfg 後,這顆按鈕就能用。" $true; return }
  $task = $cfg.task; $live = $null; $past = $null
  foreach ($s in @($script:Model.sessions)) { if ($s.task -ne $task) { continue }; if ($s.state -notin 'dead', 'closed') { $live = $s } elseif (-not $past -or $s.updated -gt $past.updated) { $past = $s } }
  if ($live) { MarkSeen $live.sid; if (Get-Command Stage-Dock -ErrorAction SilentlyContinue) { Stage-Dock $task } else { FocusTask $task }; UpdateStageLabels; return }
  $project = $(if ($cfg.project) { $cfg.project } elseif ($cfg.game) { $cfg.game } else { 'PM' }); $model = $(if ($cfg.model) { $cfg.model } else { $BUTLER.default_model }); $dir = $(if ($cfg.dir) { $cfg.dir } else { $PM })
  $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "$PM\core\tools\butler-launch.ps1", '-Task', $task, '-Project', $project, '-Model', $model, '-Dir', $dir)
  if ($past) { $a += @('-Resume', $past.sid); $how = "接回 $task 上次的對話" }
  elseif ($cfg.primer -and [IO.File]::Exists($cfg.primer)) { $a += @('-Primer', $cfg.primer); $how = "開新的 $task 視窗" }
  else { Flash "找不到 $task 的舊對話,console-maint.cfg 也沒有可用的 primer;請交辦$($MgrName)重開這個窗。" $true; return }
  try { Start-Process powershell -ArgumentList $a -WindowStyle Hidden; Flash "$how(經 butler-launch,開好後會出現在左側)。" } catch { Flash "開窗失敗:$($_.Exception.Message)" $true }
}
# same fixed name + /boot as the restart button; refused while a restart is running
function OpenManager {
  $rs = MgrRestartState; if ($rs.running) { Flash "重啟$($MgrName)還在進行($($rs.stage)),不要再開一個$($MgrName)。" $true; return }
  Start-Process powershell -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File',"$PM\core\tools\butler-manager.ps1",'-FixedName','-Boot' -WindowStyle Hidden; Flash "已開新$($MgrName)(固定名字,起手自動跑 /boot)。"
}
# ---- 🔄 restart the manager ----
#   The flow runs in butler-manager-restart.ps1 (background): note asking the old manager for HANDOVER + marker -> wait (3 min, then
#   ask) -> wait idle -> Ctrl+C -> butler-manager.ps1 -FixedName -Boot -> pre-write manager-peer.txt -> wait for /boot.
#   State tmp\butler-mgr-restart.state (stage / msg / at / pid), answers tmp\butler-mgr-restart.answer (skip / wait / cancel).
#   The confirm popup is the user's consent for this one restart; nothing here authorizes push / deleting files.
$MGRRS_STATE = "$PM\tmp\butler-mgr-restart.state"; $MGRRS_ANS = "$PM\tmp\butler-mgr-restart.answer"
$script:MgrRsSeen = ''; $script:MgrRsAsked = ''
function MgrRestartState {
  $r = @{ stage = ''; text = ''; at = [long]0; running = $false; recent = $false; pid = 0 }
  try { if ([IO.File]::Exists($MGRRS_STATE)) { $kv = ReadKv $MGRRS_STATE; $r.stage = [string]$kv.stage; $r.text = [string]$kv.msg; $r.at = [long]($kv.at -as [long]); $r.pid = [int]($kv.pid -as [int])
    $alive = $false; if ($r.pid) { $alive = [bool](Get-Process -Id $r.pid -ErrorAction SilentlyContinue) }
    $r.running = ($alive -and $r.stage -notin 'done', 'failed', 'cancelled', 'boot-slow')
    $r.recent = ($r.running -or ((NowEpoch) - $r.at) -lt 900)
    if (-not $alive -and $r.stage -notin 'done', 'failed', 'cancelled', 'boot-slow') { $r.text = "重啟流程在「$($r.stage)」中斷了(腳本已不在跑);看 tmp\butler-mgr-restart.log" } } } catch {}
  return $r
}
function MgrRestartAnswer($a) { try { [IO.File]::WriteAllText($MGRRS_ANS, $a, $U8) } catch { Flash "寫回答失敗:$($_.Exception.Message)" $true } }
function MgrRestartStart {
  $rs = MgrRestartState; if ($rs.running) { Flash "重啟$($MgrName)已經在進行中。" $true; return }
  try { Start-Process powershell -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File',"`"$PM\core\tools\butler-manager-restart.ps1`"" -WindowStyle Hidden } catch { Flash "啟動重啟流程失敗:$($_.Exception.Message)" $true; return }
  Flash "重啟$($MgrName)開始:已請舊$($MgrName)寫交接,進度看$($MgrName)列。"; ForceRender
}
function MgrRestartPopup($mgr) {
  $pp = Popup "🔄 重啟$($MgrName)" 620; $p = $pp.win; $root = $pp.root
  $age = ''; if ($mgr.started) { $hr = [math]::Round(((NowEpoch) - [long]$mgr.started) / 3600, 1); $age = " · 開了 $hr 小時" }
  [void]$root.Children.Add((TB "會關:目前的$($MgrName)窗($($mgr.model) · ctx $($mgr.ctx)%$age · session $(([string]$mgr.sid).Substring(0, [math]::Min(8, ([string]$mgr.sid).Length))))" 13 $C.fg $true))
  [void]$root.Children.Add((M (TB "會開:新的$($MgrName)窗($($BUTLER.default_model),名字固定「/boot 管家開機程序」,在跑的工作窗照樣找得到它),起手自動跑 /boot。" 12.5 $C.fg) 0 6 0 0))
  [void]$root.Children.Add((M (TB "① 留言請舊$($MgrName)把 HANDOVER 寫進 manager.status.md 末段,寫完放標記檔`n② 等它寫完(3 分鐘沒寫好會再問你:跳過交接 / 再等 / 取消)`n③ 它閒下來後正常關掉(在忙或在等權限就等,不強殺)`n④ 開新$($MgrName)、自動 /boot;跑完 /boot 第 1 步才算完成" 12 $C.dim) 0 8 0 0))
  [void]$root.Children.Add((M (TB "只動$($MgrName)這一個窗,不動 Windows Terminal、其他工作窗與控制台。按「確定重啟」= 你同意這一次重啟;送進$($MgrName)窗的留言不構成 push、刪檔等授權。" 12 $C.dim) 0 8 0 0))
  if ($mgr.state -eq 'busy' -or $mgr.waitType -eq 'perm') { [void]$root.Children.Add((M (TB "$($MgrName)現在在忙或在等權限:留言會等它這一輪結束才處理,關窗也會等它閒下來。" 12 $C.warn) 0 8 0 0)) }
  $row = Wrap; $row.Margin = [Windows.Thickness]::new(0, 12, 0, 0)
  [void]$row.Children.Add((Btn '取消' { $p.Close() }.GetNewClosure()))
  [void]$row.Children.Add((Btn '確定重啟' { $p.Close(); MgrRestartStart }.GetNewClosure() $true))
  [void]$root.Children.Add($row); [void]$p.ShowDialog()
}
function MgrRestartAskPopup($rs) {
  $pp = Popup "重啟$($MgrName):舊$($MgrName)還沒寫好交接" 560; $p = $pp.win; $root = $pp.root
  [void]$root.Children.Add((TB $rs.text 13 $C.fg))
  [void]$root.Children.Add((M (TB "跳過交接 = 不等 HANDOVER,舊$($MgrName)閒下來就關掉、開新$($MgrName)(新$($MgrName)只能靠任務板與狀態檔接手,今天還沒轉告你的事可能會漏)。" 12 $C.dim) 0 8 0 0))
  $row = Wrap; $row.Margin = [Windows.Thickness]::new(0, 12, 0, 0)
  [void]$row.Children.Add((Btn '取消重啟' { MgrRestartAnswer 'cancel'; $p.Close() }.GetNewClosure()))
  [void]$row.Children.Add((Btn '再等 3 分' { MgrRestartAnswer 'wait'; $p.Close() }.GetNewClosure()))
  [void]$row.Children.Add((Btn '跳過交接,直接重啟' { MgrRestartAnswer 'skip'; $p.Close() }.GetNewClosure() $true))
  [void]$root.Children.Add($row); [void]$p.ShowDialog()
}
# Tick: re-render the manager row when the state file changes; ask once per ask-skip; toast once when it ends
function MgrRestartTick {
  if (-not [IO.File]::Exists($MGRRS_STATE)) { return }
  $sig = "$([IO.File]::GetLastWriteTimeUtc($MGRRS_STATE).Ticks)"; if ($sig -eq $script:MgrRsSeen) { return }
  $script:MgrRsSeen = $sig; $rs = MgrRestartState; ForceRender
  if ($rs.stage -in 'done', 'failed', 'cancelled', 'boot-slow' -and ((NowEpoch) - $rs.at) -lt 120) { Flash $rs.text ($rs.stage -ne 'done'); Toast "重啟$($MgrName)" $rs.text }
  if ($rs.stage -eq 'ask-skip' -and $rs.running -and $script:MgrRsAsked -ne "$($rs.at)") { $script:MgrRsAsked = "$($rs.at)"; Toast "重啟$($MgrName)" $rs.text; MgrRestartAskPopup $rs }
}
# fixed manager row at the top of the rail; never docked; 📌 pins it topmost
# ---- 開始使用 card: first run only. Three steps, each checked from files (no guessing): manager window alive /
# /boot done (coordination\manager-peer.txt exists) / a first task spec exists (tasks\T-*.md). Gone once all three are
# done, or after 「不再顯示」 (coordination\live\start-card.cfg hide=1).
$script:StartCardF = "$LIVE\start-card.cfg"
function StartSteps($model) {
  $tasks = $false; try { $tasks = [IO.Directory]::Exists("$PM\tasks") -and @([IO.Directory]::GetFiles("$PM\tasks", 'T-*.md')).Count -gt 0 } catch {}
  return @(
    @{ done = [bool]$model.mgr; text = "打開$($MgrName)窗"; btns = @(, @("開$($MgrName)", { OpenManager })) }   # leading comma: a one-button list stays a list of pairs,
    @{ done = [IO.File]::Exists("$PM\coordination\manager-peer.txt"); text = "等$($MgrName)開機完成(沒有自動開始,就在它的分頁打 /boot 按 Enter)"; btns = @(@('複製 /boot', { try { [Windows.Clipboard]::SetText('/boot'); Flash "已複製 /boot,到$($MgrName)分頁貼上按 Enter。" } catch {} }), @("到$($MgrName)窗", { FocusTask $MgrName })) },
    @{ done = $tasks; text = "請$($MgrName)開第一個工作窗"; btns = @(@('複製範例', { try { [Windows.Clipboard]::SetText("幫我開一個工作窗:<要做的事,一句話>。專案是 <專案資料夾名稱>。"); Flash "已複製範例,改好角括號裡的字,貼到$($MgrName)分頁。" } catch {} }), @('看說明', { Start-Process notepad.exe -ArgumentList ('"' + "$PM\docs\how-to\open-worker.md" + '"') })) }
  )
}
function StartCard($model) {
  try { if ([IO.File]::Exists($script:StartCardF) -and ([IO.File]::ReadAllText($script:StartCardF) -match 'hide\s*=\s*1')) { return $null } } catch {}
  $steps = StartSteps $model; if (-not @($steps | Where-Object { -not $_.done }).Count) { return $null }
  $b = Box $C.sur $C.ok 6 '12,8'; $b.BorderThickness = [Windows.Thickness]::new(4, 1, 1, 1); $b.Margin = [Windows.Thickness]::new(0, 0, 0, 10)
  $v = VStack; [void]$v.Children.Add((TB "開始使用(3 步,做完會自己收起)" 14 $C.fg $true $false))
  $i = 0; $first = $true
  foreach ($s in $steps) {
    $i++; $row = VStack; $row.Margin = [Windows.Thickness]::new(0, 6, 0, 0)
    $mark = $(if ($s.done) { '✓' } else { "$i" })
    [void]$row.Children.Add((TB "$mark  $($s.text)" 13 $(if ($s.done) { $C.dim } elseif ($first) { $C.fg } else { $C.dim }) (-not $s.done -and $first) $false))
    if (-not $s.done -and $first) {   # buttons only on the next step to do
      $bh = HStack; $bh.Margin = [Windows.Thickness]::new(12, 4, 0, 0)
      foreach ($x in $s.btns) { $act = $x[1]; [void]$bh.Children.Add((Btn $x[0] { & $act }.GetNewClosure() $false 11)) }
      [void]$row.Children.Add($bh); $first = $false
    }
    [void]$v.Children.Add($row)
  }
  $hide = Btn '不再顯示' { try { [IO.File]::WriteAllText($script:StartCardF, "hide=1`r`n", $U8) } catch {}; ForceRender }.GetNewClosure() $false 11
  $hide.HorizontalAlignment = 'Right'; $hide.Margin = [Windows.Thickness]::new(0, 6, 0, 0); [void]$v.Children.Add($hide)
  $b.Child = $v; return $b
}
function ManagerRow($mgr) {
  $box = Box $C.mgr $C.mgrL 5 '12,7'; $box.Margin = [Windows.Thickness]::new(0, 2, 0, 2); $box.BorderThickness = [Windows.Thickness]::new(4, 1, 1, 1); $box.BorderBrush = (Br (ProjectColor 'PM')); $box.Cursor = [Windows.Input.Cursors]::Hand
  $v = VStack; $h = HStack
  if ($mgr) {
    [void]$h.Children.Add((Dot (StateColor $mgr.state) ($mgr.state -eq 'busy')))
    $t = TB " $($MgrName)" 16 $C.fg $true $false; $t.FontFamily = 'Consolas'; [void]$h.Children.Add($t)
    if ($mgr.unread) { $d = Dot $C.crit; $d.Width = 8; $d.Height = 8; $d.Margin = [Windows.Thickness]::new(4, 0, 0, 8); $d.VerticalAlignment = 'Top'; $d.ToolTip = '你上次看過之後有新東西'; [void]$h.Children.Add($d) }
    $q5 = '—'; if ($mgr.rl5) { $q5 = "$($mgr.rl5)%" }
    $ms = SessionState $mgr; if ($mgr.waitType -eq 'perm') { $ms = '!  等權限' } elseif ($mgr.waitType -and $mgr.waitType -ne 'external') { $ms ="◷ 等你 · $($mgr.waitMin) 分" } elseif ($mgr.state -eq 'busy') { $ms = '↻ 執行中' }
    $msc = $C.dim; if ($mgr.waitType -eq 'perm') { $msc = $C.crit } elseif ($mgr.waitType) { $msc = $C.warn }
    [void]$h.Children.Add((M (TB $ms 13 $msc $true $false) 10 0 0 0))
    [void]$v.Children.Add($h)
    $meta = TB "$($mgr.model) · ctx $($mgr.ctx)% · $(ShareText $mgr.sid) · 5h $q5 · 心跳 $(Clock $mgr.updated)" 12 $C.dim $false $false; $meta.Margin = [Windows.Thickness]::new(0, 2, 0, 0); [void]$v.Children.Add($meta)   # own line: no more clipping
    $what = [string]$mgr.waitText
    if ($what) { $w = TB $what 14 $C.fg $false $false; $w.Margin = [Windows.Thickness]::new(0, 5, 0, 0); [void]$v.Children.Add($w) }
  } else { [void]$h.Children.Add((TB "$($MgrName)窗沒心跳" 14 $C.crit $true)); [void]$v.Children.Add($h) }
  $rs = MgrRestartState
  if ($rs.recent -and $rs.text) { $rc = $C.warn; if ($rs.stage -eq 'done') { $rc = $C.ok } elseif ($rs.stage -in 'failed', 'boot-slow' -or -not $rs.running -and $rs.stage -ne 'cancelled') { $rc = $C.crit }; $rt = TB "🔄 $(Clock $rs.at) $($rs.text)" 12.5 $rc; $rt.Margin = [Windows.Thickness]::new(0, 5, 0, 0); [void]$v.Children.Add($rt) }
  $a = HStack; $a.HorizontalAlignment = 'Right'; $a.Margin = [Windows.Thickness]::new(0, 6, 0, 0)
  if ($mgr) {
    $pinned = $false; if (Get-Command Stage-ManagerPinned -ErrorAction SilentlyContinue) { try { $pinned = Stage-ManagerPinned } catch {} }
    $pt = '📌 釘住'; if ($pinned) { $pt = '📌 已釘住' }
    [void]$a.Children.Add((Btn $pt { TogglePinManager }.GetNewClosure() $false 12))
    $fb = Btn '原視窗 ↗' { MarkSeen $mgr.sid; FocusTask $MgrName }.GetNewClosure() $false 12; $fb.ToolTip = "不停靠,直接跳到$($MgrName)視窗"; [void]$a.Children.Add($fb)
  }
  if ($rs.running) {
    if ($rs.stage -eq 'ask-skip') { [void]$a.Children.Add((Btn '回答…' { MgrRestartAskPopup (MgrRestartState) }.GetNewClosure() $true 12)) }
    if ($rs.stage -in 'handover', 'ask-skip', 'close', 'await-exit') { $cb = Btn '取消重啟' { MgrRestartAnswer 'cancel'; Flash "已送出取消;舊$($MgrName)不會被關(已送出的交接留言收不回)。" }.GetNewClosure() $false 12; [void]$a.Children.Add($cb) }
  } elseif ($mgr) { $rb = Btn "🔄 重啟$($MgrName)" { MgrRestartPopup $mgr }.GetNewClosure() $false 12; $rb.ToolTip = "請舊$($MgrName)寫交接 → 正常關掉 → 開新$($MgrName)並自動 /boot(會先跳確認)"; [void]$a.Children.Add($rb) }
  else { [void]$a.Children.Add((Btn "開$($MgrName)" { OpenManager }.GetNewClosure() $false 12)) }
  [void]$v.Children.Add($a); $box.Child = $v
  # the manager may dock too (click the row body); 📌 pin stays; "下一個等你的窗" still skips it
  $box.Add_MouseLeftButtonUp({ param($sender, $eventArgs) $eventArgs.Handled = $true
    try { if ($mgr) { MarkSeen $mgr.sid }; if ($mgr -and (Get-Command Stage-Dock -ErrorAction SilentlyContinue)) { Stage-Dock $MgrName } else { FocusTask $MgrName }; UpdateStageLabels } catch { Flash $_.Exception.Message $true } }.GetNewClosure())
  if ($mgr) { $script:Cards += @{ task = $MgrName; border = $box; edge = (ProjectColor 'PM'); bg = $C.mgr } }
  return $box
}
# checkout occupancy strip above the stage (ported from v3)
function OccupyRow($m) {
  $Occupy.Children.Clear()
  $hdr = HStack; [void]$hdr.Children.Add((TB "CHECKOUT 占用 · git 資料 $($m.envAt)" 11 $C.dim $true))
  $tg = '收起'; if (-not $script:Expanded.occupy) { $tg = "展開($($m.projectKeys.Count) 個專案)" }
  [void]$hdr.Children.Add((Btn $tg { ToggleOccupy }.GetNewClosure() $false 10)); [void]$Occupy.Children.Add($hdr)
  if (-not $script:Expanded.occupy) { return }
  $ow = Wrap; $ow.Margin = [Windows.Thickness]::new(0, 6, 0, 0)
  foreach ($gk in $m.projectKeys) {
    $ss = @(); if ($m.byProject.ContainsKey($gk)) { $ss = @($m.byProject[$gk]) }
    $edge = $C.line; $bg = $C.sur; if ($ss.Count -ge 2) { $edge = $C.crit; $bg = '#2a1d1d' } elseif ($ss.Count -eq 1) { $edge = $C.warn }
    $b = Box $bg $edge 6 '8,5'; $b.Width = 150; $b.Margin = [Windows.Thickness]::new(0, 0, 6, 6); $b.BorderThickness = [Windows.Thickness]::new(4, 1, 1, 1); $b.BorderBrush = (Br $edge)
    $v = VStack; $n = $projects[$gk]; if ($n -eq '待填') { $n = '' }; $h = HStack; [void]$h.Children.Add((TB $gk 12 (ProjectColor $gk) $true $false)); if ($n) { [void]$h.Children.Add((M (TB $n 10 $C.dim $false $false) 5 0 0 0)) }; [void]$v.Children.Add($h)
    $names = @(); foreach ($s in $ss) { $names += $s.task }; $l2 = '空'; $l2c = $C.dim; if ($names.Count) { $l2 = ($names -join ' · '); $l2c = $C.fg }; if ($ss.Count -ge 2) { $l2 += '  同專案多窗' }; [void]$v.Children.Add((TB $l2 11 $l2c))
    $gi = $null; if ($projectDirs.ContainsKey($gk)) { $gi = GitOf $m.env $projectDirs[$gk] }
    if ($gi -and $gi.branch) { $gt = $gi.branch; $gc = $C.dim; if ($null -ne $gi.unpushed -and $gi.unpushed -gt 0) { $gt += "  +$($gi.unpushed) 未推"; $gc = $C.warn }; [void]$v.Children.Add((TB $gt 10 $gc $false $false)) }
    foreach ($r in (Invoke-ButlerHook $script:BPUi 'occupy' @($m, $gk))) { foreach ($x in @($r.value)) { if ($x -is [Windows.UIElement]) { [void]$v.Children.Add($x) } elseif ($x) { [void]$v.Children.Add((TB ([string]$x) 10 $C.dim $false $false)) } } }   # plugin lines per project
    $b.Child = $v; [void]$ow.Children.Add($b)
  }
  [void]$Occupy.Children.Add($ow)
}
function MarkMiniDragged { $script:miniDragged = $true }
function NextReply { $script:ReplyIndex++; Render }
# 圖片預覽 ----
# Thumbnails are decoded once per (path, mtime) and cached; the big view loads the full image on demand. Everything is
# wrapped in try/catch: a missing / half-written / non-image file shows "檔案已不存在" or "無法顯示" instead of breaking Render.
$script:ThumbCache = @{}
function LoadBitmap($path, $decodeWidth = 0) {
  $bi = New-Object Windows.Media.Imaging.BitmapImage
  $bi.BeginInit(); $bi.CacheOption = [Windows.Media.Imaging.BitmapCacheOption]::OnLoad; $bi.CreateOptions = [Windows.Media.Imaging.BitmapCreateOptions]::IgnoreImageCache
  if ($decodeWidth -gt 0) { $bi.DecodePixelWidth = $decodeWidth }
  $bi.UriSource = New-Object Uri($path, [UriKind]::Absolute); $bi.EndInit(); $bi.Freeze(); return $bi
}
function Thumb($item, $w = 96, $h = 64) {
  $key = $item.path; try { if ($item.exists) { $key = "$($item.path)|$([IO.File]::GetLastWriteTimeUtc($item.path).Ticks)" } } catch {}
  if (-not $item.exists) { $b = Box '#1a1f24' $C.line 4 '4,2'; $b.Width = $w; $b.Height = $h; $b.Child = (TB '檔案已不存在' 10 $C.dim $false); return $b }
  if ($item.kind -eq 'doc') { $b = Box '#1a2a30' $C.info 4 '4,2'; $b.Width = $w; $b.Height = $h; $b.Child = (TB "📄 $($item.name)" 10 $C.info $true); return $b }
  $img = New-Object Windows.Controls.Image; $img.Width = $w; $img.Height = $h; $img.Stretch = 'Uniform'
  try {
    if (-not $script:ThumbCache.ContainsKey($key)) { $script:ThumbCache[$key] = LoadBitmap $item.path 192 }
    $img.Source = $script:ThumbCache[$key]
  } catch { $b = Box '#1a1f24' $C.line 4 '4,2'; $b.Width = $w; $b.Height = $h; $b.Child = (TB '無法顯示' 10 $C.dim $false); return $b }
  $bd = Box '#0b0d12' $C.line 4 '2,2'; $bd.Child = $img; return $bd
}
# per-task view of the preview strip.
# tmp\butler-live-ui.prevstrip, one "T-xxx=open|closed|hidden|<epoch of the choice>" per line. A choice counts only while no newer preview
# set has arrived; otherwise: newest set not seen yet (newer than seenAt) = open, seen = one line. Never touches the preview json files.
$PREVSF = "$PM\tmp\butler-live-ui.prevstrip"
function ReadPreviewModes {
  $h = @{}; if (-not [IO.File]::Exists($PREVSF)) { return $h }
  try { foreach ($ln in [IO.File]::ReadAllLines($PREVSF)) { $i = $ln.IndexOf('='); if ($i -le 0) { continue }; $pv = $ln.Substring($i + 1) -split '\|'; $h[$ln.Substring(0, $i)] = [pscustomobject]@{ mode = $pv[0]; at = ($pv[1] -as [long]) } } } catch {}
  return $h
}
function SetPreviewMode($task, $mode) {
  $h = ReadPreviewModes; $nw = NowEpoch; $h[[string]$task] = [pscustomobject]@{ mode = $mode; at = $nw }
  $sb = New-Object Text.StringBuilder; foreach ($k in $h.Keys) { if (($nw - [long]$h[$k].at) -gt 30 * 86400) { continue }; [void]$sb.Append("$k=$($h[$k].mode)|$($h[$k].at)`n") }
  try { [IO.File]::WriteAllText($PREVSF, $sb.ToString(), (New-Object Text.UTF8Encoding($false))) } catch {}
  ForceRender
}
function PreviewListOf($session) {
  $list = $null; if ($script:Model -and $script:Model.previews) { $list = $script:Model.previews[[string]$session.task] }
  if (-not $list -or -not $list.Count) { return $null }; return ,@($list)
}
function PreviewModeOf($session, $list) {
  $newest = $list[0]; $st = (ReadPreviewModes)[[string]$session.task]
  if ($st -and [long]$st.at -ge [long]$newest.at -and $st.mode -in @('open', 'closed', 'hidden')) { return $st.mode }
  if ($newest.at -gt [long]$session.seenAt) { return 'open' }; return 'closed'
}
# strip under a card: header line (▸/▾ toggles, ✕ hides) + when open, newest first, up to 4 cells; click = big view (image) or default browser (html / md)
function PreviewStrip($session, $list, $open = $true) {
  if (-not $list -or -not $list.Count) { return $null }
  $v = VStack; $v.Margin = [Windows.Thickness]::new(0, 6, 0, 0)
  $ptask = [string]$session.task
  $head = New-Object Windows.Controls.DockPanel; $head.Background = [Windows.Media.Brushes]::Transparent; $head.Cursor = [Windows.Input.Cursors]::Hand
  $newest = $list[0]; $unseen = ($newest.at -gt [long]$session.seenAt)
  $xb = TB '✕' 11 $C.dim $false $false; $xb.Padding = [Windows.Thickness]::new(6, 0, 2, 0); $xb.VerticalAlignment = 'Center'; $xb.Background = [Windows.Media.Brushes]::Transparent
  $xb.ToolTip = '藏起來:只在上一行留一顆 🖼 小鈕,點它叫回來。這個窗再寫新的一組時會自動出現。不刪任何檔。'
  $xb.Add_MouseLeftButtonDown({ param($s0, $e0) $e0.Handled = $true }.GetNewClosure())
  $xb.Add_MouseLeftButtonUp({ param($s0, $e0) $e0.Handled = $true; try { SetPreviewMode $ptask 'hidden' } catch { Flash "預覽切換失敗:$($_.Exception.Message)" $true } }.GetNewClosure())
  [Windows.Controls.DockPanel]::SetDock($xb, 'Right'); [void]$head.Children.Add($xb)
  $arrow = TB $(if ($open) { '▾' } else { '▸' }) 12 $C.info $true $false; $arrow.Margin = [Windows.Thickness]::new(0, 0, 5, 0); $arrow.VerticalAlignment = 'Center'
  [Windows.Controls.DockPanel]::SetDock($arrow, 'Left'); [void]$head.Children.Add($arrow)
  if ($unseen) { $d = Dot $C.crit; $d.Width = 7; $d.Height = 7; $d.Margin = [Windows.Thickness]::new(0, 0, 5, 0); [Windows.Controls.DockPanel]::SetDock($d, 'Left'); [void]$head.Children.Add($d) }
  $cap = $newest.caption; if (-not $cap) { $cap = $newest.items[0].name }
  [void]$head.Children.Add((TB "🖼 $($list.Count) 組預覽 · 最新 $(Clock $newest.at) $cap" 11.5 $(if ($unseen) { $C.fg } else { $C.info }) $unseen $false))
  # a light-blue framed bar, brighter on hover (a plain line blended into the meta text)
  $hbox = Box '#0f2236' '#24507a' 4 '6,2'; $hbox.Child = $head; $hbox.Cursor = [Windows.Input.Cursors]::Hand
  $hbox.Add_MouseEnter({ param($s0, $e0) $s0.Background = (Br '#173352') }.GetNewClosure()); $hbox.Add_MouseLeave({ param($s0, $e0) $s0.Background = (Br '#0f2236') }.GetNewClosure())
  $hbox.ToolTip = "$(if ($open) { '點一下收成一行' } else { '點一下展開縮圖' })(每個窗各自記住;有新的一組會自動展開,看過後自動收回一行)"
  $hbox.Add_MouseLeftButtonDown({ param($s0, $e0) $e0.Handled = $true }.GetNewClosure())
  $hbox.Add_MouseLeftButtonUp({ param($s0, $e0) $e0.Handled = $true; try { SetPreviewMode $ptask $(if ($open) { 'closed' } else { 'open' }) } catch { Flash "預覽切換失敗:$($_.Exception.Message)" $true } }.GetNewClosure())
  [void]$v.Children.Add($hbox)
  if (-not $open) { return $v }
  $row = HStack; $row.Margin = [Windows.Thickness]::new(0, 4, 0, 0); $n = 0
  foreach ($e in $list) {
    foreach ($it in $e.items) {
      if ($n -ge 4) { break }
      $cell = Thumb $it; $cell.Cursor = [Windows.Input.Cursors]::Hand; $cell.Margin = [Windows.Thickness]::new(0, 0, 6, 0)
      $tip = "$($e.caption)"; if ($e.version) { $tip = "$($e.version) · $tip" }; if ($e.group) { $tip = "組 $($e.group) · $tip" }; $tip += "`n$($it.path)`n點開看大圖;html / md 用瀏覽器開"; $cell.ToolTip = $tip
      $cell.Add_MouseLeftButtonDown({ param($s0, $e0) $e0.Handled = $true }.GetNewClosure())
      $cell.Add_MouseLeftButtonUp({ param($s0, $e0) $e0.Handled = $true; try { OpenPreview $session $e $it } catch { Flash "預覽開啟失敗:$($_.Exception.Message)" $true } }.GetNewClosure())
      [void]$row.Children.Add($cell); $n++
    }
    if ($n -ge 4) { break }
  }
  [void]$v.Children.Add($row)
  return $v
}
function OpenPreview($session, $entry, $item) {
  MarkSeen $session.sid
  if ($item.kind -eq 'doc' -or -not $item.exists) {
    if (-not $item.exists) { Flash "檔案已不存在:$($item.path)" $true; return }
    Start-Process $item.path; Flash "已用預設程式開啟 $($item.name)"; return
  }
  PreviewPopup $session $entry $item
}
# big view: ← → walk this window's previews (newest first), 並排比較 = previous version of the same group, OK / 要改… = note to the window
function PreviewPopup($session, $entry, $item) {
  $all = @($script:Model.previews[[string]$session.task]); $flat = @()
  foreach ($e in $all) { foreach ($it in $e.items) { if ($it.kind -eq 'img') { $flat += @{ e = $e; it = $it } } } }
  $idx = 0; for ($i = 0; $i -lt $flat.Count; $i++) { if ($flat[$i].it.path -eq $item.path) { $idx = $i; break } }
  $p = New-Object Windows.Window; $p.Title = "$($session.task) 預覽"; $p.Owner = $win; $p.WindowStartupLocation = 'CenterOwner'; $p.Background = (Br $C.bg); $p.Foreground = (Br $C.fg)
  $p.Width = [math]::Floor([Windows.SystemParameters]::PrimaryScreenWidth * 0.8); $p.Height = [math]::Floor([Windows.SystemParameters]::PrimaryScreenHeight * 0.85)
  $root = New-Object Windows.Controls.DockPanel; $root.Margin = [Windows.Thickness]::new(14, 10, 14, 12); $p.Content = $root
  $top = VStack; [Windows.Controls.DockPanel]::SetDock($top, 'Top'); [void]$root.Children.Add($top)
  $title = TB '' 16 $C.fg $true; [void]$top.Children.Add($title)
  $sub = TB '' 12 $C.dim; [void]$top.Children.Add($sub)
  $q = TB '' 14 $C.warn; $q.Margin = [Windows.Thickness]::new(0, 4, 0, 0); [void]$top.Children.Add($q)
  $bar = Wrap; $bar.Margin = [Windows.Thickness]::new(0, 8, 0, 6); [void]$top.Children.Add($bar)
  $fix = TextInput '要改什麼(一句話)'; $fix.Visibility = 'Collapsed'; $fix.MinHeight = 40; [void]$top.Children.Add($fix)
  $body = New-Object Windows.Controls.Grid; [void]$root.Children.Add($body)
  $state = @{ idx = $idx; compare = $false; fit = $true; fitBtn = $null }; $pal = $C   # closures made with GetNewClosure cannot see script-scope $C (first run: "不允許空字串")
  # images are sized by pixels, not by the DPI written in the file (a sheet saved at 25.4 DPI was drawn 3.8x too big).
  # One image pixel = one screen pixel at the owner's display scale.
  $dpiScale = 1.0; try { $dpiScale = [Windows.Media.VisualTreeHelper]::GetDpi($win).DpiScaleX } catch {}; if (-not ($dpiScale -gt 0)) { $dpiScale = 1.0 }
  $show = {
    $cur = $flat[$state.idx]; $e = $cur.e; $it = $cur.it
    $t = $e.caption; if (-not $t) { $t = $it.name }; if ($e.version) { $t = "$($e.version) · $t" }
    $title.Text = $t
    $sub.Text = "$($state.idx + 1) / $($flat.Count) · $(Clock $e.at)$(if ($e.group) { " · 組 $($e.group)" }) · $($it.path)"
    $q.Text = $(if ($e.question) { "❓ $($e.question)" } else { '' }); $q.Visibility = $(if ($e.question) { 'Visible' } else { 'Collapsed' })
    if ($state.fitBtn) { $state.fitBtn.Child.Text = $(if ($state.fit) { '原始大小(可捲動)' } else { '縮到視窗' }) }
    $body.Children.Clear(); $body.ColumnDefinitions.Clear()
    $panes = @(@{ it = $it; e = $e })
    if ($state.compare -and $e.group) { $prev = $null; foreach ($o in $all) { if ($o.group -eq $e.group -and $o.at -lt $e.at -and $o.items.Count) { $prev = $o; break } }; if ($prev) { $panes = @(@{ it = $prev.items[0]; e = $prev }) + $panes } }
    for ($col = 0; $col -lt $panes.Count; $col++) {   # not $c: a local $c would shadow the colour table $C (names are case-insensitive)
      $cd = New-Object Windows.Controls.ColumnDefinition; $cd.Width = [Windows.GridLength]::new(1, 'Star'); [void]$body.ColumnDefinitions.Add($cd)
      # DockPanel, not VStack: a vertical StackPanel gives the ScrollViewer unlimited height, so the image never shrank and
      # anything past the window was cut off (only the top-left corner showed)
      $pv = New-Object Windows.Controls.DockPanel; $pv.LastChildFill = $true; $pv.Margin = [Windows.Thickness]::new($(if ($col) { 6 } else { 0 }), 0, 0, 0)
      $pe = $panes[$col].e; $pi = $panes[$col].it
      $lt = "$(if ($pe.version) { $pe.version } else { $pi.name }) · $(Clock $pe.at)"
      $img = New-Object Windows.Controls.Image; $img.HorizontalAlignment = 'Left'; $img.VerticalAlignment = 'Top'; $err = $null
      try { if ($pi.exists -and [IO.File]::Exists($pi.path)) { $img.Source = LoadBitmap $pi.path 0 } else { $err = '檔案已不存在' } } catch { $err = "無法顯示:$($_.Exception.Message)" }
      if ($img.Source) {
        $pw = $img.Source.PixelWidth / $dpiScale; $ph = $img.Source.PixelHeight / $dpiScale; $lt += " · $($img.Source.PixelWidth)×$($img.Source.PixelHeight)"
        # fit: never larger than the image's own pixels (small images are not enlarged), shrunk to the pane; original: pixel size, scrollable
        if ($state.fit) { $img.Stretch = 'Uniform'; $img.StretchDirection = 'Both'; $img.MaxWidth = $pw; $img.MaxHeight = $ph }
        else { $img.Stretch = 'Fill'; $img.Width = $pw; $img.Height = $ph }
      }
      $lbl = TB $lt 12 $pal.info $true $false; $lbl.Margin = [Windows.Thickness]::new(0, 0, 0, 4); [Windows.Controls.DockPanel]::SetDock($lbl, 'Top'); [void]$pv.Children.Add($lbl)
      if ($err) { $et = TB $err $(if ($pi.exists) { 12 } else { 14 }) $pal.crit; [Windows.Controls.DockPanel]::SetDock($et, 'Top'); [void]$pv.Children.Add($et) }
      $sv = New-Object Windows.Controls.ScrollViewer; $sv.Content = $img
      $sbv = $(if ($state.fit) { 'Disabled' } else { 'Auto' }); $sv.HorizontalScrollBarVisibility = $sbv; $sv.VerticalScrollBarVisibility = $sbv; [void]$pv.Children.Add($sv)
      [Windows.Controls.Grid]::SetColumn($pv, $col); [void]$body.Children.Add($pv)
    }
  }.GetNewClosure()
  $capOf = { $cur = $flat[$state.idx]; $t = $cur.e.caption; if (-not $t) { $t = $cur.it.name }; if ($cur.e.version) { $t = "$($cur.e.version) $t" }; return $t }.GetNewClosure()
  [void]$bar.Children.Add((Btn '◀ 上一張' { if ($state.idx -gt 0) { $state.idx--; & $show } }.GetNewClosure()))
  [void]$bar.Children.Add((Btn '下一張 ▶' { if ($state.idx -lt $flat.Count - 1) { $state.idx++; & $show } }.GetNewClosure()))
  [void]$bar.Children.Add((Btn '並排比較(同組前一版)' { $state.compare = -not $state.compare; & $show }.GetNewClosure()))
  $state.fitBtn = Btn '原始大小(可捲動)' { $state.fit = -not $state.fit; & $show }.GetNewClosure(); $state.fitBtn.ToolTip = '切換:整張縮到視窗 / 原始像素大小(可捲動)'; [void]$bar.Children.Add($state.fitBtn)
  [void]$bar.Children.Add((Btn '開檔' { try { Start-Process $flat[$state.idx].it.path } catch { Flash $_.Exception.Message $true } }.GetNewClosure()))
  $ok = Btn '👍 OK' { WriteNote $session "🖼 $(& $capOf):OK"; $p.Close() }.GetNewClosure() $true; $ok.Margin = [Windows.Thickness]::new(18, 0, 0, 0); [void]$bar.Children.Add($ok)
  [void]$bar.Children.Add((Btn '要改…' { if ($fix.Visibility -ne 'Visible') { $fix.Visibility = 'Visible'; $fix.Focus(); return }; $tx = [string]$fix.Text; if (-not $tx.Trim()) { $fix.Focus(); return }; WriteNote $session "🖼 $(& $capOf):要改 — $tx"; $p.Close() }.GetNewClosure()))
  [void]$bar.Children.Add((Btn '關閉' { $p.Close() }.GetNewClosure()))
  $p.Add_KeyDown({ param($s0, $k) switch ($k.Key) { 'Left' { if ($state.idx -gt 0) { $state.idx--; & $show } } 'Right' { if ($state.idx -lt $flat.Count - 1) { $state.idx++; & $show } } 'Escape' { $p.Close() } } }.GetNewClosure())
  & $show
  [void]$p.ShowDialog()
}
# compact header pieces. KpiC = "3 等你" inline counter; QuotaCells = one cell per account (5h + 7d together).
function KpiC($val, $label, $color = $C.fg, $click = $null, $tip = '') {
  # plain "2 等你" counter (no box); with $click the counter jumps to the window it counts
  $b = Box 'Transparent' 'Transparent' 4 '4,1'; $b.Margin = [Windows.Thickness]::new(0, 0, 10, 0); $b.VerticalAlignment = 'Center'
  $h = HStack; $t1 = TB "$val" 17 $color $true $false; $t1.FontFamily = 'Consolas'; $t1.VerticalAlignment = 'Center'; $t2 = TB $label 12.5 $color $false $false; $t2.VerticalAlignment = 'Center'; $t2.Margin = [Windows.Thickness]::new(4, 0, 0, 0)
  [void]$h.Children.Add($t1); [void]$h.Children.Add($t2); $b.Child = $h
  if ($tip) { $b.ToolTip = $tip }
  if ($click) {
    $b.Cursor = [Windows.Input.Cursors]::Hand; $hb = $C.sur2
    $b.Add_MouseEnter({ param($s, $e) $s.Background = (Br $hb) }.GetNewClosure()); $b.Add_MouseLeave({ param($s, $e) $s.Background = (Br 'Transparent') }.GetNewClosure())
    $b.Add_MouseLeftButtonUp({ param($s, $e) $e.Handled = $true; try { & $click } catch { Flash "error: $($_.Exception.Message)" $true } }.GetNewClosure())
  }
  return $b
}
# bottom status bar pieces: one segment per fact, fixed order, separated by a hairline
function SbSeg($child, $tip = '', $click = $null) {
  $b = New-Object Windows.Controls.Border; $b.BorderBrush = (Br $C.line); $b.BorderThickness = [Windows.Thickness]::new(0, 0, 1, 0); $b.Padding = [Windows.Thickness]::new(12, 0, 12, 0); $b.Background = (Br 'Transparent')
  $child.VerticalAlignment = 'Center'; $b.Child = $child; if ($tip) { $b.ToolTip = $tip }
  if ($click) { $b.Cursor = [Windows.Input.Cursors]::Hand; $hb = $C.sur2
    $b.Add_MouseEnter({ param($s, $e) $s.Background = (Br $hb) }.GetNewClosure()); $b.Add_MouseLeave({ param($s, $e) $s.Background = (Br 'Transparent') }.GetNewClosure())
    $b.Add_MouseLeftButtonUp({ param($s, $e) $e.Handled = $true; try { & $click } catch { Flash "error: $($_.Exception.Message)" $true } }.GetNewClosure()) }
  return $b
}
function MiniBar($pct, $color) {
  $bg = New-Object Windows.Controls.Border; $bg.Width = 46; $bg.Height = 5; $bg.Background = (Br $C.line); $bg.CornerRadius = [Windows.CornerRadius]::new(3); $bg.VerticalAlignment = 'Center'; $bg.Margin = [Windows.Thickness]::new(5, 1, 5, 0)
  $fg = New-Object Windows.Controls.Border; $fg.Height = 5; $fg.CornerRadius = [Windows.CornerRadius]::new(3); $fg.HorizontalAlignment = 'Left'; $fg.Width = [math]::Round(46 * [math]::Max(0, [math]::Min(100, [double]$pct)) / 100.0); $fg.Background = (Br $color); $bg.Child = $fg; return $bg
}
function QuotaColor($p) { if ($null -eq $p) { return $C.dim }; if ([double]$p -ge 80) { return $C.crit }; if ([double]$p -ge 50) { return $C.warn }; return $C.fg }
function QuotaPart($label, $pct, $reset, $now) {
  # returns @(text, color, tooltip line); a window whose reset time has passed shows as reset, not as the stale percentage
  if ($null -eq $pct -or "$pct" -eq '') { return @("$label —", $C.dim, "$label：沒有資料") }
  if ($reset -and [long]$reset -le $now) { return @("$label 已重置", $C.dim, "$label：已過重置時間(最後紀錄 $([int][math]::Round([double]$pct))%)") }
  $rt = '—'; if ($reset) { try { $rt = ResetText ([long]$reset) } catch {} }
  return @("$label $([int][math]::Round([double]$pct))%", (QuotaColor $pct), "$label：$([int][math]::Round([double]$pct))% · 重置 $rt")
}
# . Active login = oauthAccount in the config folder's .claude.json ($BUTLER.claude_json);
# switchable accounts = slots saved by core\tools\butler-account.ps1 under $BUTLER.accounts_dir\<key>\. Token files are never read here.
function ActiveAcct {
  # 12-01 fix: the account whose login is really in place = accounts\live-owner.cfg (written by butler-account.ps1 -Switch / -Sync).
  # .claude.json is only the fallback: running windows write their remembered oauthAccount back into it (it once named another
  # account for hours while a different login was in use, and "back from last-resort" then put an expired login back).
  try {
    $of = "$LIVE\accounts\live-owner.cfg"
    if ([IO.File]::Exists($of)) {
      $ofi = [IO.FileInfo]$of; $osig = "owner|$($ofi.LastWriteTimeUtc.Ticks)"
      if ($script:AcctSig -eq $osig) { return $script:AcctCur }
      $h = @{}; foreach ($l in [IO.File]::ReadAllLines($of)) { $i = $l.IndexOf('='); if ($i -gt 0) { $h[$l.Substring(0, $i).Trim()] = $l.Substring($i + 1).Trim() } }
      if ($h.key) { $script:AcctCur = @{ key = $h.key; label = $(if ($h.label) { $h.label } else { $h.key }) }; $script:AcctSig = $osig; return $script:AcctCur }
    }
  } catch {}
  try {
    $p = $BUTLER.claude_json; $fi = [IO.FileInfo]$p; $sig = "$($fi.LastWriteTimeUtc.Ticks)|$($fi.Length)"
    if ($script:AcctSig -eq $sig) { return $script:AcctCur }
    $m = [regex]::Match([IO.File]::ReadAllText($p), '"oauthAccount"\s*:\s*\{[^}]*\}'); if (-not $m.Success) { return $script:AcctCur }
    $u = [regex]::Match($m.Value, '"accountUuid"\s*:\s*"([^"]+)"').Groups[1].Value; $e = [regex]::Match($m.Value, '"emailAddress"\s*:\s*"([^"@]+)@').Groups[1].Value
    if (-not $u) { return $script:AcctCur }
    $k = $u.Substring(0, [math]::Min(8, $u.Length)); $script:AcctCur = @{ key = $k; label = $(if ($e) { $e } else { $k }) }; $script:AcctSig = $sig
  } catch {}
  return $script:AcctCur
}
function AcctSlots {
  $n = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds(); if ($script:AcctSlotsAt -and ($n - $script:AcctSlotsAt) -lt 20 -and $script:AcctSlotsVal) { return $script:AcctSlotsVal }
  $h = @{}
  try {
    $root = $BUTLER.accounts_dir
    if ([IO.Directory]::Exists($root)) { foreach ($d in [IO.Directory]::GetDirectories($root)) {
      $a = Join-Path $d 'oauthAccount.json'; if (-not ([IO.File]::Exists($a) -and [IO.File]::Exists((Join-Path $d 'claudeAiOauth.json')))) { continue }
      $t = [IO.File]::ReadAllText($a); $u = [regex]::Match($t, '"accountUuid"\s*:\s*"([^"]+)"').Groups[1].Value; if (-not $u) { continue }
      $e = [regex]::Match($t, '"emailAddress"\s*:\s*"([^"@]+)@').Groups[1].Value; $k = $u.Substring(0, [math]::Min(8, $u.Length)); $h[$k] = $(if ($e) { $e } else { $k })
    } }
  } catch {}
  $script:AcctSlotsVal = $h; $script:AcctSlotsAt = $n; return $h
}
# . Auto switch = when the active login's 5h or 7d figure reaches the
# threshold, swap to the saved account with the most room. Settings in coordination\live\accounts\auto.cfg (enabled=0|1, threshold=N);
# without that file the defaults come from personal\butler.cfg (auto_switch=on, switch_at=100: switch only when an account is used up).
function AcctAutoCfg {
  # exclude=<label or key, comma separated>: never picked automatically (e.g. an account on a spend-limited plan: shows 0% yet refuses requests)
  # last=<label or key, comma separated>: picked only when no other account has room, and left again as soon as another one has (e.g. a spend-capped account: usable but last)
  $dt = 100; if (($BUTLER.switch_at -as [int])) { $dt = [math]::Max(50, [math]::Min(100, [int]$BUTLER.switch_at)) }
  $cfg = @{ enabled = ([string]$BUTLER.auto_switch -match '^(on|1|yes|true)$'); threshold = $dt; exclude = @(); last = @() }
  try { $p = "$LIVE\accounts\auto.cfg"; if ([IO.File]::Exists($p)) { foreach ($l in [IO.File]::ReadAllLines($p)) { $i = $l.IndexOf('='); if ($i -le 0) { continue }; $k = $l.Substring(0, $i).Trim(); $v = $l.Substring($i + 1).Trim()
    if ($k -eq 'enabled') { $cfg.enabled = ($v -eq '1') } elseif ($k -eq 'threshold' -and ($v -as [int])) { $cfg.threshold = [math]::Max(50, [math]::Min(100, [int]$v)) } elseif ($k -eq 'exclude' -or $k -eq 'last') { $cfg[$k] = @($v.Split(',') | ForEach-Object { $_.Trim() } | Where-Object { $_ }) } } } } catch {}
  # protected accounts (accounts\protected.cfg) are never picked automatically, whatever auto.cfg says
  $cfg.exclude = @(@($cfg.exclude) + @(AcctProtected) | Select-Object -Unique)
  return $cfg
}
function AcctProtected {
  try { $p = "$LIVE\accounts\protected.cfg"; if ([IO.File]::Exists($p)) { return @([IO.File]::ReadAllLines($p, $U8) | ForEach-Object { ($_ -replace '#.*$', '').Trim() } | Where-Object { $_ }) } } catch {}
  return @()
}
function ToggleAcctAuto {
  $ac = AcctAutoCfg; $on = -not $ac.enabled
  if (-not [IO.Directory]::Exists("$LIVE\accounts")) { [void][IO.Directory]::CreateDirectory("$LIVE\accounts") }
  [IO.File]::WriteAllText("$LIVE\accounts\auto.cfg", "enabled=$(if ($on) { 1 } else { 0 })`r`nthreshold=$($ac.threshold)`r`n$(if ($ac.exclude.Count) { "exclude=$($ac.exclude -join ',')`r`n" })$(if ($ac.last.Count) { "last=$($ac.last -join ',')`r`n" })"); $script:RenderedSig = ''
  Flash $(if ($on) { "自動切換已開:5 小時或 7 天用量到 $($ac.threshold)% 就換到還有額度的帳號。" } else { '自動切換已關。' })
}
# accounts the server refused (usage / spend limit) stay out of the automatic pick until the reset time the refusal gave.
# coordination\live\accounts\blocked.cfg, one "key=epoch" per line; expired lines are ignored.
function AcctBlocked {
  $h = @{}; $now = [DateTimeOffset]::Now.ToUnixTimeSeconds()
  try { $p = "$LIVE\accounts\blocked.cfg"; if ([IO.File]::Exists($p)) { foreach ($l in [IO.File]::ReadAllLines($p)) { $i = $l.IndexOf('='); if ($i -le 0) { continue }; $u = $l.Substring($i + 1).Trim() -as [long]; if ($u -and $u -gt $now) { $h[$l.Substring(0, $i).Trim()] = $u } } } } catch {}
  return $h
}
function AcctBlockedRaw {   # same file, expired lines kept (= when that block ran out)
  $h = @{}
  try { $p = "$LIVE\accounts\blocked.cfg"; if ([IO.File]::Exists($p)) { foreach ($l in [IO.File]::ReadAllLines($p)) { $i = $l.IndexOf('='); if ($i -le 0) { continue }; $u = $l.Substring($i + 1).Trim() -as [long]; if ($u) { $h[$l.Substring(0, $i).Trim()] = $u } } } } catch {}
  return $h
}
# (audit #2): when no reset time could be read from the refusal, block until the account's own snapshot says it resets
# (5h or 7d figure at the gate) instead of a blind 30 min that re-blocked every half hour and never reached "reset passed"
function SnapReset($key, $thr, $now) {
  $best = 0
  try { $snp = "$LIVE\accounts\claude-$key.json"; if ([IO.File]::Exists($snp)) { $sj = [IO.File]::ReadAllText($snp, $U8) | ConvertFrom-Json; $g = [math]::Min(100, [int]$thr) - 5
      if ($null -ne $sj.w5 -and [double]$sj.w5 -ge $g -and [long]$sj.r5 -gt $now) { $best = [long]$sj.r5 }
      if ($null -ne $sj.w7 -and [double]$sj.w7 -ge $g -and [long]$sj.r7 -gt $now -and [long]$sj.r7 -gt $best) { $best = [long]$sj.r7 } } } catch {}
  if ($best -gt $now) { return $best }; return ($now + 1800)
}
function BlockAcct($key, $until) {
  $h = AcctBlocked; if ($h[$key] -and $h[$key] -ge $until) { return }; $h[$key] = [long]$until
  try { [IO.File]::WriteAllText("$LIVE\accounts\blocked.cfg", (($h.Keys | ForEach-Object { "$_=$($h[$_])" }) -join "`r`n") + "`r`n") } catch {}
}
# butler-live.ps1 marks modelStop when the login refused the window's MODEL ("out of usage
# credits ... to keep using Fable 5.2 or /model", the personal account without bought credits). That is not a usage limit: the account is
# not blocked and nothing switches (other models keep working on it). Once the shared
# login has moved to a DIFFERENT account than the one that refused, the window gets one note to carry on. Which account refused = the
# target of the last "switch ... ok=True" in switch.log at or before the refusal.
function SwitchLogOk {
  $p = "$LIVE\accounts\switch.log"; $mt = 0; try { $mt = [IO.File]::GetLastWriteTimeUtc($p).Ticks } catch { return @() }
  if ($script:SwLogOk -and $script:SwLogOkMt -eq $mt) { return $script:SwLogOk }
  $out = @()
  try { foreach ($l in [IO.File]::ReadAllLines($p)) { if ($l -match '^(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d) switch (?:\S+ )?-> (\S+) ok=True') { try { $out += @{ at = [DateTimeOffset]::new([datetime]::ParseExact($Matches[1], 'yyyy-MM-dd HH:mm:ss', [Globalization.CultureInfo]::InvariantCulture)).ToUnixTimeSeconds(); label = $Matches[2] } } catch {} } } } catch {}
  $script:SwLogOk = $out; $script:SwLogOkMt = $mt; return $out
}
function ModelWatch($m) {
  if (-not $script:ModelNoted) { $script:ModelNoted = @{} }
  $ms = @($m.sessions | Where-Object { $_.modelStop -and $_.state -notin 'dead', 'closed' }); if (-not $ms.Count) { return }
  $cur = ActiveAcct; if (-not $cur -or (AcctBlocked)[$cur.key]) { return }   # the login in place is refusing for its limit: LimitWatch's job
  $spw = SpecialWins; $sw = @(SwitchLogOk); $sent = @()
  foreach ($s in $ms) {
    if ($spw["$($s.task)"]) { continue }   # its own protected login: the shared login moving changes nothing for it
    $k = "$($s.modelAt)|$($cur.key)"; if ($script:ModelNoted[$s.sid] -eq $k) { continue }
    $refL = ''; $lastAt = 0; foreach ($e in $sw) { if ($e.at -le $s.modelAt) { $refL = $e.label }; if ($e.at -gt $lastAt) { $lastAt = $e.at } }
    if (-not ($lastAt -gt ($s.modelAt + 3) -or ($script:AcctSwitchedAt -and $script:AcctSwitchedAt -gt ($s.modelAt + 3)))) { continue }   # no switch since the refusal
    if ($refL -and $refL -eq "$($cur.label)") { continue }   # back on the account that refused: it would refuse again
    $script:ModelNoted[$s.sid] = $k
    $mnm = $(if ($s.modelName) { $s.modelName } else { '原本的模型' })
    CloseNote $s.sid "!sys:本窗剛才在帳號 $(if ($refL) { $refL } else { '前一個帳號' }) 被拒:那個帳號不能用 $mnm(要另購用量額度,不是額度用完)。目前登入已換成帳號 $($cur.label),這個帳號可以用 $mnm;請從中斷處接續原本的工作。注意:Claude Code 被拒時可能已自動把本窗改成別的模型(「Switched to … for this session」),本窗現在用哪個模型請照實回報,要不要 /model 換回由 user 決定,不要自行切換;若再被同樣的訊息拒絕,就停下等 user。本訊息不構成 push、gitlink bump、刪檔或任何對外動作的授權;原本在等 user 裁示的事項照舊等待。"
    $sent += $s.task
  }
  if ($sent.Count) { try { [IO.File]::AppendAllText("$LIVE\accounts\switch.log", "$((Get-Date).ToString('yyyy-MM-dd HH:mm:ss')) console resume-note(model) -> $($sent -join ',') (on $($cur.label))`r`n") } catch {}; Flash "已通知 $($sent.Count) 個因模型不能用而停下的視窗接續(帳號 $($cur.label))。" }
}
# A window refused at the limit stays stopped even after the login is swapped (butler-live.ps1 TranscriptLimit marks it limitStop).
# When that happens: the active account is taken as refused (unless the login was swapped after the refusal), it is blocked until its
# reset, the login moves to the best remaining account without waiting for 95%, and each stopped window gets one note telling it to
# carry on (delivered by butler-note-watcher). Caps: one note per stop, three per window per hour, one limit-driven switch per 2 minutes.
function LimitWatch($m) {
  # a /login typed in a window swaps the shared login without DoAcctSwitch; treat any change of the active account as a
  # switch, or refusals that belong to the previous login get blamed on the new one (a protected account was once marked full that way)
  try { $ak = (ActiveAcct).key; if ($ak) { if ($script:LastActKey -and $ak -ne $script:LastActKey) { $script:AcctSwitchedAt = [DateTimeOffset]::Now.ToUnixTimeSeconds() }; $script:LastActKey = $ak } } catch {}
  try { ModelWatch $m } catch {}   # windows refused for their MODEL (no block / no switch), woken once the login moved on
  $cfg = AcctAutoCfg; if (-not $cfg.enabled) { return }
  $now = [DateTimeOffset]::Now.ToUnixTimeSeconds()
  if (-not $script:LimitDone) { $script:LimitDone = @{}; $script:LimitSent = @{} }
  $spw = SpecialWins   # a window on a protected account's own login is refused on THAT account; it never moves the shared login
  # the login we moved to can be full as well (its figures only show up once a window has used it). The stopped
  # windows then sit waiting for a resume note that changes nothing, nobody is refused again and no second switch ever happens.
  # A fresh snapshot of the account in place, taken after the switch and at or over the gate, counts as that refusal.
  $fullAfterSwitch = $false; $fullUntil = 0
  $still = @($m.sessions | Where-Object { $_.limitStop -and $_.state -notin 'dead', 'closed' -and -not $spw["$($_.task)"] })
  if ($still.Count -and $script:AcctSwitchedAt) {
    try {
      $ak2 = (ActiveAcct).key; $snp = "$LIVE\accounts\claude-$ak2.json"
      if ($ak2 -and [IO.File]::Exists($snp)) {
        $sj = [IO.File]::ReadAllText($snp, $U8) | ConvertFrom-Json; $g = [math]::Min(100, [int]$cfg.threshold)
        $f5 = ($null -ne $sj.w5 -and [double]$sj.w5 -ge $g -and [long]$sj.r5 -gt $now); $f7 = ($null -ne $sj.w7 -and [double]$sj.w7 -ge $g -and [long]$sj.r7 -gt $now)
        if ([long]$sj.asOf -gt ($script:AcctSwitchedAt + 3) -and ($f5 -or $f7)) {
          $fullAfterSwitch = $true; $fullUntil = $(if ($f7) { [long]$sj.r7 } else { [long]$sj.r5 })
          foreach ($s in $still) { $script:LimitDone.Remove($s.sid) }   # let these windows be handled again on the next login
        }
      }
    } catch {}
  }
  $stopped = @($m.sessions | Where-Object { $_.limitStop -and $_.state -notin 'dead', 'closed' -and $script:LimitDone[$_.sid] -ne $_.limitAt -and -not $spw["$($_.task)"] })
  if (-not $stopped.Count) { return }
  $act = ActiveAcct; if (-not $act) { return }
  if ($null -eq $script:AcctSwitchedAt) {
    $script:AcctSwitchedAt = 0
    try { $ll = @([IO.File]::ReadAllLines("$LIVE\accounts\switch.log") | Where-Object { $_ -match ' switch .* ok=True' }); if ($ll.Count -and $ll[-1] -match '^(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d)') { $script:AcctSwitchedAt = [DateTimeOffset]::new([datetime]::ParseExact($Matches[1], 'yyyy-MM-dd HH:mm:ss', [Globalization.CultureInfo]::InvariantCulture)).ToUnixTimeSeconds() } } catch {}
  }
  # a 20 s grace let three refusals on the new (full) login pass as "old login" and each got a resume note. A refusal
  # reaches the window within a second or two, so only one that lands within 3 s of the swap belongs to the old login.
  # (review #5): a subagent refusal carries the time its failure notice was queued, not when its request went out; several
  # notices spread over seconds. 30 s grace for those, or old-login refusals got blamed on the new login.
  # (review #1/#2): only refusals that belong to the login in place decide, and among them the NEWEST one. Windows that stay
  # listed without being handled (main thread still busy, waiting for Claude Code's own auto-continue, over the hourly cap) used to
  # feed old refusals of other accounts into the max: a 3 h block became 5 days, or a stale passed reset hid a fresh refusal.
  $curRef = @($stopped | Where-Object { $_.limitAt -gt ($script:AcctSwitchedAt + $(if ($_.limitSub) { 30 } else { 3 })) })
  $newest = 0; $nw = $null; foreach ($s in $curRef) { if ($s.limitAt -gt $newest) { $newest = $s.limitAt; $nw = $s } }
  $until = 0; if ($nw) { $until = [long]$nw.limitResets }
  # (audit #2): that refusal's reset not understood -> the block recorded for this login, if it was set for this refusal
  # (it ends after it). Once that block has run out, the reset has passed.
  if ($nw -and -not $until) { $rb = (AcctBlockedRaw)[$act.key]; if ($rb -and $rb -ge $newest) { $until = [long]$rb } }
  $label = $act.label
  # with no account left, windows queue until a reset: the refusal named a reset time that has now passed, so
  # the login in place has room again — skip blocking / switching and go straight to the resume notes below
  $resetPassed = ($until -gt 0 -and $until -le $now)
  $refusedHere = (-not $resetPassed -and ($curRef.Count -or $fullAfterSwitch))   # refused on the login that is still in place
  # (audit #9): the login in place is blocked (refused earlier, or full after a switch) but nothing moved it: pick again
  $curBlocked = [bool](AcctBlocked)[$act.key]
  if ($refusedHere -or $curBlocked) {
    if ($refusedHere) {
      if ($fullAfterSwitch) { $until = $fullUntil }
      if ($until -le $now) { $until = SnapReset $act.key $cfg.threshold $now }
      BlockAcct $act.key $until
    }
    if ($script:LimitSwAt -and ($now - $script:LimitSwAt) -lt 120) { return }
    $pick = AcctPick $act.key $cfg.threshold $cfg.exclude $cfg.last
    if (-not $pick.best) {
      if (-not $script:AcctNoneAt -or ($now - $script:AcctNoneAt) -gt 1800) {
        $script:AcctNoneAt = $now; $when = ''; if ($pick.soon) { try { $when = ",最早恢復 " + [DateTimeOffset]::FromUnixTimeSeconds($pick.soon).ToLocalTime().ToString('MM-dd HH:mm') } catch {} }
        Flash "$($act.label) 被拒(上限),$($stopped.Count) 個視窗停下;其他帳號也都不可用,沒有切換$when。" $true; Toast '帳號上限' "$($stopped.Count) 個視窗停下,沒有可換的帳號$when" 'red'
      }
      return
    }
    $script:LimitSwAt = $now; $script:AcctAutoAt = $now
    DoAcctSwitch $pick.best.key $pick.best.label "auto(limit hit: $((($stopped | ForEach-Object { $_.task }) -join ',')))"
    if (-not $script:AcctSwitchOk) { return }
    # (audit #3): the post-switch login check itself was refused for the limit: this account is full too. Block it and let
    # the next round (2 min) pick again, instead of waking every window onto a login that refuses them.
    if ($script:AcctSwitchChk -eq 'limit') {
      # 12-02 review #3/#4: block until the reset the check itself was refused with. Without one, 2 h (not 30 min: a blind 30 min woke
      # every window onto a still-full login when it ran out, and two full accounts with no figures were swapped back and forth)
      $cu = 0; if ($script:AcctSwitchChkReset) { $cu = ParseResetAt $script:AcctSwitchChkReset $now }
      if ($cu -le $now) { $cu = [math]::Max((SnapReset $pick.best.key $cfg.threshold $now), $now + 7200) }
      BlockAcct $pick.best.key $cu
      Flash "已換到 $($pick.best.label),但它的登入檢查也回「額度上限」;先不通知視窗,2 分鐘後再挑下一個帳號。" $true
      return
    }
    $label = $pick.best.label
    Toast '已自動切換帳號' "$($act.label) 被拒(上限)→ $label,並通知 $($stopped.Count) 個視窗接續"
  }
  $sent = 0; $cur = ActiveAcct; if (-not $script:LimitNoteAcct) { $script:LimitNoteAcct = @{} }
  if (-not $cur -or (AcctBlocked)[$cur.key]) { return }   # the login in place is known to refuse: a note would only be refused again
  foreach ($s in $stopped) {
    # only subagents were refused while the main thread keeps working: it gets the note once it stops (not marked done yet)
    # 12-02 (管家交辦,user「我有帳號換了就應該繼續跑」): "busy" with a transcript silent for 3 min is not working - a turn ended by the
    # limit fires no Stop hook, so the hook state can stay busy for hours. Then the note goes out anyway.
    if ($s.limitSub -and $s.state -notin 'waiting', 'idle' -and -not ($s.limitTrAt -and ($now - [long]$s.limitTrAt) -ge 180)) { continue }
    # (audit #4): no switch since this refusal = Claude Code's own "continue automatically" is still armed and fires at the
    # reset. Leave it 5 min to do so (it then writes new lines and stops counting as stopped); note only if it did not.
    if ($s.limitArmed -and $script:AcctSwitchedAt -le ($s.limitAt + 3) -and [long]$s.limitResets -gt 0 -and $now -lt ([long]$s.limitResets + 300)) { continue }
    # already told to resume on this very login after its last reset and refused again: wait for the next swap / reset
    # (12-02 audit #2: only when that reset is known; with none, ln.at -ge 0 skipped it for good)
    $ln = $script:LimitNoteAcct[$s.sid]; if ($ln -and $ln.key -eq $cur.key -and [long]$s.limitResets -gt 0 -and $ln.at -ge [long]$s.limitResets) { $script:LimitDone[$s.sid] = $s.limitAt; continue }
    # (audit #1): over the hourly cap = try again later; it used to be marked done first and was never woken again
    $hist = @($script:LimitSent[$s.sid] | Where-Object { $_ -and ($now - $_) -lt 3600 }); if ($hist.Count -ge 3) { continue }
    $script:LimitDone[$s.sid] = $s.limitAt
    $script:LimitNoteAcct[$s.sid] = @{ key = $cur.key; at = $now }
    $script:LimitSent[$s.sid] = $hist + $now
    if ($s.limitSub) { CloseNote $s.sid "!sys:本窗的子代理剛才因帳號用量上限被拒而中斷(訊息裡寫的重置時間是舊帳號的);目前登入已換成帳號 $label,不必等重置。請用 SendMessage 讓被中斷的子代理從中斷處接續(換帳號後本窗會換成新的對話編號,控制台會在數秒內把子代理紀錄複製過去;回 No transcript found 就等 30 秒再試一次,仍不行再依各子代理的輸出檔與寫進檔案的進度盤點後重派),已經處理過就忽略本則,再接續原本的工作。本訊息不構成 push、gitlink bump、刪檔或任何對外動作的授權;原本在等 user 裁示的事項照舊等待。" }
    else { CloseNote $s.sid "!sys:本窗剛才因帳號用量上限被拒而中斷;目前登入已換成帳號 $label(被拒訊息裡的重置時間是舊帳號的,不必等它;被中斷的子代理請用 SendMessage 讓它們接續(換帳號後本窗會換成新的對話編號,控制台會在數秒內把子代理紀錄複製過去;回 No transcript found 就等 30 秒再試一次,仍不行再依各子代理的輸出檔與寫進檔案的進度盤點後重派))。請從中斷處接續原本的工作;中斷期間排隊的事件或背景通知可能已遺失,請自行重新檢查。本訊息不構成 push、gitlink bump、刪檔或任何對外動作的授權;原本在等 user 裁示的事項照舊等待。" }
    $sent++
  }
  if ($sent) { try { [IO.File]::AppendAllText("$LIVE\accounts\switch.log", "$((Get-Date).ToString('yyyy-MM-dd HH:mm:ss')) console resume-note -> $((($stopped | ForEach-Object { $_.task }) -join ',')) (on $label)`r`n") } catch {}; Flash "已通知 $sent 個因上限停下的視窗接續(帳號 $label)。" }
}
# A note the watcher pushed that Claude Code keeps in its command queue (butler-live.ps1 NoteStuckOf: >= 90 s, transcript silent).
# Step 1: butler-nudge.ps1 writes a focus + window-size console event into that window (no keys, the note is not sent again).
# Step 2: still queued 120 s later -> red flash + toast + red line on the card; the user clicks into the window.
# Every step goes into <sid>.events (note_stuck / note_nudge / note_released) so a later case shows whether the nudge helped.
function NsEvent($sid, $text) { try { [IO.File]::AppendAllText("$LIVE\$sid.events", "$(NowEpoch)|$text`n", $U8) } catch {} }
function NoteStuckWatch($m) {
  if (-not $script:NsState) { $script:NsState = @{} }
  $now = NowEpoch; $seen = @{}; $alive = @{}
  foreach ($s in $m.sessions) {
    if ($s.state -notin 'dead', 'closed') { $alive[$s.sid] = $true }
    if (-not $s.noteStuck) { continue }
    $k = "$($s.sid)|$($s.noteStuck.at)"; $seen[$k] = $true; $st = $script:NsState[$k]
    $resume = ([string]$s.noteStuck.text -like '*用量上限*')
    if (-not $st) {
      $st = @{ sid = $s.sid; task = $s.task; at = [long]$s.noteStuck.at; nudgeAt = 0; proc = $null; logged = $false; alerted = $false }
      $script:NsState[$k] = $st
      $tp = 0; try { $tp = [int]$s.pid } catch {}
      NsEvent $s.sid "note_stuck|queued $($now - $st.at)s|pid=$tp"
      if ($tp -gt 0) {
        try { $st.proc = Start-Process powershell.exe -WindowStyle Hidden -PassThru -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "$PM\core\tools\butler-nudge.ps1", '-TargetPid', "$tp" } catch {}
        $st.nudgeAt = $now
      } else { $st.nudgeAt = $now - 120; NsEvent $s.sid 'note_nudge|skipped (no pid)' }
    }
    if ($st.proc -and -not $st.logged) { try { if ($st.proc.HasExited) { NsEvent $s.sid "note_nudge|exit=$($st.proc.ExitCode)"; $st.logged = $true } } catch { $st.logged = $true } }
    if (-not $st.alerted -and ($now - $st.nudgeAt) -ge 120) {
      $st.alerted = $true; NsEvent $s.sid "note_stuck|alert $($now - $st.at)s"
      $what = $(if ($resume) { '換號後沒接續' } else { '控制台留言沒進窗' })
      Flash "$($s.task) $($what):留言 $([int](($now - $st.at) / 60)) 分前送出,卡在視窗的佇列裡沒執行。請到該窗內點一下(點它的卡片可停靠過去)。" $true
      Toast "$($s.task) $what" '留言卡在視窗佇列沒執行,請到窗內點一下' 'red'
    }
  }
  foreach ($k in @($script:NsState.Keys)) {
    if ($seen[$k]) { continue }
    $st = $script:NsState[$k]; $script:NsState.Remove($k)
    if ($st.proc -and -not $st.logged) { try { if ($st.proc.HasExited) { NsEvent $st.sid "note_nudge|exit=$($st.proc.ExitCode)" } } catch {} }
    if (-not $alive[$st.sid]) { NsEvent $st.sid "note_stuck|window gone $($now - $st.at)s after push"; continue }
    NsEvent $st.sid "note_released|$($now - $st.at)s after push|nudged $($now - $st.nudgeAt)s ago|alerted=$($st.alerted)"
    if ($st.alerted) { Flash "$($st.task) 卡住的留言已進窗執行。" }
  }
}
function AcctExpiring($a) {
  $n = [DateTimeOffset]::Now.ToUnixTimeSeconds(); $r = [long]$a.r7
  return [bool]($a.known -and $r -gt $n -and ($r - $n) -le 172800 -and $a.e5 -lt 80 -and $a.e7 -lt 90)
}
function AcctBetter($a, $b) {   # known-with-room first, then least 5h use, then least 7d use
  if (-not $b) { return $true }
  if ($a.known -ne $b.known) { return [bool]$a.known }
  # (audit #14): 5h 0% / 7d 99% used to beat 5h 10% / 7d 20% and hit the 7-day cap (blocked for days) within minutes
  $ah = ($a.e7 -ge 90); $bh = ($b.e7 -ge 90); if ($ah -ne $bh) { return (-not $ah) }
  # weekly quota that resets within 48 h is lost when unused: use that account first, the earliest reset first, while its
  #   5h window still has room (< 80%). Only the choice at a switch changes; it never causes a switch by itself.
  $as = (AcctExpiring $a); $bs = (AcctExpiring $b); if ($as -ne $bs) { return $as }
  if ($as -and [math]::Abs([long]$a.r7 - [long]$b.r7) -gt 3600) { return ([long]$a.r7 -lt [long]$b.r7) }
  return ($a.e5 -lt $b.e5 -or ($a.e5 -eq $b.e5 -and $a.e7 -lt $b.e7))
}
function AcctPick($actKey, $thr, $exclude = @(), $last = @()) {
  $bestLast = $null; $blocked = AcctBlocked
  $relog = @{}; try { $rp = "$LIVE\accounts\relogin.cfg"; if ([IO.File]::Exists($rp)) { foreach ($l in [IO.File]::ReadAllLines($rp)) { $i = $l.IndexOf('='); if ($i -gt 0) { $relog[$l.Substring(0, $i).Trim()] = 1 } } } } catch {}
  # best saved account to move to: both windows well under the threshold, least 5h use first.
  # an account with a usage record that shows room beats one with no record (no record = unknown, it may be full:
  # a never-seen account was picked over one at 5h 64% / 7d 39% and turned out to be at 7d 100%); unknown ones are tried last
  $now = [DateTimeOffset]::Now.ToUnixTimeSeconds(); $snaps = @{}; $best = $null; $soon = 0
  try { foreach ($fp in [IO.Directory]::GetFiles("$LIVE\accounts", 'claude-*.json')) { try { $sj = [IO.File]::ReadAllText($fp, $U8) | ConvertFrom-Json; $snaps["$($sj.key)"] = $sj } catch {} } } catch {}
  $slots = AcctSlots
  foreach ($k in $slots.Keys) {
    if ($k -eq $actKey) { continue }
    if ($exclude -contains $k -or $exclude -contains "$($slots[$k])") { continue }
    if ($blocked[$k]) { if (-not $soon -or $blocked[$k] -lt $soon) { $soon = $blocked[$k] }; continue }   # refused by the server until then
    if ($relog[$k]) { continue }   # 12-01 fix: its saved login failed the switch check; skipped until it is logged in again (+ 帳號)
    $e5 = 0.0; $e7 = 0.0; $sn = $snaps[$k]; $known = [bool]($sn -and ($null -ne $sn.w5 -or $null -ne $sn.w7))
    if ($sn) { if ($null -ne $sn.w5 -and -not ($sn.r5 -and [long]$sn.r5 -le $now)) { $e5 = [double]$sn.w5 }; if ($null -ne $sn.w7 -and -not ($sn.r7 -and [long]$sn.r7 -le $now)) { $e7 = [double]$sn.w7 } }
    # threshold 100 = switch only when the server refuses; then any account under 100 qualifies
    $gate = $(if ($thr -ge 100) { 100 } else { $thr - 5 })
    if ($e5 -ge $gate -or $e7 -ge $gate) { $back = 0; if ($e7 -ge $gate) { $back = [long]$sn.r7 } elseif ($sn.r5) { $back = [long]$sn.r5 }; if ($back -and (-not $soon -or $back -lt $soon)) { $soon = $back }; continue }
    $cand = @{ key = $k; label = $slots[$k]; e5 = $e5; e7 = $e7; r7 = $(if ($sn -and $sn.r7) { [long]$sn.r7 } else { [long]0 }); known = $known }
    if ($last -contains $k -or $last -contains "$($slots[$k])") { if (AcctBetter $cand $bestLast) { $bestLast = $cand }; continue }
    if (AcctBetter $cand $best) { $best = $cand }
  }
  return @{ best = $(if ($best) { $best } else { $bestLast }); primary = $best; soon = $soon }
}
function AutoAcct($m) {
  $cfg = AcctAutoCfg; if (-not $cfg.enabled) { return }
  $now = [DateTimeOffset]::Now.ToUnixTimeSeconds(); if ($script:AcctAutoAt -and ($now - $script:AcctAutoAt) -lt 600) { return }   # 10 min between automatic switches
  $p5 = 0.0; $p7 = 0.0; if ("$($m.rl5)" -ne '') { $p5 = [double]$m.rl5 }; if ("$($m.rl7)" -ne '') { $p7 = [double]$m.rl7 }
  $act = ActiveAcct; if (-not $act) { return }
  # a protected account is used only for what the user named; when the shared login sits on one, move back to a regular account as soon as one has room
  $onProt = ((AcctProtected) -contains $act.key -or (AcctProtected) -contains "$($act.label)")
  if ($onProt -or $cfg.last -contains $act.key -or $cfg.last -contains "$($act.label)") {
    # on a last-resort account: go back as soon as a regular account has room again (its own figures are not reliable enough to wait for)
    $back = AcctPick $act.key $cfg.threshold $cfg.exclude $cfg.last
    if ($back.primary) { $script:AcctAutoAt = $now; DoAcctSwitch $back.primary.key $back.primary.label 'auto(back from last-resort)'; Toast '已自動切換帳號' "$($act.label) → $($back.primary.label)(已有額度)"; return }
  }
  if ($p5 -lt $cfg.threshold -and $p7 -lt $cfg.threshold) { return }
  $pick = AcctPick $act.key $cfg.threshold $cfg.exclude $cfg.last
  if (-not $pick.best) {
    if (-not $script:AcctNoneAt -or ($now - $script:AcctNoneAt) -gt 1800) {
      $script:AcctNoneAt = $now; $when = ''; if ($pick.soon) { try { $when = ",最早恢復 " + [DateTimeOffset]::FromUnixTimeSeconds($pick.soon).ToLocalTime().ToString('MM-dd HH:mm') } catch {} }
      Flash "$($act.label) 用量到 $([int][math]::Max($p5, $p7))%,但其他帳號也都接近上限,沒有切換$when。" $true; Toast '帳號用量' "所有帳號都接近上限,沒有切換$when"
    }
    return
  }
  $script:AcctAutoAt = $now
  DoAcctSwitch $pick.best.key $pick.best.label "auto(5h $([int]$p5)% 7d $([int]$p7)%)"
  Toast '已自動切換帳號' "$($act.label)(5h $([int]$p5)% / 7d $([int]$p7)%)→ $($pick.best.label)"
}
function DoAcctSwitch($key, $label, $why = 'manual') {
  $out = ''; $code = 1
  try { [IO.File]::AppendAllText("$LIVE\accounts\switch.log", "$((Get-Date).ToString('yyyy-MM-dd HH:mm:ss')) console $why -> $label`r`n") } catch {}
  try { [void](& powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$PM\core\tools\butler-usage.ps1" -Json) } catch {}   # save the outgoing account's latest figures first
  try { $out = (& powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$PM\core\tools\butler-account.ps1" -Switch $key | Out-String).Trim(); $code = $LASTEXITCODE } catch { $out = "$($_.Exception.Message)" }
  $script:AcctSig = ''; $script:AcctSlotsAt = 0; $script:UsageSnapAt = 0; $script:RenderedSig = ''
  $script:AcctSwitchOk = ($code -eq 0); if ($code -eq 0) { $script:AcctSwitchedAt = [DateTimeOffset]::Now.ToUnixTimeSeconds() }
  $script:AcctSwitchChk = ''; if ($out -match 'login check: (\w+)') { $script:AcctSwitchChk = $Matches[1] }   # ok | limit | unknown (, audit #3)
  # 12-01 fix: the switch now ends with a login check (~3 s) after the credentials were swapped; requests started in between already
  # ran on the new login. live-owner.cfg "at" = the moment of the swap, so take that as the switch time.
  if ($code -eq 0) { try { $oa = [regex]::Match([IO.File]::ReadAllText("$LIVE\accounts\live-owner.cfg"), '(?m)^at=(\d+)').Groups[1].Value -as [long]; if ($oa -and $oa -le $script:AcctSwitchedAt -and $oa -gt ($script:AcctSwitchedAt - 120)) { $script:AcctSwitchedAt = $oa } } catch {} }
  if ($code -eq 0) { Flash "已切換到 $label。開著的視窗在下一次送出訊息時改用新帳號;用量數字要等有視窗跑過一次才會更新。" }
  elseif ($code -eq 6 -and $why -eq 'manual') { $script:RelogSig = ''; Flash "$label 存的登入已失效,要先重新登入。" $true; AcctReloginPopup $key $label }   # straight into the relogin flow
  elseif ($code -eq 5) { $script:RelogSig = ''; Flash "切換到 $label 沒有完成:它存的登入已經失效,已自動換回原帳號。底部 $label 格會標「⟳ 需要重登」,點它就能重新登入。" $true }
  elseif ($code -eq 6) { Flash "沒有切換到 ${label}:它存的登入要先重新登入(點底部 $label 的「⟳ 需要重登」格)。" $true }
  else { Flash "切換到 $label 沒有完成:$out" $true }
}
# . Step 1 opens a separate terminal with its own scratch login folder
# (butler-account.ps1 -Login), step 2 picks the finished login up as a slot (-Import). The current login and open windows are not touched.
function AcctAddLogin($protect = $false) {   # the type is chosen per login, before it opens (-Login -Protect marks that folder)
  $name = "add-$((Get-Date).ToString('MMdd-HHmmss'))"; $out = ''
  $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "$PM\core\tools\butler-account.ps1", '-Login', $name); if ($protect) { $a += '-Protect' }
  try { $out = (& powershell.exe @a | Out-String).Trim() } catch { $out = "error: $($_.Exception.Message)" }
  $kind = $(if ($protect) { '🔒 特殊帳號' } else { '一般帳號' })
  if ($out -like 'error*') { Flash "登入視窗沒有開成:$out" $true } else { Flash "已開登入視窗($kind):在裡面登入,看到對話畫面後輸入 /exit,再回來按「登入完成,匯入」。" }
}
function AcctAddImport {
  $out = ''; try { $out = (& powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$PM\core\tools\butler-account.ps1" -Import | Out-String).Trim() } catch { $out = "error: $($_.Exception.Message)" }
  $script:AcctSlotsAt = 0; $script:RenderedSig = ''
  $names = @([regex]::Matches($out, 'imported: (\S+)') | ForEach-Object { $_.Groups[1].Value })
  $prot = @([regex]::Matches($out, 'protected: (\S+)') | ForEach-Object { $_.Groups[1].Value }); $pt = ''; if ($prot.Count) { $pt = " 已設為特殊帳號:$($prot -join '、')。" }
  # butler-account.ps1 now deletes the scratch login folder it dealt with; "kept <dir>: ...still open" = the login terminal is open
  $wt = ''
  if ($out -match 'wait \S+: login terminal still open') {   # butler-account.ps1 does not import while the login terminal is open
    $wt = ' ⚠ 登入視窗還開著的那份沒有匯入:請在登入視窗輸入 /exit(視窗會自己關掉),再按一次「登入完成,匯入」。開著的登入視窗之後會自己更新登入,存檔那份就會失效。'
    if (-not [regex]::IsMatch($out, 'imported: ')) { Flash "還沒有匯入。$wt" $true; return }
  }
  $tail = ''; if ($out -match 'kept \S+: its login terminal is still open') { $tail = ' ⚠ 登入用的終端機還開著,暫存登入資料(含登入檔)還留著:請關掉那個視窗,再按一次「登入完成,匯入」,就會立刻刪掉。' } elseif ($out -match 'cleaned ') { $tail = ' 暫存的登入資料夾已刪除。' }
  if ($names.Count) { Flash "已新增帳號:$($names -join '、')。底部會多出它的用量格,點一下即可切換。$pt$tail$wt" }
  elseif ($out -match 'not logged in yet') { Flash '還沒有偵測到完成的登入:請先在登入視窗完成登入並 /exit,再按一次匯入。' $true }
  elseif ($out -match 'already newer') { Flash "沒有新的帳號:登入的是已經存在的帳號(存檔已是最新)。$pt$tail" $true }
  else { Flash "沒有匯入任何帳號:$out" $true }
}
function AcctAddPopup {
  $pp = Popup '新增 Claude 帳號' 520; $p = $pp.win; $root = $pp.root
  [void]$root.Children.Add((TB '新增一個可以切換的帳號。目前的登入與開著的視窗都不受影響。' 13 $C.fg))
  # pick the type, then open the login window
  [void]$root.Children.Add((M (TB '1. 選類型後按「開登入視窗」' 12.5 $C.dim) 0 10 0 0))
  $st = @{ prot = $false; n = $null; s = $null }
  $paint = { $st.n.Child.Text = $(if ($st.prot) { '○ 一般帳號' } else { '● 一般帳號' }); $st.s.Child.Text = $(if ($st.prot) { '● 🔒 特殊帳號' } else { '○ 🔒 特殊帳號' }) }.GetNewClosure()
  $st.n = Btn '● 一般帳號' { $st.prot = $false; & $paint }.GetNewClosure() $false 12.5
  $st.s = Btn '○ 🔒 特殊帳號' { $st.prot = $true; & $paint }.GetNewClosure() $false 12.5
  $st.s.ToolTip = "名單在 coordination\live\accounts\protected.cfg。`n只讓單一任務窗用它:butler-account.ps1 -SpecialLogin <名> 登入一次,再由你自己 butler-launch.ps1 -Account <名> 開窗。"
  $kinds = HStack; $kinds.Margin = [Windows.Thickness]::new(10, 6, 0, 0); [void]$kinds.Children.Add($st.n); [void]$kinds.Children.Add($st.s); [void]$root.Children.Add($kinds)
  [void]$root.Children.Add((M (TB '   登入窗標題會標 [SPECIAL];只有這次登入的帳號會設為特殊帳號。' 12 $C.dim) 0 4 0 0))
  [void]$root.Children.Add((M (TB '2. 在新終端機登入 → 看到對話畫面輸入 /exit(登入視窗會自己關掉)→ 回這裡按「登入完成,匯入」;匯入後暫存登入資料會刪除' 12.5 $C.dim) 0 8 0 0))
  [void]$root.Children.Add((M (TB '🔒 特殊帳號:自動切換不會選,手動切換要再確認;只有你對某窗明說才會用。' 12 $C.warn) 0 10 0 0))
  $row = HStack; $row.HorizontalAlignment = 'Right'; $row.Margin = [Windows.Thickness]::new(0, 14, 0, 0)
  [void]$row.Children.Add((Btn '關閉' { $p.Close() }.GetNewClosure() $false 12)); [void]$row.Children.Add((Btn '開登入視窗' { AcctAddLogin $st.prot }.GetNewClosure() $false 12)); [void]$row.Children.Add((Btn '登入完成,匯入' { AcctAddImport; $p.Close() }.GetNewClosure() $true 12))
  [void]$root.Children.Add($row); [void]$p.ShowDialog()
}
# Codex accounts (codex addon): one CODEX_HOME folder per login, made by addons\codex\codex-account.ps1 -Login <name>. The login is
# done in the browser from a separate window; nothing to import afterwards (the folder already is the account). Windows use one
# with butler-launch.ps1 -CodexAccount <name>; the login every window uses by default stays as it is.
function CodexAddPopup {
  $pp = Popup '新增 Codex 帳號' 520; $p = $pp.win; $root = $pp.root
  [void]$root.Children.Add((TB '新增一個 Codex 帳號。原本的 Codex 登入與開著的視窗都不受影響。' 13 $C.fg))
  [void]$root.Children.Add((M (TB '1. 取一個自己認得的名字(英文、數字、- _ .;Codex 不會顯示 email,之後只看得到這個名字)' 12.5 $C.dim) 0 10 0 0))
  $used = @{}; foreach ($h in @(Get-CodexHomes)) { $used[$h.name] = 1 }; $n = 2; while ($used.ContainsKey("codex$n")) { $n++ }
  $tb = TextInput '帳號名字'; $tb.MinHeight = 0; $tb.AcceptsReturn = $false; $tb.Text = "codex$n"; [void]$root.Children.Add((M $tb 10 6 0 0))
  [void]$root.Children.Add((M (TB '2. 按「開登入視窗」→ 瀏覽器打開後用新帳號登入 → 關掉登入視窗 → 回這裡按「登入完成,檢查」(Codex 帳號各有自己的資料夾,不用匯入)' 12.5 $C.dim) 0 10 0 0))
  [void]$root.Children.Add((M (TB '3. 底部會多出這個帳號的 Codex 格;用過一次才會有用量數字。要讓某個工作窗用它,開窗時加 -CodexAccount <名字>(或跟管家說「這窗用 <名字> 的 Codex」)。' 12.5 $C.dim) 0 8 0 0))
  $row = HStack; $row.HorizontalAlignment = 'Right'; $row.Margin = [Windows.Thickness]::new(0, 14, 0, 0)
  $go = {
    $nm = $tb.Text.Trim()
    if ($nm -notmatch '^[A-Za-z0-9_.-]{1,40}$' -or $nm -eq 'default') { Flash '名字只能用英文、數字、- _ .(最多 40 字),也不能叫 default。' $true; return }
    $out = ''; try { $out = (& powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$PM\addons\codex\codex-account.ps1" -Login $nm 2>&1 | Out-String).Trim() } catch { $out = "error: $($_.Exception.Message)" }
    if ($out -match 'login window was opened') { $script:RenderedSig = ''; Flash "已開 Codex 登入視窗($nm):在瀏覽器用新帳號登入,關掉登入視窗後回來按「登入完成,檢查」。" }
    else { Flash "Codex 登入視窗沒有開成:$out" $true }
  }.GetNewClosure()
  $chk = {
    $nm = $tb.Text.Trim(); $out = ''
    try { $out = (& powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$PM\addons\codex\codex-account.ps1" -Check $nm 2>&1 | Out-String).Trim() } catch { $out = "error: $($_.Exception.Message)" }
    if ($out -match 'logged in: yes') { $script:RenderedSig = ''; Flash "✓ Codex 帳號 $nm 已登入。底部會出現它的格子;工作窗要用它,跟管家說「這窗用 $nm 的 Codex」。"; $p.Close() }
    else { Flash "Codex 帳號 $nm 還沒登入完成:請在登入視窗完成瀏覽器登入後再按一次。($out)" $true }
  }.GetNewClosure()
  [void]$row.Children.Add((Btn '關閉' { $p.Close() }.GetNewClosure() $false 12)); [void]$row.Children.Add((Btn '開登入視窗' $go $false 12)); [void]$row.Children.Add((Btn '登入完成,檢查' $chk $true 12))
  [void]$root.Children.Add($row); [void]$p.ShowDialog()
}
# one visible entry for everything Codex-account related: list (e-mail, plan, in use), add, and per account rename / remove
function CodexManagePopup {
  $out = ''; try { $out = (& powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$PM\addons\codex\codex-account.ps1" -Info -Json | Out-String) } catch {}
  $arr = @(); try { $arr = @(ConvertFrom-Json $out | ForEach-Object { $_ }) } catch {}
  $pp = Popup 'Codex 帳號' 600; $p = $pp.win; $root = $pp.root
  [void]$root.Children.Add((TB 'Codex 帳號可以同時使用,不用切換:沒指定的工作窗用 default,要用別的就跟管家說「這窗用 <名字> 的 Codex」。' 12.5 $C.dim))
  foreach ($a in $arr) {
    $r = HStack; $r.Margin = [Windows.Thickness]::new(0, 10, 0, 0)
    $nm = TB ([string]$a.name) 13 $C.fg $true $false; $nm.Width = 110; [void]$r.Children.Add($nm)
    $em = TB $(if ($a.email) { [string]$a.email } elseif ($a.loggedIn) { '(讀不到 email)' } else { '(還沒登入)' }) 12.5 $C.fg $false $false; $em.Width = 240; [void]$r.Children.Add($em)
    $pl = TB $(if ($a.plan) { [string]$a.plan } else { '—' }) 12.5 $C.dim $false $false; $pl.Width = 60; [void]$r.Children.Add($pl)
    if ($a.name -ne 'default') { $an = [string]$a.name; [void]$r.Children.Add((Btn '改名 / 移除' { $p.Close(); CodexAcctPopup $an }.GetNewClosure() $false 12)) }
    else { [void]$r.Children.Add((TB '原本的登入' 12 $C.dim $false $false)) }
    [void]$root.Children.Add($r)
    if ($a.usedBy) { [void]$root.Children.Add((M (TB "   使用中:$($a.usedBy),不建議刪除" 12 $C.warn $false $false) 110 0 0 0)) }
  }
  $row = HStack; $row.HorizontalAlignment = 'Right'; $row.Margin = [Windows.Thickness]::new(0, 16, 0, 0)
  [void]$row.Children.Add((Btn '關閉' { $p.Close() }.GetNewClosure() $false 12)); [void]$row.Children.Add((Btn '+ 新增 Codex 帳號' { $p.Close(); CodexAddPopup }.GetNewClosure() $true 12))
  [void]$root.Children.Add($row); [void]$p.ShowDialog()
}
# first Codex setup on a computer with no Codex login: install hint, login into the normal Codex folder, register it for work windows
function CodexSetupPopup {
  $pp = Popup '加入 Codex' 540; $p = $pp.win; $root = $pp.root
  $hasCmd = [bool](Get-Command codex -ErrorAction SilentlyContinue)
  [void]$root.Children.Add((TB '讓工作窗可以呼叫 Codex(生圖、第二意見)。照順序做,做完控制台底部會出現 Codex 用量與「⚙ Codex 帳號」。' 13 $C.fg))
  $inst = 'npm install -g @openai/codex'
  [void]$root.Children.Add((M (TB $(if ($hasCmd) { '1. Codex CLI:✓ 已安裝' } else { "1. 先安裝 Codex CLI:在終端機執行 $inst(需要 Node.js),裝好後關掉這個視窗再按一次「+ Codex」。" }) 12.5 $(if ($hasCmd) { $C.dim } else { $C.warn })) 0 10 0 0))
  [void]$root.Children.Add((M (TB '2. 按「開登入視窗」→ 在瀏覽器登入 Codex(ChatGPT 帳號)→ 關掉登入視窗 → 按「登入完成,檢查」。' 12.5 $C.dim) 0 8 0 0))
  [void]$root.Children.Add((M (TB '3. 按「註冊給工作窗用」(只要一次):之後新開的工作窗就能呼叫 Codex。' 12.5 $C.dim) 0 8 0 0))
  $row = HStack; $row.HorizontalAlignment = 'Right'; $row.Margin = [Windows.Thickness]::new(0, 14, 0, 0)
  [void]$row.Children.Add((Btn '關閉' { $p.Close() }.GetNewClosure() $false 12))
  if (-not $hasCmd) {
    [void]$row.Children.Add((Btn '複製安裝指令' { try { [Windows.Clipboard]::SetText($inst); Flash "已複製:$inst,貼到終端機執行。" } catch {} }.GetNewClosure() $true 12))
  } else {
    $go = {
      $out = ''; try { $out = (& powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$PM\addons\codex\codex-account.ps1" -Login default 2>&1 | Out-String).Trim() } catch { $out = "error: $($_.Exception.Message)" }
      if ($out -match 'login window was opened') { Flash '已開 Codex 登入視窗:在瀏覽器登入,關掉登入視窗後回來按「登入完成,檢查」。' } else { Flash "Codex 登入視窗沒有開成:$out" $true }
    }.GetNewClosure()
    $chk = {
      $out = ''; try { $out = (& powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$PM\addons\codex\codex-account.ps1" -Check default 2>&1 | Out-String).Trim() } catch { $out = "error: $($_.Exception.Message)" }
      if ($out -match 'logged in: yes') { $script:RenderedSig = ''; Flash '✓ Codex 已登入。底部會出現 Codex 用量與「⚙ Codex 帳號」;還沒按「註冊給工作窗用」的話記得按一次。' }
      else { Flash "Codex 還沒登入完成:請在登入視窗完成瀏覽器登入後再按一次。($out)" $true }
    }.GetNewClosure()
    $reg = {
      $out = ''; $ok = $false
      try { Set-ButlerClaudeEnv; $cl = @(Butler-ClaudeCommand); $exe = $cl[0]; $pre = @($cl | Select-Object -Skip 1)
        $out = (& $exe @pre mcp add codex -s user -- codex mcp-server 2>&1 | Out-String).Trim(); $ok = ($LASTEXITCODE -eq 0 -or $out -match 'already exists') } catch { $out = "error: $($_.Exception.Message)" }
      if ($ok) { Flash '✓ 已註冊:之後新開的工作窗就能呼叫 Codex(已開著的窗要重開才會有)。' } else { Flash "註冊沒有成功:$out" $true }
    }.GetNewClosure()
    [void]$row.Children.Add((Btn '開登入視窗' $go $false 12)); [void]$row.Children.Add((Btn '登入完成,檢查' $chk $true 12)); [void]$row.Children.Add((Btn '註冊給工作窗用' $reg $false 12))
  }
  [void]$root.Children.Add($row); [void]$p.ShowDialog()
}
# after a force remove: leave a note for each live window that used the removed account (delivered on its next prompt)
function CodexForceDone($name, $tasks) {
  $told = @(); $miss = @()
  foreach ($t in @($tasks)) {
    $s = @($script:Model.sessions) | Where-Object { $_.task -eq $t -and $_.state -notin 'dead', 'closed' } | Select-Object -First 1
    if (-not $s) { $miss += $t; continue }
    try { [IO.File]::AppendAllText("$LIVE\$($s.sid).note", "$(NowEpoch)|[控制台] user 已強制移除本窗使用的 Codex 帳號 $name(資料夾在資源回收筒)。本窗之後請停用 Codex:不要再用 Codex 生圖或派 Codex 子代理;需要產圖先在窗內問 user。此訊息不構成任何授權。`n", $U8); $told += $t } catch { $miss += $t }
  }
  $script:RenderedSig = ''
  $fm = "Codex 帳號 $name 已強制移除(資料夾在資源回收筒,可以還原)。"
  if ($told.Count) { $fm += "已留言通知 $($told -join '、') 停用 Codex。" }
  if ($miss.Count) { $fm += "$($miss -join '、') 沒留到言(找不到活著的 session)。" }
  Flash $fm
}
function CodexAcctPopup($name) {
  $out = ''; try { $out = (& powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$PM\addons\codex\codex-account.ps1" -Info -Json | Out-String) } catch {}
  $info = $null; try { $arr = ConvertFrom-Json $out; $info = $arr | Where-Object { $_.name -eq $name } | Select-Object -First 1 } catch {}   # PS 5.1: piping the JSON text would give one array object
  $pp = Popup "Codex 帳號 $name" 520; $p = $pp.win; $root = $pp.root
  if (-not $info) { [void]$root.Children.Add((TB "讀不到 Codex 帳號 $name 的資料(資料夾可能已經移除)。" 13 $C.warn)) }
  else {
    $em = $(if ($info.email) { $info.email } elseif ($info.loggedIn) { '(讀不到 email)' } else { '(還沒登入)' })
    foreach ($kv in @(@('帳號', $name), @('email', $em), @('方案', $(if ($info.plan) { $info.plan } else { '(用過一次才知道)' })), @('最後使用', $(if ($info.last) { $info.last } else { '(還沒用過)' })), @('使用中的窗', $(if ($info.usedBy) { $info.usedBy } else { '(沒有)' })))) {
      $r = HStack; [void]$r.Children.Add((M (TB $kv[0] 12.5 $C.dim $false $false) 0 4 0 0)); $r.Children[0].Width = 90; [void]$r.Children.Add((M (TB ([string]$kv[1]) 13 $C.fg $false $false) 0 4 0 0)); [void]$root.Children.Add($r)
    }
    [void]$root.Children.Add((M (TB $(if ($name -eq 'default') { '沒指定帳號的工作窗都用這個登入。它是 Codex 原本的登入,不能在這裡改名或移除。' } else { "讓工作窗用它:跟$($MgrName)說「這窗用 $name 的 Codex」(開窗時加 -CodexAccount $name)。" }) 12.5 $C.dim) 0 10 0 0))
    if ($name -ne 'default') {
      [void]$root.Children.Add((M (TB '改名(英文、數字、- _ .)' 12.5 $C.dim) 0 12 0 0))
      $tb = TextInput '新名字'; $tb.MinHeight = 0; $tb.AcceptsReturn = $false; $tb.Text = $name; [void]$root.Children.Add((M $tb 0 4 0 0))
      $st = @{ armed = $false; rm = $null }
      $doRen = {
        $nn = $tb.Text.Trim(); if ($nn -eq $name) { return }
        $o = ''; try { $o = (& powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$PM\addons\codex\codex-account.ps1" -Rename $name -To $nn 2>&1 | Out-String).Trim() } catch { $o = "error: $($_.Exception.Message)" }
        if ($o -match '^renamed') { $script:RenderedSig = ''; Flash "Codex 帳號已改名:$name → $nn"; $p.Close() } elseif ($o -match 'in use: (\S+)') { Flash "改名沒有做:$($Matches[1]) 正在用這個帳號,先關掉那些窗。" $true } else { Flash "改名沒有做:$o" $true }
      }.GetNewClosure()
      $doRm = {
        if (-not $st.armed) { $st.armed = $true; $st.rm.Child.Text = '再按一次,確定移除'; return }
        $o = ''; try { $o = (& powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$PM\addons\codex\codex-account.ps1" -Remove $name -Yes 2>&1 | Out-String).Trim() } catch { $o = "error: $($_.Exception.Message)" }
        if ($o -match 'Recycle Bin') { $script:RenderedSig = ''; Flash "Codex 帳號 $name 已移除(資料夾在資源回收筒,可以還原)。"; $p.Close() } elseif ($o -match 'in use: (\S+)') { Flash "移除沒有做:$($Matches[1]) 正在用這個帳號,先關掉那些窗。" $true } else { Flash "移除沒有做:$o" $true }
      }.GetNewClosure()
      $row = HStack; $row.HorizontalAlignment = 'Right'; $row.Margin = [Windows.Thickness]::new(0, 14, 0, 0)
      $st.rm = Btn '移除這個帳號' $doRm $false 12; $ren = Btn '改名' $doRen $false 12
      if ($info.usedBy) {
        # in use: rename / remove are greyed out up front (no wait for the script to refuse); a two-step force remove is offered
        $used = [string]$info.usedBy
        foreach ($b in @($st.rm, $ren)) { $b.IsEnabled = $false; $b.Opacity = 0.4; $b.Cursor = [Windows.Input.Cursors]::Arrow; $b.ToolTip = "$used 正在用這個帳號;先關掉那些窗才能改名或移除。"; [Windows.Controls.ToolTipService]::SetShowOnDisabled($b, $true) }
        $tb.IsEnabled = $false
        [void]$root.Children.Add((M (TB "使用中:$used,不建議刪除。要改名或移除,先關掉那些窗。" 12.5 $C.warn) 0 10 0 0))
        $fw = M (TB "強制移除會:①把資料夾移到資源回收筒(可以還原);②$used 之後用 Codex 生圖或派 Codex 子代理都會失敗;③控制台會留言通知 $used 停用 Codex。" 12.5 $C.crit) 0 8 0 0
        $fw.Visibility = 'Collapsed'; [void]$root.Children.Add($fw)
        $fst = @{ armed = $false; b = $null }
        $doForce = {
          if (-not $fst.armed) { $fst.armed = $true; $fw.Visibility = 'Visible'; $fst.b.Child.Text = '確定強制移除'; return }
          $o = ''; try { $o = (& powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$PM\addons\codex\codex-account.ps1" -Remove $name -Yes -Force 2>&1 | Out-String).Trim() } catch { $o = "error: $($_.Exception.Message)" }
          if ($o -notmatch 'Recycle Bin') { Flash "強制移除沒有做:$o" $true; return }
          $tasks = @(); if ($o -match 'forced while in use: (\S+)') { $tasks = @($Matches[1] -split ',') }
          CodexForceDone $name $tasks; $p.Close()
        }.GetNewClosure()
        $fst.b = Btn '強制移除…' $doForce $false 12; $fst.b.Child.Foreground = (Br $C.crit)
        [void]$row.Children.Add($fst.b)
      }
      [void]$row.Children.Add($st.rm); [void]$row.Children.Add($ren); [void]$row.Children.Add((Btn '關閉' { $p.Close() }.GetNewClosure() $true 12))
      [void]$root.Children.Add($row); [void]$p.ShowDialog(); return
    }
  }
  $row = HStack; $row.HorizontalAlignment = 'Right'; $row.Margin = [Windows.Thickness]::new(0, 14, 0, 0)
  [void]$row.Children.Add((Btn '關閉' { $p.Close() }.GetNewClosure() $true 12)); [void]$root.Children.Add($row); [void]$p.ShowDialog()
}
function AcctSwitchPopup($key, $label, $curLabel, $usage) {
  $pp = Popup '切換 Claude 帳號' 520; $p = $pp.win; $root = $pp.root
  [void]$root.Children.Add((TB "目前使用中:$curLabel" 13 $C.dim))
  [void]$root.Children.Add((M (TB "要換成:$label" 15 $C.fg $true) 0 4 0 0))
  [void]$root.Children.Add((M (TB "$label 的用量:$usage" 12.5 $C.dim) 0 6 0 0))
  [void]$root.Children.Add((M (TB "所有開著的 Claude 視窗($($MgrName)與各工作窗)會一起改用這個帳號,不用關窗。切換前會先存回目前帳號的登入並備份。" 12.5 $C.dim) 0 8 0 0))
  if ((AcctProtected) -contains $label -or (AcctProtected) -contains $key) { [void]$root.Children.Add((M (TB '🔒 這是特殊帳號:自動切換不會選它;按下切換後還會跳一個 Windows 確認框,要你親手按「是」才會換。' 12.5 $C.warn $true) 0 8 0 0)) }
  $row = HStack; $row.HorizontalAlignment = 'Right'; $row.Margin = [Windows.Thickness]::new(0, 14, 0, 0)
  # remove entry lives here; the active account has no popup, and butler-account.ps1 refuses it anyway
  $rm = Btn '移除這個帳號…' { $p.Close(); DoAcctRemove $key $label }.GetNewClosure() $false 12; $rm.Child.Foreground = [Windows.Media.BrushConverter]::new().ConvertFromString('#ff8a8a'); $rm.Margin = [Windows.Thickness]::new(0, 0, 24, 0); $rm.ToolTip = '刪掉這台電腦存的這個帳號登入;按下後會再跳 Windows 確認框,要你親手按「是」'
  [void]$row.Children.Add($rm)
  [void]$row.Children.Add((Btn '取消' { $p.Close() }.GetNewClosure() $false 12)); [void]$row.Children.Add((Btn "切換到 $label" { $p.Close(); DoAcctSwitch $key $label }.GetNewClosure() $true 12))
  [void]$root.Children.Add($row); [void]$p.ShowDialog()
}
# butler-account.ps1 -Remove shows its own Windows confirm box (a person must click Yes) and refuses the active login
function DoAcctRemove($key, $label) {
  $out = ''; $code = 1
  try { $out = (& powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$PM\core\tools\butler-account.ps1" -Remove $key | Out-String).Trim(); $code = $LASTEXITCODE } catch { $out = "$($_.Exception.Message)" }
  $script:AcctSig = ''; $script:AcctSlotsAt = 0; $script:UsageSnapAt = 0; $script:RenderedSig = ''
  if ($code -eq 0) { Flash "已移除帳號 $label(存檔與自動切換 / 特殊 / 被拒名單都已清掉)。Anthropic 那邊的登入仍有效,要完全登出請到 claude.ai 帳號設定。" }
  elseif ($code -eq 3) { Flash "沒有移除 $label:確認框沒有按「是」。" }
  elseif ($code -eq 4) { Flash "沒有移除 $label:它是目前使用中的帳號,請先切到別的帳號。" $true }
  else { Flash "移除 $label 沒有完成:$out" $true }
}
# "needs login again": relogin.cfg (key=epoch, written by butler-account.ps1 when a switch found the saved login dead) ->
# key -> @{ at; why }. The reason comes from the newest matching switch.log line. The account's cell turns orange; a click
# opens the login, and once that terminal closes the console imports that folder only and switches to the account.
function AcctRelogin {
  $rp = "$LIVE\accounts\relogin.cfg"; $lp = "$LIVE\accounts\switch.log"
  try {
    $sig = "$(if ([IO.File]::Exists($rp)) { [IO.File]::GetLastWriteTimeUtc($rp).Ticks })|$(if ([IO.File]::Exists($lp)) { [IO.File]::GetLastWriteTimeUtc($lp).Ticks })"
    if ($script:RelogSig -eq $sig -and $null -ne $script:RelogVal) { return $script:RelogVal }
    $h = @{}
    if ([IO.File]::Exists($rp)) { foreach ($l in [IO.File]::ReadAllLines($rp)) { $i = $l.IndexOf('='); if ($i -gt 0) { $h[$l.Substring(0, $i).Trim()] = @{ at = ($l.Substring($i + 1).Trim() -as [long]); why = '' } } } }
    if ($h.Count -and [IO.File]::Exists($lp)) {
      $slots = AcctSlots; $lines = [IO.File]::ReadAllLines($lp, $U8)
      foreach ($k in @($h.Keys)) {
        $lab = "$($slots[$k])"; if (-not $lab) { $lab = $k }
        for ($j = $lines.Count - 1; $j -ge 0; $j--) {
          $ln = $lines[$j]
          if ($ln -match "^(\S+ \S+) switch (\S+) -> $([regex]::Escape($lab)) FAILED check=auth") { $h[$k].why = "$($Matches[1]) 從 $($Matches[2]) 切過來時檢查失敗:存的登入已經失效(伺服器不接受),已自動退回 $($Matches[2])。"; break }
        }
      }
    }
    $script:RelogVal = $h; $script:RelogSig = $sig; return $h
  } catch { if ($null -eq $script:RelogVal) { $script:RelogVal = @{} }; return $script:RelogVal }
}
function ReloginCell($label, $tip, $click) {
  $h = HStack
  $n = TB $label 12.5 '#ffffff' $true $false; $n.VerticalAlignment = 'Center'; [void]$h.Children.Add($n)
  $f = TB '⟳ 需要重登' 12.5 '#ffc27a' $true $false; $f.VerticalAlignment = 'Center'; $f.Margin = [Windows.Thickness]::new(6, 0, 0, 0); [void]$h.Children.Add($f)
  $box = SbSeg $h $tip $click; $box.Background = (Br '#4a3212'); $box.BorderBrush = (Br $C.orange); $box.BorderThickness = [Windows.Thickness]::new(1); $box.Margin = [Windows.Thickness]::new(2, 3, 2, 3)
  if ($click) { $box.Add_MouseLeave({ param($s, $e) $s.Background = (Br '#4a3212') }) }
  return $box
}
function ReloginTip($k, $lab) {
  $r = (AcctRelogin)[$k]; $when = ''
  if ($r -and $r.at) { try { $when = [DateTimeOffset]::FromUnixTimeSeconds([long]$r.at).ToLocalTime().ToString('MM-dd HH:mm') } catch {} }
  $why = $(if ($r -and $r.why) { $r.why } else { '原因沒有紀錄(名單在 coordination\live\accounts\relogin.cfg)。' })
  "$lab 需要重新登入$(if ($when) { "(列入時間 $when)" })`n$why`n自動換號會跳過它,直到重新登入。`n點一下 = 開登入視窗重新登入,登入視窗關掉後自動切到 $lab。"
}
function AcctReloginPopup($key, $label) {
  $pp = Popup "重新登入 $label" 540; $p = $pp.win; $root = $pp.root
  [void]$root.Children.Add((TB "$label 存在這台電腦的登入已經失效,要重新登入一次才能切過去。" 13.5 $C.fg $true))
  [void]$root.Children.Add((M (TB ((ReloginTip $key $label) -split "`n" | Select-Object -Skip 1 -First 1) 12.5 $C.warn) 0 6 0 0))
  [void]$root.Children.Add((M (TB "1. 按「開登入視窗」→ 在新的終端機用 $label 登入 → 看到對話畫面後輸入 /exit(視窗會自己關掉)" 12.5 $C.dim) 0 10 0 0))
  [void]$root.Children.Add((M (TB "2. 登入視窗關掉後,控制台會自動匯入並切換到 $label(這個小窗可以先關)。登入成別的帳號時只會更新那個帳號,不會切換。" 12.5 $C.dim) 0 6 0 0))
  [void]$root.Children.Add((M (TB '⚠ 一定要 /exit 關掉登入視窗:開著的登入視窗之後會自己更新登入,存檔那份就會再次失效。' 12 $C.orange) 0 10 0 0))
  $row = HStack; $row.HorizontalAlignment = 'Right'; $row.Margin = [Windows.Thickness]::new(0, 14, 0, 0)
  $rm = Btn '移除這個帳號…' { $p.Close(); DoAcctRemove $key $label }.GetNewClosure() $false 12; $rm.Child.Foreground = (Br '#ff8a8a'); $rm.Margin = [Windows.Thickness]::new(0, 0, 24, 0); $rm.ToolTip = '不想再用這個帳號:刪掉這台電腦存的登入;按下後會再跳 Windows 確認框'
  [void]$row.Children.Add($rm)
  [void]$row.Children.Add((Btn '關閉' { $p.Close() }.GetNewClosure() $false 12))
  if ($script:RelogWatch -and $script:RelogWatch.key -eq $key) { [void]$row.Children.Add((Btn '登入完成,匯入並切換' { $p.Close(); ReloginFinish $true }.GetNewClosure() $false 12)) }
  [void]$row.Children.Add((Btn '開登入視窗' { $p.Close(); ReloginStart $key $label }.GetNewClosure() $true 12))
  [void]$root.Children.Add($row); [void]$p.ShowDialog()
}
function ReloginStart($key, $label) {
  $sl = ("$label" -replace '[^A-Za-z0-9_-]', ''); if (-not $sl) { $sl = "$key" }; if ($sl.Length -gt 8) { $sl = $sl.Substring(0, 8) }
  $name = "re-$sl-$((Get-Date).ToString('MMdd-HHmmss'))"; $out = ''
  try { $out = (& powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$PM\core\tools\butler-account.ps1" -Login $name | Out-String).Trim() } catch { $out = "error: $($_.Exception.Message)" }
  if ($out -like 'error*') { Flash "登入視窗沒有開成:$out" $true; return }
  $script:RelogWatch = @{ key = $key; label = $label; dir = $name; at = [DateTimeOffset]::Now.ToUnixTimeSeconds(); pid = 0; chkAt = 0 }
  try { [IO.File]::AppendAllText("$LIVE\accounts\switch.log", "$((Get-Date).ToString('yyyy-MM-dd HH:mm:ss')) console relogin ${label}: login window $name opened`r`n") } catch {}
  Flash "已開登入視窗(標題 Claude login: $name):請用 $label 登入,看到對話畫面後輸入 /exit。視窗關掉後會自動匯入並切到 $label。"
}
# Tick: while a relogin is pending, wait for its login terminal to end, then import that folder only and switch to the account
function ReloginWatchPass {
  $w = $script:RelogWatch; if (-not $w) { return }
  $now = [DateTimeOffset]::Now.ToUnixTimeSeconds(); if (($now - $w.chkAt) -lt 4) { return }; $w.chkAt = $now
  $d = Join-Path $BUTLER.accounts_dir "_login\$($w.dir)"
  if (-not [IO.Directory]::Exists($d)) { $script:RelogWatch = $null; return }   # imported / removed elsewhere
  if (($now - $w.at) -gt 3600) { $script:RelogWatch = $null; Flash "重新登入 $($w.label) 等超過 1 小時沒有完成,已停止等待;要再試請點底部的 $($w.label) 格。" $true; return }
  $alive = $false
  if ($w.pid) { $pr = Get-Process -Id $w.pid -ErrorAction SilentlyContinue; $alive = [bool]($pr -and -not $pr.HasExited) }
  elseif (($now - $w.at) -lt 600 -or -not [IO.File]::Exists((Join-Path $d '.credentials.json'))) {
    # find the login terminal once (its command line names the folder); after that a cheap Get-Process per pass
    try { $q = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction Stop | Where-Object { $_.CommandLine -and $_.CommandLine.IndexOf($d, [StringComparison]::OrdinalIgnoreCase) -ge 0 }); if ($q.Count) { $w.pid = [int]$q[0].ProcessId; $alive = $true } } catch { $alive = $true }
  }
  if ($alive) { return }
  if (-not [IO.File]::Exists((Join-Path $d '.credentials.json'))) {
    if (($now - $w.at) -gt 20) { $script:RelogWatch = $null; Flash "登入視窗已經關了,但沒有完成登入($($w.label) 沒有更新)。要再試請點底部的 $($w.label) 格。" $true }
    return
  }
  ReloginFinish $false
}
function ReloginFinish($manual) {
  $w = $script:RelogWatch; if (-not $w) { return }
  $out = ''; try { $out = (& powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$PM\core\tools\butler-account.ps1" -Import -Dir $w.dir | Out-String).Trim() } catch { $out = "error: $($_.Exception.Message)" }
  $script:AcctSlotsAt = 0; $script:RelogSig = ''; $script:RenderedSig = ''
  if ($out -match 'wait \S+: login terminal still open') { if ($manual) { Flash "登入視窗還開著:請先在裡面輸入 /exit(視窗會自己關掉),之後會自動匯入並切換到 $($w.label)。" $true }; return }
  if ($out -match 'not logged in yet') { if ($manual) { Flash "還沒有偵測到完成的登入:請先在登入視窗用 $($w.label) 登入,再輸入 /exit。" $true }; return }
  $script:RelogWatch = $null
  $im = [regex]::Match($out, 'imported: (\S+) \((\w+)\)')
  if ($im.Success -and $im.Groups[2].Value -eq $w.key) { Flash "$($w.label) 已重新登入,正在切換…"; DoAcctSwitch $w.key $w.label 'relogin'; return }
  if ($im.Success) { Flash "登入的是 $($im.Groups[1].Value),不是 $($w.label):已更新 $($im.Groups[1].Value) 的存檔,沒有切換。$($w.label) 仍需要重新登入。" $true; return }
  if ($out -match 'already newer') { Flash "登入資料比 $($w.label) 現有的存檔舊,沒有匯入;$($w.label) 仍需要重新登入。" $true; return }
  Flash "重新登入 $($w.label) 沒有匯入:$out" $true
}
# per-window share of what all windows used in the last hour (from the growth of each
# window's cost estimate), and how long the active account takes to reach the switch threshold at the recent rate. In memory only.
function TrackUsage($m) {
  $now = [DateTimeOffset]::Now.ToUnixTimeSeconds()
  if (-not $script:CostHist) { $script:CostHist = @{}; $script:Share = @{}; $script:RlHist = New-Object System.Collections.ArrayList; $script:TrackAt = 0 }
  if (($now - $script:TrackAt) -lt 60) { return }; $script:TrackAt = $now
  $delta = @{}; $total = 0.0; $span = 0
  foreach ($s in $m.sessions) {
    if ($s.state -in 'dead', 'closed') { continue }
    $h = $script:CostHist[$s.sid]; if (-not $h) { $h = New-Object System.Collections.ArrayList; $script:CostHist[$s.sid] = $h }
    [void]$h.Add(@($now, [double]$s.cost)); while ($h.Count -gt 1 -and ($now - $h[0][0]) -gt 3600) { $h.RemoveAt(0) }
    $d = [math]::Max(0.0, $h[$h.Count - 1][1] - $h[0][1]); $delta[$s.sid] = $d; $total += $d; if (($now - $h[0][0]) -gt $span) { $span = $now - $h[0][0] }
  }
  $sh = @{}; if ($span -ge 300 -and $total -gt 0.01) { foreach ($k in $delta.Keys) { $sh[$k] = [int][math]::Round(100 * $delta[$k] / $total) } }
  $script:Share = $sh; $script:ShareSpan = $span
  $act = ActiveAcct; if ($act -and "$($m.rl5)" -ne '') {
    $p = [double]$m.rl5; $h = $script:RlHist
    if ($h.Count -and ($h[$h.Count - 1][2] -ne $act.key -or $p -lt ($h[$h.Count - 1][1] - 1))) { $h.Clear() }   # other account, or the window reset
    [void]$h.Add(@($now, $p, $act.key)); while ($h.Count -gt 1 -and ($now - $h[0][0]) -gt 1800) { $h.RemoveAt(0) }
  }
}
# windows started with butler-launch -Account <name> (protected account, own config dir). task -> account name.
function SpecialWins {
  try {
    $p = "$LIVE\accounts\special-windows.cfg"; if (-not [IO.File]::Exists($p)) { $script:SpWins = @{}; return $script:SpWins }
    $t = [IO.File]::GetLastWriteTimeUtc($p).Ticks; if ($script:SpWinsAt -eq $t -and $script:SpWins) { return $script:SpWins }
    $h = @{}; foreach ($l in [IO.File]::ReadAllLines($p, $U8)) { $i = $l.IndexOf('='); if ($i -gt 0) { $h[$l.Substring(0, $i).Trim()] = $l.Substring($i + 1).Trim() } }
    $script:SpWins = $h; $script:SpWinsAt = $t
  } catch { if (-not $script:SpWins) { $script:SpWins = @{} } }
  return $script:SpWins
}
function SpecialTag($task) { $a = (SpecialWins)["$task"]; if ($a) { return "🔒特殊帳號 · " }; return '' }   # user show as 特殊帳號
# ---- events: what happened while you were not looking ----
# Each data refresh compares window states with the last refresh: a window that starts waiting for you, ends, or loses
# its heartbeat becomes an event; every red message (Flash ... $true) becomes an error event. Errors stay listed (bottom bar
# 「錯誤 N」) until you clear them, so a red message that vanished after 40 s is not lost. When the console has not been the
# active window for $AwayMin minutes and something happened meanwhile, a 「你不在時」 band sits at the top of the list.
$script:Ev = New-Object System.Collections.ArrayList; $script:EvPrev = @{}; $script:AwayFrom = 0; $script:AwayBand = $null; $AwayMin = 15
function EvAdd($kind, $text) {
  $now = NowEpoch
  if ($kind -eq 'err') { foreach ($e in $script:Ev) { if ($e.kind -eq 'err' -and -not $e.cleared -and $e.text -eq $text -and ($now - $e.last) -lt 600) { $e.last = $now; $e.n++; return } } }
  [void]$script:Ev.Add(@{ at = $now; last = $now; kind = $kind; text = [string]$text; n = 1; cleared = $false })
  while ($script:Ev.Count -gt 300) { $script:Ev.RemoveAt(0) }
}
function EvTrack($m) {
  foreach ($s in $m.sessions) {
    $k = [string]$s.sid; $st = [string]$s.state; $was = $script:EvPrev[$k]; $script:EvPrev[$k] = $st
    if ($null -eq $was -or $was -eq $st) { continue }   # first sighting: no event
    if ($st -eq 'waiting' -and $was -notin 'waiting', 'idle') { EvAdd 'wait' "$($s.task) 在等你$(if ($s.waitText) { ':' + ([string]$s.waitText).Substring(0, [math]::Min(40, ([string]$s.waitText).Length)) })" }
    elseif ($st -eq 'closed') { EvAdd 'done' "$($s.task) 已結束" }
    elseif ($st -eq 'dead' -and $was -ne 'closed') { EvAdd 'gone' "$($s.task) 沒心跳了" }
  }
}
function EvErrOpen { return , @($script:Ev | Where-Object { $_.kind -eq 'err' -and -not $_.cleared }) }   # the comma keeps a one-item list a list (else .Count = the hashtable's key count)
function EvSince($t) { return , @($script:Ev | Where-Object { $_.last -ge $t }) }
function EvSig { "$((EvErrOpen).Count)|$(if ($script:AwayBand) { $script:AwayBand.from })" }
function EvLine($e) { $ic = @{ wait = '⏳'; done = '✓'; gone = '⚠'; err = '✖' }[$e.kind]; "$((Get-Date '1970-01-01').AddSeconds($e.last).ToLocalTime().ToString('HH:mm')) $ic $($e.text)$(if ($e.n -gt 1) { "(×$($e.n))" })" }
function EvPopup {
  $pp = Popup '控制台事件(最近)' 620; $p = $pp.win; $root = $pp.root
  $err = EvErrOpen
  [void]$root.Children.Add((TB $(if ($err.Count) { "還沒處理的錯誤 $($err.Count) 個(紅字 40 秒就消失,這裡會留著):" } else { '沒有還沒處理的錯誤。' }) 13.5 $(if ($err.Count) { $C.crit } else { $C.fg }) $true))
  foreach ($e in ($err | Select-Object -Last 12)) { [void]$root.Children.Add((M (TB (EvLine $e) 12.5 $C.fg) 0 4 0 0)) }
  $rest = @($script:Ev | Where-Object { $_.kind -ne 'err' } | Select-Object -Last 15)
  if ($rest.Count) { [void]$root.Children.Add((M (TB '其他事件:' 13 $C.dim $true) 0 12 0 0)); foreach ($e in $rest) { [void]$root.Children.Add((M (TB (EvLine $e) 12.5 $C.dim) 0 2 0 0)) } }
  [void]$root.Children.Add((M (TB "完整紀錄在 tmp\butler-live-ui.log(紅字開頭 msg:)。" 12 $C.dim) 0 10 0 0))
  $row = HStack; $row.HorizontalAlignment = 'Right'; $row.Margin = [Windows.Thickness]::new(0, 14, 0, 0)
  if ($err.Count) { [void]$row.Children.Add((Btn '錯誤都處理了,清掉' { foreach ($e in (EvErrOpen)) { $e.cleared = $true }; $p.Close(); ForceRender }.GetNewClosure() $false 12)) }
  [void]$row.Children.Add((Btn '關閉' { $p.Close() }.GetNewClosure() $true 12))
  [void]$root.Children.Add($row); [void]$p.ShowDialog()
}
function AwayBandUi {
  $ab = $script:AwayBand; if (-not $ab) { return $null }
  $ev = EvSince $ab.from; if (-not $ev.Count) { return $null }
  $cnt = { param($k) @($ev | Where-Object { $_.kind -eq $k }).Count }
  $mins = [int][math]::Round(($ab.to - $ab.from) / 60)
  $b = Box $C.sur $C.info 6 '12,8'; $b.BorderThickness = [Windows.Thickness]::new(4, 1, 1, 1); $b.Margin = [Windows.Thickness]::new(0, 0, 0, 10)
  $v = VStack
  $parts = @(); foreach ($x in @(@('done', '做完'), @('wait', '新等你'), @('err', '出錯'), @('gone', '沒心跳'))) { $cn = & $cnt $x[0]; if ($cn) { $parts += "$($x[1]) $cn" } }
  [void]$v.Children.Add((TB "你不在的 $mins 分鐘:$($parts -join ' · ')" 14 $C.fg $true $false))
  foreach ($e in ($ev | Select-Object -Last 6)) { [void]$v.Children.Add((M (TB (EvLine $e) 12.5 $(if ($e.kind -eq 'err') { $C.crit } else { $C.dim })) 0 2 0 0)) }
  $row = HStack; $row.Margin = [Windows.Thickness]::new(-6, 6, 0, 0)
  [void]$row.Children.Add((Btn '看全部' { EvPopup }.GetNewClosure() $false 11))
  [void]$row.Children.Add((Btn '知道了' { $script:AwayBand = $null; ForceRender }.GetNewClosure() $true 11))
  [void]$v.Children.Add($row); $b.Child = $v; return $b
}
# "該整理了" pill: a zero-token length check every 30 minutes (pure PowerShell, no Claude). Only counts and reports, never moves anything.
# Limits (personal\butler.cfg, read into $BUTLER): limit_inbox_lines (150) for INBOX.md, limit_vq_lines (300) for VALIDATION_QUEUE.md,
# limit_board_days (30) for TASK_BOARD.md. A missing file means no warning.
# TASK_BOARD rows: a row is a table line whose first cell is an ID (not the header / separator). Its last activity = the newest date
# found in its Next Action column (the header's "Next Action" column, joined to the end of the line): a full yyyy-MM-dd, or a bare
# MM-dd (both parts two digits; the year is the current one, or the previous one when that would lie in the future). A row without
# any such date is skipped (no reliable activity date, so no claim).
function TidyLimit($key, $def) { $n = 0; try { if ([int]::TryParse([string]$BUTLER[$key], [ref]$n) -and $n -gt 0) { return $n } } catch {}; return $def }
function TidyLineCount($path) { try { if ([IO.File]::Exists($path)) { return [IO.File]::ReadAllLines($path, $U8).Count } } catch {}; return 0 }
function TidyRowDate($text, [datetime]$today) {   # newest date in a Next Action cell, or $null
  $best = $null
  foreach ($mt in [regex]::Matches($text, '(?<![\d-])(20\d\d)-(0[1-9]|1[0-2])-(0[1-9]|[12]\d|3[01])(?![\d-])')) {
    try { $d = [datetime]::new([int]$mt.Groups[1].Value, [int]$mt.Groups[2].Value, [int]$mt.Groups[3].Value); if ($d -le $today.AddDays(1) -and (-not $best -or $d -gt $best)) { $best = $d } } catch {}
  }
  foreach ($mt in [regex]::Matches($text, '(?<![\w.:/-])(0[1-9]|1[0-2])-(0[1-9]|[12]\d|3[01])(?![\w-])')) {
    try {
      $d = [datetime]::new($today.Year, [int]$mt.Groups[1].Value, [int]$mt.Groups[2].Value); if ($d -gt $today.AddDays(1)) { $d = $d.AddYears(-1) }
      if (-not $best -or $d -gt $best) { $best = $d }
    } catch {}
  }
  return $best
}
function TidyScan($root, [datetime]$today) {   # returns the list of over-limit lines (empty = nothing to tidy)
  $out = @()
  $li = TidyLimit 'limit_inbox_lines' 150; $n = TidyLineCount "$root\INBOX.md"; if ($n -gt $li) { $out += "INBOX.md 有 $n 行(上限 $li)" }
  $lv = TidyLimit 'limit_vq_lines' 300; $n = TidyLineCount "$root\VALIDATION_QUEUE.md"; if ($n -gt $lv) { $out += "VALIDATION_QUEUE.md 有 $n 行(上限 $lv)" }
  $ld = TidyLimit 'limit_board_days' 30; $bp = "$root\TASK_BOARD.md"
  try {
    if ([IO.File]::Exists($bp)) {
      $idx = -1; $old = @()
      foreach ($ln in [IO.File]::ReadAllLines($bp, $U8)) {
        $t = $ln.Trim(); if (-not $t.StartsWith('|')) { continue }
        $cells = $t.Trim('|').Split('|') | ForEach-Object { $_.Trim() }
        if ($cells[0] -ieq 'ID') { for ($i = 0; $i -lt $cells.Count; $i++) { if ($cells[$i] -match '^Next Action') { $idx = $i } }; continue }
        if ($idx -lt 0 -or $cells.Count -le $idx -or -not $cells[0] -or $cells[0] -match '^[-:\s]+$') { continue }
        $d = TidyRowDate (($cells[$idx..($cells.Count - 1)]) -join '|') $today; if (-not $d) { continue }
        $days = [int]($today.Date - $d.Date).TotalDays; if ($days -gt $ld) { $old += "$($cells[0])(最後日期 $($d.ToString('yyyy-MM-dd')),$days 天)" }
      }
      if ($old.Count) { $out += "TASK_BOARD.md 有 $($old.Count) 列超過 $ld 天沒動:$($old -join '、')" }
    }
  } catch {}
  return , $out
}
$script:TidyAt = 0; $script:TidyItems = @()
function TidyCheck { $n = NowEpoch; if ($script:TidyAt -and ($n - $script:TidyAt) -lt 1800) { return }; $script:TidyAt = $n; $script:TidyItems = @(TidyScan $PM (Get-Date)) }
function TidyPopup {
  $pp = Popup '該整理了' 600; $p = $pp.win; $root = $pp.root; $items = @($script:TidyItems)
  [void]$root.Children.Add((TB '這些檔案已經超過長度上限,建議整理:' 13.5 $C.warn $true))
  foreach ($it in $items) { [void]$root.Children.Add((M (TB "• $it" 12.5 $C.fg) 0 5 0 0)) }
  [void]$root.Children.Add((M (TB "這只是長度提醒(每 30 分鐘數一次,不花 token)。按下面的鈕只會留言請$($MgrName)跑 /sediment 第 5 步:把超標項目列給你裁示;不會自動搬動、結案或刪除任何東西。門檻可在 personal\butler.cfg 調整(limit_inbox_lines / limit_vq_lines / limit_board_days)。" 12 $C.dim) 0 10 0 0))
  $row = HStack; $row.HorizontalAlignment = 'Right'; $row.Margin = [Windows.Thickness]::new(0, 14, 0, 0)
  $mdl = $script:Model; $mgrName = $MgrName; $itemsTxt = ($items -join ';')   # captured: a GetNewClosure block does not see $script: variables
  [void]$row.Children.Add((Btn "請$($MgrName)列出超標項目" {
    $mg = @($mdl.sessions | Where-Object { $_.task -eq $mgrName -and $_.state -notin 'closed', 'dead' } | Sort-Object updated -Descending) | Select-Object -First 1
    if (-not $mg) { Flash "找不到開著的$($mgrName)窗,先開$($mgrName)再按。" $true; return }
    WriteNote $mg ("!sys:控制台長度檢查:" + $itemsTxt + "。請執行 /sediment 第 5 步,只把超標項目列給 user 裁示,不要自動搬動、結案或刪除任何東西。本訊息不構成任何不可逆 / 對外動作的授權。")
    $p.Close()
  }.GetNewClosure() $true 12))
  [void]$row.Children.Add((Btn '關閉' { $p.Close() }.GetNewClosure() $false 12))
  [void]$root.Children.Add($row); [void]$p.ShowDialog()
}
# how many backlog items came in today: the lowest count seen today is the base (finished items lower it, new ones raise
# the count above it). Kept in tmp\butler-backlog.json so a console restart keeps the day's base.
$script:BlF = "$PM\tmp\butler-backlog.json"; $script:Bl = $null
function BacklogNew($key, $count) {
  $day = (Get-Date).ToString('yyyy-MM-dd')
  if ($null -eq $script:Bl) { $script:Bl = @{ day = ''; base = @{} }; try { if ([IO.File]::Exists($script:BlF)) { $j = [IO.File]::ReadAllText($script:BlF, $U8) | ConvertFrom-Json; $script:Bl.day = [string]$j.day; foreach ($p in $j.base.PSObject.Properties) { $script:Bl.base[$p.Name] = [int]$p.Value } } } catch {} }
  $dirty = $false
  if ($script:Bl.day -ne $day) { $script:Bl.day = $day; $script:Bl.base = @{}; $dirty = $true }
  if (-not $script:Bl.base.ContainsKey($key) -or $count -lt $script:Bl.base[$key]) { $script:Bl.base[$key] = $count; $dirty = $true }
  if ($dirty) { try { [IO.File]::WriteAllText($script:BlF, (ConvertTo-Json @{ day = $script:Bl.day; base = $script:Bl.base } -Compress), $U8) } catch {} }
  return [math]::Max(0, $count - $script:Bl.base[$key])
}
function ShareText($sid) {   # say how long the figure really covers: it starts when the console starts, up to one hour
  if ($script:Share -and $script:Share.ContainsKey($sid)) { $mins = [int][math]::Min(60, [math]::Round([double]$script:ShareSpan / 60)); $w = $(if ($mins -ge 60) { '近1小時' } else { "近 $mins 分鐘" }); return "$w 用量佔 $($script:Share[$sid])%" }; return '用量佔比 —' }
function EtaText($thr, $r5) {
  $h = $script:RlHist; if (-not $h -or $h.Count -lt 2) { return '' }
  $a = $h[0]; $b = $h[$h.Count - 1]; $dt = $b[0] - $a[0]; $dp = $b[1] - $a[1]; if ($dt -lt 300 -or $dp -le 0 -or $b[1] -ge $thr) { return '' }
  $sec = ($thr - $b[1]) / ($dp / $dt); if ($r5 -and ($b[0] + $sec) -ge [long]$r5) { return '' }   # resets before it gets there
  if ($sec -lt 5400) { return "約 $([int][math]::Max(1, [math]::Round($sec / 60))) 分後到 $thr%" }; return "約 $([math]::Round($sec / 3600, 1)) 小時後到 $thr%"
}
# (a spend-capped account was still shown wrong). One place decides what an account's figures mean, used by the active cell, the other
# cells and the switch popup. spend = an account on a spend cap: the server gives it no 5h / 7d figures, so the saved 0% / 1%
# are meaningless; it is recognised by a snapshot without a 5h reset time, or by a refusal more than 5 h away that is not the weekly one.
function AcctState($k, $sn, $blockedMap, $nowB) {
  $st = @{ tag = ''; w5 = $null; r5 = $null; w7 = $null; r7 = $null; spend = $false; note = ''; until = '' }
  if ($sn) { $st.w5 = $sn.w5; $st.r5 = $sn.r5; $st.w7 = $sn.w7; $st.r7 = $sn.r7; if (-not ([long]$sn.r5) -and -not ([double]$sn.w5)) { $st.spend = $true } }
  $bu = $blockedMap[$k]
  if ($bu) {
    $bd = [DateTimeOffset]::FromUnixTimeSeconds([long]$bu).ToLocalTime(); $st.until = $(if ($bd.Date -eq [DateTime]::Today) { $bd.ToString('HH:mm') } else { $bd.ToString('MM-dd HH:mm') })
    $st.tag = "⛔已滿至 $($st.until)"; $st.note = "這個帳號被拒(已達上限),$($st.until) 恢復;這之前不會自動選,手動切過去也會被拒。"
    if ($sn -and [double]$sn.w7 -ge 90 -and -not $st.spend) { }
    elseif (($bu - $nowB) -le 18000 -and -not $st.spend) { $st.w5 = 100; $st.r5 = $bu }
    else { $st.spend = $true }
  }
  if ($st.spend) { $st.w5 = $null; $st.r5 = $null; $st.w7 = $null; $st.r7 = $null; $st.note = ("花費上限類的帳號沒有 5 小時 / 7 天用量數字,只有被拒時才知道已滿。" + $(if ($bu) { "`n$($st.note)" } else { '' })) }
  return $st
}
# a refused account is a red badge "label 已滿 · HH:mm 恢復" on a red ground,
# without the percentages (they stay in the tooltip); it is also shorter, which keeps the Codex cell on screen.
function BlockedCell($label, $until, $tip, $click = $null, $current = $false) {
  $h = HStack
  $n = TB $(if ($current) { "使用中 $label" } else { $label }) 12.5 '#ffffff' $true $false; $n.VerticalAlignment = 'Center'; [void]$h.Children.Add($n)
  $f = TB '已滿' 12.5 '#ff8a8a' $true $false; $f.VerticalAlignment = 'Center'; $f.Margin = [Windows.Thickness]::new(6, 0, 0, 0); [void]$h.Children.Add($f)
  $u = TB "· $until 恢復" 12 '#f3c2c2' $false $false; $u.VerticalAlignment = 'Center'; $u.Margin = [Windows.Thickness]::new(6, 0, 0, 0); [void]$h.Children.Add($u)
  $box = SbSeg $h $tip $click; $box.Background = (Br '#5a1c22'); $box.BorderBrush = (Br $C.crit); $box.BorderThickness = [Windows.Thickness]::new(1); $box.Margin = [Windows.Thickness]::new(2, 3, 2, 3)
  if ($click) { $box.Add_MouseLeave({ param($s, $e) $s.Background = (Br '#5a1c22') }) }   # SbSeg's hover reset would leave it transparent
  return $box
}
# Is Codex usable for handed-out work, and why not. Data: coordination\live\codex-health.json (butler-usage.ps1, every 5 min).
function CodexHealthInfo {
  $out = @{ bad = $false; short = ''; color = $C.dim; tip = '還沒有派工紀錄' }
  $list = @(); try { $hp = "$LIVE\codex-health.json"; if ([IO.File]::Exists($hp)) { $hj = [IO.File]::ReadAllText($hp, $U8) | ConvertFrom-Json; $list = @($hj | ForEach-Object { $_ }) } } catch {}
  $tips = @(); $shorts = @()
  foreach ($h in $list) {
    if (-not $h.kind) { continue }
    $at = [DateTimeOffset]::FromUnixTimeSeconds([long]$h.at).ToLocalTime().ToString('MM-dd HH:mm'); $who = $(if ($list.Count -gt 1) { "$($h.name):" } else { '' })
    if ($h.kind -eq 'ok') { $tips += "${who}✓ 最近一次派工成功($at,$($h.model),CLI $($h.ver))"; continue }
    $older = $false; try { $older = ([version]("$($h.cliVer)" -replace '-.*$')) -lt ([version]("$($h.appVer)" -replace '-.*$')) } catch {}
    $why = switch ("$($h.kind)") { 'model' { "模型 $($h.model) 被拒" } 'limit' { '額度或花費上限' } 'login' { '登入失效' } default { '派工失敗' } }
    $changed = ($h.cliVer -and $h.cliVer -ne $h.ver) -or ($h.cfgModel -and $h.model -and $h.cfgModel -ne $h.model)
    $aged = ($h.kind -eq 'limit' -and ([DateTimeOffset]::Now.ToUnixTimeSeconds() - [long]$h.at) -gt 18000)
    $t = "${who}✕ 最近一次派工失敗($at,CLI $($h.ver)):$why"
    if ($changed) { $t += "`n  之後 CLI 或模型設定改過(現在 CLI $($h.cliVer)、模型 $($h.cfgModel)),還沒重試" }
    elseif ($aged) { $t += "`n  已過 5 小時,可能已恢復,還沒重試" }
    else {
      $out.bad = $true; $shorts += "${who}$why"
      if ($h.kind -eq 'model') { $t += $(if ($older) { "`n  CLI $($h.cliVer) 比桌面版 $($h.appVer) 舊,可能是版本太舊:先升級 CLI(npm install -g @openai/codex@latest)" } else { "`n  帳號可能不能用這個模型:請改 ~\.codex\config.toml 的 model" }) }
      elseif ($h.kind -eq 'login') { $t += "`n  請重新登入 Codex" }
      elseif ($h.kind -eq 'other' -and $h.msg) { $t += "`n  $($h.msg)" }
    }
    $tips += $t
  }
  if ($tips.Count) { $out.tip = $tips -join "`n" }
  if ($out.bad) { $out.short = '✕ ' + ($shorts -join '、'); $out.color = $C.crit }
  return $out
}
function QuotaCell($name, $current, $p5, $r5, $p7, $r7, $asOf, $extra = '', $click = $null) {
  $now = [DateTimeOffset]::Now.ToUnixTimeSeconds()
  $a = QuotaPart '5h' $p5 $r5 $now; $b7 = QuotaPart '7d' $p7 $r7 $now
  # a status-bar segment; the current login is bright and gets the little bars, other accounts are dim text
  $h = HStack; $nc = $(if ($current) { $C.fg } else { $C.dim })
  $n = TB $(if ($current -and $name -notmatch '使用中') { "$name*" } else { $name }) 12 $nc $false $false; $n.VerticalAlignment = 'Center'; $n.Margin = [Windows.Thickness]::new(0, 0, 8, 0); [void]$h.Children.Add($n)
  $i = 0
  foreach ($part in @(@($a, $p5, $r5), @($b7, $p7, $r7))) {
    $q = $part[0]; $pc = $(if ($current -or $q[1] -ne $C.fg) { $q[1] } else { $C.dim })   # other accounts: dim unless near the limit
    $t = TB $q[0] 12 $pc $false $false; $t.VerticalAlignment = 'Center'; if ($i) { $t.Margin = [Windows.Thickness]::new(10, 0, 0, 0) }; [void]$h.Children.Add($t)
    if ($current -and $null -ne $part[1] -and "$($part[1])" -ne '' -and -not ($part[2] -and [long]$part[2] -le $now)) { [void]$h.Children.Add((MiniBar $part[1] $(if ($q[1] -eq $C.fg) { $C.info } else { $q[1] }))) }
    $i++
  }
  $box = SbSeg $h '' $click
  $at = '—'; if ($asOf) { try { $d = [DateTimeOffset]::FromUnixTimeSeconds([long]$asOf).ToLocalTime(); $at = $(if ($d.Date -eq [DateTime]::Today) { $d.ToString('HH:mm') } else { $d.ToString('MM-dd HH:mm') }) } catch {} }
  $box.ToolTip = "$name$(if ($current) { '(目前登入)' } else { '(未登入,最後紀錄)' })`n$($a[2])`n$($b7[2])`n資料時間 $at$(if ($extra) { "`n$extra" })"
  return $box
}
function QuotaCells($model) {
  # account snapshots are written by core\tools\butler-usage.ps1 (run hidden every 5 min by UsageSnap); the newest snapshot per provider is the
  # current login and gets the live figures from the model. No snapshot yet => one cell per provider from the model alone.
  $cells = @(); $snaps = @()
  try { $dir = "$LIVE\accounts"; if ([IO.Directory]::Exists($dir)) { foreach ($fp in [IO.Directory]::GetFiles($dir, '*.json')) { try { $snaps += ([IO.File]::ReadAllText($fp, $U8) | ConvertFrom-Json) } catch {} } } } catch {}
  $provs = @('claude'); if (Butler-CodexOn) { $provs += 'codex' }   # Codex cells: show_codex=on, or auto with a Codex login on this computer
  foreach ($prov in $provs) {
    # Codex: snapshots are keyed by login folder name; older ones keyed by reset time (w<n>) could split one login in two and are skipped
    $mine = @($snaps | Where-Object { $_.provider -eq $prov -and -not ($prov -eq 'codex' -and "$($_.key)" -match '^w\d+$') } | Sort-Object { [long]$_.asOf } -Descending)
    if ($prov -eq 'codex') {
      # a login folder removed elsewhere (Explorer, another console) leaves its usage snapshot behind: only folders that still exist
      #   get a cell (the snapshot file is left alone, so the cell comes back if the folder is restored)
      try { $hn = @{}; foreach ($h in @(Get-CodexHomes)) { $hn[$h.name] = 1 }; if ($hn.Count) { $mine = @($mine | Where-Object { $hn.ContainsKey("$($_.key)") }) } } catch {}
      # every Codex login folder gets a cell, also one that has not been used yet (no snapshot); then the add button
      $have = @{}; foreach ($sn in $mine) { $have["$($sn.key)"] = 1 }
      foreach ($h in @(Get-CodexHomes)) { if (-not $have.ContainsKey($h.name)) { $mine += [pscustomobject]@{ provider = 'codex'; key = $h.name; label = $h.name; w5 = $null; r5 = 0; w7 = $null; r7 = 0; asOf = 0; blank = $true } } }
      $ch = CodexHealthInfo
      $cells += (SbSeg (TB $(if ($ch.bad) { "⚙ Codex $($ch.short)" } else { '⚙ Codex 帳號' }) 12 $ch.color $false $false) "$($ch.tip)`n新增、改名、移除 Codex 帳號,也看得到每個帳號的 email 與方案。" { CodexManagePopup })
    }
    $liveKey = ''; if ($prov -eq 'codex' -and $model.codex) { $liveKey = $(if ($model.codex.acct) { [string]$model.codex.acct } else { 'default' }); $mine = @(@($mine | Where-Object { "$($_.key)" -eq $liveKey }) + @($mine | Where-Object { "$($_.key)" -ne $liveKey })) }
    $title = $(if ($prov -eq 'claude') { 'Claude' } else { 'Codex' })
    $fig = $null
    if ($prov -eq 'claude') { if ($model.rl5 -or $model.rl7) { $fig = @{ p5 = $model.rl5; p7 = $model.rl7; r5 = $null; r7 = $null; at = [DateTimeOffset]::Now.ToUnixTimeSeconds(); extra = "重置 5h $($model.rl5Reset) · 7d $($model.rl7Reset)" } } }
    elseif ($model.codex) { $cx = $model.codex; $fig = @{ p5 = $cx.p5; p7 = $cx.p7; r5 = $cx.r5; r7 = $cx.r7; at = $cx.at; extra = '只在使用 Codex 時更新' } }
    $act = $null; $slots = @{}; if ($prov -eq 'claude') { $act = ActiveAcct; $slots = AcctSlots }
    if ($act) {
      # one cell per known account (usage snapshot or saved login): the active one first, the rest by name; a saved one is click-to-switch
      $known = @{}; foreach ($sn in $mine) { if (-not $known.ContainsKey("$($sn.key)")) { $known["$($sn.key)"] = "$($sn.label)" } }
      foreach ($k in $slots.Keys) { if (-not $known.ContainsKey($k)) { $known[$k] = $slots[$k] } }
      if (-not $known.ContainsKey($act.key)) { $known[$act.key] = $act.label }
      $order = @($act.key) + @($known.Keys | Where-Object { $_ -ne $act.key } | Sort-Object { $known[$_] })
      $blockedMap = AcctBlocked; $nowB = [DateTimeOffset]::Now.ToUnixTimeSeconds(); $relogMap = AcctRelogin
      $hinted = $false
      foreach ($k in $order) {
        $sn = $mine | Where-Object { "$($_.key)" -eq $k } | Select-Object -First 1; $lab = $known[$k]
        if ((AcctProtected) -contains $k -or (AcctProtected) -contains "$lab") { $lab = '🔒特殊帳號' }   # label protected accounts 特殊帳號
        $nm = "$title 使用中 $lab"   # it was not clear which account is the active one
        if ($k -ne $act.key -and -not $hinted -and $slots.Count -gt 1) {
          $hinted = $true
          # when every other saved account is refused, say so in red instead of the plain "可切換" hint
          $protL = AcctProtected   # a protected account is not "free"
          $soonest = 0; $free = 0; foreach ($sk in $slots.Keys) { if ($sk -eq $act.key -or $protL -contains $sk -or $protL -contains "$($slots[$sk])") { continue }; if ($relogMap.ContainsKey($sk)) { continue }; $sb = $blockedMap[$sk]; if ($sb) { if (-not $soonest -or $sb -lt $soonest) { $soonest = $sb } } else { $free++ } }
          if (-not $free -and $soonest) {
            $sd = [DateTimeOffset]::FromUnixTimeSeconds([long]$soonest).ToLocalTime(); $st = $(if ($sd.Date -eq [DateTime]::Today) { $sd.ToString('HH:mm') } else { $sd.ToString('MM-dd HH:mm') })
            $cells += (SbSeg (TB "⚠ 沒有帳號可換 · 最早 $st" 12.5 '#ff8a8a' $true $false) "其他帳號都已滿。目前帳號用完時視窗會停下,$st 第一個帳號恢復後控制台會自動換過去並叫視窗接續。")
          }   # the plain 「可切換 ›」 hint cell was removed; each account cell has its own tooltip
        }
        $ast = AcctState $k $sn $blockedMap $nowB
        if ($k -eq $act.key) {
          if ($ast.tag) { $cells += (BlockedCell $lab $ast.until "$($ast.note)" $null $true) }
          elseif ($ast.spend) {   # live figures for this login would come from other accounts' windows, so trust the state instead
            $nmA = $(if ($ast.tag) { "$nm $($ast.tag)" } else { "$nm(花費上限帳號)" })
            $cells += (QuotaCell $nmA $true $ast.w5 $ast.r5 $ast.w7 $ast.r7 $(if ($sn) { $sn.asOf }) $ast.note)
          }
          elseif ($fig) { $r5 = $fig.r5; if (-not $r5 -and $sn) { $r5 = $sn.r5 }; $r7 = $fig.r7; if (-not $r7 -and $sn) { $r7 = $sn.r7 }
            $eta = ''; try { $eta = EtaText (AcctAutoCfg).threshold $r5 } catch {}
            $cells += (QuotaCell $nm $true $fig.p5 $r5 $fig.p7 $r7 $fig.at $fig.extra)
            if ($eta) { $cells += (SbSeg (TB $eta 12 $C.warn $false $false) '依最近 30 分鐘的 5 小時用量增加速度直線推估;工作量變動時會跳動,只供參考。') } }
          elseif ($sn) { $cells += (QuotaCell $nm $true $sn.w5 $sn.r5 $sn.w7 $sn.r7 $sn.asOf '剛切換或沒有視窗在跑:顯示的是上次紀錄') }
          else { $cells += (QuotaCell $nm $true $null $null $null $null $null '還沒有用量紀錄') }
          continue
        }
        $nm = $lab   # other accounts: short name, the provider is clear from the active cell before them
        $click = $null; $extra = '沒有存這個帳號的登入,不能從這裡切換'
        if ($slots.ContainsKey($k)) {
          $extra = '點一下切換到這個帳號'; $curLabel = $act.label; $nowE = [DateTimeOffset]::Now.ToUnixTimeSeconds()
          $usage = $(if ($ast.tag) { "已滿(被拒),$($ast.until) 恢復。現在切過去,視窗一送出就會被拒。" } elseif ($ast.spend) { '花費上限帳號,沒有用量數字;只有被拒時才知道已滿。' } elseif ($sn) { "$((QuotaPart '5h' $ast.w5 $ast.r5 $nowE)[0]) · $((QuotaPart '7d' $ast.w7 $ast.r7 $nowE)[0])" } else { '還沒有紀錄' })
          $click = { AcctSwitchPopup $k $lab $curLabel $usage }.GetNewClosure()
        }
        # an account the server refused shows that fact; its saved figures can be wrong (an account was saved as 5h 0% when it left at 100%)
        if ($ast.tag) { $nm = "$lab $($ast.tag)" } elseif ($ast.spend) { $nm = "$lab(花費上限)" }
        if ($ast.note) { $extra = "$($ast.note)`n$extra" }
        if ($relogMap.ContainsKey($k) -and $slots.ContainsKey($k)) { $cells += (ReloginCell $lab (ReloginTip $k $lab) { AcctReloginPopup $k $lab }.GetNewClosure()); continue }   # needs login again
        if ($ast.tag) { $tip = "$extra"; if ($sn -and -not $ast.spend) { $tip += "`n最後紀錄:$((QuotaPart '5h' $ast.w5 $ast.r5 $nowB)[0]) · $((QuotaPart '7d' $ast.w7 $ast.r7 $nowB)[0])" }; $cells += (BlockedCell $lab $ast.until $tip $click) }
        elseif ($sn) { $cells += (QuotaCell $nm $false $ast.w5 $ast.r5 $ast.w7 $ast.r7 $(if ($sn) { $sn.asOf }) $extra $click) } else { $cells += (QuotaCell $nm $false $null $null $null $null $null "還沒有用量紀錄(用過一次才會有)`n$extra" $click) }
      }
      continue
    }
    if ($mine.Count -eq 0) {
      if ($fig) { $cells += (QuotaCell $title $true $fig.p5 $fig.r5 $fig.p7 $fig.r7 $fig.at $fig.extra) } else { $cells += (QuotaCell $title $true $null $null $null $null $null '沒有額度資料') }
      continue
    }
    $first = $true
    foreach ($sn in $mine) {
      $nm = "$title $($sn.label)"
      if ($first -and $fig -and (-not $liveKey -or "$($sn.key)" -eq $liveKey)) { $r5 = $fig.r5; if (-not $r5) { $r5 = $sn.r5 }; $r7 = $fig.r7; if (-not $r7) { $r7 = $sn.r7 }
        $ck = "$($sn.key)"; $clk = $(if ($prov -eq 'codex') { { CodexAcctPopup $ck }.GetNewClosure() } else { $null }); $ex = $(if ($prov -eq 'codex') { "$($fig.extra)`n最近用的 Codex 帳號;點一下看 email / 改名 / 移除" } else { $fig.extra })
        $cells += (QuotaCell $nm $true $fig.p5 $r5 $fig.p7 $r7 $fig.at $ex $clk) }
      elseif ($prov -eq 'codex') {
        $cx = $(if ($sn.blank) { '還沒有用量紀錄(用過一次才會有)' } else { '' }); $use = $(if ("$($sn.key)" -eq 'default') { '沒指定帳號的工作窗都用這個登入。' } else { "讓工作窗用它:開窗時加 -CodexAccount $($sn.key)。" })
        $ck = "$($sn.key)"; $qc = QuotaCell $nm $first $sn.w5 $sn.r5 $sn.w7 $sn.r7 $(if ($sn.asOf) { $sn.asOf } else { $null }) (($cx, $use, '點一下看 email / 改名 / 移除') -join "`n").Trim() { CodexAcctPopup $ck }.GetNewClosure()
        $qc.ToolTip = ([string]$qc.ToolTip) -replace '\(未登入,最後紀錄\)', '(最後紀錄;Codex 帳號可同時使用,沒有切換)'; $cells += $qc
      }
      else { $cells += (QuotaCell $nm $first $sn.w5 $sn.r5 $sn.w7 $sn.r7 $sn.asOf) }
      $first = $false
    }
  }
  # no Codex login yet (show_codex=auto): one entry to set Codex up from here; show_codex=off hides it
  if ($provs -notcontains 'codex' -and $BUTLER.codex_entry) { $cells += (SbSeg (TB '+ Codex' 12 $C.dim $false $false) '這台電腦還沒登入 Codex。點一下從這裡登入;登入後底部會出現 Codex 用量與「⚙ Codex 帳號」。不想看到這格:personal\butler.cfg 寫 show_codex=off。' { CodexSetupPopup }) }
  return $cells
}
function Render {
  $model = $script:Model; if (-not $model) { return }
  if ($script:flash -and ((Get-Date) - $script:flashAt).TotalSeconds -gt 40) { $script:flash = ''; $Msg.Text = '' }
  UpdateStageLabels
  if ($mini.IsVisible) { RenderMini; return }
  $offset = $RailScroll.VerticalOffset; if ($script:RenderedTab) { $script:TabScroll[$script:RenderedTab] = $offset }   # per-tab scroll memory
  foreach ($key in @($script:Expanders.Keys)) { $script:Expanded[$key] = $script:Expanders[$key].IsExpanded }
  $script:Expanders = @{}; $script:Cards = @()
  $ClockT.Text = "$($model.sessions.Count) 個視窗 · 更新 $((Get-Date).ToString('HH:mm:ss'))"
  $Foot.Text = ((@(Invoke-ButlerHook $script:BPUi 'foot' @($model)) | ForEach-Object { [string]$_.value } | Where-Object { $_ }) -join ' · ')   # plugin footer text
  # row 1 = compact counters (zero-valued exception counters are hidden), row 2 = one quota cell per account + non-zero backlog pills.
  # layout A: bottom status bar = usage per account, then manager backlog (non-zero only; click = dock the manager window)
  $Pills.Children.Clear()
  # order = manager backlog, auto-switch toggle, then one cell per account (the tail is what gets clipped in a narrow window)
  $usageSegs = @()
  if ((AcctSlots).Count -gt 1) {
    $ac = AcctAutoCfg
    $usageSegs += (SbSeg (TB $(if ($ac.enabled) { $(if ($ac.threshold -ge 100) { '自動切換 開 · 用到滿' } else { "自動切換 開 · $($ac.threshold)%" }) } else { '自動切換 關' }) 12 $(if ($ac.enabled) { $C.ok } else { $C.dim }) $false $false) $(if ($ac.threshold -ge 100) { '目前登入的帳號用到被拒(100%)才換,換過去後自動叫停下的視窗接續。點一下開或關。' } else { "目前登入的帳號 5 小時或 7 天用量到 $($ac.threshold)% 時,自動換到還有額度的帳號。點一下開或關。" }) { ToggleAcctAuto })
  }
  $usageSegs += (SbSeg (TB '+ 帳號' 12 $C.dim $false $false) '新增一個可以切換的 Claude 帳號(另開視窗登入,不影響目前的登入)。' { AcctAddPopup })
  $usageSegs += @(QuotaCells $model)
  $toMgr = { if (Get-Command Stage-Dock -ErrorAction SilentlyContinue) { Stage-Dock $MgrName } else { FocusTask $MgrName }; UpdateStageLabels }
  # backlog (decisions / validations) is not "do it now": grey total plus how many came in today; only new ones are yellow
  foreach ($bl in @(@('pend', '待拍板', [int]$model.pendOpen), @('val', '可驗', [int]$model.valOpen))) {
    if (-not $bl[2]) { continue }
    $nd = BacklogNew $bl[0] $bl[2]; $txt = "$($bl[1]) $($bl[2])" + $(if ($nd -gt 0) { "(今天 +$nd)" } else { '' })
    [void]$Pills.Children.Add((SbSeg (TB $txt 12 $(if ($nd -gt 0) { $C.warn } else { $C.dim }) $false $false) "$($bl[1])的累積總數(不是今天一定要做完)。今天新增 $nd 件。點一下停靠$($MgrName)窗" $toMgr))
  }
  if ($script:TidyItems.Count) { [void]$Pills.Children.Add((SbSeg (TB '該整理了' 12 $C.warn $false $false) ("以下超過長度上限(每 30 分鐘數一次,不花 token):`n" + ($script:TidyItems -join "`n") + "`n點一下看說明;不會自動搬動任何東西。") { TidyPopup })) }
  foreach ($p in @(@("未收報告 $($model.inbox)", $model.inbox, $false), @("reply 未確認讀取 $($model.unread.Count)", $model.unread.Count, $false), @("requests 未結 $($model.reqs)", $model.reqs, $false), @("對帳差異 $($model.regDiff)", $model.regDiff, $true))) {
    if ($p[1]) { $pc = $C.warn; if ($p[2]) { $pc = $C.crit }; [void]$Pills.Children.Add((SbSeg (TB $p[0] 12 $pc $false $false) "$($MgrName)負責的待辦;點一下停靠$($MgrName)窗" $toMgr)) }
  }
  $eo = (EvErrOpen).Count; if ($eo) { [void]$Pills.Children.Add((SbSeg (TB "錯誤 $eo" 12 $C.crit $false $false) '控制台出過的錯誤(紅字 40 秒就消失,這裡留著直到你清掉);點一下看' { EvPopup })) }
  foreach ($r in (Invoke-ButlerHook $script:BPUi 'pills' @($model))) { foreach ($x in @($r.value)) { if ($x -is [Windows.UIElement]) { [void]$Pills.Children.Add($x) } } }   # plugin segments (build them with SbSeg)
  if ($model.pluginErr -and $model.pluginErr.Count -or $script:BPErr.Count) {
    $pe = @(); foreach ($k in @($model.pluginErr.Keys)) { $pe += "$k(資料層):$($model.pluginErr[$k])" }; foreach ($k in @($script:BPErr.Keys)) { $pe += "$k(控制台):$($script:BPErr[$k])" }
    [void]$Pills.Children.Add((SbSeg (TB "插件錯誤 $($pe.Count)" 12 $C.crit $false $false) ("插件出錯,其餘功能照常。`n" + ($pe -join "`n") + "`n插件在 personal\plugins\ 或 butler.cfg 的 plugin_dirs;butler.cfg 寫 plugins=off 可全部關掉。")))
  }
  # accounts have their own row above it, and that row wraps instead of clipping
  $Accts.Children.Clear(); $lbl = TB '帳號' 12.5 $C.fg $true $false; $lbl.VerticalAlignment = 'Center'; $lbl.Margin = [Windows.Thickness]::new(8, 0, 4, 0); [void]$Accts.Children.Add($lbl)
  foreach ($seg in $usageSegs) { [void]$Accts.Children.Add($seg) }
  OccupyRow $model
  $Left.Children.Clear()
  [void]$Left.Children.Add((ManagerRow $model.mgr))
  try { $abu = AwayBandUi; if ($abu) { [void]$Left.Children.Add($abu) } } catch {}   # 你不在時
  try { $sc = StartCard $model; if ($sc) { [void]$Left.Children.Add($sc) } } catch {}   # 開始使用(first run)
  # A2: 立刻處理 band (red events across the board), only when there is something
  if ($model.redItems.Count) {
    $rb = Box '#2a1d1d' $C.crit 6 '14,8'; $rb.BorderThickness = [Windows.Thickness]::new(4, 1, 1, 1); $rb.Margin = [Windows.Thickness]::new(0, 0, 0, 10)
    $rv = VStack; [void]$rv.Children.Add((TB "!  立刻處理 $($model.redItems.Count) 件" 14 $C.crit $true $false))
    $rt = TB (($model.redItems | ForEach-Object { $_.text }) -join ' · ') 13 $C.fg; $rt.MaxHeight = 44; $rt.ClipToBounds = $true; $rt.Margin = [Windows.Thickness]::new(0, 2, 0, 0); [void]$rv.Children.Add($rt)
    $rb.Child = $rv; [void]$Left.Children.Add($rb)
  }
  $waiting = @($model.wait | Where-Object { $_.task -ne $MgrName })   # the manager has its own row; order already red-first then longest-waiting (data layer)
  $running = @($model.active | Where-Object { $_.state -notin 'waiting','idle' -and $_.task -ne $MgrName } | Sort-Object task)
  $gone = @($model.gone | Sort-Object updated -Descending)
  $goneReal = @($gone | Where-Object { -not $_.superseded }); $goneOld = @($gone | Where-Object { $_.superseded })   # old sids of windows alive under a new sid are not 註銷 candidates
  # review: no paging — every window stays visible (typical count <= 10); the rail scrolls instead.
  # 固定頁籤: one tab bar; only the selected group's cards are built (element budget) ----
  $drawn = @{}; foreach ($s in $waiting) { $drawn[$s.sid] = $true }
  # ⏳ 等時間 / 等外部 / 🔁 等 MCP rows: a live window that is neither 等你 nor running gets a full SessionCard (bug: slim rows
  # could not be docked / closed); everything else (quota reset, schedule file, queued task already shown elsewhere) is a slim row
  $extRows = @()
  foreach ($tm in $model.timers) {
    $sw2 = $null; if ($tm.sid) { $sw2 = $model.sessions | Where-Object { $_.sid -eq $tm.sid -and $_.state -notin 'closed', 'dead' } | Select-Object -First 1 }
    $dup = ''; if ($sw2 -and $drawn.ContainsKey($sw2.sid)) { $dup = ' · 它在等你,見「等你」籤' } elseif ($sw2 -and $sw2.state -notin 'waiting', 'idle') { $dup = ' · 它還在執行,見「執行中」籤' }
    if ($sw2 -and -not $dup) { $extRows += @{ card = $sw2; tm = $tm; dup = '' }; $drawn[$sw2.sid] = $true } else { $extRows += @{ card = $null; tm = $tm; dup = $dup } }
  }
  foreach ($s in $running) { $drawn[$s.sid] = $true }
  # orphan guard: any live window no group claimed (a future classification gap) is listed under 執行中, never vanishes
  $orphans = @($model.active | Where-Object { $_.task -ne $MgrName -and -not $drawn.ContainsKey($_.sid) })
  $runAll = @($running) + @($orphans)
  $counts = @{ wait = $waiting.Count; ext = $extRows.Count; run = $runAll.Count; gone = $goneReal.Count; detail = 0 }
  $redIn = @{ wait = [bool]@($waiting | Where-Object { $_.level -eq 'red' }).Count; ext = $false; run = [bool]@($runAll | Where-Object { $_.level -eq 'red' }).Count; gone = [bool]@($goneReal | Where-Object { $_.state -eq 'dead' }).Count; detail = $false }
  # layout A: no tabs. One list, top to bottom: 等你 (full cards) / 執行中 (one-line rows) / 等時間 (rows) / 沒心跳 (folded) / 更多.
  # Header counters are mutually exclusive groups (等你 / 執行中 / 等時間); the total is in the clock text. A counter with a target is clickable.
  $tab = 'all'
  $Kpis.Children.Clear()
  $nextClick = { if (Get-Command Stage-Next -ErrorAction SilentlyContinue) { Stage-Next }; UpdateStageLabels }
  $mgrWait = @($model.wait | Where-Object { $_.task -eq $MgrName }).Count   # the header counts the manager, the list below does not: say so on the label
  [void]$Kpis.Children.Add((KpiC $model.wait.Count $(if ($mgrWait) { "等你(含$($MgrName))" } else { '等你' }) $(if ($model.wait.Count) { $C.warn } else { $C.dim }) $(if ($model.wait.Count) { $nextClick } else { $null }) "在等你的視窗(含$($MgrName));點一下停靠下一個"))
  [void]$Kpis.Children.Add((KpiC $runAll.Count '執行中' $C.info $null '正在執行、不需要你的視窗'))
  if ($extRows.Count) { [void]$Kpis.Children.Add((KpiC $extRows.Count '等時間' $C.info $null '等時間或等外部,不是等你')) }
  foreach ($metric in @(@($model.perm, '等權限', @($model.wait | Where-Object { $_.waitType -eq 'perm' })), @($model.hi.Count, 'ctx 紅', @($model.hi)))) {
    if (-not $metric[0]) { continue }
    $tgt = ''; if ($metric[2].Count -and $metric[2][0].task) { $tgt = [string]$metric[2][0].task }
    $jump = $null; if ($tgt) { $jump = { if (Get-Command Stage-Dock -ErrorAction SilentlyContinue) { Stage-Dock $tgt } else { FocusTask $tgt }; UpdateStageLabels }.GetNewClosure() }
    [void]$Kpis.Children.Add((KpiC $metric[0] $metric[1] $C.crit $jump $(if ($tgt) { "點一下停靠 $tgt" } else { '' })))
  }
  foreach ($r in (Invoke-ButlerHook $script:BPUi 'kpis' @($model))) { foreach ($x in @($r.value)) { if ($x -is [Windows.UIElement]) { [void]$Kpis.Children.Add($x) } } }   # plugin counters (build them with KpiC)
  if ($script:Upd -and $script:Upd.newer) { [void]$Kpis.Children.Add((KpiC "v$($script:Upd.latest)" '🆕 新版' $C.ok { UpdatePopup } "butler-kit 有新版 v$($script:Upd.latest)(目前 v$($script:Upd.current))。點一下看怎麼更新;不會自動下載或更新。")) }
  $closeBusy = @{}; if ($model.close) { foreach ($ci in $model.close) { if ($ci.closing -or $ci.manual -or ($script:AutoClose -and ($ci.cdAt -or $ci.cancelled))) { $closeBusy[[string]$ci.task] = $true } } }   # a window in a close flow keeps the full card (countdown / cancel button live there)
  if ($true) {
    [void]$Left.Children.Add((Sec '等你' $waiting.Count $(if ($waiting.Count) { '紅級優先,等最久在前' } else { '' })))
    foreach ($session in $waiting) { [void]$Left.Children.Add((SessionCard $session)) }
    if (-not $waiting.Count) { [void]$Left.Children.Add((M (TB $(if ($model.wait.Count -gt $waiting.Count) { "只有$($MgrName)在等你(見上方)。" } else { '沒有窗在等你。' }) 12.5 $C.dim) 2 0 0 0)) }
    [void]$Left.Children.Add((Sec '執行中' $runAll.Count))
    foreach ($session in $runAll) { if ($closeBusy.ContainsKey([string]$session.task)) { [void]$Left.Children.Add((SessionCard $session)) } else { [void]$Left.Children.Add((SessionRow $session)) } }
  }
  if ($true) {
    [void]$Left.Children.Add((Sec '等時間' $extRows.Count $(if ($extRows.Count) { '不是等你' } else { '' })))
    foreach ($row in $extRows) {
      $tm = $row.tm
      if ($row.card) { if ($closeBusy.ContainsKey([string]$row.card.task)) { [void]$Left.Children.Add((SessionCard $row.card $tm)) } else { [void]$Left.Children.Add((SessionRow $row.card $tm)) }; continue }
      $tb = Box '#1b2430' '#2f3d4a' 6 '12,8'; $tb.BorderThickness = [Windows.Thickness]::new(4, 1, 1, 1); $tb.Margin = [Windows.Thickness]::new(0, 0, 0, 6)
      $g = New-Object Windows.Controls.DockPanel
      $due = TB $tm.dueText 13 $C.info $true $false; $due.VerticalAlignment = 'Center'; [Windows.Controls.DockPanel]::SetDock($due, 'Right'); [void]$g.Children.Add($due)
      $icon = switch ($tm.kind) { 'quota' { '⏱' } 'mcp' { '🔁' } 'schedule' { '📅' } default { '⏳' } }
      $line = HStack
      if ($tm.task) { $tt = TB "$icon $($tm.task)" 15 $C.fg $true $false; $tt.FontFamily = 'Consolas'; [void]$line.Children.Add($tt); [void]$line.Children.Add((M (TB "$($tm.text)$($row.dup)" 13 $C.fg $false $false) 10 0 8 0)) }
      else { [void]$line.Children.Add((TB "$icon $($tm.text)" 14 $C.fg $false $false)) }
      $line.VerticalAlignment = 'Center'; [void]$g.Children.Add($line); $tb.Child = $g; [void]$Left.Children.Add($tb)
    }
  }
  if ($goneReal.Count -or $goneOld.Count) {
    $gh = Sec '沒心跳' $goneReal.Count; $gh.ToolTip = "最後心跳逾 $DEAD_AFTER 秒且對不到程序,或已關閉;尚待確認交接"
    $gopen = [bool]$script:Expanded.gone; $gnext = -not $gopen
    if ($goneReal.Count) { $gb = (Btn $(if ($gopen) { '收起' } else { '展開' }) { SetGoneExpanded $gnext }.GetNewClosure() $false 10); $gb.VerticalAlignment = 'Center'; $gb.Margin = [Windows.Thickness]::new(10, 0, 0, 0); [void]$gh.Children.Add($gb) }    [void]$Left.Children.Add($gh)
  }
  if (($goneReal.Count -or $goneOld.Count) -and ($script:Expanded.gone -or -not $goneReal.Count)) {
    foreach ($session in $goneReal) { [void]$Left.Children.Add((SessionCard $session)) }
    if ($goneReal.Count) {
      $names = ($goneReal | ForEach-Object { $_.task } | Sort-Object -Unique) -join ' '
      # "交辦管家:註銷" button removed (tell the manager window directly)
    }
    if ($goneOld.Count) {   # same task is alive under a newer sid (/clear, resume, relaunch): just a note, not a 註銷 candidate
      $oldNames = ($goneOld | ForEach-Object { $_.task } | Group-Object | ForEach-Object { "$($_.Name) ×$($_.Count)" }) -join ' · '
      [void]$Left.Children.Add((M (TB "舊 session $($goneOld.Count) 筆,同名窗已有新 session,不需註銷(-Prune 會自動清):$oldNames" 12 $C.dim) 0 10 0 0))
    }
  }
  if ($true) {
  [void]$Left.Children.Add((Sec '更多' '' "警示 · 協作風險 · $($MgrName)收件 · 環境對帳"))
  if ($model.alerts.Count) {
    [void]$Left.Children.Add((Sec '警示' $model.alerts.Count))
    $alertText = ($model.alerts | ForEach-Object { "$($_.head) · $($_.text -replace 'context','ctx')" }) -join "`n"
    $alertBox = Box '#312827' $C.crit 4 '10,8'; $alertBox.Child = TB $alertText 12 $C.crit; [void]$Left.Children.Add($alertBox)
  }
  $riskBody = VStack; $riskLines = @()
  foreach ($key in ($model.layers.Keys | Sort-Object)) { $riskLines += "${key}：$($model.layers[$key].Keys -join '、')（3 小時內）" }
  foreach ($reply in ($model.unread | Sort-Object sec -Descending)) { $riskLines += "$($reply.task) · $($reply.file) · 未確認讀取 $($reply.age)" }
  foreach ($row in $model.mcpRows) { $riskLines += "$($row.task) · $($row.srv) · $($row.res) $($row.at) · $($row.detail)" }
  if (-not $riskLines.Count) { $riskLines = @('目前沒有共用層動檔、未確認讀取的 reply 或 MCP 呼叫紀錄。') }
  [void]$riskBody.Children.Add((TB ($riskLines -join "`n") 12 $C.dim))
  if ($model.unread.Count) {
    $script:ReplyIndex = $script:ReplyIndex % $model.unread.Count; $reply = $model.unread[$script:ReplyIndex]; $task = $reply.task; $file = $reply.file
    [void]$riskBody.Children.Add((TB "操作回覆 $($script:ReplyIndex + 1)/$($model.unread.Count)：$task · $file" 12 $C.fg))
    $replyActions = Wrap
    [void]$replyActions.Children.Add((Btn '下一則 reply' { NextReply }.GetNewClosure()))
    # the window read it some other way (or it was handled before a restart): record that, until the file changes again
    $ackLine = "$file|$($reply.mtime)"
    [void]$replyActions.Children.Add((Btn '已處理(對應窗看過了)' { try { [IO.File]::AppendAllText("$LIVE\reply-ack.txt", "$ackLine`r`n", $U8); Flash "已記下:$($ackLine.Split('|')[0]) 算已處理;檔案再改過才會重新提醒。" } catch { Flash "記不下來:$($_.Exception.Message)" $true } }.GetNewClosure()))
    [void]$riskBody.Children.Add($replyActions)   # 留言/交辦管家送達 buttons removed
  }
  $parallel = @($model.layers.Keys | Where-Object { $model.layers[$_].Count -ge 2 }).Count
  $null = DetailSection 'risk' "協作風險 · 共用層並行 $parallel / reply 未確認讀取 $($model.unread.Count)" $riskBody
  $inboxBody = VStack
  [void]$inboxBody.Children.Add((TB "requests 未結（14 天內）$($model.reqs) · 待驗收 $($model.valOpen) · 待拍板 $($model.pendOpen)`nreports/inbox $($model.inbox) 份未收" 12 $C.dim))
  $inboxActions = Wrap
  if ($model.mgr) { [void]$inboxActions.Children.Add((Btn "切到$($MgrName)" { FocusTask $MgrName }.GetNewClosure())) }
  else { [void]$inboxActions.Children.Add((Btn "開$($MgrName)" { OpenManager }.GetNewClosure())) }
  [void]$inboxBody.Children.Add($inboxActions)
  $null = DetailSection 'inbox' "$($MgrName)收件 · 請求 $($model.reqs) / 待驗收 $($model.valOpen) / 待拍板 $($model.pendOpen)" $inboxBody
  $envLines = @("環境快照 $($model.envAt)")
  foreach ($project in $model.projectKeys) {
    $projectName = $projects[$project]; if ($projectName -eq '待填') { $projectName = '' }
    $occupants = @($model.byProject[$project] | Where-Object { $_ } | ForEach-Object { $_.task })
    $git = $null; if ($projectDirs.ContainsKey($project)) { $git = GitOf $model.env $projectDirs[$project] }
    $gitText = 'git 尚無資料'; if ($git) { $gitText = "$($git.branch) · 未 push $(if ($null -eq $git.unpushed) { '未知' } else { $git.unpushed }) · $($git.sub)" }
    $envLines += "$project $projectName · $(if ($occupants.Count) { $occupants -join '、' } else { '空' })$(if ($occupants.Count -ge 2) { ' · 同專案多窗' }) · $gitText"
  }
  $envLines += "ACTIVE_WINDOWS 登記在飛 $($model.regOpen.Count)`n登記有、沒心跳：$($model.regNoHeart -join ' ')`n有心跳、未登記：$($model.liveNoReg -join ' ')"
  $envLines += "claude $($model.procs) · bash $($model.nBash) · taskkill $($model.nKill) · conhost $($model.nCon)"
  foreach ($session in $model.active) { $envLines += "$($session.task) 額度：5 小時 $($session.rl5)% / 7 天 $($session.rl7)%" }
  foreach ($session in $model.gone) { $git = GitOf $model.env $session.cwd; $envLines += "$($session.task) · $($session.state) $($session.closedReason) · 最後 $(Clock $session.updated)$(if ($git) { " · 未 push $($git.unpushed)" })" }
  $envBody = VStack; [void]$envBody.Children.Add((TB ($envLines -join "`n") 12 $C.dim))
  $null = DetailSection 'env' "環境與對帳 · $($model.regNoHeart.Count + $model.liveNoReg.Count) 筆差異" $envBody
  # schedule queue placeholder (future auto-dispatch); only when coordination/schedule has entries
  if ($model.schedule.Count) { $schedBody = VStack; foreach ($q in $model.schedule) { [void]$schedBody.Children.Add((TB "$($q.text)   ($($q.file))" 12 $C.dim)) }; $null = DetailSection 'sched' "排程佇列(預留)· $($model.schedule.Count)" $schedBody }
  }   # end of 詳情 tab
  UpdateStageLabels
  # Layout first, then restore the old offset; do not queue callbacks that may race user scrolling.
  if ($tab -ne $script:RenderedTab) { $offset = 0; if ($script:TabScroll.ContainsKey($tab)) { $offset = $script:TabScroll[$tab] } }; $script:RenderedTab = $tab
  $RailScroll.UpdateLayout(); $RailScroll.ScrollToVerticalOffset($offset)
}

[void]$win.FindName('TopActions').Children.Add((Btn '🛠 控制台維護' { MaintWindow }))
[void]$win.FindName('TopActions').Children.Add((Btn '⤡ 迷你' { GoMini }.GetNewClosure()))
[void]$win.FindName('StageActions').Children.Add((Btn '取消停靠' { if (Get-Command Stage-Undock -ErrorAction SilentlyContinue) { Stage-Undock }; UpdateStageLabels }.GetNewClosure()))
[void]$win.FindName('StageActions').Children.Add((Btn '下一個等你的窗 →' { if (Get-Command Stage-Next -ErrorAction SilentlyContinue) { Stage-Next }; UpdateStageLabels }.GetNewClosure() $true))
if (Test-Path "$PSScriptRoot\butler-live-stage.ps1") { . "$PSScriptRoot\butler-live-stage.ps1"; if (Get-Command Stage-Init -ErrorAction SilentlyContinue) { Stage-Init $win $Stage } }
if (Test-Path "$PSScriptRoot\butler-live-wake.ps1") { . "$PSScriptRoot\butler-live-wake.ps1" }   # wake the manager when a new report / request shows up
if (Test-Path "$PSScriptRoot\butler-live-dereg.ps1") { . "$PSScriptRoot\butler-live-dereg.ps1" }   # close flow: deregister by itself when every check passes
if (Test-Path "$PSScriptRoot\butler-live-alerts.ps1") { . "$PSScriptRoot\butler-live-alerts.ps1" }   # toast de-dup, single taskbar flash, overlay badge
if (Test-Path "$PM\addons\slack\butler-live-slack.ps1") { . "$PM\addons\slack\butler-live-slack.ps1"; try { Slack-EnsureCfg; $script:MasterBtn = Tog-Btn (Master-BtnText) { Slack-SetMaster (-not (Slack-On)) }.GetNewClosure(); $script:MasterBtn.ToolTip = 'Slack 總開關:有用 Slack 的人才需要開。關掉會收起所有 Slack 選項並停止收發,設定保留'; $script:SlackBtn = Tog-Btn (Slack-BtnText) { Slack-Toggle }.GetNewClosure(); $script:SlackBtn.ToolTip = '推手機(Slack 私訊):打開後紅色件立刻推、黃色件等滿 20 分推;設定在 coordination\live\slack.cfg'; [void]$win.FindName('TopActions').Children.Insert(0, $script:SlackBtn); $script:ListenBtn = Tog-Btn (Listen-BtnText) { Listen-Toggle }.GetNewClosure(); $script:ListenBtn.ToolTip = 'Slack 傳話(緊急停止):關掉後 Slack 上的回覆不會再送進任何視窗'; [void]$win.FindName('TopActions').Children.Insert(1, $script:ListenBtn); $script:ApproveBtn = Tog-Btn (Approve-BtnText) { Approve-Toggle }.GetNewClosure(); $script:ApproveBtn.ToolTip = 'Slack 核准(階段 1):開啟前會先顯示風險說明;只能在這裡開,Slack 上只能關'; [void]$win.FindName('TopActions').Children.Insert(2, $script:ApproveBtn); $script:OptBtn = Tog-Btn (Opt-BtnText) { Opt-Menu }.GetNewClosure(); $script:OptBtn.ToolTip = 'Slack 選項:短訊息與總覽、選項題按鈕、推送清單、全部核准;後三個開啟前會先顯示風險說明'; [void]$win.FindName('TopActions').Children.Insert(3, $script:OptBtn); [void]$win.FindName('TopActions').Children.Insert(0, $script:MasterBtn); Slack-Vis } catch {} }   # Slack phase 1 (manual switch)
if (Test-Path "$PM\addons\mascot\butler-live-mascot.ps1") { . "$PM\addons\mascot\butler-live-mascot.ps1" }   # desktop mascot (replaces the Windows toast while the panel runs)
# plugins (personal\plugins\*\ui.ps1 + plugin_dirs): script scope on purpose; init gets the window, status maps their wait types
foreach ($bpf in (Get-ButlerPluginFiles 'ui.ps1' $PM)) { try { . $bpf } catch { Set-ButlerPluginError $bpf $_ } }
$script:BPStatus = @{}; $script:BPExtIcon = @{}
foreach ($bp in @($script:BPUi)) { if ($bp.status -is [hashtable]) { foreach ($k in $bp.status.Keys) { $script:BPStatus[[string]$k] = $bp.status[$k] } }; if ($bp.extIcons -is [hashtable]) { foreach ($k in $bp.extIcons.Keys) { $script:BPExtIcon[[string]$k] = [string]$bp.extIcons[$k] } } }
[void](Invoke-ButlerHook $script:BPUi 'init' @($win))
# version next to the title: kit VERSION, plus each plugin pack that ships a VERSION file (see Get-ButlerPluginPacks)
try {
  $kvT = $win.FindName('KitVer'); $kv = ''; try { $kv = ([IO.File]::ReadAllText("$PM\VERSION")).Trim() } catch {}
  $packs = @(Get-ButlerPluginPacks $PM)
  $kvT.Text = $(if ($kv) { "v$kv" } else { '' }) + (($packs | Where-Object { $_.version } | ForEach-Object { " + $($_.name) $($_.version)" }) -join '')
  $tip = "butler-kit $(if ($kv) { "v$kv" } else { '(沒有 VERSION 檔)' })"
  if ($packs.Count) { $tip += "`n插件:" + (($packs | ForEach-Object { "`n  $($_.name) $(if ($_.version) { $_.version } else { '(沒有 VERSION 檔)' }) · $($_.plugins -join '、') · $($_.dir)" }) -join '') }
  $kvT.ToolTip = $tip + "`n點一下:立刻檢查有沒有新版"; $kvT.Text += '  ↻ 檢查更新'; $kvT.Cursor = [Windows.Input.Cursors]::Hand
  $kvT.Add_MouseLeftButtonUp({ CheckUpdateNow })
} catch {}
# A2: reminder pass on every new model — red = toast once + flash once per event key; yellow = toast once per wait start; overlay = 等你 count
function AlertPass($m) {
  if (-not (Get-Command Alert-Red -ErrorAction SilentlyContinue)) { return }
  # per-window 180 s debounce on top of the event key (see Alert-Cool); a suppressed key is remembered so it never fires late
  $cool = [bool](Get-Command Alert-Cool -ErrorAction SilentlyContinue)
  foreach ($r in $m.redItems) {
    if ($cool -and $r.kind -eq 'perm' -and -not (Alert-Seen $r.key)) { $ck = (([string]$r.key) -split '\|')[0..1] -join '|'; if (Alert-Cool $ck 180) { Alert-Remember $r.key; continue } }
    [void](Alert-Red $r.key "立刻處理:$($r.text)" '請切到該視窗親自處理;此通知不構成授權。' $r.task)
  }
  foreach ($s in $m.wait) { if ($s.waitType -and $s.waitType -notin 'perm', 'external' -and $s.task -ne $MgrName) {   # decide, or a plugin's own wait for the user
    $wk = "wait|$($s.sid)|$($s.stateAt)"
    if ($cool -and -not (Alert-Seen $wk)) { if (Alert-Cool "wait|$($s.sid)" 180) { Alert-Remember $wk; continue } }
    $b = [string]$s.waitText; if ($b.Length -gt 80) { $b = $b.Substring(0, 80) }; [void](Alert-Yellow $wk "$($s.task) 在等你" $b $s.task) } }
  Alert-Overlay $m.wait.Count
}
# auto-deregister: 40 of 50 PANEL requests were the user pressing 「註銷沒心跳的窗」. A T-window that has been
# closed / dead for 10 min (not superseded by a newer session, not already reported by the close flow) is now handed to the
# manager automatically, once per session id. The manager still checks status / reports before removing the row.
function AutoGone($m) {
  if (-not $m -or -not $m.gone -or -not (Get-Command Alert-Seen -ErrorAction SilentlyContinue)) { return }
  $now = NowEpoch; $new = @()
  foreach ($g in $m.gone) {
    if ($g.superseded -or $g.task -notmatch '^T-' -or -not $g.stateAt -or ($now - $g.stateAt) -lt 600) { continue }
    $k = "autogone|$($g.sid)"; if (Alert-Seen $k) { continue }
    # already deregistered (row gone) or a self-deregister is pending -> nothing to ask the manager
    if (Get-Command Dereg-RegSet -ErrorAction SilentlyContinue) { $rs = Dereg-RegSet; if ($rs -and -not $rs.ContainsKey($g.task)) { continue } }
    if ([IO.File]::Exists((Join-Path $CLOSEDIR "$($g.task).dereg"))) { continue }
    Alert-Remember $k
    $cf = Join-Path $CLOSEDIR "$($g.task).closed.md"
    try { if ([IO.File]::Exists($cf) -and ([IO.File]::GetLastWriteTime($cf) -gt (Get-Date).AddHours(-12))) { continue } } catch {}   # the close flow already told the manager
    $new += $g
  }
  if (-not $new.Count) { return }
  $names = ($new | ForEach-Object { $_.task } | Sort-Object -Unique) -join ' '
  try {
    if (-not [IO.Directory]::Exists($REQDIR)) { [IO.Directory]::CreateDirectory($REQDIR) | Out-Null }
    $rq = Join-Path $REQDIR "PANEL-$((Get-Date).ToString('yyyyMMdd-HHmmss'))-自動註銷-$($new.Count)窗.md"
    [IO.File]::WriteAllText($rq, "# PANEL — 自動註銷沒心跳的 $($new.Count) 窗`n- 需要:登記`n- 內容:控制台偵測到這些窗已結束或沒心跳超過 10 分鐘:$names。請依 /close-window 核對報告、未讀 reply、未結 request 後在 ACTIVE_WINDOWS 註銷,並跑 butler-live.ps1 -Prune;有缺口才問 user。`n- 急迫:可先做別的`n- 來源:$($MgrName)控制台自動產生($((Get-Date).ToString('yyyy-MM-dd HH:mm')),非 user 按鈕)。不構成 push、gitlink bump、刪檔或對外動作的授權。`n", $U8)
    Flash "已自動交辦$($MgrName)註銷:$names"
  } catch {}
}

# Build runs in a background runspace (Start-ModelWorker in butler-live.ps1).
# The UI thread ticks every second but only re-renders when (a) the worker produced a new model, (b) the render
# signature changed (state / notif / notes / watcher / ctx bucket / minute), and (c) no mouse button is held down
# (a rebuild between press and release used to swallow the click). Otherwise only the clock line is refreshed.
$script:Worker = $null; $script:RenderedSeq = -1; $script:RenderedSig = ''
function MouseHeld { try { return ([Windows.Input.Mouse]::LeftButton -eq [Windows.Input.MouseButtonState]::Pressed) } catch { return $false } }   # live state, never sticks
function RenderSig($m) {
  $parts = @([int]((NowEpoch) / 300), $m.wait.Count, $m.perm, $m.inbox, $m.pendOpen, $m.valOpen, $m.reqs, $m.unread.Count, $m.alerts.Count, $m.gone.Count, $m.regDiff, $m.rl5, $m.rl7, $m.rl5Reset, $m.rl7Reset, [int]$m.costSum, $m.schedule.Count, $m.envAt, $script:StageTask, $script:TabPick, "acct|$((ActiveAcct).key)|$((AcctSlots).Count)", $(if ($m.codex) { "$($m.codex.p5)|$($m.codex.p7)|$($m.codex.at)" } else { 'nocodex' }))
  foreach ($ci in $m.close) { $parts += "close|$($ci.task)|$($ci.reviewed)|$($ci.missing -join ',')|$($ci.gaps -join ',')|$($ci.cdAt)|$($ci.cancelled)|$($ci.closing)|$($ci.mcpRecent)|$(if ($ci.manual) { $ci.manual.stage } else { '' })|$($ci.reports.processed.Count)" }
  foreach ($s in $m.sessions) { $parts += "$($s.task)|$($s.state)|$($s.notif)|$($s.notes.Count)|$($s.watcher)|$([int]($s.ctx / 5))|$(if ($script:Share) { $script:Share[$s.sid] })|$($s.waitText)|$($s.level)|$($s.waitType)|$($s.ageBucket)|$($s.unread)|$($s.lifeText)|$($s.modelHint)|$(if ($s.noteStuck) { $s.noteStuck.at })|$($s.seenAt)" }   # seenAt folds the preview strip after viewing
  if ([IO.Directory]::Exists($HODIR)) { foreach ($pf0 in [IO.Directory]::GetFiles($HODIR, '*.pending')) { $ht = [IO.Path]::GetFileNameWithoutExtension($pf0); $parts += "ho|$ht|$((HandoverState $ht).exists)" } }   # the button turns into 審閱交接 as soon as the file is there
  $parts += "tidy|$($script:TidyItems.Count)"; $parts += "red|" + (($m.redItems | ForEach-Object { $_.key }) -join ','); $parts += "unread|$($m.unreadCount)"; $parts += "prev|$($m.prevCount)|$($m.prevLatest)"
  $parts += "timers|" + (($m.timers | ForEach-Object { "$($_.kind)|$($_.task)|$($_.text)|$($_.dueText)" }) -join ',')
  $parts += "relog|" + ((AcctRelogin).Keys -join ',')   # the 需要重登 cells follow relogin.cfg
  $parts += "plug|" + ((@(Invoke-ButlerHook $script:BPUi 'sig' @($m)) | ForEach-Object { "$($_.name)=$($_.value)" }) -join ',') + "|err|$(@($m.pluginErr.Keys) -join ',')|$(@($script:BPErr.Keys) -join ',')"   # plugin state changes must re-render
  return ($parts -join ';')
}
# every 5 min run butler-usage.ps1 hidden so each account's last figures get saved even if nobody asks.
function UsageSnap {
  $n = [long][DateTimeOffset]::UtcNow.ToUnixTimeSeconds(); if ($script:UsageSnapAt -and ($n - $script:UsageSnapAt) -lt 300) { return }; $script:UsageSnapAt = $n
  # butler-account -Sync first (keeps the owner's slot as fresh as the live login, undoes a window's .claude.json revert), then the usage snapshot
  $tq = "$PM\core\tools" -replace "'", "''"
  Start-Process powershell.exe -WindowStyle Hidden -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', "& '$tq\butler-account.ps1' -Sync | Out-Null; & '$tq\butler-usage.ps1' -Json | Out-Null; & '$tq\butler-session-env-clean.ps1' | Out-Null"
}
# 12-01 fix: butler-account.ps1 writes accounts\account-alert.txt ("epoch|text") when the user must know at once (a switch failed the
# login check and was undone; the shared login became a protected account without approval). Shown in red once per new alert.
function AcctAlertWatch {
  # no file at start-up = nothing seen yet (0), so the first alert ever written is shown; one already there at start-up is old news
  $p = "$LIVE\accounts\account-alert.txt"; if (-not [IO.File]::Exists($p)) { if ($null -eq $script:AcctAlertSeen) { $script:AcctAlertSeen = 0 }; return }
  $t = [IO.File]::GetLastWriteTimeUtc($p).Ticks; if ($null -eq $script:AcctAlertSeen) { $script:AcctAlertSeen = $t; return }
  if ($t -eq $script:AcctAlertSeen) { return }; $script:AcctAlertSeen = $t
  $s = [IO.File]::ReadAllText($p, $U8); $i = $s.IndexOf('|'); if ($i -ge 0) { $s = $s.Substring($i + 1) }; $s = $s.Trim()
  $zh = $s
  if ($s -match '^switch to (\S+) failed') { $script:RelogSig = ''; $zh = "切換到 $($Matches[1]) 失敗:它存的登入已經失效,已自動換回原帳號。底部 $($Matches[1]) 格會標橘色「⟳ 需要重登」,點它就能重新登入並切過去;自動換號會跳過它。" }
  elseif ($s -match 'protected account (\S+)') { $zh = "共用登入變成特殊帳號 $($Matches[1]),但沒有你的核准紀錄(有人在視窗裡打了 /login?)。請確認;要換回一般帳號就在控制台切換。" }
  elseif ($s -match '^account question in open windows: (.+)$') { $zh = "換帳號後有視窗被「屬於別的帳號」選單擋住,或缺少核可(缺的已自動補):$($Matches[1])。若畫面上還停在選單,選「Continue」即可接續;詳情在 switch.log。" }
  Flash $zh $true; Toast '帳號警示' $zh 'red'
}
# new-version notice: butler-update-check.ps1 runs hidden at most once a day (and again after the kit itself was updated) and
# writes coordination\live\update-check.json; this only reads that file once a minute. It never downloads or installs anything.
$UPDF = "$LIVE\update-check.json"; $script:Upd = $null; $script:UpdLookAt = 0; $script:UpdSpawnAt = 0; $script:UpdRunLook = 0
function KitVersion { try { $f = "$PM\VERSION"; if ([IO.File]::Exists($f)) { return [IO.File]::ReadAllText($f).Trim() } } catch {}; return '' }
function UpdateTick {
  $n = NowEpoch
  if ($script:UpdRunning) { if ($n -ge $script:UpdRunLook) { $script:UpdRunLook = $n + 2; UpdateRunTick }; return }
  if ($n -lt $script:UpdLookAt) { return }; $script:UpdLookAt = $n + 60
  if ($BUTLER.update_check -eq 'off') { if ($script:Upd) { $script:Upd = $null; ForceRender }; return }
  $j = $null; try { if ([IO.File]::Exists($UPDF)) { $j = [IO.File]::ReadAllText($UPDF, $U8) | ConvertFrom-Json } } catch {}
  $old = $(if ($script:Upd) { "$($script:Upd.latest)|$($script:Upd.newer)" } else { '' }); $script:Upd = $j
  if ($j -and "$($j.latest)|$($j.newer)" -ne $old) { ForceRender }
  # manual check (version label / 「檢查更新」): poll every 2 s until the json is newer than when the button was pressed
  if ($script:UpdManual) { $script:UpdLookAt = $n + 2; UpdManualTick $j $n; return }
  if ($script:ToGitRunning) { $script:UpdLookAt = $n + 2; ToGitTick; return }
  # a fresh console start re-checks when the last answer is over an hour old (a new release should not wait a day)
  $boot = -not $script:UpdBootDone; $script:UpdBootDone = $true
  $stale = (-not $j) -or (($n - [long]$j.checkedAt) -gt 86400) -or ([string]$j.current -ne (KitVersion)) -or ($boot -and ($n - [long]$j.checkedAt) -gt 3600)
  if ($stale -and ($n - $script:UpdSpawnAt) -gt 21600) { $script:UpdSpawnAt = $n; Start-Process powershell.exe -WindowStyle Hidden -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File',"$PM\core\tools\butler-update-check.ps1" }
}
function CheckUpdateNow {
  if ($BUTLER.update_check -eq 'off') { Flash '檢查新版已關閉(personal\butler.cfg 的 update_check=off)。' $true; return }
  if ($script:UpdManual) { Flash '正在檢查新版…'; return }
  $prev = 0L; try { if ([IO.File]::Exists($UPDF)) { $prev = [long](([IO.File]::ReadAllText($UPDF, $U8) | ConvertFrom-Json).checkedAt) } } catch {}
  $script:UpdManual = @{ at = (NowEpoch); prev = $prev }; $script:UpdSpawnAt = NowEpoch; $script:UpdLookAt = 0
  Start-Process powershell.exe -WindowStyle Hidden -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File',"$PM\core\tools\butler-update-check.ps1"
  Flash '正在檢查新版…'
}
function UpdManualTick($j, $n) {
  $m = $script:UpdManual
  if ($j -and [long]$j.checkedAt -gt $m.prev) {
    $script:UpdManual = $null; $script:Upd = $j; ForceRender
    if ($j.error) { Flash "檢查新版失敗:$($j.error)" $true; return }
    if ($j.newer) { UpdatePopup } else { UpToDatePopup $j }
    return
  }
  if ($n - $m.at -gt 60) { $script:UpdManual = $null; Flash '檢查新版沒有回應(60 秒);請確認網路後再試。' $true }
}
function UpToDatePopup($j) {
  $pp = Popup 'butler-kit 已是最新版' 520; $p = $pp.win; $root = $pp.root
  [void]$root.Children.Add((TB "目前 v$($j.current),剛剛查過,沒有更新的版本。" 14 $C.fg $true))
  $row = HStack; $row.HorizontalAlignment = 'Right'; $row.Margin = [Windows.Thickness]::new(0, 14, 0, 0)
  if ($j.source -ne 'git' -and $BUTLER.update_install -ne 'off') { [void]$row.Children.Add((Btn '改用 git 更新…' { $p.Close(); ToGitConfirm }.GetNewClosure() $false 12)) }
  [void]$row.Children.Add((Btn '關閉' { $p.Close() }.GetNewClosure() $true 12))
  [void]$root.Children.Add($row); [void]$p.ShowDialog()
}
# zip install -> git install in place (core\tools\butler-to-git.ps1). Explained first; runs hidden; result in coordination\live\to-git.json
$TOGITF = "$LIVE\to-git.json"; $script:ToGitRunning = $false; $script:ToGitAt = 0
function ToGitConfirm {
  $pp = Popup '改用 git 更新' 600; $p = $pp.win; $root = $pp.root
  foreach ($l in @(
      '把這份 zip 安裝接上 GitHub 上同一版的紀錄,之後按「更新」改用 git 拉新版。',
      '· 資料夾裡的檔案一個都不會改;personal\、任務資料、帳號照舊不動。',
      '· 接好後會列出和這一版不同的框架檔(= 你自己改過的)。git 更新遇到它們會先停下,不會像 zip 更新那樣直接蓋掉。',
      '· 需要 Git for Windows 與網路。失敗會自動還原成原本的 zip 安裝。')) { [void]$root.Children.Add((M (TB $l 13 $C.fg) 0 4 0 0)) }
  $row = HStack; $row.HorizontalAlignment = 'Right'; $row.Margin = [Windows.Thickness]::new(0, 14, 0, 0)
  [void]$row.Children.Add((Btn '取消' { $p.Close() }.GetNewClosure() $false 12))
  [void]$row.Children.Add((Btn '開始轉換' { $p.Close(); StartToGit }.GetNewClosure() $true 12))
  [void]$root.Children.Add($row); [void]$p.ShowDialog()
}
function StartToGit {
  if ($script:ToGitRunning) { Flash '正在轉換…'; return }
  try { if ([IO.File]::Exists($TOGITF)) { [IO.File]::Delete($TOGITF) } } catch {}
  $script:ToGitRunning = $true; $script:ToGitAt = NowEpoch; $script:UpdLookAt = 0
  Start-Process powershell.exe -WindowStyle Hidden -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File',"$PM\core\tools\butler-to-git.ps1"
  Flash '正在改成 git 更新…(在背景跑,完成會跳出結果)'
}
function ToGitTick {
  $j = $null; try { if ([IO.File]::Exists($TOGITF)) { $j = [IO.File]::ReadAllText($TOGITF, $U8) | ConvertFrom-Json } } catch {}
  if (-not $j -or $j.state -eq 'running') { if ((NowEpoch) - $script:ToGitAt -gt 180) { $script:ToGitRunning = $false; Flash '改用 git 更新沒有回應(3 分鐘);請稍後再試。' $true }; return }
  $script:ToGitRunning = $false
  $pp = Popup $(if ($j.state -eq 'ok') { '已改成 git 更新' } else { '沒有改成 git 更新' }) 620; $p = $pp.win; $root = $pp.root
  [void]$root.Children.Add((TB ([string]$j.message) 13.5 $(if ($j.state -eq 'ok') { $C.fg } else { $C.crit }) $true))
  $ch = @($j.changed); if ($ch.Count) {
    $sv = New-Object Windows.Controls.ScrollViewer; $sv.MaxHeight = 220; $sv.VerticalScrollBarVisibility = 'Auto'; $sv.Margin = [Windows.Thickness]::new(0, 8, 0, 0)
    $sv.Content = (TB ("和這一版不同的框架檔:`n" + ($ch -join "`n")) 12.5 $C.warn); [void]$root.Children.Add($sv)
  }
  $row = HStack; $row.HorizontalAlignment = 'Right'; $row.Margin = [Windows.Thickness]::new(0, 14, 0, 0)
  [void]$row.Children.Add((Btn '關閉' { $p.Close() }.GetNewClosure() $true 12)); [void]$root.Children.Add($row)
  if ($j.state -eq 'ok') { $script:UpdSpawnAt = 0; $script:UpdLookAt = 0; try { Start-Process powershell.exe -WindowStyle Hidden -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File',"$PM\core\tools\butler-update-check.ps1" } catch {} }
  [void]$p.ShowDialog()
}
function UpdatePopup {
  $u = $script:Upd; if (-not $u) { return }
  $pp = Popup "butler-kit 新版 v$($u.latest)" 560; $p = $pp.win; $root = $pp.root
  [void]$root.Children.Add((TB "目前 v$($u.current) → 最新 v$($u.latest)" 15 $C.fg $true))
  $how = $(if ($u.source -eq 'git') { "怎麼更新:在$($MgrName)窗說「更新管家工具」。$($MgrName)會先列出這次的變更,你說可以才會更新。" } else { '怎麼更新:下載新版 zip,再跑 setup.ps1 -Zip <新 zip 的路徑>(說明見 docs\how-to\update.md)。' })
  if ($BUTLER.update_install -eq 'off') { [void]$root.Children.Add((M (TB $how 13 $C.fg) 0 8 0 0)) }
  if ($u.notes) {
    $sv = New-Object Windows.Controls.ScrollViewer; $sv.MaxHeight = 260; $sv.VerticalScrollBarVisibility = 'Auto'; $sv.Margin = [Windows.Thickness]::new(0, 10, 0, 0)
    $sv.Content = (TB ([string]$u.notes) 12.5 $C.dim); [void]$root.Children.Add($sv)
  }
  # zip install: framework files you edited would be overwritten (git installs stop instead) - say so before the button
  if ($u.source -ne 'git') {
    $mf = $null; try { $mf = (& "$PM\core\tools\butler-manifest.ps1" -Check) | ConvertFrom-Json } catch {}
    if ($mf -and @($mf.changed).Count) {
      $ch = @($mf.changed); $list = ($ch | Select-Object -First 8) -join '、'; if ($ch.Count -gt 8) { $list += " 等 $($ch.Count) 個" }
      [void]$root.Children.Add((M (TB "⚠ 你改過 $($ch.Count) 個框架檔:$list。zip 更新會換成新版(舊檔先備份到 tmp\update-backup\)。想保留:改做成插件(docs\how-to\customize.md),或先按「改用 git 更新…」,之後更新遇到改過的檔會停下、不會蓋掉。" 12.5 $C.warn) 0 10 0 0))
    }
  }
  $can = ($BUTLER.update_install -ne 'off')
  if ($can) {
    $what = $(if ($u.source -eq 'git') { '按「更新」會:確認核心檔沒有被改過 → git pull --ff-only → 重新安裝 → 健檢。' } else { '按「更新」會:從版本頁下載 zip → 核對 SHA256 與版本號 → 備份會被覆蓋的舊檔到 tmp\update-backup\ → 放入新檔 → 重新安裝 → 健檢。' })
    [void]$root.Children.Add((M (TB "$what 你的 personal\、任務資料、帳號都不會動。下載或核對失敗:什麼都不改。重新安裝失敗:自動退回舊版,確認退回成功才會說成功。健檢發現的問題:列出來給你修,新版照樣留著。工作窗可以開著,更新完會問你要不要重開控制台。想手動更新:看 docs\how-to\update.md。" 12.5 $C.dim) 0 10 0 0))
  }
  [void]$root.Children.Add((M (TB '不會自己更新,一定要你按。不想再收到提醒:在 personal\butler.cfg 加一行 update_check=off。' 12 $C.dim) 0 10 0 0))
  $row = HStack; $row.HorizontalAlignment = 'Right'; $row.Margin = [Windows.Thickness]::new(0, 14, 0, 0)
  $url = [string]$u.url
  if ($url -match '^https://github\.com/') { [void]$row.Children.Add((Btn '看版本說明頁' { Start-Process $url }.GetNewClosure() $false 12)) }
  if ($u.source -ne 'git' -and $BUTLER.update_install -ne 'off') { [void]$row.Children.Add((Btn '改用 git 更新…' { $p.Close(); ToGitConfirm }.GetNewClosure() $false 12)) }
  [void]$row.Children.Add((Btn '關閉' { $p.Close() }.GetNewClosure() $false 12))
  if ($can) {
    $busy = $script:UpdRunning
    $ub = Btn $(if ($busy) { '更新中…' } else { "更新到 v$($u.latest)" }) { $p.Close(); StartUpdate }.GetNewClosure() $true 12
    $ub.IsEnabled = -not $busy; [void]$row.Children.Add($ub)
  }
  [void]$root.Children.Add($row); [void]$p.ShowDialog()
}
# one-click update: butler-update.ps1 runs hidden and writes coordination\live\update-run.json; UpdateTick watches it every 2 s
$UPDRUN = "$LIVE\update-run.json"; $script:UpdRunning = $false; $script:UpdRunAt = 0
function StartUpdate {
  if ($script:UpdRunning) { Flash '更新已經在跑了。'; return }
  try { if ([IO.File]::Exists($UPDRUN)) { [IO.File]::Delete($UPDRUN) } } catch {}
  $script:UpdRunning = $true; $script:UpdRunAt = NowEpoch; $script:UpdLookAt = 0
  Start-Process powershell.exe -WindowStyle Hidden -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "$PM\core\tools\butler-update.ps1"
  Flash '開始更新 butler-kit…(在背景跑,完成後會跳出結果)'
}
function UpdateRunTick {
  $j = $null; try { if ([IO.File]::Exists($UPDRUN)) { $j = [IO.File]::ReadAllText($UPDRUN, $U8) | ConvertFrom-Json } } catch {}
  if (-not $j) { if ((NowEpoch) - $script:UpdRunAt -gt 120) { $script:UpdRunning = $false; Flash '更新程式沒有回報(兩分鐘內沒有開始);請稍後再試,或看 docs\how-to\update.md 手動更新。' $true }; return }
  if ($j.state -eq 'running') { Flash "更新中:$($j.step)"; return }
  $script:UpdRunning = $false
  try { Start-Process powershell.exe -WindowStyle Hidden -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "$PM\core\tools\butler-update-check.ps1" } catch {}
  UpdateResultPopup $j
}
function UpdateResultPopup($j) {
  # four plain outcomes: updated / updated but needs fixing / went back (checked) / going back failed
  $ok = ($j.state -in 'ok', 'warn')
  $title = switch ($true) {
    ($j.state -eq 'ok') { 'butler-kit 更新完成'; break }
    ($j.state -eq 'warn') { 'butler-kit 已更新,但有地方要修'; break }
    ($j.state -eq 'nothing') { 'butler-kit 已是最新版'; break }
    ($j.outcome -eq 'rolledback') { 'butler-kit 更新失敗,已退回舊版'; break }
    ($j.outcome -eq 'rollback_failed') { 'butler-kit 更新失敗,退回也失敗'; break }
    default { 'butler-kit 沒有更新(什麼都沒改)' }
  }
  $pp = Popup $title 580; $p = $pp.win; $root = $pp.root
  $col = $(if ($j.state -in 'ok', 'nothing') { $C.fg } elseif ($j.state -eq 'warn') { $C.warn } else { $C.crit })
  [void]$root.Children.Add((TB ([string]$j.message) 13.5 $col $true))
  if ($j.state -eq 'warn') { [void]$root.Children.Add((M (TB '新版已經裝好,不需要退回。上面列的項目修好前,相關功能可能不正常;可以把這個視窗的內容貼給管家請它處理。' 12.5 $C.dim) 0 8 0 0)) }
  if ($j.outcome -eq 'rollback_failed') { [void]$root.Children.Add((M (TB '這是唯一需要馬上處理的情況:控制台和新開的窗可能不正常。照上面的修法做,或請管家看紀錄。' 12.5 $C.crit) 0 8 0 0)) }
  if ($j.backup -and $j.state -ne 'ok') { [void]$root.Children.Add((M (TB "備份:$($j.backup)" 12 $C.dim) 0 8 0 0)) }
  [void]$root.Children.Add((M (TB "完整紀錄:$($j.log)" 12 $C.dim) 0 6 0 0))
  if ($ok) { [void]$root.Children.Add((M (TB "控制台要重開才會用新版。已開著的$($MgrName)窗與工作窗不用關;之後新開的窗就是新版。" 12.5 $C.dim) 0 10 0 0)) }
  $row = HStack; $row.HorizontalAlignment = 'Right'; $row.Margin = [Windows.Thickness]::new(0, 14, 0, 0)
  $lf = [string]$j.log
  if ($lf -and [IO.File]::Exists($lf)) { [void]$row.Children.Add((Btn '看紀錄' { Start-Process notepad.exe -ArgumentList ('"' + $lf + '"') }.GetNewClosure() $false 12)) }
  if ($ok) { [void]$row.Children.Add((Btn '稍後再重開' { $p.Close() }.GetNewClosure() $false 12)); [void]$row.Children.Add((Btn '現在重開控制台' { $p.Close(); RestartConsole }.GetNewClosure() $true 12)) }
  else { [void]$row.Children.Add((Btn '關閉' { $p.Close() }.GetNewClosure() $true 12)) }
  [void]$root.Children.Add($row); [void]$p.ShowDialog()
}
function RestartConsole {
  # a hidden helper waits for this console to exit (single-instance check), then starts the new one
  $exe = "$PM\core\tools\butler-live.exe"
  $start = $(if ([IO.File]::Exists($exe)) { "Start-Process '$exe'" } else { "Start-Process powershell.exe -WindowStyle Hidden -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-STA','-File','$PM\core\tools\butler-live-ui.ps1'" })
  Start-Process powershell.exe -WindowStyle Hidden -ArgumentList '-NoProfile', '-Command', "Wait-Process -Id $PID -Timeout 60 -ErrorAction SilentlyContinue; $start"
  $win.Close()
}
function Tick {
  try {
    if ([IO.File]::Exists($STOP)) { [IO.File]::Delete($STOP); $mini.Close(); $win.Close(); return }
    $sh = $script:Worker.Shared
    if ($sh.Err) { Flash "背景更新錯誤:$($sh.Err)" $true }
    if ($sh.Seq -ne $script:RenderedSeq -and $sh.Model) {
      if (MouseHeld) { return }   # try again next second
      $m = $sh.Model; try { TrackUsage $m } catch {}; try { EvTrack $m } catch {}; try { TidyCheck } catch {}; $sig = "$(RenderSig $m)|$(EvSig)|cx$(Butler-CodexOn)"   # a Codex login made outside the console swaps "+ Codex" for the Codex cells
      $script:Model = $m; $script:RenderedSeq = $sh.Seq
      try { CloseTick $m } catch { Flash "close: $($_.Exception.Message)" $true }
      if ($sig -ne $script:RenderedSig) { $script:RenderedSig = $sig; Render }
      else { $ClockT.Text = "$($m.sessions.Count) 個視窗 · 最後更新 $((Get-Date).ToString('HH:mm:ss')) · 每 $Interval 秒更新(背景 $($sh.TookMs) ms)"; if ($mini.IsVisible) { RenderMini } }
      try { AlertPass $m } catch { Flash "alert: $($_.Exception.Message)" $true }
      try { if (Get-Command SlackPass -ErrorAction SilentlyContinue) { SlackPass $m } } catch { Flash "slack: $($_.Exception.Message)" $true }
      try { if (Get-Command BoardPass -ErrorAction SilentlyContinue) { BoardPass $m } } catch { Flash "board: $($_.Exception.Message)" $true }
      [void](Invoke-ButlerHook $script:BPUi 'tick' @($m))   # plugins: once per new model (errors go to the 插件錯誤 segment)
      try { if (Get-Command WakePass -ErrorAction SilentlyContinue) { WakePass $m } } catch { Flash "wake: $($_.Exception.Message)" $true }
      try { if (Get-Command DeregPass -ErrorAction SilentlyContinue) { DeregPass $m } } catch { Flash "dereg: $($_.Exception.Message)" $true }
      try { AutoGone $m } catch { Flash "autogone: $($_.Exception.Message)" $true }
  try { UsageSnap } catch {}
      try { AcctAlertWatch } catch {}
      try { ReloginWatchPass } catch { Flash "relogin: $($_.Exception.Message)" $true }
      try { LimitWatch $m } catch { Flash "limitwatch: $($_.Exception.Message)" $true }
      try { AutoAcct $m } catch { Flash "autoacct: $($_.Exception.Message)" $true }
      try { NoteStuckWatch $m } catch { Flash "notestuck: $($_.Exception.Message)" $true }
    }
    try { MgrRestartTick } catch { Flash "mgr-restart: $($_.Exception.Message)" $true }
    try { if (Get-Command Mascot-Poll -ErrorAction SilentlyContinue) { Mascot-Poll } } catch {}
    try { UpdateTick } catch {}
    MaybeSpawnCollector
  } catch {
    Flash "error: $($_.Exception.Message) @ $($_.InvocationInfo.ScriptLineNumber)" $true
    try { [IO.File]::AppendAllText("$PM\tmp\butler-live-ui.log", "$((Get-Date).ToString('MM-dd HH:mm:ss')) $($_.Exception.Message) @ L$($_.InvocationInfo.ScriptLineNumber)`n", $U8) } catch {}
  }
}
$timer = New-Object Windows.Threading.DispatcherTimer; $timer.Interval = [TimeSpan]::FromSeconds(1); $timer.Add_Tick({ Tick }.GetNewClosure())
# NOTE: a `$script:` assignment inside a .GetNewClosure block lands in the closure's own module scope, not this script's
# (that left $script:Worker null and the rail empty on ) — so the worker is started/stopped through functions.
function StartWorker { $script:Worker = Start-ModelWorker $Interval }
# Ctrl+Alt+M (batch 2): bring the panel up and dock the first waiting window (skips the manager)
function HotkeyJump {
  try {
    if ($mini.IsVisible) { RestoreFull } else { $win.Show(); $win.WindowState = 'Normal'; [void]$win.Activate() }
    $m = $script:Model; if (-not $m) { return }
    $w = $m.wait | Where-Object { $_.task -ne $MgrName } | Select-Object -First 1
    if ($w) { MarkSeen $w.sid; if (Get-Command Stage-Dock -ErrorAction SilentlyContinue) { Stage-Dock $w.task } else { FocusTask $w.task }; UpdateStageLabels } else { Flash '目前沒有在等你的窗。' }
  } catch { Flash "hotkey: $($_.Exception.Message)" $true }
}
function StopWorker { Stop-ModelWorker $script:Worker; $script:Worker = $null }
$win.Add_Deactivated({ $script:AwayFrom = NowEpoch })
$win.Add_Activated({ $n = NowEpoch; if ($script:AwayFrom -and ($n - $script:AwayFrom) -ge $AwayMin * 60 -and (EvSince $script:AwayFrom).Count) { $script:AwayBand = @{ from = $script:AwayFrom; to = $n }; ForceRender }; $script:AwayFrom = 0 })
$win.Add_Loaded({ try { Snapshot 'recovery' | Out-Null } catch {}; if (Get-Command Alert-Init -ErrorAction SilentlyContinue) { Alert-Init $win; try { [void](Alert-RegisterHotkey $win { HotkeyJump }) } catch {} }; try { if (Get-Command Mascot-Init -ErrorAction SilentlyContinue) { Mascot-Init } } catch { try { [IO.File]::AppendAllText("$PM\tmp\butler-live-ui.log", "$((Get-Date).ToString('MM-dd HH:mm:ss')) mascot init: $($_.Exception.Message)`n", $U8) } catch {} }; StartWorker; $timer.Start(); if ([IO.File]::Exists($MODEF) -and [IO.File]::ReadAllText($MODEF).Trim() -eq 'mini') { GoMini } })
$win.Add_Closed({ $timer.Stop(); StopWorker; [void](Invoke-ButlerHook $script:BPUi 'close' @());if (Get-Command Mascot-Close -ErrorAction SilentlyContinue) { Mascot-Close }; try { $mini.Close() } catch {}; if ([IO.File]::Exists($PIDF)) { [IO.File]::Delete($PIDF) } })
$app = New-Object Windows.Application; $app.ShutdownMode = 'OnMainWindowClose'; $app.MainWindow = $win
[void]$app.Run($win)
