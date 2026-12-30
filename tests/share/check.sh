#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
# Both the compiler and the JVM must preserve non-ASCII filenames on minimal Linux hosts.
if [[ $(uname -s) == Linux ]]; then export LC_ALL=C.UTF-8; fi
javac -encoding UTF-8 -d "$out" flutter/android/src/main/java/dev/swift_host/ShareFiles.java tests/share/ShareFilesTest.java
java -cp "$out" dev.swift_host.ShareFilesTest "$out"
if [[ $(uname -s) == Linux ]]; then bash tests/share/upload.sh; fi
