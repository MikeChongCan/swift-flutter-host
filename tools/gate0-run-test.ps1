# Tests gate0-run.ps1 with apps that only write a log. Runs with PowerShell on Linux or a Mac; one case takes 30 seconds.
$folder = Join-Path ([IO.Path]::GetTempPath()) "gate0-run-$PID"; $failed = 0
function App($name, $script) {
    $app = Join-Path $folder $name
    New-Item -ItemType Directory -Force $app | Out-Null
    Set-Content (Join-Path $app 'gate0.exe') "#!/bin/sh`n$script"
    chmod +x (Join-Path $app 'gate0.exe')
    $app
}
function Check($what, $wanted, $arguments) {
    $text = & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'gate0-run.ps1') @arguments -Logs (Join-Path $folder 'logs') 2>&1
    $isRight = ($LASTEXITCODE -eq 0) -eq $wanted
    if (-not $isRight) { $script:failed++ }
    "{0} {1}: exit code {2}, {3}" -f $(if ($isRight) { 'PASS' } else { 'FAIL' }), $what, $LASTEXITCODE, @($text)[-1]
}
$good = App 'good' 'echo "GATE G0 DONE 3/3" >> "$SWIFT_HOST_LOG"'
Check 'both good' $true @('-Release', $good, '-Debug', $good)
Check 'good, with the time behind' $true @('-Debug', (App 'time' 'echo "GATE G0 DONE 3/3 [at 1.0s, own CPU 1.0s]" >> "$SWIFT_HOST_LOG"'))
Check 'the first one fails, the second does not' $false @('-Release', (App 'fails' 'echo "GATE G0 DONE 2/3" >> "$SWIFT_HOST_LOG"; exit 1'), '-Debug', $good)
Check 'exit code only' $false @('-Release', (App 'code' 'echo "GATE G0 DONE 3/3" >> "$SWIFT_HOST_LOG"; exit 5'))
Check 'numbers only' $false @('-Release', (App 'numbers' 'echo "GATE G0 DONE 2/3" >> "$SWIFT_HOST_LOG"'))
Check 'no check at all' $false @('-Release', (App 'none' 'echo "GATE G0 DONE 0/0" >> "$SWIFT_HOST_LOG"'))
Check 'no DONE line' $false @('-Release', (App 'silent' 'echo "GATE G0 1 PASS" >> "$SWIFT_HOST_LOG"'))
Check 'no such app' $false @('-Release', (Join-Path $folder 'nothing'))
Check 'no app named' $false @()
Check 'no time left' $false @('-Release', $good, '-Until', (Get-Date).AddSeconds(5).ToString('o'))
Check 'hangs' $false @('-Release', (App 'hangs' 'exec sleep 60'), '-Until', (Get-Date).AddSeconds(33).ToString('o'))
Remove-Item -Recurse -Force $folder
if ($failed) { "$failed of 11 are wrong"; exit 1 }
'11 of 11 are right'
