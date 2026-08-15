#!/bin/bash
# Run the test suite with Command Line Tools only — no Xcode, no xcodebuild.
#
# Plain `swift test` does not work here. swift-testing ships with the Command Line
# Tools, but SwiftPM does not put its framework on either search path:
#
#   compile: no such module 'Testing'
#   link/run: Library not loaded: @rpath/Testing.framework/Versions/A/Testing
#             Library not loaded: @rpath/lib_TestingInterop.dylib
#
# So the framework directory is passed for the compile (-F) and both directories are
# baked in as runtime search paths. DYLD_FRAMEWORK_PATH is not an option: the test
# runner is swiftpm-testing-helper, a system binary, and SIP strips DYLD_* from it.
#
# Arguments are forwarded, so `bash run-tests.sh --filter PlayQueue` works.
set -euo pipefail

DEVELOPER="$(xcode-select -p)"
FRAMEWORKS="$DEVELOPER/Library/Developer/Frameworks"
INTEROP="$DEVELOPER/Library/Developer/usr/lib"

[ -d "$FRAMEWORKS/Testing.framework" ] || {
  echo "no Testing.framework under $FRAMEWORKS" >&2; exit 1
}

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"

exec swift test \
  -Xswiftc -F -Xswiftc "$FRAMEWORKS" \
  -Xlinker -rpath -Xlinker "$FRAMEWORKS" \
  -Xlinker -rpath -Xlinker "$INTEROP" \
  "$@"
