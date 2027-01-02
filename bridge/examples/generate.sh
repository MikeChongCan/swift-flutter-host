#!/bin/sh
# Writes the bindings for both example libraries. Add --check to only compare.
set -eu
cd "$(dirname "$0")/.."
generate() {
  if [ -n "${SWIFT_BRIDGEGEN:-}" ]; then
    "$SWIFT_BRIDGEGEN" "$@"
  else
    swift run --package-path generator swift-bridgegen "$@"
  fi
}

generate \
  --module BridgeDemo \
  --sources examples/swift/Sources/BridgeDemo \
  --swift-out examples/swift/Sources/BridgeDemo/Generated/BridgeDemo.g.swift \
  --dart-out examples/flutter/lib/src/bridge_demo.g.dart \
  --dart-asset package:bridge_demo_app/src/bridge_demo.g.dart \
  --ts-out examples/typescript/src/bridge-demo.g.ts \
  "$@"

generate \
  --module Notes \
  --sources examples/localdata/Sources/Notes \
  --swift-out examples/localdata/Sources/Notes/Generated/Notes.g.swift \
  --dart-out examples/localdata/lib/src/notes.g.dart \
  --dart-asset package:localdata_notes/src/notes.g.dart \
  "$@"
