#!/bin/zsh
# Runs the tests. Extra arguments go to `swift test`, e.g. ./test.sh --filter LoginTests
set -euo pipefail
cd "$(dirname "$0")"

# Without Xcode, `swift test` doesn't find the Swift Testing framework that comes with the
# Command Line Tools, so point it there.
DEV="$(xcode-select -p)/Library/Developer"
flags=()
if [[ -d "$DEV/Frameworks/Testing.framework" ]]; then
    flags=(--disable-xctest -Xswiftc -F -Xswiftc "$DEV/Frameworks" -Xlinker -F -Xlinker "$DEV/Frameworks"
           -Xlinker -rpath -Xlinker "$DEV/Frameworks" -Xlinker -rpath -Xlinker "$DEV/usr/lib")
fi
swift test "${flags[@]}" "$@"
