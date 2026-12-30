#!/bin/bash
# Run on Linux with the Flutter SDK and the Swift toolchain used by CI.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
package=$here/swift
build=${1:-"$package/.build"}
swift build --package-path "$package" --scratch-path "$build" --product gate5
bin=$(swift build --package-path "$package" --scratch-path "$build" --show-bin-path)
cd "$here/../../flutter"
GATE5_LIBRARY="$bin/libgate5.so" flutter test --reporter expanded test/layout_parity_test.dart
