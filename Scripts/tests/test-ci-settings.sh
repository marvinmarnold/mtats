#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# release.yml runs only on a tag. Its runner, Xcode path and smoke command (and, for the Linux half,
# its runner and Node version) must be the ones that ci.yml tries out on every pull request.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
CI="$ROOT/.github/workflows/ci.yml"; RELEASE="$ROOT/.github/workflows/release.yml"
fail() { echo "  $*" >&2; exit 1; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
value() { # <file> <job> <key>: the key's value in that job, which must set it exactly once
  awk -v job="  $2:" -v key="$3:" '/^  [A-Za-z0-9_-]+:$/ { in_job = ($0 == job) }
    in_job && $1 == key { print $2; n++ } END { exit n != 1 }' "$1"
}
same_settings() { # <ci file> <release file>
  local ci_job release_job key a b
  while read -r ci_job release_job key; do
    a=$(value "$1" "$ci_job" "$key") || { echo "ci.yml: job $ci_job must set $key once"; return 1; }
    b=$(value "$2" "$release_job" "$key") || { echo "release.yml: job $release_job must set $key once"; return 1; }
    [[ -n "$a" && "$a" == "$b" ]] || { echo "$key is '$a' in ci.yml and '$b' in release.yml"; return 1; }
  done <<'KEYS'
build-test build-sign-notarize runs-on
build-test build-sign-notarize MTATS_XCODE_PATH
build-test build-sign-notarize MTATS_CI_SMOKE_TEST
release-rehearsal publish runs-on
release-rehearsal publish node-version
KEYS
}
OUT=$(same_settings "$CI" "$RELEASE") || fail "$OUT"

# The check notices a difference in each of the three, and a value that is gone.
for edit in 's/macos-26/macos-99/' 's/Xcode_26/Xcode_99/' 's/smoke-test\.sh/other.sh/' '/MTATS_XCODE_PATH: /d'; do
  sed "$edit" "$CI" >"$T/ci.yml"
  same_settings "$T/ci.yml" "$RELEASE" >/dev/null && fail "a ci.yml changed with $edit should not pass"
done

# Both files use the values, and neither reads them from a repository variable.
for f in "$CI" "$RELEASE"; do
  grep -qF 'xcode-select -s "$MTATS_XCODE_PATH"' "$f" || fail "$(basename "$f") must select \$MTATS_XCODE_PATH"
  # In quotes, so that a missing value is a failed command and not an empty one that passes.
  grep -qE 'run: .*"\$MTATS_CI_SMOKE_TEST"' "$f" || fail "$(basename "$f") must run \"\$MTATS_CI_SMOKE_TEST\""
  grep -q 'vars\.MTATS' "$f" && fail "$(basename "$f") reads a setting from a repository variable"
done
exit 0
