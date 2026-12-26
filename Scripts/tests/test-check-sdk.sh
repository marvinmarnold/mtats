#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# check-sdk.sh, with stand-ins for xcrun, and that both gates run it.
set -euo pipefail
cd "$(dirname "$0")/../.."
fail() { echo "  $*" >&2; exit 1; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
answering() { printf '#!/bin/sh\n%s\n' "$1" >"$T/xcrun"; chmod +x "$T/xcrun"; }
check() { PATH="$T:$PATH" Scripts/check-sdk.sh 2>&1; }
for v in 27.0 27.1 28.0 100.0; do
  answering "echo $v"; OUT=$(check) || fail "SDK $v should pass: $OUT"
done
rejects() { # <what xcrun does> <expected words>
  answering "$1"; OUT=$(check) && fail "'$1' should fail"
  grep -qF -- "$2" <<<"$OUT" || fail "expected '$2', got: $OUT"
}
rejects 'echo 26.5' "the macOS SDK is 26.5"
rejects 'echo 9.0' "the macOS SDK is 9.0"
rejects 'echo' "not an SDK version"
rejects 'exit 1' "xcrun cannot name"
for gate in gate gate-light; do
  grep -qxF 'Scripts/check-sdk.sh' <<<"$(make -n $gate)" || fail "make $gate does not run check-sdk.sh"
done
exit 0
