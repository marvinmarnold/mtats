#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Runs `swift test` with the Sparkle framework and the kit's library where a test bundle finds them. Xcode 26.x
# (hosted runners) does not embed binary frameworks in the test bundle, and its bundles do not search the folder
# that holds another package's dynamic library. So dlopen fails without this.
# Usage: swift-test.sh [swift test args...]   Debug only: no -c or --configuration, as the library is linked
# into the debug build's folder.
set -euo pipefail
cd "$(dirname "$0")/.."
FLAGS=(--build-system swiftbuild --arch arm64)
# Built first: it resolves the Sparkle binary artifact and makes the library that is linked below.
swift build "${FLAGS[@]}" --build-tests
BIN_DIR=$(swift build "${FLAGS[@]}" --show-bin-path)
KIT=libMTatsPluginKit.dylib
[[ -f "$BIN_DIR/$KIT" ]] || {
  echo "swift-test.sh: no $KIT in $BIN_DIR; found:" >&2
  find .build -name "$KIT" >&2; exit 1; }
# Every test bundle searches PackageFrameworks. A link there, not DYLD_LIBRARY_PATH: macOS can drop the DYLD
# variables on the way through a protected program such as /usr/bin/swift.
mkdir -p "$BIN_DIR/PackageFrameworks"
ln -sf "../$KIT" "$BIN_DIR/PackageFrameworks/$KIT"
FW=$(find .build/artifacts -type d -path '*Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework' | head -1)
[[ -n "$FW" ]] || { echo "swift-test.sh: Sparkle.framework not found under .build/artifacts" >&2; exit 1; }
# For Xcode 26.x, where this reaches the test run: it was added because the hosted run failed without it. A Mac
# that drops it (Xcode 27.1, protection on) finds Sparkle beside the test bundles through their own load paths.
DYLD_FRAMEWORK_PATH="$PWD/$(dirname "$FW")${DYLD_FRAMEWORK_PATH:+:$DYLD_FRAMEWORK_PATH}" exec swift test "${FLAGS[@]}" "$@"
