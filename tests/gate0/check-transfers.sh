#!/bin/bash
# The Flutter tester owns the OS main thread. It loads the same Swift gate as the phone.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
build=${1:-"$here/swift/.build"}
swift build --package-path "$here/swift" --scratch-path "$build" --product gate0 -j 6
bin=$(swift build --package-path "$here/swift" --scratch-path "$build" --show-bin-path)
cd "$here/app"
GATE0_LIBRARY="$bin/libgate0.so" flutter test --reporter expanded test/transfer_test.dart
