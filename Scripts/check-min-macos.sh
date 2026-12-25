#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Usage: check-min-macos.sh <binary>...
# Fails unless every slice of every binary is stamped with exactly the minimum macOS that
# Scripts/min-macos.txt states. The kit has one slice or two, depending on the toolchain.
set -euo pipefail
MIN_MACOS=$("$(dirname "$0")/min-macos.sh")
(($#)) || { echo "usage: check-min-macos.sh <binary>..." >&2; exit 2; }
fail() { echo "check-min-macos: $*" >&2; exit 1; }
for bin in "$@"; do
  archs=$(lipo -archs "$bin" 2>/dev/null) || true
  [[ -n "$archs" ]] || fail "$bin is not a Mach-O file"
  for arch in $archs; do
    minos=$(vtool -arch "$arch" -show-build "$bin" 2>/dev/null | awk '$1 == "minos" { print $2 }') || true
    [[ -n "$minos" ]] || fail "$bin has no minimum macOS ($arch)"
    [[ "$minos" == "$MIN_MACOS" ]] || fail "$bin is stamped minos $minos ($arch), not $MIN_MACOS"
  done
done
