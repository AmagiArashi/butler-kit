# setup.ps1 - butler-kit 安裝 / 附屬功能 / 健檢 / 移除(v0.1.0)。PowerShell 5.1;本檔存成 UTF-8 有 BOM。
# 用法(在本資料夾):
#   powershell -NoProfile -ExecutionPolicy Bypass -File setup.ps1 -Ask              # 一題一題問(7 題),Enter = 預設
#   powershell -NoProfile -ExecutionPolicy Bypass -File setup.ps1 -Yes [選項]       # 不問,照參數與預設裝(請 Claude 代裝時用這個;不帶 -Ask 也一樣)
#   powershell -NoProfile -ExecutionPolicy Bypass -File setup.ps1 -Zip <zip> [-InstallDir C:\work\butler-kit] [選項]   # 從 zip 解壓到正確位置再安裝 / 更新
#   ... -Launch                                                                       # 安裝 + 健檢全過後,直接開管家與控制台
#   powershell -NoProfile -ExecutionPolicy Bypass -File setup.ps1 -WhatIf          # 只列出會做的事,不寫任何檔
#   powershell -NoProfile -ExecutionPolicy Bypass -File setup.ps1 -Addon gemini    # 附屬功能:slack / mascot / codex / gemini
#   powershell -NoProfile -ExecutionPolicy Bypass -File setup.ps1 -Doctor          # 健檢(唯讀)
#   powershell -NoProfile -ExecutionPolicy Bypass -File setup.ps1 -Uninstall       # 拿掉本工具加進設定檔的項目(資料保留)
# 選項:-ConfigDir <Claude 設定資料夾,預設 %USERPROFILE%\.claude>  -ProjectsRoot <專案資料夾,預設上一層>
#       -Projects a,b(只收這些資料夾;不給 = 全部有 .git 的)  -Model opus  -AutoSwitch on|off  -SwitchAt 100
#       -Protected 名1,名2(特殊帳號)  -ManagerName 管家  -NoExe(不編 exe)  -ForceStatusLine(已有別的狀態列也換成本工具的)
#       -History on|off(本機歷史庫,預設 off;見 docs\how-to\history.md)
# 設定檔合併規則:先備份 -> 只新增本工具的 hooks / statusLine / 權限 -> 其他設定一律保留 -> 加了什麼記在 personal\install-manifest.json,
#   -Uninstall 只拿掉記錄裡的項目。
[CmdletBinding(SupportsShouldProcess = $true)]
param(
  [string]$ConfigDir = '', [string]$ProjectsRoot = '', [string[]]$Projects = @(), [string]$Model = '',
  [ValidateSet('', 'on', 'off')][string]$AutoSwitch = '', [int]$SwitchAt = 0, [ValidateSet('', 'on', 'off')][string]$History = '', [string[]]$Protected = @(), [string]$ManagerName = '',
  [switch]$Ask, [switch]$Yes, [switch]$NoExe, [switch]$ForceStatusLine, [switch]$Launch,
  [string]$Zip = '', [string]$InstallDir = '',
  [ValidateSet('', 'slack', 'mascot', 'codex', 'gemini')][string]$Addon = '', [switch]$Doctor, [switch]$Uninstall
)
$ErrorActionPreference = 'Stop'
$Root = $PSScriptRoot
$VERSION = '0.0.0'; try { $VERSION = ([IO.File]::ReadAllText((Join-Path $Root 'VERSION'))).Trim() } catch {}   # 版本號只寫在 VERSION 檔(控制台的新版提醒也讀它)
$RootPosix = '/' + $Root.Substring(0, 1).ToLower() + ($Root.Substring(2) -replace '\\', '/')   # C:\x\y -> /c/x/y(Git Bash 形式)
$U8 = New-Object System.Text.UTF8Encoding($false)
$PM = $Root; . (Join-Path $Root 'core\tools\butler-config.ps1')   # 目前的 personal\butler.cfg(沒有就是預設值)
$Manifest = Join-Path $Root 'personal\install-manifest.json'
$Stamp = (Get-Date).ToString('yyyyMMdd-HHmmss')
if ($Yes) { $Ask = $false }   # -Yes = parameter mode (nobody can answer Read-Host when Claude runs the install)

function Say($t) { Write-Output $t }

# ===================== -Zip:解壓到正確位置,再用那裡的 setup.ps1 安裝 / 更新 =====================
# Windows「解壓縮全部」預設會多一層資料夾(…\butler-kit-v0.1.0\butler-kit\);這裡直接放到 -InstallDir(預設 C:\work\butler-kit)。
# personal\、任務資料、coordination\ 不在 zip 裡,覆蓋更新不會動到它們。
if ($Zip) {
  if (-not (Test-Path -LiteralPath $Zip)) { Write-Output "找不到 zip:$Zip"; exit 1 }
  if (-not $InstallDir) { $InstallDir = 'C:\work\butler-kit' }
  $InstallDir = [IO.Path]::GetFullPath([Environment]::ExpandEnvironmentVariables($InstallDir))
  Write-Output "從 zip 安裝:$Zip → $InstallDir"
  $unz = Join-Path $env:TEMP "butler-kit-unzip-$Stamp"
  Expand-Archive -LiteralPath $Zip -DestinationPath $unz -Force -WhatIf:$false   # temp unpack also in a dry run (the preview needs it)
  $kitSetup = Get-ChildItem $unz -Recurse -Filter 'setup.ps1' -File | Where-Object { Test-Path (Join-Path $_.DirectoryName 'core\tools\butler-config.ps1') } | Select-Object -First 1
  if (-not $kitSetup) { Write-Output 'zip 裡找不到 butler-kit(要有 setup.ps1 與 core\tools)。'; exit 1 }
  $fw = @{}
  foreach ($k in 'ConfigDir', 'ProjectsRoot', 'Projects', 'Model', 'AutoSwitch', 'SwitchAt', 'Protected', 'ManagerName', 'History', 'Ask', 'Yes', 'NoExe', 'ForceStatusLine', 'Launch') { if ($PSBoundParameters.ContainsKey($k)) { $fw[$k] = $PSBoundParameters[$k] } }
  # first install: projects default to the folder above $InstallDir; an update keeps what personal\butler.cfg already says
  if (-not $fw.ContainsKey('ProjectsRoot') -and -not (Test-Path (Join-Path $InstallDir 'personal\butler.cfg'))) { $fw['ProjectsRoot'] = Split-Path $InstallDir -Parent }
  if ($WhatIfPreference) {
    Write-Output "(預演)以下用暫存解壓版跑完整預演;正式安裝會放到 $InstallDir,路徑以那裡為準。"
    & $kitSetup.FullName @fw -WhatIf
    try { Remove-Item -LiteralPath $unz -Recurse -Force -WhatIf:$false } catch {}
    exit 0
  }
  if (-not (Test-Path $InstallDir)) { [void](New-Item -ItemType Directory -Path $InstallDir -Force) }
  Copy-Item (Join-Path $kitSetup.DirectoryName '*') $InstallDir -Recurse -Force
  try { Remove-Item -LiteralPath $unz -Recurse -Force } catch {}
  Write-Output "  已放到 $InstallDir"
  & (Join-Path $InstallDir 'setup.ps1') @fw
  exit $LASTEXITCODE
}
function Do-It($target, $what) { return $PSCmdlet.ShouldProcess($target, $what) }
function Ensure-Dir($p) { if (-not (Test-Path $p)) { if (Do-It $p 'create folder') { [void](New-Item -ItemType Directory -Path $p -Force) } } }
function Copy-IfMissing($fromRel, $toRel) {
  $s = Join-Path $Root $fromRel; $d = Join-Path $Root $toRel
  if (Test-Path $d) { Say "  保留(已存在):$toRel"; return }
  if (Do-It $d "copy from $fromRel") { Copy-Item $s $d -Recurse }
}
function Ask-Value($q, $def) {
  if (-not $Ask) { return $def }
  $a = Read-Host "$q [$def]"; if ([string]::IsNullOrWhiteSpace($a)) { return $def }; return $a.Trim()
}
function Read-Json($p) {
  if (-not (Test-Path $p)) { return (New-Object PSObject) }
  $t = [IO.File]::ReadAllText($p, $U8); if (-not $t.Trim()) { return (New-Object PSObject) }
  return ($t | ConvertFrom-Json)
}
function Write-Json($p, $o) { [IO.File]::WriteAllText($p, (ConvertTo-Json -InputObject $o -Depth 32), $U8) }
function Has-Prop($o, $n) { return ($null -ne $o -and @($o.PSObject.Properties.Name) -contains $n) }
function Load-Manifest {
  if (Test-Path $Manifest) { $m = Read-Json $Manifest } else { $m = New-Object PSObject }
  foreach ($k in 'hooks_added', 'permissions_added', 'files_added', 'skills_added', 'settings_backups') { if (-not (Has-Prop $m $k)) { $m | Add-Member -NotePropertyName $k -NotePropertyValue @() } }
  if (-not (Has-Prop $m 'statusline_added')) { $m | Add-Member -NotePropertyName statusline_added -NotePropertyValue $false }
  return $m
}
function Save-Manifest($m) {
  $m | Add-Member -NotePropertyName version -NotePropertyValue $VERSION -Force
  $m | Add-Member -NotePropertyName updated_at -NotePropertyValue ((Get-Date).ToString('yyyy-MM-dd HH:mm')) -Force
  if (Do-It $Manifest 'write install manifest') { Ensure-Dir (Split-Path $Manifest); Write-Json $Manifest $m }
}
function Backup-Settings($sp, $m) {
  if (-not (Test-Path $sp)) { return }
  $bk = "$sp.butler-bak-$Stamp"
  if (Do-It $bk 'backup settings.json') { Copy-Item $sp $bk -Force; Say "  已備份:$bk"; $m.settings_backups = @($m.settings_backups) + @($bk) }
}

# ===================== -Doctor(唯讀健檢) =====================
# Git Bash: hooks and the status line run in it. Look next to the git on PATH first (scoop / winget / per-user installs), then the usual places.
function Find-GitBash {
  $c = @(); if ($env:CLAUDE_CODE_GIT_BASH_PATH) { $c += $env:CLAUDE_CODE_GIT_BASH_PATH }
  foreach ($g in @(Get-Command git.exe -All -ErrorAction SilentlyContinue)) { $d = Split-Path $g.Source; foreach ($up in @($d, (Split-Path $d), (Split-Path (Split-Path $d)))) { if ($up) { $c += (Join-Path $up 'bin\bash.exe') } } }
  $c += @("$env:ProgramFiles\Git\bin\bash.exe", "${env:ProgramFiles(x86)}\Git\bin\bash.exe", "$env:LOCALAPPDATA\Programs\Git\bin\bash.exe", "$env:USERPROFILE\scoop\apps\git\current\bin\bash.exe")
  return ($c | Where-Object { $_ -and $_ -notmatch '\\System32\\' -and (Test-Path $_) } | Select-Object -First 1)
}
function Run-Doctor {
  $rows = New-Object System.Collections.Generic.List[object]
  function Add-Row($lvl, $item, $msg) { $rows.Add([pscustomobject]@{ 結果 = $lvl; 項目 = $item; 說明 = $msg }) }
  # -Doctor -ConfigDir <dir>: check that folder instead of the one in personal\butler.cfg (and say so)
  if ($ConfigDir) {
    $cdx = [IO.Path]::GetFullPath([Environment]::ExpandEnvironmentVariables($ConfigDir)).TrimEnd('\')
    if ($cdx -ine $BUTLER.claude_config_dir) { Add-Row 'INFO' '-ConfigDir' "檢查 $cdx(personal\butler.cfg 記的是 $($BUTLER.claude_config_dir),工具實際用的是後者)" }
    $BUTLER.claude_config_dir = $cdx; $BUTLER.claude_settings = Join-Path $cdx 'settings.json'
  }
  $bash = Find-GitBash
  if (-not $bash) { Add-Row 'FAIL' 'Git Bash' '找不到 Git 的 bash.exe(試過 PATH 上的 git 與常見安裝位置);hooks 與狀態列需要 Git for Windows' }
  else {
    Add-Row 'PASS' 'Git Bash' $bash
    foreach ($sh in 'butler-hook.sh', 'butler-statusline.sh') {
      $out = (& $bash -c ". '$RootPosix/core/tools/$sh' --print-root" 2>&1 | Out-String).Trim()
      if ($out -match [regex]::Escape($RootPosix)) { Add-Row 'PASS' "$sh 根目錄" $RootPosix } else { Add-Row 'FAIL' "$sh 根目錄" "印出:$out" }
      & $bash -n (Join-Path $Root "core\tools\$sh") 2>$null; if ($LASTEXITCODE -eq 0) { Add-Row 'PASS' "$sh 語法" 'bash -n OK' } else { Add-Row 'FAIL' "$sh 語法" 'bash -n 失敗' }
    }
  }
  $ce = Find-ClaudeExe
  if (-not $ce) { Add-Row 'FAIL' 'Claude Code' '找不到 claude(PATH 與 %USERPROFILE%\.local\bin 都沒有);請先安裝 Claude Code' }
  elseif ($ce -like '*.exe') { Add-Row 'PASS' 'Claude Code' $ce }
  else { Add-Row 'WARN' 'Claude Code' "$ce 是 npm 版:可以開窗,但控制台的關窗與存活偵測認的是 claude.exe;建議改用原生安裝版" }
  $cd = $BUTLER.claude_config_dir
  if (Test-Path $cd) { Add-Row 'PASS' 'Claude 設定資料夾' $cd } else { Add-Row 'WARN' 'Claude 設定資料夾' "$cd 不存在(第一次登入 Claude 後才會有)" }
  $sp = $BUTLER.claude_settings; $st = $null; try { $st = Read-Json $sp } catch { Add-Row 'FAIL' 'settings.json' "讀不了:$($_.Exception.Message)" }
  if ($st) {
    $want = (Read-Json (Join-Path $Root 'core\templates\settings\user-settings.hooks.json'))
    $miss = @()
    foreach ($ev in $want.hooks.PSObject.Properties.Name) {
      $cmds = @(); if ((Has-Prop $st 'hooks') -and (Has-Prop $st.hooks $ev)) { foreach ($g in @($st.hooks.$ev)) { foreach ($h in @($g.hooks)) { $cmds += [string]$h.command } } }
      if (-not ($cmds | Where-Object { $_ -like "*$RootPosix/core/tools/butler-hook.sh $ev*" })) { $miss += $ev }
    }
    if ($miss.Count) { Add-Row 'FAIL' 'hooks' "settings.json 沒有指向本資料夾的:$($miss -join ', ')(重跑 setup.ps1)" } else { Add-Row 'PASS' 'hooks' "$(@($want.hooks.PSObject.Properties.Name).Count) 個事件都指向本資料夾" }
    $slc = $(if (Has-Prop $st 'statusLine') { [string]$st.statusLine.command } else { '' })
    if ($slc -like "*$RootPosix/core/tools/butler-statusline.sh*") { Add-Row 'PASS' 'statusLine' '指向本資料夾' }
    elseif ($slc) { Add-Row 'FAIL' 'statusLine' "是別的狀態列($slc);控制台收不到心跳。要換:setup.ps1 -ForceStatusLine" }
    else { Add-Row 'FAIL' 'statusLine' '沒有設定(重跑 setup.ps1)' }
  }
  $bad = @(); $enc = @()
  foreach ($f in Get-ChildItem $Root -Recurse -Include *.ps1 -File | Where-Object { $_.FullName -notmatch '\\(\.git|tmp|coordination)\\' }) {
    $e = $null; [void][Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$null, [ref]$e); if ($e.Count) { $bad += $f.Name }
    $b = [IO.File]::ReadAllBytes($f.FullName); $bom = ($b.Length -ge 3 -and $b[0] -eq 0xEF -and $b[1] -eq 0xBB -and $b[2] -eq 0xBF)
    if (-not $bom -and ($b | Where-Object { $_ -gt 0x7F } | Select-Object -First 1)) { $enc += $f.Name }
  }
  if ($bad.Count) { Add-Row 'FAIL' '.ps1 語法' ($bad -join ', ') } else { Add-Row 'PASS' '.ps1 語法' 'ParseFile 全部 0 錯誤' }
  if ($enc.Count) { Add-Row 'FAIL' '.ps1 編碼' "有中文卻沒 BOM(PowerShell 5.1 會讀壞):$($enc -join ', ')" } else { Add-Row 'PASS' '.ps1 編碼' '含中文的檔都有 BOM' }
  foreach ($x in 'butler-live.exe', 'butler-note-watcher.exe') { if (Test-Path (Join-Path $Root "core\tools\$x")) { Add-Row 'PASS' $x '存在' } else { Add-Row 'WARN' $x '不存在(重跑 setup.ps1;沒有 note-watcher 時留言改在下一句帶入)' } }
  $miss = @(); foreach ($p in 'TASK_BOARD.md', 'ACTIVE_WINDOWS.md', 'PENDING_DECISIONS.md', 'VALIDATION_QUEUE.md', 'INBOX.md', 'DONE_ARCHIVE.md', 'coordination\live', 'reports\inbox', 'tasks', 'personal\butler.cfg', 'personal\projects.csv', '.claude\skills') { if (-not (Test-Path (Join-Path $Root $p))) { $miss += $p } }
  if ($miss.Count) { Add-Row 'FAIL' '執行資料' "缺:$($miss -join ', ')(重跑 setup.ps1)" } else { Add-Row 'PASS' '執行資料' 'SoT、coordination、reports、tasks、personal、skills 都在' }
  Add-Row 'INFO' '版本' "$VERSION · $(if (Test-Path (Join-Path $Root '.git')) { 'git clone 安裝' } else { 'zip 安裝' })(更新:控制台按「🆕 新版」→「更新」,或看 docs\how-to\update.md)"
  Add-Row 'INFO' '設定值' "管家名稱=$MgrName · model=$($BUTLER.default_model) · 自動換帳號=$($BUTLER.auto_switch) $($BUTLER.switch_at)%"
  $hOn = ([string]$BUTLER['history'] -eq 'on'); $hGit = [bool](Get-Command git.exe -ErrorAction SilentlyContinue)
  if ($hOn -and -not $hGit) { Add-Row 'WARN' '本機歷史庫' 'history=on 但找不到 git:不會存版本(裝 Git for Windows)' }
  else { Add-Row 'INFO' '本機歷史庫' "$(if ($hOn) { '開' } else { '關' })$(if (Test-Path (Join-Path $Root '.butler-history')) { ' · .butler-history 已建立' })(personal\butler.cfg 的 history=on;說明 docs\how-to\history.md)" }
  $rows | Format-Table -AutoSize -Wrap | Out-String -Width 200 | Write-Output
  if (@($rows | Where-Object { $_.結果 -eq 'FAIL' }).Count) { return 1 } else { return 0 }
}
if ($Doctor) { $rc = Run-Doctor; $rc | Where-Object { $_ -isnot [int] }; exit (@($rc | Where-Object { $_ -is [int] })[-1]) }

# ===================== -Uninstall =====================
if ($Uninstall) {
  if (-not (Test-Path $Manifest)) { Say "沒有 $Manifest:不知道本工具加過什麼,不動任何設定。"; exit 1 }
  $m = Load-Manifest; $sp = $BUTLER.claude_settings
  if (Test-Path $sp) {
    Backup-Settings $sp $m
    $st = Read-Json $sp; $gone = @()
    $added = @($m.hooks_added | ForEach-Object { [string]$_.command })
    if (Has-Prop $st 'hooks') {
      foreach ($ev in @($st.hooks.PSObject.Properties.Name)) {
        $keep = @()
        foreach ($g in @($st.hooks.$ev)) {
          $hs = @(@($g.hooks) | Where-Object { $added -notcontains [string]$_.command })
          if ($hs.Count -lt @($g.hooks).Count) { $gone += $ev }
          if ($hs.Count) { $g.hooks = $hs; $keep += $g }
        }
        if ($keep.Count) { $st.hooks.$ev = $keep } else { $st.hooks.PSObject.Properties.Remove($ev) }
      }
      if (-not @($st.hooks.PSObject.Properties).Count) { $st.PSObject.Properties.Remove('hooks') }
    }
    if ($m.statusline_added -and (Has-Prop $st 'statusLine') -and ([string]$st.statusLine.command -like "*$RootPosix/core/tools/butler-statusline.sh*")) {
      if ((Has-Prop $m 'statusline_prev') -and $m.statusline_prev) { $st.statusLine = $m.statusline_prev } else { $st.PSObject.Properties.Remove('statusLine') }
      $gone += 'statusLine'
    }
    if ((Has-Prop $st 'permissions') -and (Has-Prop $st.permissions 'allow')) {
      $pa = @($m.permissions_added); $st.permissions.allow = @(@($st.permissions.allow) | Where-Object { $pa -notcontains $_ }); if ($pa.Count) { $gone += 'permissions' }
    }
    if (Do-It $sp 'remove butler-kit entries') { Write-Json $sp $st }
    Say "已從 $sp 拿掉:$((@($gone) | Sort-Object -Unique) -join ', ')"
  }
  foreach ($f in @($m.files_added)) { if (Test-Path $f) { if (Do-It $f 'remove file added by butler-kit') { Remove-Item $f -Force; Say "已移除:$f" } } }
  foreach ($s in @($m.skills_added)) { $d = Join-Path $Root ".claude\skills\$s"; if (Test-Path $d) { if (Do-It $d 'remove skill') { Remove-Item $d -Recurse -Force } } }
  if (Do-It $Manifest 'mark uninstalled') { Move-Item $Manifest "$Manifest.uninstalled-$Stamp" }
  Say '資料(SoT、tasks、reports、coordination、personal)與帳號登入資料都沒動。'
  exit 0
}

# ===================== -Addon =====================
if ($Addon) {
  $m = Load-Manifest
  switch ($Addon) {
    'gemini' {
      if (-not (Get-Command gemini -ErrorAction SilentlyContinue)) { Say '⚠ 找不到 gemini 指令:先裝 Gemini CLI(npm install -g @google/gemini-cli)並登入一次,再回來跑這一步。' }
      $agDir = Join-Path $BUTLER.claude_config_dir 'agents'; $ag = Join-Path $agDir 'gemini.md'
      $txt = [IO.File]::ReadAllText((Join-Path $Root 'addons\gemini\agents\gemini.md'), $U8).Replace('{PM}', $Root)
      if ((Test-Path $ag) -and ([IO.File]::ReadAllText($ag, $U8) -ne $txt)) { if (Do-It $ag 'backup existing agent') { Copy-Item $ag "$ag.butler-bak-$Stamp"; Say '  已備份舊的 gemini.md' } }
      if (Do-It $ag 'install gemini agent') { Ensure-Dir $agDir; [IO.File]::WriteAllText($ag, $txt, $U8); if (@($m.files_added) -notcontains $ag) { $m.files_added = @($m.files_added) + @($ag) } }
      $rule = "PowerShell(powershell -NoProfile -File $Root\addons\gemini\gemini-ask.ps1:*)"
      $sp = $BUTLER.claude_settings; $st = Read-Json $sp
      if (-not (Has-Prop $st 'permissions')) { $st | Add-Member -NotePropertyName permissions -NotePropertyValue (New-Object PSObject) }
      if (-not (Has-Prop $st.permissions 'allow')) { $st.permissions | Add-Member -NotePropertyName allow -NotePropertyValue @() }
      if (@($st.permissions.allow) -notcontains $rule) {
        Backup-Settings $sp $m
        $st.permissions.allow = @(@($st.permissions.allow) + @($rule))
        if (Do-It $sp 'add gemini permission') { Ensure-Dir (Split-Path $sp); Write-Json $sp $st; $m.permissions_added = @($m.permissions_added) + @($rule) }
      }
      Say "gemini:agent 放在 $ag,允許清單加了 gemini-ask.ps1。之後在管家窗說「請 gemini 幫我讀…」即可。"
    }
    'slack' {
      $sd = Join-Path $env:USERPROFILE '.butler-slack'; Ensure-Dir $sd
      $bt = Test-Path (Join-Path $sd 'bot-token'); $at = Test-Path (Join-Path $sd 'app-token')   # 只看檔案在不在,不讀內容
      Say "slack:token 資料夾 $sd(bot-token:$(if ($bt) { '有' } else { '還沒放' }) · app-token:$(if ($at) { '有' } else { '還沒放' }))。"
      Say '  步驟見 docs\how-to\addon-slack.md;放好 token 後開控制台,頂列會出現「📱 推手機」等開關(預設關)。'
    }
    'mascot' { Say 'mascot:addons\mascot 在就會載入,不用安裝。控制台上方「🐱 桌面角色」開關;右鍵角色可換造型 / 大小 / 隱藏。' }
    'codex' {
      $cfgF = Join-Path $Root 'personal\butler.cfg'
      if (Test-Path $cfgF) {
        $ct = [IO.File]::ReadAllText($cfgF, $U8)
        if ($ct -notmatch '(?m)^show_codex=on') {
          if (Do-It $cfgF 'show Codex usage in the console') {
            $ct = ($ct -replace '(?m)^show_codex=.*(\r?\n)?', '').TrimEnd() + "`r`nshow_codex=on`r`n"
            [IO.File]::WriteAllText($cfgF, $ct, $U8); Say '  控制台會開始顯示 Codex 用量(personal\butler.cfg 的 show_codex=on;重開控制台生效)。'
          }
        }
      }
      if (-not (Get-Command codex -ErrorAction SilentlyContinue)) { Say '⚠ 找不到 codex 指令:先裝 Codex CLI 並登入。' }
      Say 'codex:在一般終端機執行一次  claude mcp add codex -s user -- codex mcp-server'
      Say '  (用隔離設定資料夾時,先 set CLAUDE_CONFIG_DIR=<該資料夾> 再執行)。primer 的 <!-- @include? codex --> 會自動帶入生圖規則。'
    }
  }
  Save-Manifest $m
  exit 0
}

# ===================== 安裝 =====================
Say "butler-kit $VERSION 安裝 · 根目錄 $Root($RootPosix)"
if ($Ask) { Say '一題一題問,直接按 Enter = 用括號裡的預設值。' }

# 題 0:Claude 設定資料夾
$cfgDefault = $(if ($ConfigDir) { $ConfigDir } else { $BUTLER.claude_config_dir })
$ConfigDir = Ask-Value '1/7 Claude 設定資料夾(試裝時填一個新的空資料夾)' $cfgDefault
# 題 1:專案資料夾
$prDefault = $(if ($ProjectsRoot) { $ProjectsRoot } elseif ($BUTLER.projects_root) { $BUTLER.projects_root } else { Split-Path $Root -Parent })
$ProjectsRoot = Ask-Value '2/7 你的專案都放在哪個資料夾?' $prDefault
# 題 2:管哪些專案(掃描有 .git 的子資料夾)
$found = @(); if (Test-Path $ProjectsRoot) { $found = @(Get-ChildItem $ProjectsRoot -Directory -ErrorAction SilentlyContinue | Where-Object { $_.FullName -ne $Root -and (Test-Path (Join-Path $_.FullName '.git')) }) }
if ($Projects.Count) { $pick = @($found | Where-Object { $Projects -contains $_.Name }) } else { $pick = $found }
if ($Ask -and $found.Count) {
  Say "3/7 找到 $($found.Count) 個專案:"; for ($i = 0; $i -lt $found.Count; $i++) { Say ("   {0,2}. {1}" -f ($i + 1), $found[$i].Name) }
  $a = Read-Host '   要管哪些?輸入編號(例 1,3)、all = 全部、none = 先不加 [all]'
  if ($a -match '^\s*none\s*$') { $pick = @() } elseif ($a -match '\d') { $pick = @(($a -split '[,\s]+') | Where-Object { $_ -match '^\d+$' } | ForEach-Object { $found[[int]$_ - 1] } | Where-Object { $_ }) }
} elseif ($Ask) { Say "3/7 $ProjectsRoot 底下沒找到有 .git 的資料夾;之後可在 personal\projects.csv 自己加。" }
if (-not $Ask -and -not $found.Count) { Say "  ⚠ $ProjectsRoot 底下沒有找到有 .git 的專案資料夾。專案放在別處就加 -ProjectsRoot <資料夾> 再跑一次,或之後在 personal\projects.csv 自己加。" }
# 題 3~5
$Model = Ask-Value '4/7 開新窗預設用哪個 model?(opus / sonnet)' $(if ($Model) { $Model } else { $BUTLER.default_model })
$AutoSwitch = Ask-Value '5/7 帳號用完時自動換到別的帳號?(on / off)' $(if ($AutoSwitch) { $AutoSwitch } else { $BUTLER.auto_switch })
$swDef = $(if ($SwitchAt) { $SwitchAt } else { [int]$BUTLER.switch_at }); $SwitchAt = [int](Ask-Value '   用到幾 % 算用完?(50~100)' $swDef)
$SwitchAt = [math]::Max(50, [math]::Min(100, $SwitchAt))
$protDef = $(if ($Protected.Count) { $Protected -join ',' } else { '沒有' })
$pa = Ask-Value '6/7 有沒有「只能 user 明說才用」的特殊帳號?(帳號名,逗號分開)' $protDef
$Protected = @(($pa -split ',') | ForEach-Object { $_.Trim() } | Where-Object { $_ -and $_ -ne '沒有' -and $_ -ne 'none' })
# 題 7:本機歷史庫(預設關)。-Yes 不帶 -History = 不動現有設定;新安裝就是關
$histCur = $(if ([string]$BUTLER['history'] -eq 'on') { 'y' } else { 'N' })
if ($Ask -and -not $History) {
  $ha = Ask-Value '7/7 開本機歷史庫?看板、任務、status、reply、personal 每次收報 / 結窗自動存一版,改壞了可還原;只存在本機,不上傳(y / N)' $histCur
  $History = $(if ($ha -match '^\s*(y|yes|on)\s*$') { 'on' } else { 'off' })
}
if (-not $ManagerName) { $ManagerName = $MgrName }

# 1. 執行資料夾(全部在 .gitignore)
Say '[1] 執行資料夾 / SoT / 範本'
foreach ($d in 'coordination\status', 'coordination\requests', 'coordination\requests_archive', 'coordination\replies', 'coordination\replies_archive',
               'coordination\live\accounts', 'coordination\locks', 'coordination\close', 'coordination\previews', 'coordination\schedule',
               'tasks', 'tmp', 'logs_drop') { Ensure-Dir (Join-Path $Root $d) }
foreach ($sub in 'inbox', 'processed') { Ensure-Dir (Join-Path $Root "reports\$sub") }
foreach ($f in 'TASK_BOARD.md', 'ACTIVE_WINDOWS.md', 'PENDING_DECISIONS.md', 'VALIDATION_QUEUE.md', 'INBOX.md', 'DONE_ARCHIVE.md') { Copy-IfMissing "core\templates\sot\$f" $f }
Copy-IfMissing 'core\templates\reports\_TASK_CLEAR_REPORT_TEMPLATE.md' 'reports\_TASK_CLEAR_REPORT_TEMPLATE.md'
Copy-IfMissing 'core\docs\coordination-README.md' 'coordination\README.md'
Copy-IfMissing 'core\docs\previews-README.md' 'coordination\previews\README.md'

# 2. personal 層 + 設定值
Say '[2] personal\ 個人設定(不進 git)'
$firstPersonal = -not (Test-Path (Join-Path $Root 'personal'))
Copy-IfMissing 'personal.example' 'personal'
$cfgP = Join-Path $Root 'personal\butler.cfg'
$cfgTxt = @(
  '# butler-kit 個人設定(setup.ps1 產生;可以手改,改完重開控制台)',
  "manager_name=$ManagerName", "default_model=$Model", "claude_config_dir=$ConfigDir", "projects_root=$ProjectsRoot",
  "auto_switch=$AutoSwitch", "switch_at=$SwitchAt") -join "`r`n"
if ($History) { $cfgTxt += "`r`nhistory=$History" }   # only when asked / passed; otherwise an existing history= line is kept below
# 重跑 / 更新時保留其他手改過的設定(show_codex、update_check、window_tag、history…),只換上面 6 個(有回答 / 有給 -History 時連 history)
if (Test-Path $cfgP) {
  $own = @('manager_name', 'default_model', 'claude_config_dir', 'projects_root', 'auto_switch', 'switch_at') + @($(if ($History) { 'history' }))
  $keep = @([IO.File]::ReadAllLines($cfgP, $U8) | Where-Object { $_ -match '^\s*([A-Za-z_]+)\s*=' -and $own -notcontains $Matches[1] })
  if ($keep.Count) { $cfgTxt += "`r`n" + ($keep -join "`r`n") }
}
if ((Test-Path $cfgP) -and (Do-It $cfgP 'backup butler.cfg')) { Copy-Item $cfgP "$cfgP.bak-$Stamp" }
if (Do-It $cfgP 'write butler.cfg') { Ensure-Dir (Split-Path $cfgP); [IO.File]::WriteAllText($cfgP, $cfgTxt + "`r`n", $U8) }
$csvP = Join-Path $Root 'personal\projects.csv'
$rows = @(); if ((Test-Path $csvP) -and -not $firstPersonal) { $rows = @([IO.File]::ReadAllLines($csvP, $U8) | Select-Object -Skip 1 | Where-Object { $_.Trim() }) }
$ids = @($rows | ForEach-Object { ($_ -split ',')[0] })
if ($ids -notcontains 'PM') { $rows = @("PM,$ManagerName,") + $rows; $ids += 'PM' }
foreach ($p in $pick) { if ($ids -notcontains $p.Name) { $rows += "$($p.Name),$($p.Name),$($p.FullName)"; $ids += $p.Name } }
if (Do-It $csvP 'write projects.csv') { [IO.File]::WriteAllText($csvP, ((@('project,name,dir') + $rows) -join "`r`n") + "`r`n", $U8) }
Say "  專案清單:$(@($rows).Count) 列(personal\projects.csv)"
$acc = Join-Path $Root 'coordination\live\accounts'
if ($Protected.Count) {
  $pf = Join-Path $acc 'protected.cfg'; $have = @(); if (Test-Path $pf) { $have = @([IO.File]::ReadAllLines($pf, $U8)) }
  $new = @($Protected | Where-Object { $have -notcontains $_ })
  if ($new.Count -and (Do-It $pf 'add protected accounts')) { [IO.File]::AppendAllText($pf, (($new -join "`r`n") + "`r`n"), $U8) }
}
$af = Join-Path $acc 'auto.cfg'
if (-not (Test-Path $af)) { if (Do-It $af 'write auto.cfg') { [IO.File]::WriteAllText($af, "enabled=$(if ($AutoSwitch -eq 'on') { 1 } else { 0 })`r`nthreshold=$SwitchAt`r`n") } }
else { Say '  保留(已存在):coordination\live\accounts\auto.cfg(控制台的自動切換開關)' }
$BUTLER = Read-ButlerCfg $Root; $MgrName = [string]$BUTLER.manager_name   # 重讀:後面用新的設定資料夾
if ($WhatIfPreference) { $BUTLER.claude_config_dir = $ConfigDir; $BUTLER.claude_settings = Join-Path $ConfigDir 'settings.json' }

# 3. skills -> .claude\skills(核心 + personal\skills;personal 同名覆蓋核心)
Say '[3] skills -> .claude\skills'
$m = Load-Manifest
Ensure-Dir (Join-Path $Root '.claude\skills')
$skillSrc = @(Get-ChildItem (Join-Path $Root 'core\skills') -Directory)
if (Test-Path (Join-Path $Root 'personal\skills')) { $skillSrc += @(Get-ChildItem (Join-Path $Root 'personal\skills') -Directory) }
foreach ($s in $skillSrc) {
  $d = Join-Path $Root ".claude\skills\$($s.Name)"
  if (Do-It $d "install skill $($s.Name)") { if (-not (Test-Path $d)) { [void](New-Item -ItemType Directory -Path $d) }; Copy-Item (Join-Path $s.FullName '*') $d -Recurse -Force; if (@($m.skills_added) -notcontains $s.Name) { $m.skills_added = @($m.skills_added) + @($s.Name) } }
}
Say "  $($skillSrc.Count) 個 skill"

# 4. 專案層 settings(只在管家資料夾開的窗生效:開機提示 + 歸檔防覆蓋)
$ps = Join-Path $Root '.claude\settings.json'
$psTpl = [IO.File]::ReadAllText((Join-Path $Root 'core\templates\settings\project-settings.json'), $U8).Replace('{PM_POSIX}', $RootPosix)
if (Test-Path $ps) {
  # keep the file, but swap the kit's own boot hint (SessionStart hooks whose command starts with "cmd /c echo [BOOT]") for the
  # template's. Older kits used matcher "" (fired on compact / resume and in worker windows too) and a longer text; replacing by
  # prefix, not by exact command string, means an update never leaves the old hint next to the new one. Other hooks are kept.
  $bootPfx = 'cmd /c echo [BOOT]'
  $newBoot = @(@(($psTpl | ConvertFrom-Json).hooks.SessionStart) | Where-Object { @(@($_.hooks) | Where-Object { ([string]$_.command).StartsWith($bootPfx) }).Count })
  $cur = $null; try { $cur = Read-Json $ps } catch { Say "  ⚠ 讀不了 .claude\settings.json($($_.Exception.Message)),開機提示沒有更新" }
  if ($cur -and $newBoot.Count) {
    if (-not (Has-Prop $cur 'hooks')) { $cur | Add-Member -NotePropertyName hooks -NotePropertyValue (New-Object PSObject) }
    $old = @(); if (Has-Prop $cur.hooks 'SessionStart') { $old = @($cur.hooks.SessionStart) }
    $kept = @(); $oldBoot = @()
    foreach ($g in $old) {
      $hs = @(@($g.hooks) | Where-Object { -not ([string]$_.command).StartsWith($bootPfx) })
      if ($hs.Count -eq @($g.hooks).Count) { $kept += $g } else { $oldBoot += $g; if ($hs.Count) { $g.hooks = $hs; $kept += $g } }
    }
    $same = ((ConvertTo-Json -InputObject @($oldBoot) -Depth 16 -Compress) -eq (ConvertTo-Json -InputObject @($newBoot) -Depth 16 -Compress))
    if ($same) { Say '  保留(已存在):.claude\settings.json' }
    elseif (Do-It $ps 'replace boot hint in project settings') {
      Backup-Settings $ps $m
      $all = @($newBoot) + @($kept)
      if (Has-Prop $cur.hooks 'SessionStart') { $cur.hooks.SessionStart = $all } else { $cur.hooks | Add-Member -NotePropertyName SessionStart -NotePropertyValue $all }
      Write-Json $ps $cur; Say '  更新開機提示:.claude\settings.json(只在管家窗新開時提示;其他設定保留)'
    }
  }
  else { Say '  保留(已存在):.claude\settings.json' }
}
elseif (Do-It $ps 'write project settings') { [IO.File]::WriteAllText($ps, $psTpl, $U8) }

# 5. 使用者層 hooks + statusLine -> <設定資料夾>\settings.json(先備份、只增不刪)
Say "[4] hooks / statusLine -> $($BUTLER.claude_settings)"
$sp = $BUTLER.claude_settings
$want = ([IO.File]::ReadAllText((Join-Path $Root 'core\templates\settings\user-settings.hooks.json'), $U8).Replace('{PM_POSIX}', $RootPosix)) | ConvertFrom-Json
$st = Read-Json $sp; $changed = $false; $addedHere = @()
if (-not (Has-Prop $st 'hooks')) { $st | Add-Member -NotePropertyName hooks -NotePropertyValue (New-Object PSObject) }
foreach ($ev in $want.hooks.PSObject.Properties.Name) {
  if (-not (Has-Prop $st.hooks $ev)) { $st.hooks | Add-Member -NotePropertyName $ev -NotePropertyValue @() }
  $have = @(); foreach ($g in @($st.hooks.$ev)) { foreach ($h in @($g.hooks)) { $have += [string]$h.command } }
  foreach ($g in @($want.hooks.$ev)) {
    $cmd = [string]@($g.hooks)[0].command
    if ($have -contains $cmd) { continue }
    $st.hooks.$ev = @(@($st.hooks.$ev) + @($g)); $changed = $true; $addedHere += $ev
    $m.hooks_added = @($m.hooks_added) + @([pscustomobject]@{ event = $ev; command = $cmd })
  }
}
$slWant = $want.statusLine
if (-not (Has-Prop $st 'statusLine')) { $st | Add-Member -NotePropertyName statusLine -NotePropertyValue $slWant; $changed = $true; $m.statusline_added = $true; $addedHere += 'statusLine' }
elseif ([string]$st.statusLine.command -ne [string]$slWant.command) {
  if ($ForceStatusLine) { $m | Add-Member -NotePropertyName statusline_prev -NotePropertyValue $st.statusLine -Force; $st.statusLine = $slWant; $changed = $true; $m.statusline_added = $true; $addedHere += 'statusLine(取代)' }
  else { Say "  ⚠ 已經有別的狀態列($($st.statusLine.command)),沒有換掉;控制台會收不到心跳。要換:setup.ps1 -ForceStatusLine(舊的會記下,-Uninstall 會還原)" }
}
if ($changed) {
  Backup-Settings $sp $m
  if (Do-It $sp 'merge hooks / statusLine') { Ensure-Dir (Split-Path $sp); Write-Json $sp $st }
  Say "  加入:$(($addedHere | Sort-Object -Unique) -join ', ')"
} else { Say '  hooks / statusLine 已經都在,沒有改。' }

# 6. 編 exe(.NET Framework 4 的 csc.exe;Windows 內建)
Say '[5] 編 exe'
$csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if ($NoExe) { Say '  略過(-NoExe)' }
elseif (-not (Test-Path $csc)) { Say "  ⚠ 找不到 $csc:控制台改用 powershell -STA -File core\tools\butler-live-ui.ps1 開;留言改在下一句帶入。" }
else {
  $tools = Join-Path $Root 'core\tools'
  foreach ($x in @(@{ out = 'butler-live.exe'; src = 'butler-live-launcher.cs'; extra = @() }, @{ out = 'butler-note-watcher.exe'; src = 'butler-note-watcher.cs'; extra = @('/codepage:65001') })) {
    $o = Join-Path $tools $x.out; $s = Join-Path $tools $x.src; $hf = "$o.src-sha256"
    # rebuild when the source changed (an update can bring older file times than the exe, so compare a hash, not times)
    Get-ChildItem $tools -Filter "$($x.out).old-*" -ErrorAction SilentlyContinue | ForEach-Object { try { Remove-Item $_.FullName -Force -ErrorAction Stop } catch {} }   # left by an earlier swap; still locked = skipped
    $sh = (Get-FileHash $s -Algorithm SHA256).Hash; $old = ''; if (Test-Path $hf) { $old = ([IO.File]::ReadAllText($hf)).Trim() }
    if ((Test-Path $o) -and $old -eq $sh) { Say "  保留(已是最新):$($x.out)"; continue }
    if (Do-It $o "compile $($x.src)") {
      $tmpO = "$o.new"; $cargs = @('/nologo') + $x.extra + @('/target:winexe', "/out:$tmpO", $s)
      $r = (& $csc @cargs 2>&1 | Out-String).Trim()
      if ($LASTEXITCODE -ne 0) { Say "  ⚠ $($x.out) 編譯失敗:$r"; continue }
      # a running exe cannot be overwritten but can be renamed: move the old one aside, then put the new one in place
      try {
        if (Test-Path $o) { Move-Item $o "$o.old-$Stamp" -Force }
        Move-Item $tmpO $o -Force; [IO.File]::WriteAllText($hf, $sh); Say "  編好:$($x.out)"
      } catch { Say "  ⚠ $($x.out) 換新失敗:$($_.Exception.Message)" }
    }
  }
}

Save-Manifest $m
Say ''
if ($WhatIfPreference) { Say '預演完畢,沒有寫入任何檔案。拿掉 -WhatIf 再跑一次就會真的安裝。'; exit 0 }
$mgrTitle = Butler-Title $MgrName
$summary = "設定資料夾:$($BUTLER.claude_config_dir) · 管家名稱:$ManagerName · model:$Model · 自動換帳號:$AutoSwitch $SwitchAt%"
$launched = $false; $failed = ''
if ($Launch) {
  Say '[6] 健檢'
  $rc = Run-Doctor; $rc | Where-Object { $_ -isnot [int] }; $code = @($rc | Where-Object { $_ -is [int] })[-1]
  if ($code -ne 0) { $failed = '健檢有 FAIL,沒有開管家;照上表說明處理,或看 docs\troubleshooting.md。' }
  else {
    try { & (Join-Path $Root 'core\tools\butler-manager.ps1'); $launched = $true; Say "[7] 已開「$mgrTitle」分頁與控制台" }
    catch { $failed = "開管家失敗:$($_.Exception.Message)" }
  }
}
Say ''
if ($failed) { Say "安裝已完成,但 -Launch 沒有成功:$failed"; Say $summary } else { Say "完成。$summary" }
Say '下一步:'
if (-not $launched) {
  Say "  1. 健檢:powershell -NoProfile -ExecutionPolicy Bypass -File `"$Root\setup.ps1`" -Doctor"
  Say "  2. 開管家窗 + 控制台:powershell -NoProfile -ExecutionPolicy Bypass -File `"$Root\core\tools\butler-manager.ps1`""
}
Say '需要你本人做的事【人工】(其他步驟可以請 Claude 代做):'
Say "  ・「$mgrTitle」分頁會開在現有終端機視窗的分頁列(不是新視窗);它問「信任這個資料夾?」→ 選 Yes"
Say "  ・在「$mgrTitle」分頁登入 Claude(會開瀏覽器;設定資料夾是新的時一定要登入一次)"
Say '  ・登入後打 /boot 按 Enter;控制台出現「管家」那一列就好了'
Say '  ・(選做)加帳號:控制台底部「+ 帳號」→「開登入視窗」→ 在新視窗登入 → 輸入 /exit(視窗會自己關)→ 回控制台按「登入完成,匯入」;底部多一格帳號才算加好'
Say '附屬功能:setup.ps1 -Addon slack | mascot | codex | gemini(說明見 docs\how-to\addon-*.md);不會自動打開,要用才裝'
if (Get-Command codex -ErrorAction SilentlyContinue) { Say '  ・偵測到這台電腦有 Codex CLI:要讓工作窗用 Codex,請跑 setup.ps1 -Addon codex,再照它印的指令執行一次 claude mcp add codex(說明見 docs\how-to\addon-codex.md)' }
if ($failed) { exit 2 }
