# butler-to-git.ps1 - turn a zip install into a git install in place, so later updates use git (pull --ff-only).
# Nothing in the folder is changed: git is attached to the release tag that matches VERSION, the files on disk stay as
# they are (personal\, coordination\, tasks\ ... are ignored by .gitignore). Afterwards `git status` lists framework files
# that differ from that release (= your own edits); the git updater stops instead of overwriting them.
#   refuses when: the folder already has .git, git is missing, VERSION has no matching tag on the remote.
#   any failure after `git init` removes the .git folder it created, so the install is exactly as before.
# Result: coordination\live\to-git.json (state = ok | failed, message, changed = framework files that differ).
# The console's 「改用 git 更新」 button runs this; by hand: powershell -NoProfile -ExecutionPolicy Bypass -File core\tools\butler-to-git.ps1
# Saved as UTF-8 WITH BOM (PowerShell 5.1).
param([switch]$Print)
$ErrorActionPreference = 'Stop'
$PM = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
. "$PSScriptRoot\butler-config.ps1"
$U8 = New-Object Text.UTF8Encoding($false)
$OutF = Join-Path $PM 'coordination\live\to-git.json'
$R = [ordered]@{ state = 'running'; message = ''; changed = @(); at = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() }
$Made = $false
function Save { try { [IO.File]::WriteAllText($OutF, ($R | ConvertTo-Json -Compress), $U8) } catch {} }
function Done($state, $msg) {
  if ($state -eq 'failed' -and $Made) { try { Remove-Item -LiteralPath (Join-Path $PM '.git') -Recurse -Force } catch { $msg += "(另外:沒能移除剛建立的 .git 資料夾,請手動刪掉 $PM\.git 再試)" } }
  $R.state = $state; $R.message = $msg; Save; if ($Print) { [pscustomobject]$R | Format-List }; exit $(if ($state -eq 'ok') { 0 } else { 1 })
}
function G([string[]]$a) {
  $ErrorActionPreference = 'Continue'; $env:GIT_TERMINAL_PROMPT = '0'; $env:GCM_INTERACTIVE = 'never'
  $o = & git.exe -C $PM @a 2>&1 | ForEach-Object { "$_" } | Out-String
  return @{ code = $LASTEXITCODE; out = $o.Trim() }
}
Save
if (Test-Path (Join-Path $PM '.git')) { Done 'failed' '已經是 git 安裝了,不用轉換。' }
if (-not (Get-Command git.exe -ErrorAction SilentlyContinue)) { Done 'failed' '找不到 git。請先安裝 Git for Windows 再試。' }
$repo = [string]$BUTLER.update_repo
if ($repo -notmatch '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$') { Done 'failed' "update_repo 不是「擁有者/名稱」:$repo" }
$url = "https://github.com/$repo.git"
$ver = ''; try { $ver = ([IO.File]::ReadAllText((Join-Path $PM 'VERSION'))).Trim() } catch {}
if ($ver -notmatch '^\d+\.\d+\.\d+$') { Done 'failed' "VERSION 檔讀不到版本號($ver),不知道要接到哪一版。" }
$tag = "v$ver"
$ls = G @('ls-remote', '--tags', $url, $tag)
if ($ls.code -ne 0) { Done 'failed' "連不到 $url(什麼都沒改):$(($ls.out -split "`n")[-1])" }
if ($ls.out -notmatch [regex]::Escape("refs/tags/$tag")) { Done 'failed' "GitHub 上找不到 $tag 這個版本,沒辦法對齊(什麼都沒改)。" }

$r = G @('init', '-q', '-b', 'master'); if ($r.code -ne 0) { Done 'failed' "git init 失敗:$($r.out)" }
$Made = $true
# release zips are made with core.autocrlf=true (text files without a .gitattributes rule come out CRLF): use the same
# rule here, whatever this machine's git default is, so unchanged files compare clean and later pulls write the same bytes
[void](G @('config', 'core.autocrlf', 'true'))
$r = G @('remote', 'add', 'origin', $url); if ($r.code -ne 0) { Done 'failed' "git remote add 失敗:$($r.out)" }
$r = G @('fetch', '-q', 'origin', '+refs/heads/master:refs/remotes/origin/master', "+refs/tags/${tag}:refs/tags/$tag")
if ($r.code -ne 0) { Done 'failed' "下載版本紀錄失敗(已還原,什麼都沒改):$(($r.out -split "`n")[-1])" }
# --mixed: point master at the release, leave every file on disk untouched
$r = G @('reset', '-q', '--mixed', $tag); if ($r.code -ne 0) { Done 'failed' "對齊 $tag 失敗(已還原):$($r.out)" }
$r = G @('branch', '--set-upstream-to=origin/master', 'master'); if ($r.code -ne 0) { Done 'failed' "設定追蹤分支失敗(已還原):$($r.out)" }
$st = G @('status', '--porcelain', '--untracked-files=no')
if ($st.code -ne 0) { Done 'failed' "git status 失敗(已還原):$($st.out)" }
$R.changed = @(($st.out -split "`n") | Where-Object { $_.Trim() } | ForEach-Object { $_.Trim() })
if ($R.changed.Count) { Done 'ok' "已改成 git 更新(對齊 $tag)。有 $($R.changed.Count) 個框架檔和 $tag 不同,應該是你改過的;git 更新遇到它們會先停下、不會蓋掉。想保留就改成插件(docs\how-to\customize.md),不要了就請管家還原。" }
Done 'ok' "已改成 git 更新(對齊 $tag),框架檔都和 $tag 一樣。之後按「更新」會用 git 拉新版。"
