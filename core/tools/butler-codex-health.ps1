# butler-codex-health.ps1 - can a window still hand work to Codex? Dot-sourced by butler-usage.ps1.
# Result of the newest finished turn started by a CLI (Claude Code plugin, MCP, codex exec); turns of the ChatGPT desktop app are
# skipped: it brings its own Codex version and can use models the npm CLI is refused. Local files only: no request, no quota,
# auth.json is never read; from config.toml only the top-level model line.
#   kind: ok | model | limit | login | other
# ASCII only (PS 5.1, no BOM).
function Get-CodexCliVersion {
  $j = Join-Path $env:APPDATA 'npm\node_modules\@openai\codex\package.json'
  try { return [regex]::Match([IO.File]::ReadAllText($j), '"version"\s*:\s*"([^"]+)"').Groups[1].Value } catch { return '' }
}
function Get-CodexHealth([string]$dir) {
  $o = [pscustomobject]@{ kind = ''; at = [long]0; model = ''; ver = ''; cfgModel = ''; cliVer = (Get-CodexCliVersion); appVer = ''; msg = '' }
  try { foreach ($l in [IO.File]::ReadLines((Join-Path $dir 'config.toml'))) { if ($l -match '^\s*\[') { break }; if ($l -match '^\s*model\s*=\s*"([^"]+)"') { $o.cfgModel = $Matches[1]; break } } } catch {}
  $root = Join-Path $dir 'sessions'; if (-not [IO.Directory]::Exists($root)) { return $o }
  $files = @([IO.Directory]::GetFiles($root, 'rollout-*.jsonl', [IO.SearchOption]::AllDirectories) | Sort-Object { [IO.Path]::GetFileName($_) } -Descending | Select-Object -First 80)
  foreach ($f in $files) {
    $fs = $null
    try {
      $fs = [IO.File]::Open($f, 'Open', 'Read', ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete)); $sr = New-Object IO.StreamReader $fs, ([Text.Encoding]::UTF8)
      $meta = ($sr.ReadLine() | ConvertFrom-Json).payload
      if ("$($meta.originator)" -like '*Desktop*') { if (-not $o.appVer) { $o.appVer = "$($meta.cli_version)" }; continue }
      if ($o.kind) { continue }
      $done = ''; $model = ''
      while ($null -ne ($l = $sr.ReadLine())) {
        if ($l.IndexOf('"type":"task_complete"') -ge 0) { $done = $l } elseif ($l.IndexOf('"type":"turn_context"') -ge 0) { $m = [regex]::Match($l, '"model"\s*:\s*"([^"]+)"'); if ($m.Success) { $model = $m.Groups[1].Value } }
      }
      if (-not $done) { continue }
      $d = $done | ConvertFrom-Json; if ("$($d.payload.type)" -ne 'task_complete') { continue }
      $o.at = [long][DateTimeOffset]::Parse("$($d.timestamp)", [Globalization.CultureInfo]::InvariantCulture).ToUnixTimeSeconds(); $o.model = $model; $o.ver = "$($meta.cli_version)"
      if (-not $d.payload.error) { $o.kind = 'ok' }
      else {
        $t = "$($d.payload.error.message)"; $c = "$($d.payload.error.codex_error_info)"
        $o.kind = $(if ($t -match 'model_not_found|model is not supported') { 'model' } elseif ($c -eq 'usage_limit_exceeded' -or $t -match 'usage limit|spend cap') { 'limit' } elseif ($c -eq 'unauthorized' -or $t -match 'sign in again|401') { 'login' } else { 'other' })
        $t = [regex]::Replace($t, '[^\s@]+@[^\s@]+', '(mail)'); $o.msg = $t.Substring(0, [math]::Min(200, $t.Length))
      }
    } catch {} finally { if ($fs) { $fs.Dispose() } }
    if ($o.kind -and $o.appVer) { break }
  }
  return $o
}
