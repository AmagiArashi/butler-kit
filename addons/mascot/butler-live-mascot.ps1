# butler-live-mascot.ps1 - desktop mascot that replaces the Windows toast while the control panel runs.
# Behaviour:
#   - Codex-drawn character, always on the desktop (bottom-right, draggable); panel not running -> butler-toast.ps1 falls back to the native toast.
#   - Click = MAXIMISE the panel and dock that window into its stage (the manager window is only switched to).
#   - Several windows waiting: a LIST CARD mirrors the panel's 等你 list (one row per window, same order: red first, longest wait
#     first), top row with its text, up to 3 more rows, "還有 N 件". The card stays open (✕ collapses it until something new
#     arrives). A window leaving the list (= the user answered it; the hook marks it busy) shows "✔ 已處理 · 下一件 →"; the
#     next one is docked only when clicked (never switch windows on its own while the user may be typing).
#   - Notices about something NOT in the list (quota, ctx, dead window, close flow, account switch) show as a notice strip above
#     the list; a notice for a window that IS in the list only highlights that row (no duplicate bubble).
#   Mascot-Init                         once, from $win.Loaded (after butler-live-alerts.ps1)
#   Mascot-Say $lvl $title $body $task  lvl = red / yellow / info. Returns $true when the mascot took it (caller skips the toast)
#   Mascot-Poll                         every Tick: list sync + notices butler-toast.ps1 dropped in coordination/live/mascot/*.json
# Images: addons/mascot/skins/<skin>/{idle,alert,wait,happy}.png (skins: ragdoll / orange / human). Settings: tmp/butler-live-mascot.cfg.
# Saved as UTF-8 WITH BOM (PowerShell 5.1).

$script:MascotImgDir = "$PSScriptRoot\skins"   # addons\mascot\skins\<skin>\*.png
$script:MascotCfgF = "$PM\tmp\butler-live-mascot.cfg"
$script:MascotOnF = "$PM\tmp\butler-live-mascot.on"          # heartbeat for butler-toast.ps1: fresh mtime = mascot is taking notices
$script:MascotQDir = "$PM\coordination\live\mascot"
$script:MascotSkins = [ordered]@{ ragdoll = '布偶貓'; orange = '橘白貓'; human = '人類管家' }
$script:MascotSizes = [ordered]@{ 120 = '小'; 150 = '中'; 190 = '大' }
$script:MascotCfg = @{ skin = 'ragdoll'; size = 150; right = 0; bottom = 0; hideUntil = 0; enabled = 1; hidden = 0 }
# enabled = desktop character on/off (panel keeps running; switch on the panel's top bar);
# hidden = only a small paw stays, click it to bring the character back (no time limit). Either one -> notices go to the Windows toast.
$script:MascotToastOffF = "$PM\tmp\butler-toast.off"   # exists = native Windows toast switched off (butler-toast.ps1 drops the notice)
$script:MascotPanelBtn = $null; $script:ToastPanelBtn = $null
$script:MascotQ = New-Object System.Collections.ArrayList   # notices (not-in-list events)
$script:MascotCur = $null
$script:MascotWin = $null
$script:MascotImgCache = @{}
$script:MascotBeatAt = 0
$script:MascotHappyUntil = 0
$script:MascotSoundAt = 0
$script:MascotRows = @()            # current list rows
$script:MascotPrev = $null          # task ids at the last sync ($null = not synced yet: no sound for what is already waiting at start-up)
$script:MascotCollapsed = $false
$script:MascotNext = $null          # @{ task; gone; until }
$script:MascotPing = @{ task = ''; until = 0 }
$script:MascotListSig = ''
$script:MascotListMax = 4

function Mascot-Log($s) { try { [IO.File]::AppendAllText("$PM\tmp\butler-live-ui.log", "$((Get-Date).ToString('MM-dd HH:mm:ss')) mascot: $s`n", $U8) } catch {} }

function Mascot-LoadCfg {
  try {
    if ([IO.File]::Exists($script:MascotCfgF)) {
      foreach ($l in [IO.File]::ReadAllLines($script:MascotCfgF)) {
        $i = $l.IndexOf('='); if ($i -le 0) { continue }; $k = $l.Substring(0, $i).Trim(); $v = $l.Substring($i + 1).Trim()
        if ($k -eq 'skin' -and $script:MascotSkins.Contains($v)) { $script:MascotCfg.skin = $v }
        elseif ($k -in 'size', 'right', 'bottom', 'hideUntil', 'enabled', 'hidden') { $n = $v -as [double]; if ($null -ne $n) { $script:MascotCfg[$k] = $n } }
      }
    }
  } catch {}
}
function Mascot-SaveCfg {
  try { $c = $script:MascotCfg; [IO.File]::WriteAllText($script:MascotCfgF, "skin=$($c.skin)`nsize=$($c.size)`nright=$([int]$c.right)`nbottom=$([int]$c.bottom)`nhideUntil=$([long]$c.hideUntil)`nenabled=$([int]$c.enabled)`nhidden=$([int]$c.hidden)`n", $U8) } catch {}
}

function Mascot-Img($expr) {
  $skin = $script:MascotCfg.skin
  foreach ($e in @($expr, 'idle')) {
    $key = "$skin|$e"
    if ($script:MascotImgCache.ContainsKey($key)) { return $script:MascotImgCache[$key] }
    $f = Join-Path $script:MascotImgDir "$skin\$e.png"
    if (-not [IO.File]::Exists($f)) { continue }
    try {
      $bi = New-Object Windows.Media.Imaging.BitmapImage; $bi.BeginInit(); $bi.CacheOption = 'OnLoad'; $bi.UriSource = [Uri]$f; $bi.DecodePixelHeight = 380; $bi.EndInit(); $bi.Freeze()
      $script:MascotImgCache[$key] = $bi; return $bi
    } catch { Mascot-Log "load $f : $($_.Exception.Message)" }
  }
  return $null
}

function Mascot-Active { return ($script:MascotWin -and [int]$script:MascotCfg.enabled -eq 1 -and [int]$script:MascotCfg.hidden -eq 0) }
function Mascot-Cut($s, $n) { $t = ([string]$s -replace '[\r\n]+', ' ' -replace '^\s*#+\s*', '' -replace '\s{2,}', ' ').Trim(); if ($t.Length -gt $n) { $t = $t.Substring(0, $n) + '…' }; return $t }
# one sound per 5 s at most (a window entering the list and its hook toast arrive together)
function Mascot-Sound($red) {
  $now = NowEpoch; if (($now - $script:MascotSoundAt) -lt 5) { return }; $script:MascotSoundAt = $now
  try { if ($red) { [Media.SystemSounds]::Exclamation.Play() } else { [Media.SystemSounds]::Asterisk.Play() } } catch {}
}

function Mascot-Init {
  Mascot-LoadCfg
  try { if (-not [IO.Directory]::Exists($script:MascotQDir)) { [IO.Directory]::CreateDirectory($script:MascotQDir) | Out-Null } } catch {}
  $w = New-Object Windows.Window
  $w.WindowStyle = 'None'; $w.AllowsTransparency = $true; $w.Background = [Windows.Media.Brushes]::Transparent; $w.Topmost = $true
  $w.ShowInTaskbar = $false; $w.ResizeMode = 'NoResize'; $w.SizeToContent = 'WidthAndHeight'; $w.ShowActivated = $false; $w.Title = "$($MgrName)控制台(角色)"
  $w.FontFamily = New-Object Windows.Media.FontFamily 'Microsoft JhengHei UI, Segoe UI'
  $root = New-Object Windows.Controls.StackPanel; $root.HorizontalAlignment = 'Right'
  $script:MascotShake = New-Object Windows.Media.TranslateTransform; $root.RenderTransform = $script:MascotShake

  # ---- card (notice strip + list) ----
  $bb = New-Object Windows.Controls.Border; $bb.CornerRadius = [Windows.CornerRadius]::new(10); $bb.BorderThickness = [Windows.Thickness]::new(2)
  $bb.Padding = [Windows.Thickness]::new(12, 8, 10, 8); $bb.Margin = [Windows.Thickness]::new(0, 0, 0, 4); $bb.Width = 320; $bb.Cursor = [Windows.Input.Cursors]::Hand
  $bb.Background = (Br $C.sur); $bb.Visibility = 'Collapsed'; $bb.HorizontalAlignment = 'Right'
  $bb.Effect = New-Object Windows.Media.Effects.DropShadowEffect -Property @{ BlurRadius = 10; ShadowDepth = 2; Opacity = 0.5 }
  $bb.Add_MouseLeftButtonDown({ param($s, $e) if ($e.Handled) { return }; $e.Handled = $true; Mascot-Open })
  $card = New-Object Windows.Controls.StackPanel

  # notice strip
  $ng = New-Object Windows.Controls.Grid
  $c0 = New-Object Windows.Controls.ColumnDefinition; $c1 = New-Object Windows.Controls.ColumnDefinition; $c1.Width = [Windows.GridLength]::Auto
  $ng.ColumnDefinitions.Add($c0); $ng.ColumnDefinitions.Add($c1)
  $sp = New-Object Windows.Controls.StackPanel
  $script:MascotTitle = TB '' 13 $C.fg $true; $script:MascotBody = TB '' 12 $C.fg; $script:MascotBody.Margin = [Windows.Thickness]::new(0, 3, 0, 0)
  $script:MascotHint = TB '' 11 $C.dim; $script:MascotHint.Margin = [Windows.Thickness]::new(0, 4, 0, 0)
  [void]$sp.Children.Add($script:MascotTitle); [void]$sp.Children.Add($script:MascotBody); [void]$sp.Children.Add($script:MascotHint)
  $x = TB '✕' 12 $C.dim $true $false; $x.Margin = [Windows.Thickness]::new(8, -2, 0, 0); $x.VerticalAlignment = 'Top'; $x.ToolTip = '收起這則'
  $x.Add_MouseLeftButtonDown({ param($s, $e) $e.Handled = $true; Mascot-Dismiss })
  [Windows.Controls.Grid]::SetColumn($x, 1); [void]$ng.Children.Add($sp); [void]$ng.Children.Add($x)
  $ng.Visibility = 'Collapsed'; $script:MascotNoticeBox = $ng; [void]$card.Children.Add($ng)
  $sep = New-Object Windows.Controls.Border; $sep.Height = 1; $sep.Background = (Br $C.line); $sep.Margin = [Windows.Thickness]::new(0, 7, 0, 7); $sep.Visibility = 'Collapsed'
  $script:MascotSep = $sep; [void]$card.Children.Add($sep)

  # list
  $lp = New-Object Windows.Controls.StackPanel; $lp.Visibility = 'Collapsed'
  $hg = New-Object Windows.Controls.Grid
  $h0 = New-Object Windows.Controls.ColumnDefinition; $h1 = New-Object Windows.Controls.ColumnDefinition; $h1.Width = [Windows.GridLength]::Auto
  $hg.ColumnDefinitions.Add($h0); $hg.ColumnDefinitions.Add($h1)
  $script:MascotHead = TB '' 13 $C.warn $true $false; [void]$hg.Children.Add($script:MascotHead)
  $lx = TB '✕' 12 $C.dim $true $false; $lx.Margin = [Windows.Thickness]::new(8, -2, 0, 0); $lx.ToolTip = '關閉通知面板(有新的件進來會再打開;右鍵選單可再打開)'
  $lx.Add_MouseLeftButtonDown({ param($s, $e) $e.Handled = $true; $script:MascotCollapsed = $true; Mascot-Render })
  [Windows.Controls.Grid]::SetColumn($lx, 1); [void]$hg.Children.Add($lx)
  [void]$lp.Children.Add($hg)
  $script:MascotNextTB = TB '' 12 $C.ok $true; $script:MascotNextTB.Margin = [Windows.Thickness]::new(0, 5, 0, 0); $script:MascotNextTB.Visibility = 'Collapsed'
  $script:MascotNextTB.Add_MouseLeftButtonDown({ param($s, $e) $e.Handled = $true; if ($script:MascotNext) { Mascot-OpenTask $script:MascotNext.task } })
  [void]$lp.Children.Add($script:MascotNextTB)
  $script:MascotRowsSP = New-Object Windows.Controls.StackPanel; $script:MascotRowsSP.Margin = [Windows.Thickness]::new(0, 4, 0, 0); [void]$lp.Children.Add($script:MascotRowsSP)
  $script:MascotFoot = TB '' 11 $C.dim; $script:MascotFoot.Margin = [Windows.Thickness]::new(0, 5, 0, 0); [void]$lp.Children.Add($script:MascotFoot)
  $script:MascotListBox = $lp; [void]$card.Children.Add($lp)

  $bb.Child = $card; $script:MascotBubble = $bb; [void]$root.Children.Add($bb)

  # ---- character + badge ----
  $cg = New-Object Windows.Controls.Grid; $cg.HorizontalAlignment = 'Right'
  $im = New-Object Windows.Controls.Image; $im.Height = $script:MascotCfg.size; $im.Cursor = [Windows.Input.Cursors]::Hand
  [Windows.Media.RenderOptions]::SetBitmapScalingMode($im, 'HighQuality')
  $im.Add_MouseLeftButtonDown({ param($s, $e) $e.Handled = $true; Mascot-DragOrClick })
  $script:MascotImage = $im; [void]$cg.Children.Add($im)
  $script:MascotFallback = TB '🐱' 60 $C.fg $false $false; $script:MascotFallback.Visibility = 'Collapsed'
  $script:MascotFallback.Add_MouseLeftButtonDown({ param($s, $e) $e.Handled = $true; Mascot-DragOrClick })
  [void]$cg.Children.Add($script:MascotFallback)
  $bd = New-Object Windows.Controls.Border; $bd.CornerRadius = [Windows.CornerRadius]::new(11); $bd.MinWidth = 22; $bd.Height = 22; $bd.Padding = [Windows.Thickness]::new(6, 0, 6, 0)
  $bd.HorizontalAlignment = 'Left'; $bd.VerticalAlignment = 'Top'; $bd.BorderThickness = [Windows.Thickness]::new(2); $bd.BorderBrush = [Windows.Media.Brushes]::White; $bd.Visibility = 'Collapsed'; $bd.IsHitTestVisible = $false
  $script:MascotBadgeTB = TB '' 12 '#ffffff' $true $false; $script:MascotBadgeTB.HorizontalAlignment = 'Center'; $script:MascotBadgeTB.VerticalAlignment = 'Center'; $bd.Child = $script:MascotBadgeTB
  $script:MascotBadge = $bd; [void]$cg.Children.Add($bd)
  $ph = TB '📱' 18 $C.fg $false $false; $ph.HorizontalAlignment = 'Right'; $ph.VerticalAlignment = 'Top'; $ph.IsHitTestVisible = $false; $ph.Visibility = 'Collapsed'
  $ph.ToolTip = '推手機開著'; $script:MascotPhone = $ph; [void]$cg.Children.Add($ph)   # Slack phase 1: reminder that the phone switch is on
  [void]$root.Children.Add($cg)
  $script:MascotCharGrid = $cg
  # hidden mode: only this paw stays (click = show the character again; right-click menu still works)
  $paw = TB '🐾' 24 $C.fg $false $false; $paw.Opacity = 0.55; $paw.Cursor = [Windows.Input.Cursors]::Hand; $paw.HorizontalAlignment = 'Right'; $paw.Visibility = 'Collapsed'
  $paw.ToolTip = "$($MgrName)角色已隱藏(提醒改用 Windows 通知)· 點一下顯示"
  $paw.Add_MouseLeftButtonDown({ param($s, $e) $e.Handled = $true; Mascot-SetHidden $false })
  $script:MascotPaw = $paw; [void]$root.Children.Add($paw)

  $w.Content = $root
  $w.ContextMenu = Mascot-Menu
  $w.Add_SizeChanged({ Mascot-Place })
  $script:MascotInfoTimer = New-Object Windows.Threading.DispatcherTimer; $script:MascotInfoTimer.Add_Tick({ $script:MascotInfoTimer.Stop(); Mascot-Dismiss })
  $script:MascotWin = $w
  Mascot-ApplyMode
  Mascot-Render
  if ([int]$script:MascotCfg.enabled -eq 1) { $w.Show() }
  Mascot-Beat $true
  # panel top-bar switches (the character itself may be off, so they live on the panel)
  try {
    $ta = $win.FindName('TopActions')
    if ($ta) {
      $script:MascotPanelBtn = Tog-Btn (Mascot-PanelBtnText) { Mascot-ToggleEnabled }   # no GetNewClosure: $script: inside one points at the closure's own module
      $script:MascotPanelBtn.ToolTip = "桌面$($MgrName)角色開/關(控制台照常運作;關掉時提醒改用 Windows 通知)"
      $script:ToastPanelBtn = Tog-Btn (Mascot-ToastBtnText) { Mascot-ToggleToast }
      $script:ToastPanelBtn.ToolTip = 'Windows 原生通知開/關(角色關閉或隱藏時,提醒走這裡;關掉就只剩控制台畫面)'
      [void]$ta.Children.Insert(0, $script:ToastPanelBtn); [void]$ta.Children.Insert(0, $script:MascotPanelBtn)
    }
  } catch { Mascot-Log "panel buttons: $($_.Exception.Message)" }
}

function Mascot-ToastOn { return -not [IO.File]::Exists($script:MascotToastOffF) }
function Mascot-ToggleEnabled { Mascot-SetEnabled ([int]$script:MascotCfg.enabled -ne 1) }
function Mascot-ToggleToast { Mascot-SetToast (-not (Mascot-ToastOn)) }
function Mascot-PanelBtnText { if ([int]$script:MascotCfg.enabled -ne 1) { '🐱 桌面角色:關' } elseif ([int]$script:MascotCfg.hidden -eq 1) { '🐱 桌面角色:隱藏中' } else { '🐱 桌面角色:開' } }
function Mascot-ToastBtnText { if (Mascot-ToastOn) { '🔔 Windows 通知:開' } else { '🔔 Windows 通知:關' } }
function Mascot-UiRefresh {
  try { if ($script:MascotPanelBtn) { Tog-Set $script:MascotPanelBtn (Mascot-PanelBtnText) } } catch {}
  try { if ($script:ToastPanelBtn) { Tog-Set $script:ToastPanelBtn (Mascot-ToastBtnText) } } catch {}
}
# character vs paw vs nothing
function Mascot-ApplyMode {
  $hid = ([int]$script:MascotCfg.hidden -eq 1)
  $script:MascotCharGrid.Visibility = $(if ($hid) { 'Collapsed' } else { 'Visible' })
  $script:MascotPaw.Visibility = $(if ($hid) { 'Visible' } else { 'Collapsed' })
  if ($hid) { $script:MascotBubble.Visibility = 'Collapsed' }
}
function Mascot-SetHidden($h) {
  $script:MascotCfg.hidden = $(if ($h) { 1 } else { 0 }); $script:MascotCfg.hideUntil = 0; Mascot-SaveCfg
  $script:MascotInfoTimer.Stop(); Mascot-ApplyMode; $script:MascotListSig = ''; Mascot-Render; Mascot-Beat $true; Mascot-UiRefresh
  Mascot-Log "hidden=$($script:MascotCfg.hidden)"
}
function Mascot-SetEnabled($on) {
  $script:MascotCfg.enabled = $(if ($on) { 1 } else { 0 }); Mascot-SaveCfg
  try { if ($on) { Mascot-ApplyMode; Mascot-Render; $script:MascotWin.Show() } else { $script:MascotInfoTimer.Stop(); $script:MascotWin.Hide() } } catch {}
  Mascot-Beat $true; Mascot-UiRefresh
  Mascot-Log "enabled=$($script:MascotCfg.enabled)"
}
function Mascot-SetToast($on) {
  try { if ($on) { if ([IO.File]::Exists($script:MascotToastOffF)) { [IO.File]::Delete($script:MascotToastOffF) } } else { [IO.File]::WriteAllText($script:MascotToastOffF, "off`n") } } catch { Mascot-Log "toast switch: $($_.Exception.Message)" }
  Mascot-UiRefresh
}

function Mascot-Menu {
  $cm = New-Object Windows.Controls.ContextMenu
  $hd = New-Object Windows.Controls.MenuItem; $hd.Header = '換角色'
  foreach ($k in $script:MascotSkins.Keys) {
    $mi = New-Object Windows.Controls.MenuItem; $mi.Header = $script:MascotSkins[$k]; $mi.Tag = $k; $mi.IsCheckable = $true; $mi.IsChecked = ($k -eq $script:MascotCfg.skin)
    $mi.Add_Click({ param($s, $e) Mascot-SetSkin $s.Tag }); [void]$hd.Items.Add($mi)
  }
  [void]$cm.Items.Add($hd)
  $sz = New-Object Windows.Controls.MenuItem; $sz.Header = '大小'
  foreach ($kv in $script:MascotSizes.GetEnumerator()) {   # int keys: $od[120] would index by POSITION (null) -> empty labels
    $k = [int]$kv.Key; $mi = New-Object Windows.Controls.MenuItem; $mi.Header = $kv.Value; $mi.Tag = $k; $mi.IsCheckable = $true; $mi.IsChecked = ($k -eq [int]$script:MascotCfg.size)
    $mi.Add_Click({ param($s, $e) Mascot-SetSize $s.Tag }); [void]$sz.Items.Add($mi)
  }
  [void]$cm.Items.Add($sz)
  [void]$cm.Items.Add((New-Object Windows.Controls.Separator))
  if (Get-Command Slack-SetPush -ErrorAction SilentlyContinue) {
    $a = New-Object Windows.Controls.MenuItem; $a.Header = '📱 推手機(Slack 私訊)'; $a.IsCheckable = $true; $a.IsChecked = (Slack-PushOn)
    $a.Add_Click({ param($s, $e) Slack-SetPush $s.IsChecked }); $script:MascotPushMI = $a; [void]$cm.Items.Add($a)
    $script:MascotPushSep = New-Object Windows.Controls.Separator; [void]$cm.Items.Add($script:MascotPushSep); if (Get-Command Slack-Vis -ErrorAction SilentlyContinue) { Slack-Vis }   # Slack 沒啟用就不列
  }
  $a = New-Object Windows.Controls.MenuItem; $a.Header = '開控制台(放到最大)'; $a.Add_Click({ Mascot-ShowPanel }); [void]$cm.Items.Add($a)
  $a = New-Object Windows.Controls.MenuItem; $a.Header = '關閉通知面板'; $a.Add_Click({ Mascot-ToggleCollapse }); $script:MascotFoldMI = $a; [void]$cm.Items.Add($a)
  $cm.Add_Opened({ Mascot-MenuRefresh })   # headers / checks follow the current state (push can be switched from the panel too)
  $a = New-Object Windows.Controls.MenuItem; $a.Header = '回到右下角'; $a.Add_Click({ $script:MascotCfg.right = 0; $script:MascotCfg.bottom = 0; Mascot-SaveCfg; Mascot-Place }); [void]$cm.Items.Add($a)
  [void]$cm.Items.Add((New-Object Windows.Controls.Separator))
  $a = New-Object Windows.Controls.MenuItem; $a.Header = '隱藏角色(只留 🐾,提醒改用 Windows 通知)'; $a.Add_Click({ Mascot-SetHidden ([int]$script:MascotCfg.hidden -ne 1) }); $script:MascotHideMI = $a; [void]$cm.Items.Add($a)
  $a = New-Object Windows.Controls.MenuItem; $a.Header = "關閉$($MgrName)角色(控制台照常運作;從控制台上方「🐱 桌面角色」打開)"; $a.Add_Click({ Mascot-SetEnabled $false }); [void]$cm.Items.Add($a)
  return $cm
}

function Mascot-Place {
  $w = $script:MascotWin; if (-not $w -or $w.ActualWidth -le 0) { return }
  $wa = [Windows.SystemParameters]::WorkArea
  $r = $script:MascotCfg.right; $b = $script:MascotCfg.bottom
  if ($r -le 0 -or $b -le 0) { $r = $wa.Right - 16; $b = $wa.Bottom - 4 }
  $vl = [Windows.SystemParameters]::VirtualScreenLeft; $vt = [Windows.SystemParameters]::VirtualScreenTop
  $vr = $vl + [Windows.SystemParameters]::VirtualScreenWidth; $vb = $vt + [Windows.SystemParameters]::VirtualScreenHeight
  if ($r -gt $vr -or $r - 40 -lt $vl -or $b -gt $vb + 4 -or $b - 40 -lt $vt) { $r = $wa.Right - 16; $b = $wa.Bottom - 4 }   # saved corner is off-screen (monitor removed)
  $w.Left = $r - $w.ActualWidth; $w.Top = $b - $w.ActualHeight
}

function Mascot-DragOrClick {
  $w = $script:MascotWin; $l0 = $w.Left; $t0 = $w.Top
  try { $w.DragMove() } catch {}
  if ([math]::Abs($w.Left - $l0) + [math]::Abs($w.Top - $t0) -gt 4) {
    $script:MascotCfg.right = $w.Left + $w.ActualWidth; $script:MascotCfg.bottom = $w.Top + $w.ActualHeight; Mascot-SaveCfg
  } else { Mascot-Open }
}

function Mascot-SetSkin($k) { $script:MascotCfg.skin = [string]$k; Mascot-SaveCfg; $script:MascotWin.ContextMenu = Mascot-Menu; Mascot-SetFace }
function Mascot-SetSize($n) { $script:MascotCfg.size = [int]$n; Mascot-SaveCfg; $script:MascotImage.Height = [int]$n; $script:MascotFallback.FontSize = [math]::Round([int]$n * 0.4); $script:MascotWin.ContextMenu = Mascot-Menu }

# ---- list rows from the panel model (same order as the panel's 等你 list) ----
function Mascot-WaitRows {
  $out = @(); $m = $script:Model; if (-not $m) { return ,$out }
  foreach ($s in @($m.wait)) {
    if (-not $s -or -not $s.task) { continue }
    $kind = if ($s.level -eq 'red') { 'red' } elseif ($s.waitType -and $s.waitType -ne 'external') { 'yellow' } else { 'idle' }
    $label = switch ($s.waitType) { 'perm' { '等權限' } 'decide' { '需你決定' } default { '等你' } }
    if ($s.level -eq 'red' -and $s.waitType -ne 'perm') { $label = "$label(紅)" }
    $out += [pscustomobject]@{ task = [string]$s.task; sid = $s.sid; kind = $kind; label = $label; min = [int]$s.waitMin; text = (Mascot-Cut $s.waitText 70) }
  }
  return ,$out
}
function Mascot-KindColor($k) { switch ($k) { 'red' { return $C.crit } 'yellow' { return $C.warn } default { return $C.dim } } }

# every Tick: diff the list, sound / un-collapse on arrivals, "下一件" on departures, then render
function Mascot-SyncList {
  $rows = Mascot-WaitRows; $now = NowEpoch
  $tasks = @($rows | ForEach-Object { $_.task })
  if ($null -ne $script:MascotPrev) {
    $new = @($tasks | Where-Object { $script:MascotPrev -notcontains $_ })
    $gone = @($script:MascotPrev | Where-Object { $tasks -notcontains $_ })
    if ($new.Count) {
      $script:MascotCollapsed = $false
      $red = @($rows | Where-Object { $new -contains $_.task -and $_.kind -eq 'red' }).Count -gt 0
      Mascot-Sound $red
      if ($red) { Mascot-Shake }
    }
    if ($gone.Count) {
      $script:MascotHappyUntil = $now + 3
      if ($rows.Count) { $script:MascotNext = @{ task = $rows[0].task; gone = $gone[0]; until = $now + 30 } } else { $script:MascotNext = $null }
    }
  }
  $script:MascotPrev = $tasks
  # a notice whose window has since joined the list: the row covers it
  for ($i = $script:MascotQ.Count - 1; $i -ge 0; $i--) { if ($script:MascotQ[$i].task -and $tasks -contains $script:MascotQ[$i].task) { $script:MascotQ.RemoveAt($i) } }
  if ($script:MascotCur -and $script:MascotCur.task -and $tasks -contains $script:MascotCur.task) { $script:MascotCur = $null; Mascot-Next }
  if ($script:MascotNext -and ($script:MascotNext.until -le $now -or $tasks -notcontains $script:MascotNext.task)) { $script:MascotNext = $null }
  if ($script:MascotPing.until -le $now) { $script:MascotPing = @{ task = ''; until = 0 } }
  $script:MascotRows = $rows
  Mascot-Render
}

function Mascot-Render {
  if (-not $script:MascotWin) { return }
  $rows = @($script:MascotRows); $n = $rows.Count
  $stage = ''; try { $stage = [string]$script:StageTask } catch {}
  $sig = "$($script:MascotCollapsed)|$($script:MascotNext.task)|$($script:MascotPing.task)|$stage|" + (($rows | ForEach-Object { "$($_.task):$($_.kind):$($_.min):$($_.text)" }) -join ';')
  if ($sig -ne $script:MascotListSig) {
    $script:MascotListSig = $sig
    $script:MascotRowsSP.Children.Clear()
    if ($n -gt 0) {
      $script:MascotHead.Text = "有 $n 件在等你"
      $script:MascotHead.Foreground = (Br $(if (@($rows | Where-Object { $_.kind -eq 'red' }).Count) { $C.crit } else { $C.warn }))
      $nx = $script:MascotNext
      if ($nx) { $script:MascotNextTB.Text = "✔ $($nx.gone) 已處理 · 下一件:$($nx.task) →"; $script:MascotNextTB.Visibility = 'Visible' } else { $script:MascotNextTB.Visibility = 'Collapsed' }
      $i = 0
      foreach ($r in $rows) {
        if ($i -ge $script:MascotListMax) { break }
        $hl = ($nx -and $nx.task -eq $r.task) -or ($script:MascotPing.task -eq $r.task)
        $rb = New-Object Windows.Controls.Border; $rb.Tag = $r.task; $rb.Cursor = [Windows.Input.Cursors]::Hand; $rb.CornerRadius = [Windows.CornerRadius]::new(5)
        $rb.Padding = [Windows.Thickness]::new(6, 3, 6, 3); $rb.Margin = [Windows.Thickness]::new(0, 1, 0, 1); $rb.BorderThickness = [Windows.Thickness]::new(3, 0, 0, 0)
        $rb.BorderBrush = (Br (Mascot-KindColor $r.kind)); $rb.Background = $(if ($hl) { Br $C.sur2 } else { [Windows.Media.Brushes]::Transparent })
        $rb.ToolTip = $(if ($r.task -eq $MgrName) { "點:控制台放到最大並切到$($MgrName)窗" } else { "點:控制台放到最大並停靠 $($r.task)" })
        $rb.Add_MouseLeftButtonDown({ param($s, $e) $e.Handled = $true; Mascot-OpenTask ([string]$s.Tag) })
        $st = New-Object Windows.Controls.StackPanel
        $l1 = New-Object Windows.Controls.TextBlock; $l1.TextTrimming = 'CharacterEllipsis'; $l1.FontSize = $(if ($i -eq 0) { 13 } else { 12 })
        $r1 = New-Object Windows.Documents.Run $r.task; $r1.FontWeight = 'Bold'; $r1.Foreground = (Br $C.fg); [void]$l1.Inlines.Add($r1)
        $r2 = New-Object Windows.Documents.Run "  $($r.label) · $($r.min) 分"; $r2.Foreground = (Br (Mascot-KindColor $r.kind)); [void]$l1.Inlines.Add($r2)
        if ($stage -and $stage -eq $r.task) { $r3 = New-Object Windows.Documents.Run '  ▣停靠中'; $r3.Foreground = (Br $C.info); [void]$l1.Inlines.Add($r3) }
        [void]$st.Children.Add($l1)
        if ($i -eq 0 -and $r.text) { $l2 = TB $r.text 11 $C.dim; $l2.LineHeight = 15; $l2.LineStackingStrategy = 'BlockLineHeight'; $l2.MaxHeight = 30; $l2.TextTrimming = 'CharacterEllipsis'; $l2.Margin = [Windows.Thickness]::new(0, 1, 0, 0); [void]$st.Children.Add($l2) }
        $rb.Child = $st; [void]$script:MascotRowsSP.Children.Add($rb); $i++
      }
      $more = $n - [math]::Min($n, $script:MascotListMax)
      $script:MascotFoot.Text = $(if ($more -gt 0) { "還有 $more 件 · " } else { '' }) + '點一列 = 控制台放到最大並停靠'
    }
  }
  $listOn = ($n -gt 0 -and -not $script:MascotCollapsed)
  $noteOn = ([bool]$script:MascotCur -and -not $script:MascotCollapsed)
  $script:MascotListBox.Visibility = $(if ($listOn) { 'Visible' } else { 'Collapsed' })
  $script:MascotNoticeBox.Visibility = $(if ($noteOn) { 'Visible' } else { 'Collapsed' })
  $script:MascotSep.Visibility = $(if ($listOn -and $noteOn) { 'Visible' } else { 'Collapsed' })
  $script:MascotBubble.Visibility = $(if (($listOn -or $noteOn) -and [int]$script:MascotCfg.hidden -ne 1) { 'Visible' } else { 'Collapsed' })
  $anyRed = @($rows | Where-Object { $_.kind -eq 'red' }).Count -gt 0
  $bc = if (($noteOn -and $script:MascotCur.lvl -eq 'red') -or ($listOn -and $anyRed)) { $C.crit } elseif ($listOn -or ($noteOn -and $script:MascotCur.lvl -eq 'yellow')) { $C.warn } else { $C.info }
  $script:MascotBubble.BorderBrush = (Br $bc)
  # badge
  try { if ($script:MascotPhone) { $script:MascotPhone.Visibility = $(if ((Get-Command Slack-PushOn -ErrorAction SilentlyContinue) -and (Slack-PushOn)) { 'Visible' } else { 'Collapsed' }) } } catch {}
  if ($n -gt 0) { $script:MascotBadgeTB.Text = "$n"; $script:MascotBadge.Background = (Br $(if ($anyRed) { $C.crit } else { $C.warn })); $script:MascotBadge.Visibility = 'Visible' } else { $script:MascotBadge.Visibility = 'Collapsed' }
  Mascot-SetFace
}

# expression: red notice/row -> alert; happy for a moment after something was handled; yellow -> wait; info notice -> happy
function Mascot-SetFace {
  $now = NowEpoch; $rows = @($script:MascotRows); $cur = $script:MascotCur
  $expr = 'idle'; $tip = "$($MgrName)控制台:點我把控制台放到最大;右鍵換角色 / 大小 / 隱藏"
  if (($cur -and $cur.lvl -eq 'red') -or @($rows | Where-Object { $_.kind -eq 'red' }).Count) { $expr = 'alert' }
  elseif ($script:MascotHappyUntil -gt $now) { $expr = 'happy' }
  elseif ($rows.Count -or ($cur -and $cur.lvl -eq 'yellow')) { $expr = 'wait' }
  elseif ($cur) { $expr = 'happy' }
  if ($rows.Count) { $tip = "有 $($rows.Count) 件在等你 — 點我把控制台放到最大並停靠 $(if ($script:MascotNext) { $script:MascotNext.task } else { $rows[0].task })" }
  $sig = "$($script:MascotCfg.skin)|$expr|$tip"; if ($sig -eq $script:MascotFaceSig) { return }; $script:MascotFaceSig = $sig
  $img = Mascot-Img $expr
  if ($img) { $script:MascotImage.Source = $img; $script:MascotImage.Visibility = 'Visible'; $script:MascotFallback.Visibility = 'Collapsed' }
  else { $script:MascotImage.Visibility = 'Collapsed'; $script:MascotFallback.Visibility = 'Visible' }
  $script:MascotImage.ToolTip = $tip; $script:MascotFallback.ToolTip = $tip
  $script:MascotFace = $expr
}

function Mascot-Say($lvl, $title, $body, $task = '') {
  if (-not (Mascot-Active)) { return $false }
  $lvl = $(if ($lvl -in 'red', 'yellow') { $lvl } else { 'info' })
  # a window already in the list: highlight its row instead of a second bubble
  # (read the model directly: AlertPass runs before this Tick's list sync, so the cached rows may not have the window yet)
  if ($task -and (@(Mascot-WaitRows | ForEach-Object { $_.task }) -contains [string]$task)) {
    $script:MascotPing = @{ task = [string]$task; until = (NowEpoch) + 20 }; $script:MascotCollapsed = $false
    Mascot-Sound ($lvl -eq 'red'); if ($lvl -eq 'red') { Mascot-Shake }
    Mascot-Render; return $true
  }
  $n = [pscustomobject]@{ lvl = $lvl; title = [string]$title; body = [string]$body; task = [string]$task; at = (NowEpoch) }
  foreach ($q in @($script:MascotQ) + @($script:MascotCur)) { if ($q -and $q.title -eq $n.title -and $q.task -eq $n.task) { return $true } }   # same notice already queued / showing
  $cur = $script:MascotCur
  if ($cur -and $n.lvl -eq 'red' -and $cur.lvl -ne 'red') {   # red jumps ahead of a showing yellow/info
    $script:MascotQ.Insert(0, $cur); $script:MascotQ.Insert(0, $n); $script:MascotCur = $null; Mascot-Next; return $true
  }
  $script:MascotCollapsed = $false   # a new notice reopens a folded card (same rule as a new list row)
  if ($n.lvl -eq 'red') { $i = 0; while ($i -lt $script:MascotQ.Count -and $script:MascotQ[$i].lvl -eq 'red') { $i++ }; $script:MascotQ.Insert($i, $n) } else { [void]$script:MascotQ.Add($n) }
  if (-not $cur) { Mascot-Next } else { Mascot-ShowCur $false }   # refresh the "還有 N 則" counter
  return $true
}

function Mascot-Next {
  $script:MascotInfoTimer.Stop()
  if ($script:MascotQ.Count -eq 0) { $script:MascotCur = $null; Mascot-Render; return }
  $script:MascotCur = $script:MascotQ[0]; $script:MascotQ.RemoveAt(0)
  Mascot-ShowCur $true
}

function Mascot-ShowCur($fresh) {
  $n = $script:MascotCur; if (-not $n) { return }
  $col = switch ($n.lvl) { 'red' { $C.crit } 'yellow' { $C.warn } default { $C.info } }
  $script:MascotTitle.Text = $n.title; $script:MascotTitle.Foreground = (Br $col)
  $script:MascotBody.Text = $n.body; $script:MascotBody.Visibility = $(if ($n.body) { 'Visible' } else { 'Collapsed' })
  $h = if ($n.task) { if ($n.task -eq $MgrName) { "點這裡:控制台放到最大並切到$($MgrName)窗" } else { "點這裡:控制台放到最大並停靠 $($n.task)" } } else { '點這裡:控制台放到最大' }
  if ($script:MascotQ.Count) { $h += " · 還有 $($script:MascotQ.Count) 則" }
  $script:MascotHint.Text = $h
  Mascot-Render
  if ($fresh) {
    Mascot-Sound ($n.lvl -eq 'red')
    if ($n.lvl -eq 'red') { Mascot-Shake }
    elseif ($n.lvl -eq 'info') { $script:MascotInfoTimer.Interval = [TimeSpan]::FromSeconds(10); $script:MascotInfoTimer.Start() }   # red / yellow stay until handled
  }
}

function Mascot-Shake {
  try {
    $a = New-Object Windows.Media.Animation.DoubleAnimationUsingKeyFrames; $a.Duration = [Windows.Duration]::new([TimeSpan]::FromMilliseconds(700))
    $i = 0; foreach ($v in 0, -9, 9, -7, 7, -4, 4, 0) { [void]$a.KeyFrames.Add((New-Object Windows.Media.Animation.LinearDoubleKeyFrame $v, ([Windows.Media.Animation.KeyTime]::FromTimeSpan([TimeSpan]::FromMilliseconds($i * 100))))); $i++ }
    $script:MascotShake.BeginAnimation([Windows.Media.TranslateTransform]::XProperty, $a)
  } catch {}
}

function Mascot-Dismiss {
  $was = $script:MascotCur
  if ($was -and $was.lvl -eq 'red' -and $script:MascotQ.Count -eq 0) { $script:MascotHappyUntil = (NowEpoch) + 3 }
  Mascot-Next
}
function Mascot-ClearAll { $script:MascotQ.Clear(); $script:MascotCur = $null; $script:MascotCollapsed = $true; Mascot-Next }   # used by Hide only (the toast takes over)
# used to DELETE the notices and offered no way back. Now it only folds the card; the same item reopens it.
function Mascot-HasContent { return (@($script:MascotRows).Count -gt 0 -or [bool]$script:MascotCur) }
function Mascot-ToggleCollapse {
  if ($script:MascotCollapsed) {
    $script:MascotCollapsed = $false
    if ($script:MascotCur -and $script:MascotCur.lvl -eq 'info') { $script:MascotInfoTimer.Interval = [TimeSpan]::FromSeconds(10); $script:MascotInfoTimer.Start() }
  } else { $script:MascotInfoTimer.Stop(); $script:MascotCollapsed = $true }
  Mascot-Render
}
function Mascot-MenuRefresh {
  try {
    $mi = $script:MascotFoldMI
    if ($mi) {
      $hid = ([int]$script:MascotCfg.hidden -eq 1)
      if ($hid) { $mi.Header = '通知面板(角色隱藏中)'; $mi.IsEnabled = $false }
      elseif ($script:MascotCollapsed -and (Mascot-HasContent)) { $mi.Header = '打開通知面板'; $mi.IsEnabled = $true }
      elseif (Mascot-HasContent) { $mi.Header = '關閉通知面板(有新的件會再打開)'; $mi.IsEnabled = $true }
      else { $mi.Header = '通知面板(目前沒有通知)'; $mi.IsEnabled = $false }
    }
    if ($script:MascotHideMI) { $script:MascotHideMI.Header = $(if ([int]$script:MascotCfg.hidden -eq 1) { '顯示角色' } else { '隱藏角色(只留 🐾,提醒改用 Windows 通知)' }) }
    if ($script:MascotPushMI -and (Get-Command Slack-PushOn -ErrorAction SilentlyContinue)) { $script:MascotPushMI.IsChecked = [bool](Slack-PushOn) }
  } catch { Mascot-Log "menu: $($_.Exception.Message)" }
}

# the panel opens MAXIMISED (setting WindowState 'Normal' shrank a maximised panel), then the issue's window is docked.
function Mascot-ShowPanel {
  try {
    if ($mini -and $mini.IsVisible) { RestoreFull }
    $win.Show(); $win.WindowState = 'Maximized'; [void]$win.Activate(); $win.UpdateLayout()
  } catch { Mascot-Log "panel: $($_.Exception.Message)" }
}

# maximise the panel and dock $task (the manager window is only switched to; it never joins the stage rotation, user)
function Mascot-OpenTask($task) {
  Mascot-ShowPanel
  if (-not $task) { return }
  try {
    $m = $script:Model
    if ($m) { foreach ($s in @($m.wait) + @($m.active)) { if ($s -and $s.task -eq $task -and $s.sid) { try { MarkSeen $s.sid } catch {}; break } } }
    if ($task -eq $MgrName) { FocusTask $MgrName }
    elseif (Get-Command Stage-Dock -ErrorAction SilentlyContinue) { Stage-Dock $task } else { FocusTask $task }
    try { UpdateStageLabels } catch {}
  } catch { Mascot-Log "open: $($_.Exception.Message)" }
  if ($script:MascotPing.task -eq $task) { $script:MascotPing = @{ task = ''; until = 0 } }
  if ($script:MascotNext -and $script:MascotNext.task -eq $task) { $script:MascotNext = $null }
  Mascot-Render
}

# character / card background click: the notice's window first, then "下一件", then the top row; nothing -> just the panel
function Mascot-Open {
  $n = $script:MascotCur
  if ($n) { Mascot-OpenTask $n.task; Mascot-Dismiss; return }
  $script:MascotCollapsed = $false
  if ($script:MascotNext) { Mascot-OpenTask $script:MascotNext.task; return }
  $rows = @($script:MascotRows)
  if ($rows.Count) { Mascot-OpenTask $rows[0].task; return }
  Mascot-ShowPanel
}

# heartbeat file for butler-toast.ps1 (fresh = route to the mascot; missing / stale = native toast)
function Mascot-Beat($force = $false) {
  $now = NowEpoch; if (-not $force -and ($now - $script:MascotBeatAt) -lt 10) { return }
  $script:MascotBeatAt = $now
  try { if (Mascot-Active) { [IO.File]::WriteAllText($script:MascotOnF, "$now") } elseif ([IO.File]::Exists($script:MascotOnF)) { [IO.File]::Delete($script:MascotOnF) } } catch {}
}

function Mascot-Poll {
  if (-not $script:MascotWin) { return }
  $now = NowEpoch
  Mascot-Beat
  try { Mascot-SyncList } catch { Mascot-Log "list: $($_.Exception.Message) @ $($_.InvocationInfo.ScriptLineNumber)" }
  try {
    if ([IO.Directory]::Exists($script:MascotQDir)) {
      foreach ($f in [IO.Directory]::GetFiles($script:MascotQDir, '*.json')) {
        $o = $null; try { $o = [IO.File]::ReadAllText($f, $U8) | ConvertFrom-Json } catch {}
        try { [IO.File]::Delete($f) } catch {}
        if ($o -and ($now - [long]$o.at) -lt 600) { [void](Mascot-Say $o.lvl $o.title $o.body $o.task) }
      }
    }
  } catch { Mascot-Log "poll: $($_.Exception.Message)" }
}

function Mascot-Close { try { if ([IO.File]::Exists($script:MascotOnF)) { [IO.File]::Delete($script:MascotOnF) } } catch {}; try { if ($script:MascotWin) { $script:MascotWin.Close() } } catch {} }
