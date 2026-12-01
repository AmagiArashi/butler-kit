# butler-slack.ps1 -- Slack phase 1: send one DM to the user (one-way). ASCII only.
# Called in the background by butler-live-slack.ps1 (control panel). Never prints or logs the token.
#   -TextFile <path>  UTF-8 message text (deleted after use; kept in tmp\butler-slack-out\retry\ when sending failed and may be retried)
#   -DryRun           do not touch the network; append the text to tmp\butler-slack.log
#   -Test             send a fixed ASCII test message (still obeys -DryRun)
#   -Retry            this is the one automatic retry of an earlier failure: on failure give up instead of keeping the text
# Every run appends one JSON line to tmp\butler-slack-result.jsonl: at, why, task, ok, err, dry, retry (path of the kept
# text when the console may retry it). "ok" means Slack accepted the message (API ok=true), not that the phone showed it.
# Settings: coordination\live\slack.cfg (user_id). Token: %USERPROFILE%\.butler-slack\bot-token (bot token, xoxb-...; outside the project folder).
param([string]$TextFile = '', [switch]$DryRun, [switch]$Test, [string]$Why = '', [string]$LogFile = '', [string]$Task = '', [switch]$Retry)

$PM = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent   # kit root (two levels above addons\slack)
$U8 = New-Object System.Text.UTF8Encoding($false)
$LOG = "$PM\tmp\butler-slack.log"; if ($LogFile) { $LOG = $LogFile }
$RES = "$PM\tmp\butler-slack-result.jsonl"
$CFG = "$PM\coordination\live\slack.cfg"
$TOK = Join-Path $env:USERPROFILE '.butler-slack\bot-token'

function Write-Log($s) { try { [IO.File]::AppendAllText($LOG, "$((Get-Date).ToString('MM-dd HH:mm:ss')) [send] $s`r`n", $U8) } catch {} }
# one result line per run; $keep = the failure may be retried, so move the text aside instead of deleting it
function Finish($ok, $err, $keep = $false, $dry = $false) {
  $rp = ''
  if ($TextFile -and [IO.File]::Exists($TextFile)) {
    if ($keep -and -not $Retry) {
      try { $rd = "$PM\tmp\butler-slack-out\retry"; [void][IO.Directory]::CreateDirectory($rd); $rp = Join-Path $rd ([IO.Path]::GetFileName($TextFile)); Move-Item -LiteralPath $TextFile -Destination $rp -Force } catch { $rp = '' }
    } else { try { [IO.File]::Delete($TextFile) } catch {} }
  }
  $o = [ordered]@{ at = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds(); why = $Why; task = $Task; ok = [bool]$ok; err = [string]$err; dry = [bool]$dry; retry = $rp; retried = [bool]$Retry }
  try { [IO.File]::AppendAllText($RES, ($o | ConvertTo-Json -Compress) + "`n", $U8) } catch {}
}

$text = ''
if ($Test) { $text = 'Test message from the PM control panel (butler-slack.ps1). If you can read this on your phone, phase 1 works.' }
elseif ($TextFile -and [IO.File]::Exists($TextFile)) { $text = [IO.File]::ReadAllText($TextFile, $U8) }
if (-not $text) { Write-Log "nothing to send (why=$Why)"; Finish $false 'empty message'; exit 1 }

if ($DryRun) {
  Write-Log ("DRYRUN why=$Why len=$($text.Length)`r`n    " + ($text -replace "`n", "`r`n    "))
  Finish $true '' $false $true; exit 0
}

$uid = ''; $pushTo = 'dm'; $pushCh = ''; $boardCh = ''
try {
  foreach ($ln in [IO.File]::ReadAllLines($CFG, $U8)) {
    $l = ($ln -replace '#.*$', '').Trim()
    if ($l -match '^user_id\s*=\s*(\S+)') { $uid = $Matches[1] }
    if ($l -match '^push_to\s*=\s*(\S+)') { $pushTo = $Matches[1].ToLower() }
    if ($l -match '^push_channel\s*=\s*(\S+)') { $pushCh = $Matches[1] }
    if ($l -match '^board_channel\s*=\s*(\S+)') { $boardCh = $Matches[1] }
  }
} catch {}
# push to a channel instead of / as well as the DM. push_to = dm | channel | both;
# push_channel empty = the board channel. In a channel the message @-mentions the user so the phone still gets a push.
if ($pushTo -notin 'dm', 'channel', 'both') { $pushTo = 'dm' }
if (-not $pushCh) { $pushCh = $boardCh }
if ($uid -notmatch '^[UW][A-Z0-9]{6,}$') { Write-Log "skip: user_id missing or malformed in slack.cfg (why=$Why)"; Finish $false 'user_id missing in slack.cfg'; exit 2 }
if (-not [IO.File]::Exists($TOK)) { Write-Log "skip: token file %USERPROFILE%\.butler-slack\bot-token not found (why=$Why)"; Finish $false 'bot token file not found'; exit 2 }
$tok = ([IO.File]::ReadAllText($TOK, $U8)).Trim()
if ($tok -notmatch '^xoxb-') { Write-Log "skip: token file does not hold a bot token (xoxb-...) (why=$Why)"; Finish $false 'token file is not a bot token'; exit 2 }

[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
$hdr = @{ Authorization = "Bearer $tok" }
function Invoke-Slack($method, $obj) {
  $json = $obj | ConvertTo-Json -Compress
  return Invoke-RestMethod -Uri "https://slack.com/api/$method" -Method Post -Headers $hdr -ContentType 'application/json; charset=utf-8' -Body ($U8.GetBytes($json)) -TimeoutSec 10
}
# remember which window each push belongs to, so a reply in its thread reaches that window (butler-slack-listen.ps1)
$MAP = "$PM\tmp\butler-slack-push-map.json"
function Save-Map($ch, $ts) {
  if (-not $Task -or -not $ch -or -not $ts) { return }
  try {
    $h = [ordered]@{}
    if ([IO.File]::Exists($MAP)) { $o = [IO.File]::ReadAllText($MAP, $U8) | ConvertFrom-Json; foreach ($p in $o.PSObject.Properties) { $h[$p.Name] = $p.Value } }
    $h["$ch|$ts"] = $Task
    while ($h.Count -gt 300) { $h.RemoveAt(0) }
    [IO.File]::WriteAllText($MAP, ([pscustomobject]$h | ConvertTo-Json -Compress), $U8)
  } catch {}
}
$fail = 0; $sent = 0; $lastErr = ''
if ($pushTo -in 'dm', 'both' -or $Test) {
  try {
    $o = Invoke-Slack 'conversations.open' @{ users = $uid }
    if (-not $o.ok) { Write-Log "conversations.open failed: $($o.error) (why=$Why)"; $fail++; $lastErr = "dm open: $($o.error)" }
    else {
      $r = Invoke-Slack 'chat.postMessage' @{ channel = $o.channel.id; text = $text; unfurl_links = $false; unfurl_media = $false }
      if ($r.ok) { Write-Log "sent dm why=$Why task=$Task len=$($text.Length) ts=$($r.ts)"; Save-Map $o.channel.id $r.ts; $sent++ } else { Write-Log "dm chat.postMessage failed: $($r.error) (why=$Why)"; $fail++; $lastErr = "dm: $($r.error)" }
    }
  } catch { Write-Log "dm error: $($_.Exception.Message) (why=$Why)"; $fail++; $lastErr = "dm: $($_.Exception.Message)" }
}
if ($pushTo -in 'channel', 'both' -and -not $Test) {
  if ($pushCh -notmatch '^[CG][A-Z0-9]{6,}$') { Write-Log "skip channel push: push_channel / board_channel missing (why=$Why)"; $fail++; $lastErr = 'push_channel missing' }
  else {
    try {
      $r = Invoke-Slack 'chat.postMessage' @{ channel = $pushCh; text = ("<@$uid> " + $text); unfurl_links = $false; unfurl_media = $false }
      if ($r.ok) { Write-Log "sent channel why=$Why task=$Task len=$($text.Length) ts=$($r.ts)"; Save-Map $pushCh $r.ts; $sent++ } else { Write-Log "channel chat.postMessage failed: $($r.error) (why=$Why)"; $fail++; $lastErr = "channel: $($r.error)" }
    } catch { Write-Log "channel error: $($_.Exception.Message) (why=$Why)"; $fail++; $lastErr = "channel: $($_.Exception.Message)" }
  }
}
# nothing got through -> keep the text for one retry; partly sent -> no retry (it would send the other copy twice)
if ($fail) { Finish $false $lastErr ($sent -eq 0); exit 3 }
Finish $true ''; exit 0
