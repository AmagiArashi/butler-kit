# gemini-ask.ps1 - Claude-side wrapper to dispatch a read-only job to Gemini CLI (-> ).
# Usage: powershell -NoProfile -File gemini-ask.ps1 -PromptFile <path> [-Context <file1,file2>] [-Out <path>] [-TimeoutSec 300]
#    or: -Prompt "short text"
# Design:
#  - Gemini is a SUB of Claude (like Codex): analysis / second opinion / long-context reading only.
#  - Runs in an empty scratch working dir so Gemini tools cannot touch any repo.
#  - Prompt goes via stdin (no quoting issues); -p carries a fixed short instruction.
# node is started directly with redirected stdin/stdout/stderr (no cmd.exe / type / pipe: the previous
#    cmd quoting produced empty files and the real Gemini error never reached anyone). Exit codes: 0 ok, 2 timeout,
#    3 gemini error, 4 bad args. The first line of stderr is echoed so the caller sees WHY (auth / tier / network).
#  - Output written to -Out (default: tmp/gemini/<timestamp>.md); last line of stdout = output path.
#  - A one-line record of every call goes to tmp/gemini/calls.log (epoch|exit|seconds|out) for the control panel.
# Keep this file ASCII-only (PS 5.1 reads .ps1 in system codepage without BOM).
param([string]$Prompt='', [string]$PromptFile='', [string[]]$Context=@(), [string]$Out='', [int]$TimeoutSec=300)

$root = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
if (-not $Prompt -and -not $PromptFile) { Write-Error 'need -Prompt or -PromptFile'; exit 4 }
$body = if ($PromptFile) { [IO.File]::ReadAllText($PromptFile, [Text.Encoding]::UTF8) } else { $Prompt }
foreach ($c in $Context) {
  if (-not (Test-Path $c)) { Write-Error "context not found: $c"; exit 4 }
  $body += "`n`n----- CONTEXT FILE: $c -----`n" + [IO.File]::ReadAllText($c, [Text.Encoding]::UTF8)
}
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$work = Join-Path $env:TEMP "gemini-work-$stamp"; New-Item -ItemType Directory -Force $work | Out-Null
$dir = Join-Path $root 'tmp\gemini'; New-Item -ItemType Directory -Force $dir | Out-Null
if (-not $Out) { $Out = Join-Path $dir "$stamp.md" }
$errFile = "$Out.stderr.txt"
$log = Join-Path $dir 'calls.log'

$js = Join-Path $env:APPDATA 'npm\node_modules\@google\gemini-cli\dist\index.js'
if (-not (Test-Path $js)) { Write-Error "gemini-cli not found: $js"; exit 4 }
$node = (Get-Command node.exe -ErrorAction SilentlyContinue).Source; if (-not $node) { $node = 'C:\Program Files\nodejs\node.exe' }

$psi = New-Object Diagnostics.ProcessStartInfo
$psi.FileName = $node
$psi.Arguments = '--no-warnings=DEP0040 "' + $js + '" -p "Answer the request given on stdin. Do not modify any files."'
$psi.WorkingDirectory = $work
$psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
$psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
$psi.StandardOutputEncoding = [Text.Encoding]::UTF8; $psi.StandardErrorEncoding = [Text.Encoding]::UTF8
$p = New-Object Diagnostics.Process; $p.StartInfo = $psi
$sw = [Diagnostics.Stopwatch]::StartNew()
[void]$p.Start()
$outTask = $p.StandardOutput.ReadToEndAsync(); $errTask = $p.StandardError.ReadToEndAsync()
$p.StandardInput.Write($body); $p.StandardInput.Close()
function Record($code) { try { [IO.File]::AppendAllText($log, "$([DateTimeOffset]::UtcNow.ToUnixTimeSeconds())|$code|$([int]$sw.Elapsed.TotalSeconds)|$Out`n") } catch {} }
if (-not $p.WaitForExit($TimeoutSec * 1000)) {
  try { & taskkill /PID $p.Id /T /F | Out-Null } catch {}
  try { [IO.File]::WriteAllText($errFile, "TIMEOUT after $TimeoutSec s`n" + $errTask.Result, [Text.Encoding]::UTF8) } catch {}
  Remove-Item $work -Recurse -Force -ErrorAction SilentlyContinue
  Record 2; "TIMEOUT after $TimeoutSec s"; $Out; exit 2
}
$stdout = $outTask.Result; $stderr = $errTask.Result
[IO.File]::WriteAllText($Out, $stdout, (New-Object Text.UTF8Encoding($false)))
[IO.File]::WriteAllText($errFile, $stderr, (New-Object Text.UTF8Encoding($false)))
Remove-Item $work -Recurse -Force -ErrorAction SilentlyContinue
if ($p.ExitCode -ne 0 -or -not $stdout.Trim()) {
  $why = ($stderr -split "`r?`n" | Where-Object { $_ -match 'Error|error' } | Select-Object -First 1); if (-not $why) { $why = ($stderr -split "`r?`n" | Where-Object { $_ } | Select-Object -First 1) }
  Record 3; "GEMINI_ERROR exit=$($p.ExitCode) $why (see $errFile)"; $Out; exit 3
}
Record 0
$Out
exit 0
