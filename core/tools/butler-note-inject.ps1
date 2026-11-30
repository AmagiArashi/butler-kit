param([string]$Text = "instant-note self-test (NOT an authorization). Reply only: received.")
$sock = $env:CLAUDE_CODE_MESSAGING_SOCKET
$tok  = $env:CLAUDE_CODE_MESSAGING_TOKEN
if (-not $sock -or -not $tok) { Write-Output "env missing"; exit 1 }
$name = $sock.Substring($sock.LastIndexOf('pipe') + 5)
$NL = [string][char]10
$auth = (@{type='auth';token=$tok} | ConvertTo-Json -Compress)
$msg  = (@{type='user';message=@{role='user';content=$Text}} | ConvertTo-Json -Compress -Depth 5)
$c = New-Object System.IO.Pipes.NamedPipeClientStream('.', $name, [System.IO.Pipes.PipeDirection]::InOut)
$c.Connect(3000)
$bytes = [Text.Encoding]::UTF8.GetBytes($auth + $NL + $msg + $NL)
$c.Write($bytes, 0, $bytes.Length); $c.Flush()
$c.Dispose()
'sent to ' + $name + ' (' + $bytes.Length + ' bytes)'
