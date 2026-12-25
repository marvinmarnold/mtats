#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# check-min-macos.sh, the check that check-bundle.sh runs on every binary we build, on tiny ones with one
# slice and with two. test-package-release.sh does the same with the binaries of a real bundle.
set -euo pipefail
cd "$(dirname "$0")/../.."
fail() { echo "  $*" >&2; exit 1; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
MIN_MACOS=$(Scripts/min-macos.sh)

echo 'int main(void) { return 0; }' >"$T/main.c"
clang -target "arm64-apple-macosx$MIN_MACOS" -o "$T/good" "$T/main.c"
vtool -set-build-version macos 14.0 14.0 -replace -output "$T/old" "$T/good" 2>/dev/null
vtool -show-build "$T/old" | grep -q 'minos 14\.0' || fail "the fixture is not stamped 14.0"
# Not linked, so that no SDK has to support both architectures.
for arch in arm64 x86_64; do
  clang -target "$arch-apple-macosx$MIN_MACOS" -c -o "$T/$arch" "$T/main.c"
  clang -target "$arch-apple-macosx14.0" -c -o "$T/$arch-old" "$T/main.c"
  clang -target "$arch-unknown-none-macho" -c -o "$T/$arch-none" "$T/main.c"
done
two() { lipo -create "$T/$1" "$T/$2" -output "$T/$1+$2"; echo "$T/$1+$2"; }

accepts() { Scripts/check-min-macos.sh "$@" || fail "should pass: $*"; }
rejects() { # <expected words> <binary>...
  local out; out=$(Scripts/check-min-macos.sh "${@:2}" 2>&1) && fail "should be rejected: $1"
  grep -qF -- "$1" <<<"$out" || fail "expected '$1', got: $out"
}
accepts "$T/good"
accepts "$(two arm64 x86_64)" "$T/good"
rejects "minos 14.0 (arm64), not $MIN_MACOS" "$T/old"
rejects "minos 14.0 (arm64), not $MIN_MACOS" "$T/good" "$T/old"
rejects "minos 14.0 (arm64), not $MIN_MACOS" "$(two arm64-old x86_64)"
rejects "minos 14.0 (x86_64), not $MIN_MACOS" "$(two arm64 x86_64-old)"
rejects "is stamped minos 14.0" "$(two arm64-old x86_64-old)"
rejects "no minimum macOS (arm64)" "$(two arm64-none x86_64)"
rejects "no minimum macOS (x86_64)" "$(two arm64 x86_64-none)"
rejects "not a Mach-O file" "$T/main.c"
rejects "not a Mach-O file" "$T/missing"
rejects "usage"
exit 0
