# For tools\windows-swift.cmd in an unpacked archive: checks the Swift compiler, writes the toolset for this folder, prints the build folder.
param([string]$Package)
$ErrorActionPreference = "Stop"
$root = (Resolve-Path "$PSScriptRoot\..").Path
$manifest = Get-Content "$root\manifest.json" -Raw | ConvertFrom-Json
$wanted = $manifest.swift
$found = "none in PATH"
if (Get-Command swift -ErrorAction SilentlyContinue) { $found = cmd /c "swift --version 2>nul" | Select-Object -First 1 }
if (-not "$found".Contains("($wanted)")) {
    [Console]::Error.WriteLine("error: this archive was made with $wanted and works only with that compiler.")
    [Console]::Error.WriteLine("       Your compiler: $found")
    [Console]::Error.WriteLine("       Install it from https://www.swift.org/install, or take the archive for your version.")
    exit 1
}
# A folder for each archive: SwiftPM does not see that files outside of the package are new.
$build = "$Package\.build\prebuilt-$($manifest.commit.Substring(0, 12))"
New-Item -ItemType Directory -Force $build | Out-Null
$toolset = (Get-Content "$root\lib\toolset.json" -Raw).Replace("@ROOT@", $root.Replace("\", "/"))
[IO.File]::WriteAllText("$build\toolset.json", $toolset)
Write-Output $build
