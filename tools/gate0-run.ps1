# Runs the gate 0 apps on Windows, one after the other, on the visible desktop. Each ends by itself; after its time limit it is ended.
# usage: gate0-run.ps1 -Release <folder with gate0.exe> -Debug <folder with gate0.exe> -Logs <folder> [-Trial] [-Until <time>] [-NoWeb]
# -Until: nothing runs past this time. -NoWeb: no web requests; the logs get "-noweb" in their names.
# -Trial: without a screen. It judges neither speed nor what happens between frames.
# Exit code: 0 only if each app that was asked for has ended by itself with exit code 0 and a last line "DONE n/n", n not 0. Test: gate0-run-test.ps1
param([string]$Release, [string]$Debug, [string]$Logs, [switch]$Trial, [datetime]$Until = [datetime]::MaxValue, [switch]$NoWeb)
# The app runs in its own folder. Resolve a relative log path before passing it to the app.
$Logs = (New-Item -ItemType Directory -Force -Path $Logs -ErrorAction Stop).FullName
if ($Trial) { $env:GATE_TRIAL = '1' }
$suffix = ''
if ($NoWeb) { $env:GATE_HTTP = '0'; $suffix = '-noweb' }
$bad = @(); $runs = 0
foreach ($run in @(@('release', $Release, 300), @('debug', $Debug, 240))) {
    $name, $folder, $limit = $run
    if (-not $folder) { continue }
    $runs++
    $limit = [Math]::Min([double]$limit, ($Until - (Get-Date)).TotalSeconds)
    if ($limit -lt 30) { "== $name not run: no time left"; $bad += "$name not run"; continue }
    $log = Join-Path $Logs "g0-windows-$name$suffix.log"
    if (Test-Path $log) { Move-Item -Force $log "$log.old" }
    $env:SWIFT_HOST_LOG = $log
    $app = $null
    try { $app = Start-Process -FilePath (Join-Path $folder 'gate0.exe') -WorkingDirectory $folder -PassThru -ErrorAction Stop } catch { "== $name not run: $_"; $bad += "$name not run"; continue }
    $null = $app.Handle
    if (-not $app.WaitForExit([int]($limit * 1000))) {
        $app.Kill()
        Add-Content $log "GATE G0 info ended after $([int]$limit) seconds"
        $bad += "$name ended after $([int]$limit) seconds"
    } else {
        Add-Content $log ("GATE G0 info exit code 0x{0:X8}" -f $app.ExitCode)
        if ($app.ExitCode -ne 0) { $bad += "$name exit code $($app.ExitCode)" }
    }
    # With GATE_WAIT the line goes on after the numbers.
    $done = @(Get-Content $log | Select-String '^GATE G0 DONE (\d+)/(\d+)( |$)')
    if ($done.Count -ne 1) { $bad += "$name has $($done.Count) DONE lines" }
    elseif ([int]$done[0].Matches[0].Groups[1].Value -ne [int]$done[0].Matches[0].Groups[2].Value -or [int]$done[0].Matches[0].Groups[2].Value -eq 0) { $bad += "$name $($done[0].Line)" }
    "== $name"
    Get-Content $log | Select-String 'FAIL |DONE|ended after|exit code'
}
if (-not $runs) { $bad += 'no app was named' }
if ($bad) { "== FAIL: $($bad -join '; ')"; exit 1 }
'== PASS'
exit 0
