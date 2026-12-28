#!/bin/bash
# The backup policy has no Android or external library dependencies.
set -euo pipefail
cd "$(dirname "$0")/../.."
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
javac -d "$out" flutter/android/src/main/java/dev/swift_host/BackupPolicy.java tests/backup/BackupPolicyTest.java
java -cp "$out" dev.swift_host.BackupPolicyTest
