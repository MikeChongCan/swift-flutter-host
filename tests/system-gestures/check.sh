#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
javac -d "$out" flutter/android/src/main/java/dev/swift_host/GestureExclusionRegion.java tests/system-gestures/GestureExclusionRegionTest.java
java -cp "$out" dev.swift_host.GestureExclusionRegionTest
