# butler-confirm.ps1 - show a Yes/No box on the user's desktop and write the answer (Yes / No) to -Out.
# Runs as its own visible-desktop process (callers use Start-Process -Wait): a MessageBox raised inside a tool / background
# process returned "No" without ever being shown (test). Text arrives base64 (UTF-8) so CJK and newlines survive.
# Default button = No. ASCII only.
# optional -Title64 (base64 UTF-8) for a CJK title; -Title still works as before.
param([Parameter(Mandatory)][string]$Out, [string]$Title = 'Confirm', [string]$Text64 = '', [string]$Title64 = '')
$ans = 'No'
try {
  Add-Type -AssemblyName System.Windows.Forms
  $text = ''; if ($Text64) { $text = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($Text64)) }
  if ($Title64) { $Title = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($Title64)) }
  $owner = New-Object System.Windows.Forms.Form
  $owner.TopMost = $true; $owner.ShowInTaskbar = $false; $owner.StartPosition = 'CenterScreen'; $owner.Size = New-Object System.Drawing.Size(1, 1); $owner.Opacity = 0
  $owner.Show(); $owner.Activate()
  $r = [System.Windows.Forms.MessageBox]::Show($owner, $text, $Title, 'YesNo', 'Warning', 'Button2')
  $owner.Close()
  if ("$r" -eq 'Yes') { $ans = 'Yes' }
} catch { $ans = 'Error: ' + $_.Exception.Message }
[IO.File]::WriteAllText($Out, $ans)
