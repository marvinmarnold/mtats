#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# check-leaks.sh fails when a run leaves a new mtats.tests.* preference file, and only then.
set -euo pipefail
cd "$(dirname "$0")/../.."
fail() { echo "  $*" >&2; exit 1; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
export LEAKS_DIR="$T"
touch "$T/mtats.tests.old.plist"
Scripts/check-leaks.sh touch "$T/com.example.plist" || fail "an old file, and another app's new one, are no leak"
OUT=$(Scripts/check-leaks.sh touch "$T/mtats.tests.new.plist" 2>&1) && fail "a new preference file must fail"
grep -qF "$T/mtats.tests.new.plist" <<<"$OUT" || fail "the new file must be named: $OUT"
grep -qF "mtats.tests.old" <<<"$OUT" && fail "an old file must not be named: $OUT"
Scripts/check-leaks.sh false && fail "a failed run must fail"
LEAKS_DIR="$T/none" Scripts/check-leaks.sh true 2>/dev/null && fail "a folder that is not there must fail"
exit 0
