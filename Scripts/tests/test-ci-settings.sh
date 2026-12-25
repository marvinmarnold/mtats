#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# release.yml runs only on a tag. Its runner, Xcode path and smoke command (and, for the Linux half,
# its runner and Node version) must be the ones that ci.yml tries out on every pull request. So must the
# depth of the checkout, which the build number and the stable-tag guard need. The artifact between its
# two jobs cannot be tried out, so its name and paths are pinned here.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
CI="$ROOT/.github/workflows/ci.yml"; RELEASE="$ROOT/.github/workflows/release.yml"
fail() { echo "  $*" >&2; exit 1; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
value() { # <file> <job> <key>: the key's whole value in that job, which must set it exactly once
  awk -v job="  $2:" -v key="$3:" '/^  [A-Za-z0-9_-]+:$/ { in_job = ($0 == job) }
    in_job && $1 == key { sub(/^ *[^ ]+ */, ""); sub(/ +(#.*)?$/, ""); print; n++ } END { exit n != 1 }' "$1"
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
build-test build-sign-notarize fetch-depth
release-rehearsal publish runs-on
release-rehearsal publish node-version
KEYS
}
OUT=$(same_settings "$CI" "$RELEASE") || fail "$OUT"

# The check notices a difference in each of them, also after the first word, and a value that is gone.
for edit in 's/macos-26/macos-99/' 's/Xcode_26/Xcode_99/' 's/smoke-test\.sh/other.sh/' 's/smoke-test\.sh$/& --fast/' \
  '/MTATS_XCODE_PATH: /d' '/fetch-depth: /d'; do
  sed "$edit" "$CI" >"$T/ci.yml"
  same_settings "$T/ci.yml" "$RELEASE" >/dev/null && fail "a ci.yml changed with $edit should not pass"
done

artifact() { # <release file>: what the build job leaves in out/ is what the publish job finds in out/
  [[ "$(value "$1" build-sign-notarize name) $(value "$1" build-sign-notarize path)" == "release out/" \
    && "$(value "$1" publish name) $(value "$1" publish path)" == "release out" ]]
}
artifact "$RELEASE" || fail "release.yml must upload out/ and download into out, both as the artifact 'release'"
for edit in 's/path: out\/$/path: .build\//' 's/path: out$/path: artifact/' 's/^          name: release$/&d/'; do
  sed "$edit" "$RELEASE" >"$T/release.yml"
  artifact "$T/release.yml" && fail "a release.yml changed with $edit should not pass"
done

# Both files use the values, and neither reads them from a repository variable.
for f in "$CI" "$RELEASE"; do
  grep -qF 'xcode-select -s "$MTATS_XCODE_PATH"' "$f" || fail "$(basename "$f") must select \$MTATS_XCODE_PATH"
  # In quotes, so that a missing value is a failed command and not an empty one that passes.
  grep -qE 'run: .*"\$MTATS_CI_SMOKE_TEST"' "$f" || fail "$(basename "$f") must run \"\$MTATS_CI_SMOKE_TEST\""
  grep -q 'vars\.MTATS' "$f" && fail "$(basename "$f") reads a setting from a repository variable"
done
exit 0
