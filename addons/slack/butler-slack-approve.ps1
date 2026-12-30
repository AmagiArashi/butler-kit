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
#   - 沒人按、或等待中開關被關掉
# 按鈕有效時間 2 小時($Wait;listener 的 $APWIN 要一致)。標準輸入 / 輸出一律 UTF-8,解析失敗也寫 .ask 讓推播說明原因。
# 按鈕過期後 Slack 出「🔄 重新申請」,按了再給一次有效時間(listener 寫 <id>.renew)。
#   本 hook 最長等 $Life(12 小時;settings.json 的 timeout 要比它長)。電腦上先按過時 Claude Code 不一定會結束本 hook,
#   所以自己看對話紀錄有沒有這次呼叫的結果、claude.exe 還在不在;兩者有一個判斷不了,就只等 $BLIND(10 分鐘),也不能重新申請。
# hook 收「所有工具」的權限詢問(settings.json 不設 matcher),能放行的範圍由下面決定。每次先寫 approve\<sid>.ask
#   (工具、要做什麼、為什麼不能在 Slack 按),控制台的紅色推播用它寫清楚;不能在 Slack 按的寫完就 exit 0,照常在電腦按。
# 指令(PowerShell / Bash)要 slack-approve.cfg 有 shell=1;push / 刪除 / 對外 / Common 共用層(Shell-Risk)另需 risky=1,按鈕標 🚨 並再確認一次;
#   會動到設定、授權規則、核准票的指令(Shell-Prot)另需 protected=1。三項都只有控制台在 user 看完風險說明按「是」後才寫入。
#   只能在電腦按(Shell-Why):碰到帳號、權杖、開關檔,含密碼、太長、看不出內容、關沙盒。
#   限制:只比對指令文字;包在腳本檔裡的動作,只有 butler-hook 掃得到的 .ps1 刪除寫法會標出來。
# 兩個開關在 slack.cfg,預設關,只在控制台開(規則見 addons\slack\templates\_inc-slack.md):
#   ask_buttons=on  選項題(AskUserQuestion):user 在 Slack 按選項 → 回 allow + updatedInput.answers。只是答案,不放行任何指令。複選題不支援
#   pushq=on        推送清單:listener 在 user 按核准後寫 approve\<id>.tkt(核准票)。同一個窗、同一個工具、逐字相同、沒過期的「單一條一般推送」才認,用一次就刪
# 結束時寫 approve\<id>.end(請求內容 + 結束原因),listener 用它把卡片改成結果。
# 每次請求、放行、拒絕、逾時都追加到 tmp\butler-slack-approvals.jsonl(mode=live)。
param([string]$Root = '', [int]$Wait = 7200, [int]$Life = 43200, [int]$Owner = 0)   # the last three are for tests only
if (-not $Root) { $Root = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent }   # kit root (two levels above addons\slack)
$BLIND = 600
$U8 = New-Object System.Text.UTF8Encoding($false)
$LIVE = "$Root\coordination\live"; $AP = "$LIVE\approve"; $AUDIT = "$Root\tmp\butler-slack-approvals.jsonl"
function Now { [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() }
function Kv($p) { $h = @{}; try { foreach ($ln in [IO.File]::ReadAllLines($p, $U8)) { $l = ($ln -replace '#.*$', '').Trim(); if ($l -match '^([A-Za-z_]+)\s*=\s*(.*)$') { $h[$Matches[1].ToLower()] = $Matches[2].Trim() } } } catch {}; $h }
function Audit($o) { try { [IO.File]::AppendAllText($AUDIT, (($o | ConvertTo-Json -Compress) + "`n"), $U8) } catch {} }
function Stage-On { $a = Kv "$LIVE\slack-approve.cfg"; return ([string]$a.stage -eq '1') }

function Shell-On { $a = Kv "$LIVE\slack-approve.cfg"; return ([string]$a.stage -eq '1' -and [string]$a.shell -eq '1') }
function Risky-On { $a = Kv "$LIVE\slack-approve.cfg"; return ([string]$a.stage -eq '1' -and [string]$a.risky -eq '1') }
function Prot-On { $a = Kv "$LIVE\slack-approve.cfg"; return ((Risky-On) -and [string]$a.protected -eq '1') }
function Ask-On { $a = Kv "$LIVE\slack.cfg"; return ([string]$a.ask_buttons -eq 'on' -and [string]$a.listen -eq 'on' -and [string]$a.relay -ne 'off') }
function Gate-Open { if ($isAsk) { return (Ask-On) }; return ((Stage-On) -and (-not $isShell -or (Shell-On)) -and (-not $risk -or (Risky-On)) -and (-not $prot -or (Prot-On))) }
$SHELLMAX = 5600   # 完整顯示的上限(Slack 一段 3000 字,分兩段)
function Shell-Why([string]$cmd) {   # 回傳「為什麼只能在電腦按」;空字串 = 可以在 Slack 按
  if (-not $cmd.Trim()) { return '讀不到指令內容' }
  if ($cmd.Length -gt $SHELLMAX) { return '指令太長,Slack 上顯示不完整' }
  if ($cmd -match '\r(?!\n)|[\x85\u00A0\u2000-\u200A\u2028\u2029\u202F\u205F\u3000]\s*$|[\x85\u00A0\u2028\u2029]') { return '指令含不尋常的換行或空白字元' }
  if ($cmd -match '[\u200B-\u200F\u202A-\u202E\u2060-\u2069\uFEFF\x00-\x08\x0B\x0C\x0E-\x1F]') { return '指令含看不見的字元' }
  $c = $cmd -replace '[`\\]\r?\n', ' '
  if ($c -match '(?i)\b(glpat-|xox[a-z]-|xapp-|sk-|ghp_|github_pat_)[\w-]+|bearer\s+\S|(token|password|passwd|pwd|secret|api[_-]?key)["'']?\s*[=:]\s*\S|--?(token|password)\s+\S') { return '指令裡可能有密碼或權杖' }
  # .claude\state(工作紀錄)與 .claude\projects(對話紀錄;memory 除外)不是設定;路徑帶 .. 就不豁免
  $cs = $c; if ($c -notmatch '\.\.[\\/]' -and $c -notmatch '(?i)[\\/]memory\b') { $cs = $c -replace '(?i)\.claude[\\/](state|projects)(?=[\\/\s"'';&|)]|$)', '' }
  if ($c -match '(?i)\.claude\.json|\.butler-slack|auth\.json|\.credentials|(?<![\w)\]])\.env(?!\w)|\.git\w+-[\w-]*token|(app|bot)-token|\.ssh[\\/]|\.git-credentials|\.npmrc|\.netrc|\bcmdkey\b|\bgit\s+credential|[\\/]accounts\b(?![\\/]switch\.log)') { return '指令碰到帳號或權杖檔案' }
  # 單純讀取的一段(cat / Get-Content / grep … 沒有寫檔、沒有子指令)可以讀設定與規則檔
  $rd = '(?i)^\s*(cat|head|tail|ls|dir|wc|grep|diff|cmp|stat|Get-Content|gc|Get-ChildItem|gci|Get-Item|Select-String|Test-Path|sed\s+-n\s+["'']?[\d,$p;\s]+["'']?)\s'
  $cs = (@($cs -split '\r?\n|;|\|\|?|&&') | Where-Object { -not ($_ -match $rd -and ($_ -replace '\d?>\s*(&\d|/dev/null|\$null)', '') -notmatch '[>`]|\$\(|<\(|\s-(exec|delete)\b|--output') }) -join "`n"
  if ($cs -match '(?i)\.claude(?!\w)|\.git[\\/]|settings(\.local)?\.json|butler-hook\.sh|butler-slack[\w-]*\.ps1|butler-live-slack\.ps1|slack[\w-]*\.cfg|butler\.cfg|protected\.cfg|_inc-[^\s]*\.md|CLAUDE\.md|[\\/]accounts\b|\.butler-slack|live[\\/]approve|\.tkt\b|pushq\.json|auth\.json|\.credentials|(?<![\w)\]])\.env(?!\w)|\.git\w+-[\w-]*token|(app|bot)-token|\.ssh[\\/]|\.git-credentials|\.npmrc|\.netrc|butler-account|butler-launch|CLAUDE_CONFIG_DIR|CODEX_HOME|\bcmdkey\b|\bgit\s+credential') { return '指令碰到受保護的檔案(設定、授權規則、帳號這類)' }
  if ($c -match '(?i)\b(powershell|pwsh)(\.exe)?\b[^\n|;&]*\s-(e|ec|enc\w*)\s|\b(iex|Invoke-Expression)\b|FromBase64String|base64\s+(-d|--decode)|(^|[;&|\n(]\s*)eval\s|[|]\s*(ba|z)?sh\b') { return '看不出實際會執行什麼(編碼過或動態產生的指令)' }
  return ''
}
function Shell-Prot([string]$cmd) {   # Shell-Why 擋下的原因只有「設定、授權規則、核准票」時,回傳碰到的檔名(可在 Slack 按,標 🚨);還有別的原因就回空字串
  # 不在這裡 = 照舊只能電腦:開關檔(slack-approve.cfg、slack.cfg、butler.cfg)、.git、.claude 其他內容、帳號、權杖、編碼或動態產生的指令
  $re = '(?i)(?:\.claude[\\/])?settings(?:\.local)?\.json|\.claude[\\/](?:skills|agents|commands|hooks|rules)(?=[\\/])|butler-hook\.sh|butler-slack[\w-]*\.ps1|butler-live-slack\.ps1|_inc-[\w-]+\.md|CLAUDE\.md|live[\\/]approve(?![\w-])|[\w-]*\.tkt\b|pushq\.json'
  if ($cmd -match '\.\.[\\/]') { return '' }
  $m = @([regex]::Matches($cmd, $re) | ForEach-Object { ($_.Value -split '[\\/]')[-1] } | Select-Object -Unique); if (-not $m.Count) { return '' }
  if (Shell-Why ([regex]::Replace($cmd, $re, 'PROT'))) { return '' }
  return ((@($m | Select-Object -First 3) -join '、') + $(if ($m.Count -gt 3) { " 等 $($m.Count) 個" }))
}
function Shell-Risk([string]$cmd) {   # 回傳高風險的種類;空字串 = 一般指令
  $c = $cmd -replace '[`\\]\r?\n', ' '
  $g = '(?i)\bgit(?:\.exe)?["'']?(?:\s+(?:-c|--git-dir|--work-tree|--namespace|--exec-path)\s+(?:"[^"]*"|''[^'']*''|[^\s;&|]+)|\s+--?[\w-]+(?:=(?:"[^"]*"|''[^'']*''|\S+))?)*\s+'
  $gr = 'push\b|branch\s[^;&|\n]*(?<![\w-])(-[a-z]*d\b|--delete)|reset\s[^;&|\n]*--hard|clean\b|checkout\s[^;&|\n]*(\s--(\s|$)|\s-f\b|--force|\s\.(\s|$))|checkout\s+(--|-f|\.)(\s|$)|restore\b|switch\s[^;&|\n]*(--discard-changes|--force|\s-f\b)|stash\s+(drop|clear)|tag\s[^;&|\n]*(-d\b|--delete)|filter-(branch|repo)|update-ref|update-index[^;&|\n]*160000|reflog\s+(expire|delete)|gc\b[^;&|\n]*--prune|worktree\s+(remove|prune)|submodule\s+(deinit|foreach)|remote\s+(add|set-url|remove|rm|rename)|send-pack|lfs\s+(push|prune)'
  if ($c -match ($g + '(' + $gr + ')') -or $c -match '(?i)\bpush\s+(origin|--force|-f|-u)\b|160000') { return 'push、刪分支、還原檔案這類 git 動作' }
  $del = '(?<![\w.:$/\\-])(remove-item|rd|rmdir|del|ri|erase|rm|unlink)(\.exe)?(?=\s|$)'
  foreach ($m in [regex]::Matches($c, "(?i)$del[^;&|\n]*")) {
    if ($m.Value -match '(?i)\s-[rf]|\s-[a-z]{0,3}[rf](\s|$)|--(recursive|force)|\s/[sqf]\b|[*?$@(]') { return '強制、遞迴或整批刪檔' }
  }
  if ($c -match "(?i)[|]\s*$del|\bxargs\b[^;&|\n]*\brm\b|\s-delete\b|-exec\s+rm\b|::Delete\(|\.Delete\(|\brmtree\b|\brmSync\b|\brimraf\b|os\.(remove|unlink)|\bClear-Content\b|robocopy\b[^;&|\n]*/(mir|purge|move)\b|\bFormat-Volume\b|\bdiskpart\b|\breg(\.exe)?\s+delete|\bshutdown\b|\b(Restart|Stop)-Computer\b") { return '強制、遞迴或整批刪檔' }
  if ($c -match '(?i)\b(gh|glab)(\.exe)?\s+\S+\s+(create|merge|close|reopen|delete|edit|comment|note|update|approve|review|upload|sync)\b|\b(gh|glab)(\.exe)?\s+api\b|\bcurl(\.exe)?\b[^;&|\n]*\s(-X|-d|-F|-T|--request|--data[\w-]*|--form[\w-]*|--json|--upload-file)|\b(irm|iwr|Invoke-RestMethod|Invoke-WebRequest)\b[^;&|\n]*\s-(Method\s+["'']?(?!get\b)|Body|InFile|Form)|\bnpm\s+(publish|unpublish)|\b(ssh|scp|sftp)(\.exe)?\s') { return '送資料到遠端' }
  if ($c -match '(?i)[\\/]Common([\\/]|["''\s]|$)') { return 'Common 共用層' }
  return ''
}
function Hook-Flagged {   # butler-hook 剛把這個指令判成不可逆,或在要執行的 .ps1 裡看到刪檔寫法
  try { foreach ($l in @([IO.File]::ReadAllLines("$LIVE\$sid.events", $U8) | Select-Object -Last 12)) { $f = $l.Split('|'); if ($f[1] -in 'irreversible', 'ps1_ask', 'approve_dir' -and ((Now) - [long]$f[0]) -le 30) { $script:HookWhy = $(if ($f[1] -eq 'approve_dir') { '指令碰到 Slack 核准資料夾' } else { '要執行的腳本裡有刪檔寫法,或 butler-hook 判定不可逆' }); return $true } } } catch {}
  return $false
}

# ---- 推送清單的核准票----
# 下面兩個函式和 butler-slack-cards.ps1 的同名函式必須逐字相同(測試會比對)
function Push-Parse([string]$c) {   # 只認這一種寫法:git -C <絕對路徑> push <遠端名稱> <40 碼 commit>:refs/heads/<分支>。字元用白名單,所以不可能夾帶第二條指令、變數、重導向、選項
  $m = [regex]::Match($c, '\Agit -C (?:"(?<r>[A-Za-z]:/[A-Za-z0-9_ ./()+-]+)"|(?<r>[A-Za-z]:/[A-Za-z0-9_./+-]+)) push (?<m>[A-Za-z0-9][A-Za-z0-9_.-]*) (?<c>[0-9a-f]{40}):refs/heads/(?<b>[A-Za-z0-9][A-Za-z0-9_./-]*)\z')
  if (-not $m.Success) { return $null }
  $r = $m.Groups['r'].Value; $b = $m.Groups['b'].Value
  if ($r -match '(^|/)\.\.?(/|$)' -or $b -match '\.\.|//|/\.|\.lock(/|$)|[/.]$') { return $null }
  return @{ repo = $r; remote = $m.Groups['m'].Value; commit = $m.Groups['c'].Value; branch = $b }
}
function Git-Raw([string]$repo, [string]$a) {   # 用 PATH 上的 git(不會撿到目前資料夾裡的 git.exe),輸出固定當 UTF-8;失敗 = $null
  $i = New-Object Diagnostics.ProcessStartInfo @(Get-Command git -CommandType Application -ErrorAction Stop)[0].Source, "-C `"$repo`" $a"
  $i.UseShellExecute = $false; $i.CreateNoWindow = $true; $i.RedirectStandardOutput = $true; $i.RedirectStandardError = $true; $i.StandardOutputEncoding = New-Object Text.UTF8Encoding($false)
  $p = [Diagnostics.Process]::Start($i); $e = $p.StandardError.ReadToEndAsync(); $o = $p.StandardOutput.ReadToEndAsync()
  if (-not $p.WaitForExit(15000)) { try { $p.Kill() } catch {}; return $null }
  if ($p.ExitCode -ne 0) { return $null }; return $o.Result
}
function Same([string]$a, [string]$b) { return [string]::Equals($a, $b, [StringComparison]::Ordinal) }   # 逐字元比。-ceq 會忽略零寬字元與 U+FFFD,安全檢查不能用
function Repo-Look([string]$repo, [string]$remote, [string]$commit = '') {   # 這個 repo 能不能走推送清單、會推到哪個網址、指紋。白名單:沒列到的設定 / 環境變數 / hook 一律不收。網址、檢查、指紋都來自同一次讀取
  $bad = { param($w) @{ why = $w; url = ''; print = '' } }
  try {
    $raw = Git-Raw $repo 'config --list -z --show-scope'; if (-not $raw) { return (& $bad '讀不到 repo 的 git 設定') }
    $f = $raw.Split([char]0); if ($f.Count % 2 -ne 1 -or $f[$f.Count - 1] -ne '') { return (& $bad '讀不到 repo 的 git 設定') }
    $ok = '^(core\.(autocrlf|fscache|symlinks|longpaths|compression|bare|filemode|ignorecase|logallrefupdates|repositoryformatversion|worktree|quotepath|safecrlf|eol|precomposeunicode|editor|excludesfile|preloadindex|untrackedcache|abbrev)|extensions\.worktreeconfig|(user|branch|gui|color|alias|gc|maintenance|gitflow|pull|rebase|merge|diff|advice|commit|index|rerere|init|column|status|log)\..+|safe\.directory|fetch\.(prune|prunetags|parallel)|push\.(default|autosetupremote)|remote\.pushdefault|remote\..+\.(url|fetch|tagopt|prune)|submodule\.active|submodule\..+\.(url|update|active|branch|path|ignore|shallow)|filter\.lfs\.(clean|smudge|process|required)|lfs\.repositoryformatversion|lfs\..+\.(access|locksverify)|http\.(postbuffer|version|lowspeedlimit|lowspeedtime))$'
    $url = @(); $keep = @()
    for ($i = 0; $i -lt $f.Count - 1; $i += 2) {
      $sc = $f[$i]; $x = $f[$i + 1]; $n = $x.IndexOf("`n"); $k = $(if ($n -ge 0) { $x.Substring(0, $n) } else { $x }); $v = $(if ($n -ge 0) { $x.Substring($n + 1) } else { '' })
      # git-lfs 逐行讀 git config:鍵裡的 = 或值裡的換行會變成另一個設定,所以所有類別都先查
      if (($k -match '[^\x20-\x7E]|=' -and $k -cnotmatch '\Abranch\.[\x20-\x3C\x3E-\x7E\u3400-\u9FFF\uF900-\uFAFF\uFF01-\uFF5E]+\z') -or $x.IndexOf([char]0xFFFD) -ge 0 -or $v -match '[\x00-\x08\x0A-\x1F\x7F\x85\u2028\u2029]') { return (& $bad 'repo 有寫法不尋常的 git 設定(特殊字元、換行或等號)') }
      if ($sc -cnotin 'system', 'global', 'local', 'worktree') { return (& $bad "git 設定 $k 是從環境變數帶進來的") }
      $top = $sc -cin 'system', 'global'
      $pass = $k -match $ok -or ($top -and (($k -match '^credential(\..+)?\.helper$' -and $v -cmatch '\A(manager|manager-core)?\z') -or $k -match '^credential\..+\.(provider|usehttppath)$')) -or ($sc -ceq 'system' -and $k -match '^http\.(sslbackend|sslcainfo)$')
      if (-not $pass) { return (& $bad "repo 有不在安全清單裡的 git 設定($($k -replace '(?<=://)[^/@]*@', ''))") }
      if (Same $k "remote.$remote.url") { $url += $v }
      if ($k -notmatch '^(user|branch|gui|color|alias|gc|maintenance|gitflow|advice|column|status|log|submodule)\.') { $keep += "$($sc.Length):$sc$($x.Length):$x" }   # 開新分支、改名字這類不影響推送,不讓票失效
    }
    if ($url.Count -ne 1 -or -not $url[0]) { return (& $bad '這個 repo 沒有這個遠端,或遠端有多個網址') }
    $u = $url[0]; if ($u -match '[^\x21-\x7E]' -or $u -notmatch '^(https?://|ssh://|[\w.-]+@[\w.-]+:(?!:)|[A-Za-z]:[/\\])') { return (& $bad '遠端網址不是 https、ssh 或本機資料夾') }
    foreach ($e in @(Get-ChildItem Env:)) {
      if ($e.Name -match '^(https?|all)_proxy$|^SSH_ASKPASS|^GCM_(?!INTERACTIVE$)|^SSLKEYLOGFILE$|^BASH_ENV$|^ENV$|^BASH_FUNC_|^GIT_(?!(NO_LAZY_FETCH|TERMINAL_PROMPT|EDITOR|SEQUENCE_EDITOR|PAGER|MERGE_AUTOEDIT|OPTIONAL_LOCKS|LFS_SKIP_SMUDGE|(AUTHOR|COMMITTER)_\w+|CONFIG_NOSYSTEM|CONFIG_GLOBAL)$)') { return (& $bad "環境變數 $($e.Name) 會改變推送行為") }
      if ($e.Name -match '^GIT_CONFIG') { $keep += "env:$($e.Name)=$($e.Value)" }
    }
    $d = Git-Raw $repo 'rev-parse --path-format=absolute --show-toplevel --git-common-dir'; if (-not $d) { return (& $bad '讀不到 repo 的位置') }
    $d = @($d.TrimEnd("`n").Split("`n")); if ($d.Count -ne 2 -or ($d -join '') -match '[^\x20-\x7E]') { return (& $bad 'repo 的位置含特殊字元') }
    if ($d[0].TrimEnd('/') -ine $repo.TrimEnd('/')) { return (& $bad "repo 路徑要寫最上層:$($d[0])") }
    $lc = Git-Raw $repo 'ls-files --cached -- .lfsconfig'; $lh = Git-Raw $repo 'ls-tree --name-only HEAD -- .lfsconfig'
    if ($null -eq $lc -or $null -eq $lh -or $lc -or $lh -or [IO.File]::Exists("$repo/.lfsconfig")) { return (& $bad 'repo 有 .lfsconfig,LFS 檔案可能送到別處') }
    foreach ($lg in 'remotes', 'branches') { if ([IO.File]::Exists("$($d[1])/$lg/$remote")) { return (& $bad "repo 有舊式的遠端設定檔(.git/$lg)") } }
    if ($commit) {   # push 的來源寫 40 碼時,git 會先找同名的 ref:有同名的就可能推出別的 commit
      $rf = Git-Raw $repo 'for-each-ref --format=%(refname)'; if ($null -eq $rf -or $commit -notmatch '\A[0-9a-f]{40}\z' -or $rf -match '(?m)^refs/replace/' -or [IO.File]::Exists("$($d[1])/info/grafts") -or $rf -match "(?i)(^|[/\n])$commit([/\r\n]|$)" -or [IO.File]::Exists("$($d[1])/$commit")) { return (& $bad 'repo 裡有和這個 commit 編號同名的分支或標籤,或有 replace / grafts') }
    }
    $hd = "$($d[1])/hooks"
    if ([IO.Directory]::Exists($hd)) {
      foreach ($h in [IO.Directory]::GetFiles($hd)) {
        if ([IO.Path]::GetFileName($h) -notmatch '^(pre-push|reference-transaction)(\.(?!sample$).*)?$') { continue }
        $t = [Text.Encoding]::GetEncoding(28591).GetString([IO.File]::ReadAllBytes($h))   # 逐位元組看,不讓編碼把差異吃掉
        if ([IO.Path]::GetFileName($h) -cne 'pre-push' -or $t -cnotmatch '\A#!/bin/sh\r?\ncommand -v git-lfs >/dev/null 2>&1 \|\| \{ (echo >&2|printf >&2 "\\n%s\\n\\n") "(\\n)?[\x20\x21\x23\x25-\x5B\x5D-\x5F\x61-\x7E]*(\\n)?"; exit 2; \}\r?\ngit lfs pre-push "\$@"\r?\n?\z') { return (& $bad "推送時會執行這個 repo 自己的程式($([IO.Path]::GetFileName($h)))") }   # 只認 git-lfs 原廠的兩種寫法
        $keep += "hook:$($t.Length):$t"
      }
    } elseif ([IO.File]::Exists($hd)) { return (& $bad 'hooks 位置不正常') }
    $sh = [Security.Cryptography.SHA256]::Create().ComputeHash((New-Object Text.UTF8Encoding($false)).GetBytes((@("$($d[0].ToLower())|$($d[1])", $u) + $keep) -join [string][char]0))
    return @{ why = ''; url = $u; print = (-join ($sh | ForEach-Object { $_.ToString('x2') })) }
  } catch { return (& $bad '檢查 repo 設定時出錯') }
}
function Repo-Print([string]$repo, [string]$remote, [string]$commit = '') { return [string](Repo-Look $repo $remote $commit).print }   # 指紋;空字串 = 不放行
function Cmd-Hash([string]$c) { return -join ([Security.Cryptography.SHA256]::Create().ComputeHash($U8.GetBytes($c)) | ForEach-Object { $_.ToString('x2') }) }   # 原文,不整理:差一個空白或換行就不認
function Ticket-On { $c = Kv "$LIVE\slack.cfg"; return ([string]$c.pushq -eq 'on' -and [string]$c.listen -eq 'on' -and [string]$c.relay -ne 'off' -and (Stage-On) -and (Shell-On) -and (Risky-On)) }
function Order-Ok($t) {   # 票要對得上 pushq.json 裡一張「已核准」的單
  for ($i = 0; $i -lt 5; $i++) {
    try {
      $s = New-Object IO.FileStream("$AP\pushq.json", [IO.FileMode]::Open, [IO.FileAccess]::Read, ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete)); try { $x = (New-Object IO.StreamReader($s, $U8)).ReadToEnd() } finally { $s.Dispose() }
      $m = @(@(($x | ConvertFrom-Json).orders) | Where-Object { Same $_.tkt $t.id })
      return ($m.Count -eq 1 -and (Same $m[0].id $t.order) -and (Same $m[0].state 'ok') -and -not $m[0].used -and (Same $m[0].sid $sid) -and (Same $m[0].cmd $cmd) -and (Same $m[0].print $t.print))
    } catch { Start-Sleep -Milliseconds 60 }
  }
  return $false
}
function Take-Ticket {   # 找得到能用的票 = 先把票拿走(改名成功的人才算拿到)、再查一次時間與開關、再回傳;其他任何情況回 $null,照現行流程問
  if (-not (Ticket-On)) { return $null }
  if ([string]$j.agent_id) { return $null }   # 子代理不能用
  $p = Push-Parse $cmd; if (-not $p) { return $null }
  $h = Cmd-Hash $cmd
  $fs = @(); try { $fs = @([IO.Directory]::GetFiles($AP, '*.tkt') | Where-Object { [IO.Path]::GetExtension($_) -eq '.tkt' }) } catch {}
  foreach ($f in $fs) {
    try {
      $t = [IO.File]::ReadAllText($f, $U8) | ConvertFrom-Json; $n = Now
      if ([string]$t.id -cnotmatch '\A[0-9a-f]{32}\z' -or [IO.Path]::GetFileNameWithoutExtension($f) -cne [string]$t.id) { continue }
      if ([IO.File]::Exists("$AP\$($t.id).refused") -or [IO.File]::Exists("$AP\$($t.id).spent")) { continue }   # 已收回(當時檔案被占用刪不掉)
      if (-not (Same $t.sid $sid) -or -not (Same $t.tool $tool) -or -not (Same $t.hash $h)) { continue }
      if ([long]$t.at -gt ($n + 5) -or [long]$t.exp -le $n -or ([long]$t.exp - [long]$t.at) -gt 7200) { continue }
      $rp = Repo-Print $p.repo $p.remote $p.commit; if (-not $rp -or -not (Same $rp ([string]$t.print))) { Audit ([pscustomobject]@{ at = $n; ev = 'ticket-refused'; id = [string]$t.id; order = [string]$t.order; sid = $sid; why = 'repo 的遠端網址或推送設定和核准時不同'; mode = 'live' }); continue }
      if (-not (Order-Ok $t)) { continue }   # 傳話程式的紀錄裡沒有這張票 = 不是按鈕開出來的
      [IO.File]::Move($f, "$f.used"); try { [IO.File]::Delete("$f.used") } catch {}
      try { (New-Object IO.FileStream("$AP\$($t.id).spent", [IO.FileMode]::CreateNew)).Dispose() } catch { return $null }   # 用過的永久記號:票檔被放回來也不能再用
      $no = $(if ([long]$t.exp -le (Now)) { '執行時剛好過期' } elseif (-not (Ticket-On)) { '執行時功能已關閉' } elseif ([IO.File]::Exists("$AP\$($t.id).refused")) { '核准已被收回' } else { '' })   # 上面查 git 要時間,拿到票之後再看一次
      if ($no) { try { [IO.File]::WriteAllText("$AP\$($t.id).refused", $no, $U8) } catch {}; Audit ([pscustomobject]@{ at = (Now); ev = 'ticket-refused'; id = [string]$t.id; order = [string]$t.order; sid = $sid; why = $no; mode = 'live' }); return $null }
      return $t
    } catch { continue }
  }
  return $null
}
function Send-Out($o) { $ob = $U8.GetBytes(($o | ConvertTo-Json -Depth 14 -Compress) + "`n"); $so = [Console]::OpenStandardOutput(); $so.Write($ob, 0, $ob.Length); $so.Flush() }   # 管線輸出是 cp950,中文訊息會變亂碼

# ---- 選項題----
function Ask-Why {   # 為什麼這題不能在 Slack 答;空字串 = 可以
  $qs = @($ti.questions); if (-not $qs.Count -or -not $qs[0]) { return '讀不到題目' }
  if ($qs.Count -gt 8) { return '題目太多' }
  $seen = New-Object 'System.Collections.Generic.HashSet[string]'
  foreach ($q in $qs) {
    if (-not ([string]$q.question).Trim() -or -not $seen.Add([string]$q.question)) { return '題目空白或重複,對不回答案' }
    if ($q.multiSelect) { return '有複選題' }
    $os = @($q.options | Where-Object { $_ -and ([string]$_.label).Trim() }); if ($os.Count -lt 2 -or $os.Count -gt 10 -or $os.Count -ne @($q.options).Count) { return '沒有固定選項(要打字)' }
    if (@($os | ForEach-Object { [string]$_.label } | Select-Object -Unique).Count -ne $os.Count) { return '選項文字重複' }
  }
  return ''
}
function Ask-Key($i) { return (@($i.questions | ForEach-Object { Norm $_.question }) -join "`n") }

# ---- 這次詢問是否已經不用等了 ----
function Owner-Pid {   # 叫起本 hook 的 claude.exe;找不到 = 0
  try { $p = [int]$env:CLAUDE_PID; if ($p -and (Get-Process -Id $p -ErrorAction Stop).ProcessName -eq 'claude') { return $p } } catch {}
  try {
    $p = $PID
    for ($i = 0; $i -lt 8; $i++) {
      $p = [int](Get-CimInstance Win32_Process -Filter "ProcessId=$p" -Property ParentProcessId -ErrorAction Stop).ParentProcessId; if (-not $p) { return 0 }
      if ((Get-Process -Id $p -ErrorAction Stop).ProcessName -eq 'claude') { return $p }
    }
  } catch {}
  return 0
}
function Norm($t) { return (([string]$t) -replace '\r', '' -replace '[ \t]+(?=\n|$)', '').Trim() }   # Claude Code 會整理行尾空白,兩邊不一定逐字相同
function Same-Call($b) {   # 對話紀錄裡的這個呼叫 = 這次詢問的呼叫
  if ([string]$b.type -ne 'tool_use' -or [string]$b.name -ne $tool) { return $false }
  if ($tool -eq 'AskUserQuestion') { $x = Ask-Key $ti; return ($x -and $x -ceq (Ask-Key $b.input)) }
  $hit = $false
  foreach ($k in 'command', 'pattern', 'old_string', 'new_string', 'content', 'new_source', 'file_path', 'notebook_path', 'path') {
    $x = Norm $ti.$k; $y = Norm $b.input.$k; if (-not $x -and -not $y) { continue }
    if ($k -like '*path') { $x = $x.Replace('/', '\'); $y = $y.Replace('/', '\') }
    if (-not $x -or -not $y -or -not ($x.EndsWith($y, [StringComparison]::OrdinalIgnoreCase) -or $y.EndsWith($x, [StringComparison]::OrdinalIgnoreCase))) { return $false }
    $hit = $true
  }
  return $hit
}
# 追蹤對話紀錄:等待中這次呼叫可能還沒寫進去(處理完才連同結果一起寫),所以一直看新增的部分。子代理的紀錄在 <sid>\subagents\ 下
$script:track = @{}
function Track-Files { @($tp) + @(try { Get-ChildItem ($tp -replace '\.jsonl$', '\subagents') -Filter *.jsonl -Recurse -ErrorAction Stop | ForEach-Object { $_.FullName } } catch {}) }
function Track-Start {   # hook 一開始就記下各檔長度;在這之後才出現的結果才算數
  if (-not $tp -or -not [IO.File]::Exists($tp)) { return $false }
  foreach ($f in Track-Files) {
    try { $fi = New-Object IO.FileInfo($f); $near = $fi.LastWriteTimeUtc -gt [DateTime]::UtcNow.AddMinutes(-3); $script:track[$f] = @{ pos = $(if ($near) { [Math]::Max(0, $fi.Length - 3MB) } else { $fi.Length }); start = $fi.Length; ids = @{} } } catch {}
  }
  return $true
}
function Call-Done {   # 這次呼叫已有結果(電腦上允許並做完、拒絕、中斷都會有)
  foreach ($f in Track-Files) {
    if (-not $script:track.ContainsKey($f)) { $script:track[$f] = @{ pos = 0; start = 0; ids = @{} } }
    $k = $script:track[$f]
    try {
      if ((New-Object IO.FileInfo($f)).Length -le $k.pos) { continue }
      $fs = New-Object IO.FileStream($f, [IO.FileMode]::Open, [IO.FileAccess]::Read, ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
      try { [void]$fs.Seek($k.pos, [IO.SeekOrigin]::Begin); $ms = New-Object IO.MemoryStream; $fs.CopyTo($ms); $buf = $ms.ToArray() } finally { $fs.Dispose() }
      $end = [Array]::LastIndexOf($buf, [byte]10); if ($end -lt 0) { continue }   # 只處理寫完整的行
      $at = $k.pos; $k.pos += $end + 1
      foreach ($line in $U8.GetString($buf, 0, $end).Split("`n")) {
        $at += $U8.GetByteCount($line) + 1
        if ($line.Contains('"tool_use"') -and $line.Contains("`"$tool`"")) {
          $d = $null; try { $d = $line | ConvertFrom-Json } catch {}
          foreach ($b in @($d.message.content)) { if ($b -and (Same-Call $b)) { $k.ids[[string]$b.id] = 1 } }
        } elseif ($k.ids.Count -and $line.Contains('"tool_use_id"')) {
          foreach ($c in @($k.ids.Keys)) { if ($line.Contains("`"tool_use_id`":`"$c`"")) { if ($at -gt $k.start) { return $true }; $k.ids.Remove($c) } }   # start 之前就有結果 = 以前的同樣呼叫
        }
      }
    } catch {}
  }
  return $false
}

# [Console]::In 用系統編碼(cp950)解 UTF-8,中文後面緊接引號時會把引號吃掉、JSON 壞掉→ 直接讀位元組流
$raw = ''; try { $raw = (New-Object IO.StreamReader([Console]::OpenStandardInput(), $U8)).ReadToEnd() } catch {}
$j = $null; try { $j = $raw | ConvertFrom-Json } catch {}
$tool = [string]$j.tool_name; $ti = $j.tool_input; $cwd = [string]$j.cwd; $sid = [string]$j.session_id; $tp = [string]$j.transcript_path; $tracked = $false
if (-not $j) {   # 讀不懂就不表態(回電腦詢問),但要留下原因;只從原文撈出窗號和工具名稱
  $sid = [regex]::Match($raw, '"session_id"\s*:\s*"([A-Za-z0-9-]+)"').Groups[1].Value; $tool = [regex]::Match($raw, '"tool_name"\s*:\s*"([\w-]+)"').Groups[1].Value
}
if ($sid -notmatch '^[A-Za-z0-9-]+$') { Audit ([pscustomobject]@{ at = (Now); ev = 'unreadable'; sid = ''; tool = $tool; len = $raw.Length; mode = 'live' }); exit 0 }
$what = ''
foreach ($k in 'command', 'file_path', 'notebook_path', 'path', 'url', 'query') { $v = [string]$ti.$k; if ($v) { $what = $v; break } }
if (-not $what -and $tool -eq 'AskUserQuestion') { try { $what = [string]@($ti.questions)[0].question } catch {} }
if ($what.Length -gt 600) { $what = $what.Substring(0, 600) }
$tracked = Track-Start
function Save-Ask($why, $done = $false) {   # approve\<sid>.ask:只給推播看,不是核准請求(listener 只讀 *.req)
  try {
    if (-not [IO.Directory]::Exists($AP)) { [IO.Directory]::CreateDirectory($AP) | Out-Null }
    [IO.File]::WriteAllText("$AP\$sid.ask", ([pscustomobject]@{ sid = $sid; tool = $tool; what = $what; desc = $(try { $d = ([string]$j.tool_input.description) -replace '\s+', ' '; $d.Substring(0, [Math]::Min(150, $d.Length)) } catch { '' }); why = $why; at = (Now); done = $done } | ConvertTo-Json -Compress), $U8)
  } catch {}
}
function Exit-ToPc($why) { Save-Ask $why; exit 0 }   # 不表態 = 回到電腦詢問
if (-not $j) { Audit ([pscustomobject]@{ at = (Now); ev = 'unreadable'; sid = $sid; tool = $tool; len = $raw.Length; mode = 'live' }); Exit-ToPc '核准程式讀不懂這次詢問的內容(解析失敗),所以沒有按鈕' }

# ---- 階段 1 資格 ----
$read = @('Read', 'Grep', 'Glob'); $write = @('Edit', 'Write', 'MultiEdit', 'NotebookEdit')
$isShell = $tool -cin 'Bash', 'PowerShell'; $isAsk = $tool -ceq 'AskUserQuestion'; $risk = ''; $prot = ''
if ($isAsk) {
  $aw = Ask-Why; if ($aw) { Exit-ToPc "這題要回電腦答($aw)" }
  if ([string](Kv "$LIVE\slack.cfg").ask_buttons -ne 'on') { Exit-ToPc '選項題按鈕沒開(控制台「🧩 Slack 選項」可開)' }
} elseif ($isShell) {
  $cmd = [string]$ti.command
  $sw = Shell-Why $cmd
  if ($sw) { $prot = Shell-Prot $cmd; if (-not $prot) { Exit-ToPc $sw }; if (-not (Prot-On)) { Exit-ToPc "$sw。要在手機按:控制台「🔐 Slack 核准」關掉再開一次,同意新版說明" } }
  if ($ti.dangerouslyDisableSandbox) { Exit-ToPc '這次要求關閉沙盒' }
  $risk = Shell-Risk $cmd; if (-not $risk -and (Hook-Flagged)) { $risk = $script:HookWhy }
  if ($prot) { $risk = "會動到設定、授權規則或核准票:$prot" + $(if ($risk) { ";$risk" }) }
  if (-not $cwd) { Exit-ToPc '讀不到這個窗的工作目錄' }
} else {
if (($read + $write) -notcontains $tool) { Exit-ToPc '這類工具不在 Slack 可核准的範圍' }
if (-not $cwd) { Exit-ToPc '讀不到這個窗的工作目錄' }
$target = [string]$ti.file_path; if (-not $target) { $target = [string]$ti.notebook_path }; if (-not $target) { $target = [string]$ti.path }; if (-not $target) { $target = $cwd }
if ($target -match '\*|\?') { Exit-ToPc '路徑含萬用字元' }   # 先擋:PS 5.1 的 GetFullPath 遇到 * 會丟例外
try {
  $base = [IO.Path]::GetFullPath($cwd).TrimEnd('\', '/') + '\'
  $full = $(if ([IO.Path]::IsPathRooted($target)) { [IO.Path]::GetFullPath($target) } else { [IO.Path]::GetFullPath((Join-Path $cwd $target)) })
} catch { Exit-ToPc '目標路徑無法判斷' }
if (-not ($full + '\').StartsWith($base, [StringComparison]::OrdinalIgnoreCase)) { Exit-ToPc '檔案在這個窗的工作目錄外' }
if ($full -match '\*|\?') { Exit-ToPc '路徑含萬用字元' }
$never = '(?i)(\\\.claude(\\|$)|\\\.claude-special|\\\.git(\\|$)|settings(\.local)?\.json$|butler-hook\.sh$|\\butler-slack[^\\]*\.ps1$|\\butler-live[^\\]*\.ps1$|\\butler-note-watcher[^\\]*$|\\butler-slack-cards[^\\]*\.json$|pushq\.json$|\.tkt$|slack-approve\.cfg$|slack\.cfg$|butler\.cfg$|\\_inc-[^\\]*\.md$|\\CLAUDE\.md$|\\accounts(\\|$)|\\\.butler-slack(\\|$)|\\coordination\\live\\approve(\\|$))'
if ($full -match $never) { Exit-ToPc '受保護的檔案(設定、授權規則、帳號這類)只能在電腦按' }
if ($write -contains $tool -and $full -match '(?i)\\Common(\\|$)') { $risk = 'Common 共用層' }
}

# ---- 可以在 Slack 按的工具,但核准功能現在能不能用 ----
if (-not $isAsk -and -not (Stage-On)) { Exit-ToPc 'Slack 核准是關的(控制台「🔐 Slack 核准」可開)' }
if ($isShell -and -not (Shell-On)) { Exit-ToPc '指令核准還沒開(控制台「🔐 Slack 核准」關掉再開一次,同意新版說明)' }
if ($risk -and -not (Risky-On)) { Exit-ToPc "高風險($risk):還沒開放在 Slack 按(控制台「🔐 Slack 核准」關掉再開一次,同意新版說明)" }
$cfg = Kv "$LIVE\slack.cfg"
if ([string]$cfg.listen -ne 'on') { Exit-ToPc 'Slack 傳話是關的(控制台「💬 Slack 傳話」可開)' }
if ([string]$cfg.relay -eq 'off') { Exit-ToPc 'Slack 傳話暫停中(在 Slack 打「傳話 恢復」)' }
$up = $false; try { $lp = [int](([IO.File]::ReadAllText("$Root\tmp\butler-slack-listen.pid")).Trim()); $up = [bool](Get-Process -Id $lp -ErrorAction SilentlyContinue) } catch {}
if (-not $up) { Exit-ToPc '接收 Slack 的程式沒在跑' }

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
if ($isAsk) { $rel = Cut (([string]@($ti.questions)[0].question) -replace '\s+', ' ') 80 }
elseif ($isShell) { $rel = Cut ((($cmd -split "`n") | Where-Object { $_.Trim() } | Select-Object -First 1).Trim()) 80; $detail = $cmd }
else { $rel = $full.Substring([Math]::Min($full.Length, $base.Length - 1)).TrimStart('\'); if (-not $rel) { $rel = '(工作目錄本身)' } }

# ---- 推送清單已核准過的那一條:認票放行,不再問 ----
if ($isShell) {
  $tk = Take-Ticket
  if ($tk) {
    Save-Ask '' $true
    Audit ([pscustomobject]@{ at = (Now); ev = 'ticket-used'; id = [string]$tk.id; order = [string]$tk.order; task = $task; sid = $sid; tool = $tool; target = $rel; by = [string]$tk.by; mode = 'live' })
    Send-Out ([pscustomobject]@{ hookSpecificOutput = [pscustomobject]@{ hookEventName = 'PermissionRequest'; decision = [pscustomobject]@{ behavior = 'allow' } } })
    exit 0
  }
}

# ---- 建請求 ----
$rb = New-Object byte[] 16; [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($rb)
$id = -join ($rb | ForEach-Object { $_.ToString('x2') })
$t0 = Now
if (-not $Owner) { $Owner = Owner-Pid }; $ownerStart = 0; try { $ownerStart = (Get-Process -Id $Owner -ErrorAction Stop).StartTime.ToFileTimeUtc() } catch { $Owner = 0 }
if (-not $tracked -or -not $Owner) { $Wait = [Math]::Min($Wait, $BLIND); $Life = $Wait }   # 判斷不了電腦上是否已處理 → 不久等,也不給重新申請
$req = [pscustomobject]@{ id = $id; sid = $sid; task = $task; tool = $tool; target = $rel; detail = $detail; cwd = $cwd; at = $t0; exp = $t0 + $Wait; end = $t0 + $Life; pid = $PID; pstart = (Get-Process -Id $PID).StartTime.ToFileTimeUtc(); stage = 1; shell = $isShell; risk = $risk; desc = (Cut ([string]$ti.description) 300); tp = $tp }
if ($isAsk) { $req | Add-Member kind 'ask'; $req | Add-Member questions @($ti.questions) }
try { if (-not [IO.Directory]::Exists($AP)) { [IO.Directory]::CreateDirectory($AP) | Out-Null }; [IO.File]::WriteAllText("$AP\$id.req", ($req | ConvertTo-Json -Depth 10 -Compress), $U8) } catch { Exit-ToPc '核准請求寫入失敗' }
Save-Ask ''
Audit ([pscustomobject]@{ at = $t0; ev = 'request'; id = $id; task = $task; sid = $sid; tool = $tool; target = $rel; risk = $risk; mode = 'live' })

$ans = ''; $by = ''; $gone = ''; $nextLook = 0
while ($true) {
  $el = (Now) - $t0
  if ($el -ge $Life) { break }
  if ([IO.File]::Exists("$AP\$id.ans")) {
    try { $parts = ([IO.File]::ReadAllText("$AP\$id.ans", $U8)).Trim().Split('|'); if (-not $isAsk -and $parts[0] -cin 'allow', 'deny') { $ans = $parts[0]; $by = [string]$parts[1] }
      if ($isAsk -and $parts[0] -ceq 'ask') {   # ask|誰|每題選第幾個(從 0 起)
        $ix = @(([string]$parts[2]).Split(',')); $qs = @($ti.questions); $map = [ordered]@{}
        if ($ix.Count -eq $qs.Count) { for ($q = 0; $q -lt $qs.Count; $q++) { $os = @($qs[$q].options); if ($ix[$q] -match '\A\d{1,2}\z' -and [int]$ix[$q] -lt $os.Count) { $map[[string]$qs[$q].question] = [string]$os[[int]$ix[$q]].label } } }
        if ($map.Count -eq $qs.Count) { $ans = 'ask'; $by = [string]$parts[1] } else { $gone = 'bad-answer'; break }
      } } catch {}
    if ($ans) { break }
  }
  if (-not (Gate-Open)) { break }
  if (-not [IO.File]::Exists("$AP\$id.req")) { $gone = 'request-removed'; break }
  if ((Now) -ge $nextLook) {
    $nextLook = (Now) + 3
    if ($Owner) { $os = 0; try { $os = (Get-Process -Id $Owner -ErrorAction Stop).StartTime.ToFileTimeUtc() } catch {}; if ($os -ne $ownerStart) { $gone = 'window-closed'; break } }
    if ($tracked -and (Call-Done)) { $gone = 'answered-on-pc'; break }
  }
  Start-Sleep -Milliseconds $(if ($el -lt $Wait) { 700 } else { 1500 })
}
$sent = [bool]($ans -and (Gate-Open))
$why = $(if ($sent) { $ans } elseif ($ans) { 'dropped-switched-off' } elseif ($gone) { $gone } elseif (Gate-Open) { 'timeout' } else { 'switched-off' })
$req | Add-Member reason $why -Force; $req | Add-Member endAt (Now) -Force
try { [IO.File]::WriteAllText("$AP\$id.end", ($req | ConvertTo-Json -Depth 10 -Compress), $U8) } catch {}
foreach ($x in 'req', 'ans', 'renew') { try { [IO.File]::Delete("$AP\$id.$x") } catch {} }
if ($sent) {
  Save-Ask '' $true   # 已在 Slack 回答:推播不用再送
  Audit ([pscustomobject]@{ at = (Now); ev = $(if ($isAsk) { 'ask-answered' } else { $ans }); id = $id; task = $task; sid = $sid; tool = $tool; target = $rel; by = $by; mode = 'live' })
  if ($isAsk) {
    $ui = [ordered]@{}; foreach ($pp in $ti.PSObject.Properties) { if ($pp.Name -ne 'answers') { $ui[$pp.Name] = $pp.Value } }; $ui['questions'] = @($ti.questions); $ui['answers'] = $map
    $dec = [pscustomobject]@{ behavior = 'allow'; updatedInput = $ui }
  } else {
    $msg = $(if ($ans -eq 'allow') { '[butler] user 在 Slack 核准了這一次(只限這一次工具呼叫)。' } else { '[butler] user 在 Slack 拒絕了這次權限請求。先停下來,等 user 指示。' })
    $dec = [pscustomobject]@{ behavior = $ans; message = $msg }
  }
  Send-Out ([pscustomobject]@{ hookSpecificOutput = [pscustomobject]@{ hookEventName = 'PermissionRequest'; decision = $dec } })
  exit 0
}
Audit ([pscustomobject]@{ at = (Now); ev = $why; id = $id; task = $task; sid = $sid; tool = $tool; target = $rel; mode = 'live' })
exit 0
