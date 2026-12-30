#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Usage: stamp-sdk.sh <binary>...
# The package manager stamps the SDK with the minimum macOS, and macOS draws an app of an older SDK in the
# old style. So each binary gets the SDK of Scripts/sdk-stamp.txt, with the minimum of Scripts/min-macos.txt
# and the linker it names kept. It breaks the signature: sign afterwards.
set -euo pipefail
MIN_MACOS=$("$(dirname "$0")/min-macos.sh")
SDK=$("$(dirname "$0")/min-macos.sh" sdk)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
for bin in "$@"; do
  # vtool drops the tools that are not named again.
  tools=$(vtool -show-build "$bin" | awk '$1 == "tool" { t = tolower($2) } $1 == "version" && t { print "-tool " t " " $2; t = "" }')
  # shellcheck disable=SC2086  # intentional word splitting: the flags
  vtool -set-build-version macos "$MIN_MACOS" "$SDK" $tools -replace -output "$T/out" "$bin" 2>/dev/null
  cat "$T/out" >"$bin" # keeps the mode
done
