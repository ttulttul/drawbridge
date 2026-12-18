#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
# The standalone Command Line Tools can omit the Swift Testing plugin on incremental
# SwiftBuild invocations. Load that toolchain's own plugin when present.
plugin="$(xcode-select -p)/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib"
if [[ -f "$plugin" ]]; then
    exec swift test -Xswiftc -load-plugin-library -Xswiftc "$plugin" "$@"
fi
exec swift test "$@"
