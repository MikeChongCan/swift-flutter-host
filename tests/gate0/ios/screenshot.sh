#!/bin/bash
# Shows the scene of Look.swift with Apple's SwiftUI in an iOS simulator that is booted, and takes a picture.
# usage: tests/gate0/ios/screenshot.sh <file.png> [simulator, default: booted]. Needs a Mac with Xcode.
set -euo pipefail
picture=$1 simulator=${2:-booted} here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
app=$work/Look.app; mkdir "$app"
xcrun --sdk iphonesimulator swiftc -target "$(uname -m)-apple-ios18.0-simulator" -swift-version 6 -parse-as-library -module-cache-path "$work/modules" \
  "$here/LookApp.swift" "$here/../swift/Sources/Gate0/Look.swift" -o "$app/Look"
xcrun actool "$here/../Look.xcassets" --compile "$app" --platform iphonesimulator --minimum-deployment-target 18.0 > "$work/actool.log" || { cat "$work/actool.log" >&2; exit 1; }
cat > "$app/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>dev.gate.look</string>
<key>CFBundleExecutable</key><string>Look</string>
<key>CFBundleName</key><string>Look</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>MinimumOSVersion</key><string>18.0</string>
<key>UIDeviceFamily</key><array><integer>1</integer></array>
<key>UILaunchScreen</key><dict/>
</dict></plist>
P
codesign --force --sign - "$app"
xcrun simctl install "$simulator" "$app"
xcrun simctl launch --terminate-running-process "$simulator" dev.gate.look
sleep 3
xcrun simctl io "$simulator" screenshot "$picture"
