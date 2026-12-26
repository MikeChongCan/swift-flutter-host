#!/bin/bash
set -eu
cd "$(mktemp -d)"
swift build --help-hidden | grep -Ei 'cach|build-system'
swiftc -help-hidden | grep -E 'cache-compile|cas-path'
swift package init --type library --name Probe
for mode in first restored; do
  time swift build -c release > "$mode.log" 2>&1 || tail "$mode.log"
  grep -Ei 'Compil|Building|complete' "$mode.log" | tail -10
  cp -R Sources copy
  rm -r Sources
  mv copy Sources
done
for pass in 1 2; do
  time swift build --scratch-path "build$pass" --enable-build-caching --build-cache-path "$PWD/cas" -c release 2>&1 | tail -12
  time swiftc -cache-compile-job -cas-path "$PWD/compiler" -Rcache-compile-job -c Sources/Probe/Probe.swift -o test.o 2>&1 | tail -8
done
du -sh .build cas compiler || true
sudo apt-get -qq update && sudo apt-get -qq install -y sccache
echo 'int f(void) { return 42; }' > test.c
echo 'pub fn f() -> i32 { 42 }' > test.rs
for pass in 1 2; do
  sccache clang -c test.c -o test.o
  sccache rustc --crate-name probe --crate-type lib --emit dep-info,link --out-dir . test.rs
done
sccache --show-stats
