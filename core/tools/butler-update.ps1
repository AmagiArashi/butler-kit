# butler-update.ps1 - update this butler-kit install to the newest release. Runs only when someone asks for it
# (the console's 更新 button, or by hand); nothing calls it on a timer.
#   git install (the kit folder has .git): stop if tracked files have local changes -> git pull --ff-only -> setup.ps1 -Yes -> doctor.
#                                          setup fails -> go back to the old commit and run its setup again.
#   zip install: GitHub releases/latest of update_repo -> download butler-kit-v<ver>.zip and butler-kit-v<ver>.zip.sha256
#                -> SHA256 must match the .sha256 file ("<hash>  <file name>") -> the unpacked VERSION must equal the tag
#                -> back up every file the new zip will overwrite to tmp\update-backup\v<old>-<time>\ -> copy the new files in
#                -> setup.ps1 -Yes -> doctor. setup fails -> copy the backup back and run setup again.
#   Download or check failures change nothing. personal\, coordination\, tasks\, reports\ and the task boards are never touched
#   (they are not in the zip / not in git).
# Progress and result: coordination\live\update-run.json; full log in tmp\update-<time>.log.
#   state   = running | ok | warn | failed | nothing
#   outcome = updated (new version in place) | unchanged (nothing was touched) | rolledback (old version back, checked)
#             | rollback_failed (going back did not work: the install is in an unknown state)
#   issues  = health-check FAIL lines. They never undo an update: state=warn means "new version in place, these need fixing".
# update_install=off in personal\butler.cfg disables it.
# Saved as UTF-8 WITH BOM (PowerShell 5.1).
param([string]$ApiBase = '', [switch]$Print)
$ErrorActionPreference = 'Stop'
$PM = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
. "$PSScriptRoot\butler-config.ps1"
if (-not $ApiBase) { $ApiBase = ([string]$BUTLER.update_api).TrimEnd('/') }
$U8 = New-Object Text.UTF8Encoding($false)
$Stamp = (Get-Date).ToString('yyyyMMdd-HHmmss')
$RunF = Join-Path $PM 'coordination\live\update-run.json'
$LogDir = Join-Path $PM 'tmp'; if (-not (Test-Path $LogDir)) { [void](New-Item -ItemType Directory -Path $LogDir -Force) }
$Log = Join-Path $LogDir "update-$Stamp.log"
$R = [ordered]@{ state = 'running'; outcome = 'unchanged'; step = ''; message = ''; issues = @(); source = ''; from = ''; to = ''; backup = ''; log = $Log; at = [long][DateTimeOffset]::UtcNow.ToUnixTimeSeconds() }

function Save-Run { try { $d = Split-Path $RunF -Parent; if (-not (Test-Path $d)) { [void](New-Item -ItemType Directory -Path $d -Force) }; [IO.File]::WriteAllText("$RunF.tmp", ($R | ConvertTo-Json -Compress), $U8); Move-Item -LiteralPath "$RunF.tmp" -Destination $RunF -Force } catch {} }
function Log([string]$s) { $line = "$((Get-Date).ToString('HH:mm:ss')) $s"; try { [IO.File]::AppendAllText($Log, $line + "`r`n", $U8) } catch {}; if ($Print) { Write-Host $line } }   # Write-Host, not Write-Output: output inside a function becomes its return value (Run-Ps returned "log lines + exit code" and every -Print update was judged failed)
function Step([string]$s) { $R.step = $s; Save-Run; Log "== $s" }
function Done([string]$state, [string]$msg) { $R.state = $state; $R.message = $msg; $R.at = [long][DateTimeOffset]::UtcNow.ToUnixTimeSeconds(); Save-Run; Log "RESULT $state : $msg"; if ($Print) { [pscustomobject]$R | Format-List }; exit $(if ($state -eq 'failed') { 1 } else { 0 }) }
function Kit-Version([string]$root) { $f = Join-Path $root 'VERSION'; if (Test-Path $f) { return ([IO.File]::ReadAllText($f)).Trim() }; return '' }
function To-Ver([string]$s) { $m = [regex]::Match([string]$s, '(\d+)\.(\d+)\.(\d+)'); if ($m.Success) { return [version]::new([int]$m.Groups[1].Value, [int]$m.Groups[2].Value, [int]$m.Groups[3].Value) }; return $null }
# run another PowerShell script in its own process, log its output, return the exit code
# (PowerShell 5.1 turns a native program's stderr into an error record; with 'Stop' that would abort the update, so relax it here)
function Run-Ps([string]$file, [string[]]$a) {
  $ErrorActionPreference = 'Continue'
  $out = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $file @a 2>&1 | ForEach-Object { "$_" } | Out-String
  $code = $LASTEXITCODE; Log $out.TrimEnd(); $script:LastOut = $out; return $code
}
function Run-Git([string[]]$a) {
  $ErrorActionPreference = 'Continue'
  $env:GIT_TERMINAL_PROMPT = '0'; $env:GCM_INTERACTIVE = 'never'
  $out = & git.exe -C $PM @a 2>&1 | ForEach-Object { "$_" } | Out-String
  $code = $LASTEXITCODE; Log "git $($a -join ' ') -> $code`r`n$($out.TrimEnd())"; return @{ code = $code; out = $out.Trim() }
}
# setup failing = the new version is not usable -> caller goes back. Health-check FAIL lines are recorded in $R.issues
# but do not undo the update (the new files are in place and installed; e.g. another tool owning the status line is a
# problem to fix, not a reason to go back).
function Setup-And-Doctor {
  Step '重新安裝(setup.ps1)'
  $c = Run-Ps (Join-Path $PM 'setup.ps1') @('-Yes'); if ($c -ne 0) { return "setup.ps1 結束碼 $c" }
  Step '健檢(setup.ps1 -Doctor)'
  $c = Run-Ps (Join-Path $PM 'setup.ps1') @('-Doctor')
  if ($c -ne 0) {
    $R.issues = @(([string]$script:LastOut -split "`r?`n") | Where-Object { $_ -match '^\s*FAIL\s+\S' } | ForEach-Object { ($_.Trim() -replace '^FAIL\s+', '' -replace '\s{2,}', ':') })
    if (-not $R.issues.Count) { $R.issues = @("健檢結束碼 $c(看紀錄)") }
  }
  return ''
}
# final message once the new version is in place
function Done-Updated([string]$msg) {
  $R.outcome = 'updated'
  if ($R.issues.Count) { Done 'warn' "$msg 但健檢發現 $($R.issues.Count) 個要修的地方(新版已經裝好,不用退回):$($R.issues -join ';')" }
  Done 'ok' $msg
}

if ($BUTLER.update_install -eq 'off') { Done 'failed' '一鍵更新已關閉(personal\butler.cfg 的 update_install=off)。' }
$R.from = Kit-Version $PM
Save-Run; Log "butler-kit update · $PM · current $($R.from)"

# ---------------- git install ----------------
if (Test-Path (Join-Path $PM '.git')) {
  $R.source = 'git'
  if (-not (Get-Command git.exe -ErrorAction SilentlyContinue)) { Done 'failed' '找不到 git。' }
  Step '檢查本機改動'
  $st = Run-Git @('status', '--porcelain', '--untracked-files=no')
  if ($st.code -ne 0) { Done 'failed' "git status 失敗:$($st.out)" }
  if ($st.out) { Done 'failed' "butler-kit 資料夾裡有改過的核心檔,為了不蓋掉它們先停下來。改過的檔:$(($st.out -split "`n" | ForEach-Object { $_.Trim() }) -join ', ')。個人化請放 personal\;不確定就請管家看。" }
  $old = (Run-Git @('rev-parse', 'HEAD')).out
  # move to the newest RELEASE tag, not the tip of master: commits pushed after a release are not released yet
  # (the update check also compares tags). A checkout already past that tag stays where it is.
  Step '下載新版本(git fetch --tags)'
  $f = Run-Git @('fetch', '--tags', 'origin')
  if ($f.code -ne 0) { Done 'failed' "git fetch 沒有成功,什麼都沒改:$(($f.out -split "`n")[-1])" }
  $tag = ((Run-Git @('tag', '-l', 'v*', '--sort=-v:refname')).out -split "`n" | Where-Object { $_ -match '^v\d+\.\d+\.\d+$' } | Select-Object -First 1)
  if (-not $tag) { Done 'failed' '找不到發版標籤(v*),什麼都沒改。' }
  Step "切到發版 $tag(git merge --ff-only)"
  $p = Run-Git @('merge', '--ff-only', "$tag^{commit}")
  if ($p.code -ne 0) { Done 'failed' "沒辦法直接前進到 $tag(本機有自己的 commit?),什麼都沒改:$(($p.out -split "`n")[-1])" }
  $new = (Run-Git @('rev-parse', 'HEAD')).out
  $R.to = Kit-Version $PM
  if ($new -eq $old) { Done 'nothing' "已經是最新版($($R.from))。" }
  $R.backup = "git commit $old"
  $R.outcome = 'updated'
  $err = Setup-And-Doctor
  if ($err) {
    Step '更新失敗,退回舊版'
    # report "went back" only after checking it: HEAD is the old commit again, VERSION matches, and the old setup ran clean
    $b = Run-Git @('reset', '--keep', $old); $sc = -1
    if ($b.code -eq 0) { $sc = Run-Ps (Join-Path $PM 'setup.ps1') @('-Yes') }
    $head = (Run-Git @('rev-parse', 'HEAD')).out
    if ($b.code -eq 0 -and $head -eq $old -and $sc -eq 0 -and (Kit-Version $PM) -eq $R.from) {
      $R.outcome = 'rolledback'; Done 'failed' "重新安裝失敗($err)。已退回原本的版本 $($R.from),並確認退回成功。詳見紀錄。"
    }
    $R.outcome = 'rollback_failed'
    $why = $(if ($b.code -ne 0) { "git reset 沒有成功:$(($b.out -split "`n")[-1])" } elseif ($head -ne $old) { '退回後版本還不是原本那一版' } else { "舊版重新安裝結束碼 $sc" })
    Done 'failed' "重新安裝失敗($err),而且退回舊版也沒有成功($why)。現在的安裝狀態不確定。修法:在 butler-kit 資料夾跑 git reset --keep $old,再跑 setup.ps1;或請$($MgrName)看紀錄。"
  }
  Done-Updated "已從 $($R.from) 更新到 $($R.to)。"
}

# ---------------- zip install ----------------
$R.source = 'release'
$repo = [string]$BUTLER.update_repo
if ($repo -notmatch '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$') { Done 'failed' "update_repo 不是「擁有者/名稱」:$repo" }
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$hdr = @{ 'User-Agent' = 'butler-kit-update'; 'Accept' = 'application/vnd.github+json' }
Step '查最新版本'
try { $rel = Invoke-RestMethod -Uri "$ApiBase/repos/$repo/releases/latest" -Headers $hdr -TimeoutSec 30 -UseBasicParsing } catch { Done 'failed' "查不到最新版本,什麼都沒改:$($_.Exception.Message)" }
$tag = [string]$rel.tag_name; $lv = To-Ver $tag; $cv = To-Ver $R.from
if (-not $lv) { Done 'failed' "最新版本的標籤看不懂:$tag" }
$ver = "$lv"; $R.to = $ver
if ($cv -and -not ($lv -gt $cv)) { Done 'nothing' "已經是最新版($($R.from))。" }
$zipName = "butler-kit-v$ver.zip"
$za = @($rel.assets | Where-Object { $_.name -eq $zipName }) | Select-Object -First 1
$sa = @($rel.assets | Where-Object { $_.name -eq "$zipName.sha256" }) | Select-Object -First 1
if (-not $za -or -not $sa) { Done 'failed' "v$ver 的版本頁沒有 $zipName 或 $zipName.sha256,為了安全不更新。" }
$work = Join-Path $env:TEMP "butler-kit-update-$Stamp"; [void](New-Item -ItemType Directory -Path $work -Force)
try {
  Step "下載 $zipName"
  $zf = Join-Path $work $zipName; $sf = "$zf.sha256"
  try {
    Invoke-WebRequest -Uri $za.browser_download_url -OutFile $zf -Headers @{ 'User-Agent' = 'butler-kit-update' } -TimeoutSec 300 -UseBasicParsing
    Invoke-WebRequest -Uri $sa.browser_download_url -OutFile $sf -Headers @{ 'User-Agent' = 'butler-kit-update' } -TimeoutSec 60 -UseBasicParsing
  } catch { Done 'failed' "下載失敗,什麼都沒改:$($_.Exception.Message)" }
  Step '核對 SHA256'
  $want = ''; $sm = [regex]::Match(([IO.File]::ReadAllText($sf)), '^\s*([0-9A-Fa-f]{64})\s+\*?(\S+)')
  if ($sm.Success) { $want = $sm.Groups[1].Value.ToUpper(); if ($sm.Groups[2].Value -ne $zipName) { Done 'failed' ".sha256 檔寫的檔名($($sm.Groups[2].Value))和 $zipName 不同,什麼都沒改。" } }
  if (-not $want) { Done 'failed' '.sha256 檔格式不對(應該是「<64 位 hash>  <檔名>」),什麼都沒改。' }
  $got = (Get-FileHash $zf -Algorithm SHA256).Hash.ToUpper()
  Log "sha256 want $want got $got"
  if ($got -ne $want) { Done 'failed' "下載的 zip 和版本頁公布的 SHA256 不同(可能下載不完整或檔案被換過),什麼都沒改。" }
  Step '解壓並核對版本'
  $ux = Join-Path $work 'x'; Expand-Archive -LiteralPath $zf -DestinationPath $ux -Force
  $ks = Get-ChildItem $ux -Recurse -Filter 'setup.ps1' -File | Where-Object { Test-Path (Join-Path $_.DirectoryName 'core\tools\butler-config.ps1') } | Select-Object -First 1
  if (-not $ks) { Done 'failed' 'zip 裡找不到 butler-kit(要有 setup.ps1 與 core\tools),什麼都沒改。' }
  $kr = $ks.DirectoryName; $zv = Kit-Version $kr
  if ($zv -ne $ver) { Done 'failed' "zip 裡的 VERSION($zv)和版本標籤($ver)不同,什麼都沒改。" }
  # back up exactly what the new files will overwrite
  Step '備份目前的程式檔'
  $bk = Join-Path $PM "tmp\update-backup\v$($R.from)-$Stamp"; [void](New-Item -ItemType Directory -Path $bk -Force)
  $items = @(Get-ChildItem $kr -Force)
  foreach ($it in $items) { $cur = Join-Path $PM $it.Name; if (Test-Path $cur) { Copy-Item $cur (Join-Path $bk $it.Name) -Recurse -Force } }
  $R.backup = $bk; Save-Run
  Step "放入 v$ver 的檔案"
  $err = ''
  $R.outcome = 'updated'
  try { foreach ($it in $items) { Copy-Item $it.FullName $PM -Recurse -Force } } catch { $err = "複製新檔失敗:$($_.Exception.Message)" }
  if (-not $err) { $err = Setup-And-Doctor }
  if ($err) {
    Step '更新失敗,用備份還原'
    # report "restored" only after checking it: VERSION is the old one again and the old setup ran clean
    $why = ''; $sc = -1
    try { foreach ($b in @(Get-ChildItem $bk -Force)) { Copy-Item $b.FullName $PM -Recurse -Force }; $sc = Run-Ps (Join-Path $PM 'setup.ps1') @('-Yes') } catch { $why = "複製備份失敗:$($_.Exception.Message)" }
    if (-not $why -and $sc -eq 0 -and (Kit-Version $PM) -eq $R.from) {
      $R.outcome = 'rolledback'; Done 'failed' "$err。已用備份還原成原本的版本 $($R.from),並確認還原成功。備份在 $bk,詳見紀錄。"
    }
    if (-not $why) { $why = $(if ($sc -ne 0) { "舊版重新安裝結束碼 $sc" } else { "還原後版本是 $(Kit-Version $PM),不是 $($R.from)" }) }
    $R.outcome = 'rollback_failed'
    Done 'failed' "$err,而且自動還原也沒有成功($why)。現在的安裝狀態不確定。修法:把 $bk 裡的檔案複製回 butler-kit 資料夾,再跑 setup.ps1;或請$($MgrName)看紀錄。"
  }
  Done-Updated "已從 $($R.from) 更新到 $ver。舊檔備份在 $bk。"
} finally {
  try { Remove-Item -LiteralPath $work -Recurse -Force } catch {}
}
