#!/bin/bash
# Exercise the portable ZIP writer against the same Java APIs used by Android readers.
set -euo pipefail
cd "$(dirname "$0")/../.."
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
swiftc engine/Sources/SwiftUIPortability/UploadSnapshot.swift tests/share/main.swift -o "$out/snapshot"
"$out/snapshot" "$out"
javac -encoding UTF-8 -d "$out" tests/share/UploadReaderTest.java
java -cp "$out" UploadReaderTest "$out/snapshot.zip"
