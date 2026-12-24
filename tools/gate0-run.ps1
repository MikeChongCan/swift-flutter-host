# Runs the gate 0 apps on Windows, one after the other, on the visible desktop. Each ends by itself; after its time limit it is ended.
# usage: gate0-run.ps1 -Release <folder with gate0.exe> -Debug <folder with gate0.exe> -Logs <folder> [-Trial] [-Until <time>] [-NoWeb]
# -Until: nothing runs past this time. -NoWeb: no web requests; the logs get "-noweb" in their names.
# -Trial: without a screen. It judges neither speed nor what happens between frames.
param([string]$Release, [string]$Debug, [string]$Logs, [switch]$Trial, [datetime]$Until = [datetime]::MaxValue, [switch]$NoWeb)
New-Item -ItemType Directory -Force $Logs | Out-Null
if ($Trial) { $env:GATE_TRIAL = '1' }
$suffix = ''
if ($NoWeb) { $env:GATE_HTTP = '0'; $suffix = '-noweb' }
foreach ($run in @(@('release', $Release, 300), @('debug', $Debug, 240))) {
    $name, $folder, $limit = $run
    if (-not $folder) { continue }
    $limit = [Math]::Min([double]$limit, ($Until - (Get-Date)).TotalSeconds)
    if ($limit -lt 30) { "== $name not run: no time left"; continue }
    $log = Join-Path $Logs "g0-windows-$name$suffix.log"
    if (Test-Path $log) { Move-Item -Force $log "$log.old" }
    $env:SWIFT_HOST_LOG = $log
    $app = Start-Process -FilePath (Join-Path $folder 'gate0.exe') -WorkingDirectory $folder -PassThru
    $null = $app.Handle
    if (-not $app.WaitForExit([int]($limit * 1000))) {
        $app.Kill()
        Add-Content $log "GATE G0 info ended after $([int]$limit) seconds"
    } else {
        Add-Content $log ("GATE G0 info exit code 0x{0:X8}" -f $app.ExitCode)
    }
    "== $name"
    Get-Content $log | Select-String 'FAIL |DONE|ended after|exit code'
}
