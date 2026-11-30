# butler-slack-approve.ps1 — Claude Code PermissionRequest hook:讓 Slack 按鈕能放行「階段 1」權限。
#
# 流程:視窗要跳權限詢問 → 本 hook 被叫 →(符合資格)寫 coordination\live\approve\<id>.req → listener 發 Slack 訊息附「核准一次 / 拒絕」
#       → user 在 Slack 按 → listener 寫 <id>.ans → 本 hook 讀到後回 allow / deny。
# 等待期間電腦上的詢問框照常出現(B1 實測);電腦先按 = 本 hook 被 Claude Code 取消,Slack 按鈕失效。
# 一律「不表態」(exit 0、無輸出 = 回到電腦詢問)的情況:
# coordination\live\slack-approve.cfg 沒有 stage=1(只有控制台在 user 同意風險後才寫得進去;Slack 只能關)
#   - slack.cfg listen / relay 不是 on、listener 沒在跑
#   - 不是階段 1 工具(Read / Grep / Glob / Edit / Write / MultiEdit / NotebookEdit),或目標不在該窗工作目錄內
#   - 目標是永不清單(hook / 授權規則 / settings / 帳號 / token / Slack 核准本身 / .git / 寫入 Common 共用層)
#   - 10 分鐘內沒人按、或等待中開關被關掉
# 每次請求、放行、拒絕、逾時都追加到 tmp\butler-slack-approvals.jsonl(mode=live)。
param([string]$Root = '')
if (-not $Root) { $Root = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent }   # kit root (two levels above addons\slack)
$U8 = New-Object System.Text.UTF8Encoding($false)
$LIVE = "$Root\coordination\live"; $AP = "$LIVE\approve"; $AUDIT = "$Root\tmp\butler-slack-approvals.jsonl"
$WAIT = 600
function Now { [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() }
function Kv($p) { $h = @{}; try { foreach ($ln in [IO.File]::ReadAllLines($p, $U8)) { $l = ($ln -replace '#.*$', '').Trim(); if ($l -match '^([A-Za-z_]+)\s*=\s*(.*)$') { $h[$Matches[1].ToLower()] = $Matches[2].Trim() } } } catch {}; $h }
function Audit($o) { try { [IO.File]::AppendAllText($AUDIT, (($o | ConvertTo-Json -Compress) + "`n"), $U8) } catch {} }
function Stage-On { $a = Kv "$LIVE\slack-approve.cfg"; return ([string]$a.stage -eq '1') }

$raw = [Console]::In.ReadToEnd()
$j = $null; try { $j = $raw | ConvertFrom-Json } catch { exit 0 }
if (-not (Stage-On)) { exit 0 }
$cfg = Kv "$LIVE\slack.cfg"
if ([string]$cfg.listen -ne 'on' -or [string]$cfg.relay -eq 'off') { exit 0 }
try { $lp = [int](([IO.File]::ReadAllText("$Root\tmp\butler-slack-listen.pid")).Trim()); if (-not (Get-Process -Id $lp -ErrorAction SilentlyContinue)) { exit 0 } } catch { exit 0 }

# ---- 階段 1 資格 ----
$tool = [string]$j.tool_name; $ti = $j.tool_input; $cwd = [string]$j.cwd; $sid = [string]$j.session_id
$read = @('Read', 'Grep', 'Glob'); $write = @('Edit', 'Write', 'MultiEdit', 'NotebookEdit')
if (($read + $write) -notcontains $tool) { exit 0 }
if (-not $cwd -or -not $sid -or $sid -notmatch '^[A-Za-z0-9-]+$') { exit 0 }
$target = [string]$ti.file_path; if (-not $target) { $target = [string]$ti.notebook_path }; if (-not $target) { $target = [string]$ti.path }; if (-not $target) { $target = $cwd }
try {
  $base = [IO.Path]::GetFullPath($cwd).TrimEnd('\', '/') + '\'
  $full = $(if ([IO.Path]::IsPathRooted($target)) { [IO.Path]::GetFullPath($target) } else { [IO.Path]::GetFullPath((Join-Path $cwd $target)) })
} catch { exit 0 }
if (-not ($full + '\').StartsWith($base, [StringComparison]::OrdinalIgnoreCase)) { exit 0 }
if ($full -match '\*|\?') { exit 0 }
$never = '(?i)(\\\.claude(\\|$)|\\\.claude-special|\\\.git(\\|$)|settings(\.local)?\.json$|butler-hook\.sh$|butler-slack-approve\.ps1$|butler-slack-listen\.ps1$|butler-live-slack\.ps1$|slack-approve\.cfg$|slack\.cfg$|\\_inc-[^\\]*\.md$|\\CLAUDE\.md$|\\accounts(\\|$)|\\\.butler-slack(\\|$)|\\\.butler-slack(\\|$)|\\coordination\\live\\approve(\\|$))'
if ($full -match $never) { exit 0 }
if ($write -contains $tool -and $full -match '(?i)\\Common(\\|$)') { exit 0 }

# ---- 顯示用摘要 ----
function Cut($s, $n) { $s = [string]$s; if ($s.Length -gt $n) { $s.Substring(0, $n) + '…' } else { $s } }
$detail = ''
switch ($tool) {
  'Edit' { $detail = "舊:" + (Cut $ti.old_string 300) + "`n新:" + (Cut $ti.new_string 300) }
  'MultiEdit' { $detail = "共 $(@($ti.edits).Count) 處修改;第 1 處新:" + (Cut (@($ti.edits)[0].new_string) 300) }
  'Write' { $detail = "寫入 $(([string]$ti.content).Length) 字:" + (Cut $ti.content 300) }
  'NotebookEdit' { $detail = "新內容:" + (Cut $ti.new_source 300) }
  default { if ($ti.pattern) { $detail = "pattern:" + (Cut $ti.pattern 200) } }
}
$u = Kv "$LIVE\$sid.usage"; $task = [string]$u.task; if (-not $task) { $task = [string]$u.name }; if (-not $task) { $task = $sid.Substring(0, 8) }
$rel = $full.Substring([Math]::Min($full.Length, $base.Length - 1)).TrimStart('\'); if (-not $rel) { $rel = '(工作目錄本身)' }

# ---- 建請求 ----
$rb = New-Object byte[] 16; [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($rb)
$id = -join ($rb | ForEach-Object { $_.ToString('x2') })
$t0 = Now
$req = [pscustomobject]@{ id = $id; sid = $sid; task = $task; tool = $tool; target = $rel; detail = $detail; cwd = $cwd; at = $t0; exp = $t0 + $WAIT; pid = $PID; stage = 1 }
try { if (-not [IO.Directory]::Exists($AP)) { [IO.Directory]::CreateDirectory($AP) | Out-Null }; [IO.File]::WriteAllText("$AP\$id.req", ($req | ConvertTo-Json -Compress), $U8) } catch { exit 0 }
Audit ([pscustomobject]@{ at = $t0; ev = 'request'; id = $id; task = $task; sid = $sid; tool = $tool; target = $rel; mode = 'live' })

$ans = ''; $by = ''
while (((Now) - $t0) -lt $WAIT) {
  if ([IO.File]::Exists("$AP\$id.ans")) {
    try { $parts = ([IO.File]::ReadAllText("$AP\$id.ans", $U8)).Trim().Split('|'); if ($parts[0] -in 'allow', 'deny') { $ans = $parts[0]; $by = [string]$parts[1] } } catch {}
    if ($ans) { break }
  }
  if (-not (Stage-On)) { break }
  Start-Sleep -Milliseconds 700
}
foreach ($x in 'req', 'ans') { try { [IO.File]::Delete("$AP\$id.$x") } catch {} }
if ($ans -and (Stage-On)) {
  Audit ([pscustomobject]@{ at = (Now); ev = $ans; id = $id; task = $task; sid = $sid; tool = $tool; target = $rel; by = $by; mode = 'live' })
  $msg = $(if ($ans -eq 'allow') { '[PM] user 在 Slack 核准了這一次(只限這一次工具呼叫)。' } else { '[PM] user 在 Slack 拒絕了這次權限請求。先停下來,等 user 指示。' })
  [pscustomobject]@{ hookSpecificOutput = [pscustomobject]@{ hookEventName = 'PermissionRequest'; decision = [pscustomobject]@{ behavior = $ans; message = $msg } } } | ConvertTo-Json -Depth 4 -Compress
  exit 0
}
Audit ([pscustomobject]@{ at = (Now); ev = $(if ($ans) { 'dropped-switched-off' } elseif (Stage-On) { 'timeout' } else { 'switched-off' }); id = $id; task = $task; sid = $sid; tool = $tool; target = $rel; mode = 'live' })
exit 0
