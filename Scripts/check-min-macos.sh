#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Usage: check-min-macos.sh <binary>...
# Fails unless every binary is stamped with exactly the minimum macOS that Scripts/min-macos.txt states.
set -euo pipefail
MIN_MACOS=$(<"$(dirname "$0")/min-macos.txt")
(($#)) || { echo "usage: check-min-macos.sh <binary>..." >&2; exit 2; }
for bin in "$@"; do
  minos=$(vtool -show-build "$bin" 2>/dev/null | awk '$1 == "minos" { print $2 }') || true
  [[ -n "$minos" ]] || { echo "check-min-macos: $bin has no minimum macOS (not a Mach-O file?)" >&2; exit 1; }
  [[ "$minos" == "$MIN_MACOS" ]] || { echo "check-min-macos: $bin is stamped minos $minos, not $MIN_MACOS" >&2; exit 1; }
done
