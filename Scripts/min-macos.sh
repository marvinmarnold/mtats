#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Usage: min-macos.sh
# Prints the minimum macOS of Scripts/min-macos.txt. Fails when the file does not hold one <major>.<minor>:
# the compiler also takes a target without a version, and then stamps the build machine's own.
set -euo pipefail
MIN_MACOS=$(<"$(dirname "$0")/min-macos.txt")
[[ "$MIN_MACOS" =~ ^[0-9]+\.[0-9]+$ ]] || { echo "min-macos: Scripts/min-macos.txt must hold one <major>.<minor>, not '$MIN_MACOS'" >&2; exit 1; }
echo "$MIN_MACOS"
