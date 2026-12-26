#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Usage: check-min-macos.sh <binary>...
# Fails unless every slice of every binary is stamped with exactly the minimum macOS that
# Scripts/min-macos.txt states and with an SDK no older than that, and the binary is arm64 and nothing
# else. Prints one line for each binary that passes.
set -euo pipefail
MIN_MACOS=$("$(dirname "$0")/min-macos.sh")
(($#)) || { echo "usage: check-min-macos.sh <binary>..." >&2; exit 2; }
fail() { echo "check-min-macos: $*" >&2; exit 1; }
# Versions as numbers, field by field: 26.10 is later than 26.2, and 9.0 is earlier than 26.0.
at_least() { awk -v a="$1" -v b="$2" 'BEGIN { n = split(a, x, "."); m = split(b, y, ".")
  for (i = 1; i <= n || i <= m; i++) if (x[i] + 0 != y[i] + 0) exit !(x[i] + 0 > y[i] + 0) }'; }
for bin in "$@"; do
  archs=$(lipo -archs "$bin" 2>/dev/null) || true
  [[ -n "$archs" ]] || fail "$bin is not a Mach-O file"
  sdks=""
  for arch in $archs; do
    build=$(vtool -arch "$arch" -show-build "$bin" 2>/dev/null) || true
    minos=$(awk '$1 == "minos" { print $2 }' <<<"$build")
    [[ -n "$minos" ]] || fail "$bin has no minimum macOS ($arch)"
    [[ "$minos" == "$MIN_MACOS" ]] || fail "$bin is stamped minos $minos ($arch), not $MIN_MACOS"
    sdk=$(awk '$1 == "sdk" { print $2 }' <<<"$build")
    [[ "$sdk" =~ ^[0-9]+(\.[0-9]+)+$ ]] || fail "$bin has no SDK version ($arch)"
    at_least "$sdk" "$MIN_MACOS" || fail "$bin is stamped sdk $sdk ($arch), older than $MIN_MACOS"
    sdks+="${sdks:+ }$sdk"
  done
  [[ "$archs" == arm64 ]] || fail "$bin is built for $archs, not arm64 alone"
  echo "check-min-macos: ${bin##*/}: $archs, minos $MIN_MACOS, sdk $sdks"
done
