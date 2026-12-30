#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Usage: min-macos.sh [sdk]
# Prints the minimum macOS of Scripts/min-macos.txt, or with `sdk` the SDK stamp of Scripts/sdk-stamp.txt
# (what macOS reads to decide how to draw the app). Fails when the file does not hold one <major>.<minor>:
# the compiler also takes a target without a version, and then stamps the build machine's own.
set -euo pipefail
FILE=min-macos.txt; [[ "${1:-}" != sdk ]] || FILE=sdk-stamp.txt
VALUE=$(<"$(dirname "$0")/$FILE")
[[ "$VALUE" =~ ^[0-9]+\.[0-9]+$ ]] || { echo "min-macos: Scripts/$FILE must hold one <major>.<minor>, not '$VALUE'" >&2; exit 1; }
echo "$VALUE"
