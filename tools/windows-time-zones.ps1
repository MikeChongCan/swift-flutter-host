# Use the same pinned data as Android. The app's CMake install copies this
# directory beside its executable in both source and prebuilt builds.
param([Parameter(Mandatory=$true)][string]$Libraries)
$ErrorActionPreference = "Stop"
$rules = Join-Path $PSScriptRoot "../flutter/android/src/main/assets/swift-host-tz"
$pin = Get-Content -LiteralPath "$rules/pin.properties" -Raw | ConvertFrom-StringData
$target = New-Item -ItemType Directory -Path (Join-Path $Libraries "swift-host-tz")
foreach ($file in "zoneinfo64.res", "windowsZones.res", "timezoneTypes.res", "metaZones.res", "LICENSE.txt") {
    if ((Get-FileHash -LiteralPath "$rules/$file" -Algorithm SHA256).Hash -ne $pin[$file]) {
        throw "Timezone data failed verification: $file"
    }
    Copy-Item -LiteralPath "$rules/$file" -Destination $target.FullName
}
Copy-Item -LiteralPath "$rules/pin.properties" -Destination $target.FullName
