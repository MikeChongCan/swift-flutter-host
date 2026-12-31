#!/bin/bash
# A Linux Flutter tester owns the main thread and draws the real Swift scenes.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
build=${1:-$here/swift/.build}
mkdir -p "$build"
build=$(cd "$build" && pwd)
args=(--package-path "$here/swift" --scratch-path "$build")
swift build "${args[@]}" --product gate0 -j 4
bin=$(swift build "${args[@]}" --show-bin-path)
export GATE0_LIBRARY="$bin/libgate0.so"
export LD_LIBRARY_PATH="$bin${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
test -f "$GATE0_LIBRARY"
cd "$here/app"
flutter pub get
flutter test --no-pub --enable-impeller --concurrency=1 --reporter expanded \
  test/foreground_http_test.dart test/section_header_test.dart test/outline_test.dart test/restoration_entries_test.dart \
  test/late_keyboard_test.dart test/stress_test.dart
