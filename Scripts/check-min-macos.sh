#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Usage: check-min-macos.sh [--release] <binary>...
# Fails unless every slice of every binary is stamped with exactly the minimum macOS that
# Scripts/min-macos.txt states and with an SDK no older than Scripts/sdk-stamp.txt, and the binary is
# universal: arm64 and x86_64 and nothing else. With --release the SDK stamp must be exactly that one (macOS reads it, and
# draws the app of an SDK newer than that by newer rules) and the linker exactly the one of Scripts/linker-version.txt,
# which says that the pinned Xcode built it. Prints one line for each binary that passes.
set -euo pipefail
MIN_MACOS=$("$(dirname "$0")/min-macos.sh")
SDK_STAMP=$("$(dirname "$0")/min-macos.sh" sdk)
fail() { echo "check-min-macos: $*" >&2; exit 1; }
LINKER=""
if [[ "${1:-}" == --release ]]; then
  shift
  # A constant of the repo, never what the running toolchain says of itself.
  LINKER=$(<"$(dirname "$0")/linker-version.txt")
  [[ "$LINKER" =~ ^[0-9]+(\.[0-9]+)*$ ]] || fail "Scripts/linker-version.txt must hold one version, not '$LINKER'"
fi
(($#)) || { echo "usage: check-min-macos.sh [--release] <binary>..." >&2; exit 2; }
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
    at_least "$sdk" "$SDK_STAMP" || fail "$bin is stamped sdk $sdk ($arch), older than $SDK_STAMP"
    if [[ -n "$LINKER" ]]; then
      [[ "$sdk" == "$SDK_STAMP" ]] || fail "$bin is stamped sdk $sdk ($arch), not $SDK_STAMP"
      # The version on the line after `tool LD`; other tools of the load command have versions too.
      ld=$(awk '$1 == "tool" { tool = $2 } $1 == "version" && tool == "LD" { print $2; tool = "" }' <<<"$build")
      [[ "$ld" == "$LINKER" ]] || fail "$bin was linked by ld ${ld:-(none named)} ($arch), not $LINKER"
    fi
    sdks+="${sdks:+ }$sdk"
  done
  [[ "$archs" == "x86_64 arm64" || "$archs" == "arm64 x86_64" ]] || fail "$bin is built for $archs, not arm64 and x86_64"
  echo "check-min-macos: ${bin##*/}: $archs, minos $MIN_MACOS, sdk $sdks"
done
