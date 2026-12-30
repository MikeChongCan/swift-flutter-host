#!/bin/bash
# Plain Java lifecycle checks. No Android SDK or device required.
set -euo pipefail
cd "$(dirname "$0")/../.."
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
javac -d "$out" flutter/android/src/main/java/dev/swift_host/WebTabRequest.java tests/web-tab/WebTabRequestTest.java
java -cp "$out" dev.swift_host.WebTabRequestTest
