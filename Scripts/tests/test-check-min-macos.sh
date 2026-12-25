#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# check-min-macos.sh, the check that check-bundle.sh runs on every binary we build, on a tiny one.
# test-package-release.sh does the same with the binaries of a real bundle.
set -euo pipefail
cd "$(dirname "$0")/../.."
fail() { echo "  $*" >&2; exit 1; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
MIN_MACOS=$(<Scripts/min-macos.txt)

echo 'int main(void) { return 0; }' >"$T/main.c"
clang -target "arm64-apple-macosx$MIN_MACOS" -o "$T/good" "$T/main.c"
vtool -set-build-version macos 14.0 14.0 -replace -output "$T/old" "$T/good" 2>/dev/null
vtool -show-build "$T/old" | grep -q 'minos 14\.0' || fail "the fixture is not stamped 14.0"

Scripts/check-min-macos.sh "$T/good" || fail "a binary built for $MIN_MACOS should pass"
rejects() { # <expected words> <binary>...
  local out; out=$(Scripts/check-min-macos.sh "${@:2}" 2>&1) && fail "should be rejected: $1"
  grep -qF -- "$1" <<<"$out" || fail "expected '$1', got: $out"
}
rejects "minos 14.0, not $MIN_MACOS" "$T/old"
rejects "minos 14.0, not $MIN_MACOS" "$T/good" "$T/old"
rejects "no minimum macOS" "$T/main.c"
rejects "no minimum macOS" "$T/missing"
rejects "usage"
exit 0
