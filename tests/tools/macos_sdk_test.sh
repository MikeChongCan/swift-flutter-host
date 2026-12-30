#!/bin/bash
# Usage: super-build slot -- tests/tools/macos_sdk_test.sh /path/to/MacOSX26.sdk
set -euo pipefail
sdk=$(cd "${1:?Pass the path to a macOS SDK}" && pwd -P)
shift
cd "$(dirname "$0")/../.."
# Swift Build can pick Xcode's default SDK despite --sdk. The native driver
# passes the selected SDK to swiftc, even with a newer Xcode installed.
SDKROOT="$sdk" swift test --package-path engine --build-system native --sdk "$sdk" \
  --filter 'FileAndEventOverloadsTests|WritableDocumentTests' "$@"
