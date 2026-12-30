# butler-handover.ps1 — 換新窗(交接)的「自動附加的事實」。
# 用法:powershell -NoProfile -ExecutionPolicy Bypass -File core\tools\butler-handover.ps1 -Task T-xxx -File <交接檔> [-SessionId <舊 sid>]
# 在交接檔尾端寫入(或更新)一段由腳本收集的事實:舊 session 與對話紀錄路徑、開窗參數、git 狀態(工作目錄)、status 最後幾行、
# 未結 request、reply、inbox 報告、預覽、ACTIVE_WINDOWS 那一列。模型寫的 1~9 段不動;重跑只換掉事實段(標記行之後)。
# 不讀任何 token / 憑證;git 只跑讀取指令(每個 8 秒逾時)。exit 0 ok | 1 參數錯 | 2 交接檔不存在。
# UTF-8 with BOM(含中文,PS 5.1)。
param([Parameter(Mandatory)][string]$Task, [Parameter(Mandatory)][string]$File, [string]$SessionId = '')
$ErrorActionPreference = 'Continue'
if ($Task -notmatch '^T-\d+[A-Za-z]?$') { Write-Output "refused: not a task id: $Task"; exit 1 }
if (-not [IO.File]::Exists($File)) { Write-Output "handover file not found: $File"; exit 2 }
$PMR = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path   # kit 根目錄 = core\tools 往上兩層
$LIVE = Join-Path $PMR 'coordination\live'
$U8 = New-Object Text.UTF8Encoding($false)
$MARK = '<!-- butler-handover-facts -->'

function Read-Kv($p) { $kv = @{}; try { if ([IO.File]::Exists($p)) { foreach ($l in [IO.File]::ReadAllLines($p)) { $k = $l.IndexOf('='); if ($k -gt 0) { $kv[$l.Substring(0, $k)] = $l.Substring($k + 1) } } } } catch {}; $kv }
function Invoke-GitRead($dir, $gitArgs) {
  try {
    $psi = New-Object Diagnostics.ProcessStartInfo; $psi.FileName = 'git'; $psi.Arguments = "-C `"$dir`" $gitArgs"
    $psi.UseShellExecute = $false; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.CreateNoWindow = $true
    $psi.StandardOutputEncoding = [Text.Encoding]::UTF8
    $p = [Diagnostics.Process]::Start($psi); $o = $p.StandardOutput.ReadToEndAsync()
    if (-not $p.WaitForExit(8000)) { try { $p.Kill() } catch {}; return @('(git 逾時)') }
    if ($p.ExitCode -ne 0) { return $null }
    return @(($o.Result -split "`r?`n") | Where-Object { $_ -ne '' })
  } catch { return $null }
}
function Get-Head($lines, $n) { $a = @($lines); if ($a.Count -gt $n) { return @($a[0..($n - 1)]) + "…(另 $($a.Count - $n) 行)" }; return $a }

# 舊 session:-SessionId,否則 coordination\handover\<T>.pending 的 sid=
$pend = Read-Kv (Join-Path $PMR "coordination\handover\$Task.pending")
$sid = $SessionId; if (-not $sid) { $sid = [string]$pend.sid }
$se = @{}; if ($sid) { $se = Read-Kv (Join-Path $LIVE "$sid.session") }
$lr = $null; $lrf = Join-Path $LIVE "launch\$Task.json"; if ([IO.File]::Exists($lrf)) { try { $lr = [IO.File]::ReadAllText($lrf, $U8) | ConvertFrom-Json } catch {} }
$cwd = ([string]$se.cwd) -replace '\\\\', '\'; if (-not $cwd -and $lr -and $lr.dir) { $cwd = [string]$lr.dir }
$tr = ([string]$se.transcript) -replace '\\\\', '\'

$o = New-Object Collections.Generic.List[string]
$o.Add($MARK)
$o.Add("## 自動附加的事實(``core\tools\butler-handover.ps1`` 於 $((Get-Date).ToString('yyyy-MM-dd HH:mm')) 收集,不是模型寫的)")
$o.Add('')
$o.Add("- 舊 session:``$(if ($sid) { $sid } else { '(不明)' })``")
$o.Add("- 舊對話紀錄:$(if ($tr) { "``$tr``(新窗缺資訊時可以搜尋這個檔;它很大,只用 grep / 搜尋,不要整份讀)" } else { '(不明)' })")
if ($lr) {
  $pa = @(("model " + [char]96 + $lr.model + [char]96), ("專案 " + [char]96 + $lr.project + [char]96), ("工作目錄 " + [char]96 + $cwd + [char]96))
  if ($lr.primer) { $pa += ("primer " + [char]96 + $lr.primer + [char]96) }
  if ($lr.codexAccount -and $lr.codexAccount -ne 'default') { $pa += ("Codex " + [char]96 + $lr.codexAccount + [char]96) }
  $o.Add("- 開窗參數:" + ($pa -join ' · '))
}
else { $o.Add("- 工作目錄:``$cwd``(沒有 launch 紀錄)") }

# git(工作目錄)
$o.Add(''); $o.Add('### git(工作目錄)')
if ($cwd -and [IO.Directory]::Exists($cwd) -and (Invoke-GitRead $cwd 'rev-parse --is-inside-work-tree')) {
  $br = @(Invoke-GitRead $cwd 'rev-parse --abbrev-ref HEAD')[0]; $hd = @(Invoke-GitRead $cwd 'log -1 --format="%h %s"')[0]
  $o.Add("- 分支 ``$br``,HEAD ``$hd``")
  $up = Invoke-GitRead $cwd 'rev-parse --abbrev-ref --symbolic-full-name "@{u}"'
  if ($up) { $un = Invoke-GitRead $cwd 'log --oneline "@{u}..HEAD"'; $o.Add("- 對 ``$(@($up)[0])`` 未推:$(@($un).Count) 顆") }
  else { $un = Invoke-GitRead $cwd 'log --oneline -15 HEAD --not --remotes'; $o.Add("- 沒有 upstream;不在任何遠端的 commit:$(@($un).Count) 顆(最多列 15)") }
  foreach ($l in (Get-Head $un 15)) { $o.Add("  - ``$l``") }
  $stt = Invoke-GitRead $cwd 'status --short'
  $o.Add("- 未 commit:$(@($stt).Count) 個檔$(if (@($stt).Count) { '(最多列 30)' })")
  foreach ($l in (Get-Head $stt 30)) { $o.Add("  - ``$l``") }
  $sub = @(Invoke-GitRead $cwd 'submodule status' | Where-Object { $_ -match '^[+\-U]' })
  if ($sub.Count) { $o.Add("- 子模組指標與記錄不同(+ 改過 / - 未初始化):"); foreach ($l in (Get-Head $sub 20)) { $o.Add("  - ``$($l.Trim())``") } }
} else { $o.Add('- 工作目錄不是 git repo(或讀不到)') }

# 協調檔
$o.Add(''); $o.Add('### 協調檔')
$stf = Join-Path $PMR "coordination\status\$Task.status.md"
if ([IO.File]::Exists($stf)) { $sl = @([IO.File]::ReadAllLines($stf, [Text.Encoding]::UTF8) | Where-Object { $_.Trim() }); $o.Add("- status 最後 $([math]::Min(8, $sl.Count)) 行(``coordination\status\$Task.status.md``):"); foreach ($l in @($sl | Select-Object -Last 8)) { $x = $l.Trim(); if ($x.Length -gt 220) { $x = $x.Substring(0, 220) + '…' }; $o.Add("  - $x") } }
else { $o.Add('- 沒有 status 檔') }
function Add-FileList($title, $dir, $filter, $exclude) {
  $fs = @(); if ([IO.Directory]::Exists($dir)) { $fs = @(Get-ChildItem -LiteralPath $dir -Filter $filter -File -ErrorAction SilentlyContinue | Where-Object { -not $exclude -or $_.Name -notlike $exclude } | Sort-Object LastWriteTime) }
  $o.Add("- ${title}:$(if ($fs.Count) { "$($fs.Count) 個" } else { '無' })")
  foreach ($f in @($fs | Select-Object -Last 10)) { $o.Add("  - ``$($f.FullName.Substring($PMR.Length + 1))``($($f.LastWriteTime.ToString('MM-dd HH:mm')))") }
}
Add-FileList '未結 request' (Join-Path $PMR 'coordination\requests') "*$Task*.md" '*.DONE.md'
Add-FileList 'reply(含本 T 號,最近 10 個)' (Join-Path $PMR 'coordination\replies') "*$Task*.md" $null
Add-FileList 'reports/inbox 未收' (Join-Path $PMR 'reports\inbox') "$Task-*.md" $null
Add-FileList '預覽 previews(最近 10 個)' (Join-Path $PMR 'coordination\previews') "$Task-*.json" $null
$aw = Join-Path $PMR 'ACTIVE_WINDOWS.md'
if ([IO.File]::Exists($aw)) { foreach ($l in [IO.File]::ReadAllLines($aw, [Text.Encoding]::UTF8)) { if ($l -match ('^\|\s*' + [regex]::Escape($Task) + '\s*\|')) { $x = $l; if ($x.Length -gt 400) { $x = $x.Substring(0, 400) + '…' }; $o.Add("- ACTIVE_WINDOWS 列:$x"); break } } }

# 寫回:保留標記行之前的內容(模型寫的部分),換掉舊的事實段
$enc = New-Object Text.UTF8Encoding($false)
$raw = [IO.File]::ReadAllText($File, [Text.Encoding]::UTF8)
$hadBom = $false; try { $b = [IO.File]::ReadAllBytes($File); $hadBom = ($b.Length -ge 3 -and $b[0] -eq 239 -and $b[1] -eq 187 -and $b[2] -eq 191) } catch {}
$i = $raw.IndexOf($MARK); $head = if ($i -ge 0) { $raw.Substring(0, $i) } else { $raw }
$nl = if ($raw.Contains("`r`n")) { "`r`n" } else { "`n" }
$txt = $head.TrimEnd() + $nl + $nl + ($o -join $nl) + $nl
[IO.File]::WriteAllText($File, $txt, (New-Object Text.UTF8Encoding($hadBom)))
Write-Output "facts written: $File ($($o.Count) lines)"
exit 0
