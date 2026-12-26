#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Usage: check-sdk.sh
# The gate's check on the toolchain: fails unless the macOS SDK in use is 27.0 or later.
set -euo pipefail
fail() { echo "check-sdk: $*" >&2; exit 1; }
sdk=$(xcrun --sdk macosx --show-sdk-version) || fail "xcrun cannot name the macOS SDK"
[[ "$sdk" =~ ^([0-9]+)(\.[0-9]+)*$ ]] || fail "not an SDK version: '$sdk'"
(( BASH_REMATCH[1] >= 27 )) || fail "the macOS SDK is $sdk; 27.0 or later is needed"
