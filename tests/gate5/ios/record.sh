#!/bin/bash
# Usage: super-build slot -- tests/gate5/ios/record.sh <booted simulator UDID> [output]
set -euo pipefail
simulator=${1:?Pass the booted simulator UDID}
here=$(cd "$(dirname "$0")" && pwd)
output=${2:-"$here/../ios-layout.json"}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
app=$work/LayoutRecorder.app
mkdir "$app"
xcrun --sdk iphonesimulator swiftc -target "$(uname -m)-apple-ios18.0-simulator" -swift-version 6 -DGATE5_IOS \
    -parse-as-library -module-cache-path "$work/modules" "$here/Record.swift" \
    "$here/../swift/Sources/Gate5/LayoutScreens.swift" -o "$app/LayoutRecorder"
cat > "$app/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>dev.gate.layout</string>
<key>CFBundleExecutable</key><string>LayoutRecorder</string>
<key>CFBundleName</key><string>Layout Recorder</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>MinimumOSVersion</key><string>18.0</string>
<key>UIDeviceFamily</key><array><integer>1</integer><integer>2</integer></array>
<key>UILaunchScreen</key><dict/>
<key>UIApplicationSceneManifest</key><dict><key>UIApplicationSupportsMultipleScenes</key><false/></dict>
</dict></plist>
PLIST
codesign --force --sign - "$app"
xcrun simctl install "$simulator" "$app"
data=$(xcrun simctl get_app_container "$simulator" dev.gate.layout data)/Documents
rm -f "$data/layout.json" "$data/layout-error.txt"
xcrun simctl launch --terminate-running-process "$simulator" dev.gate.layout
for ((attempt=0; attempt<120; attempt++)); do
    if [[ -f "$data/layout-error.txt" ]]; then
        cat "$data/layout-error.txt" >&2
        exit 1
    fi
    if [[ -f "$data/layout.json" ]]; then
        python3 - "$data/layout.json" "$output" <<'PY'
import json, sys
with open(sys.argv[1]) as source:
    data = json.load(source)
with open(sys.argv[2], "w") as output:
    output.write("{\n")
    for key in ("osVersion", "scale", "screens", "viewports"):
        output.write(f'  "{key}": {json.dumps(data[key])},\n')
    output.write('  "measurements": {\n')
    groups = []
    for viewport in data["viewports"]:
        name = viewport["name"]
        rows = [f'      {json.dumps(screen)}: {json.dumps(data["measurements"][name][screen])}' for screen in data["screens"]]
        groups.append(f'    {json.dumps(name)}: {{\n' + ",\n".join(rows) + "\n    }")
    output.write(",\n".join(groups) + "\n  }\n}\n")
PY
        exit 0
    fi
    sleep 1
done
echo "Timed out waiting for iOS layout measurements" >&2
exit 1
