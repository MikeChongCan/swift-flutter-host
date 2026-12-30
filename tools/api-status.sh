#!/bin/bash
# Writes docs/API-STATUS.md. Needs a Mac with Xcode and python3. usage: tools/api-status.sh [iOS version, default 27.0]
set -euo pipefail
cd "$(dirname "$0")/.."
version=${1:-27.0}
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
mkdir "$work/apple" "$work/ours"
sdk=$(xcrun --sdk iphoneos --show-sdk-path)
for module in SwiftUI SwiftUICore; do
  xcrun swift-symbolgraph-extract -module-name $module -target "arm64-apple-ios$version" -sdk "$sdk" -output-dir "$work/apple" -minimum-access-level public -skip-synthesized-members &
done
wait
# A folder of its own: files that are built already give no symbols.
# On Android, Linux and Windows SwiftUI re-exports UIKit, which in turn
# exports SwiftUIUIKit. A macOS umbrella build alone omits that API.
for target in SwiftUI SwiftUIUIKit; do
  swift build --package-path engine --scratch-path "$work/build" --target "$target" -Xswiftc -emit-symbol-graph -Xswiftc -emit-symbol-graph-dir -Xswiftc "$work/ours"
done
STATUS_FILE=write swift test --filter StatusTests
tools/api-status "$work/apple" "$work/ours" "$version"
