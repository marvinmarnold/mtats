#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# release.yml runs only on a tag. Its runner and Xcode path (and, for the Linux half, its runner and Node
# version) must be the ones that ci.yml tries out on every pull request. So must the depth of the
# checkout, which the build number and the stable-tag guard need. The artifact between its two jobs
# cannot be tried out, so its name and paths are pinned here. And everybody runs the one gate.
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
build-test build-sign-notarize fetch-depth
release-rehearsal publish runs-on
release-rehearsal publish node-version
KEYS
}
OUT=$(same_settings "$CI" "$RELEASE") || fail "$OUT"

# The check notices a difference in each of them, also after the first word, and a value that is gone.
for edit in 's/xcode-27/xcode-99/' 's/Xcode_27/Xcode_99/' 's/Xcode_27.*/& --beta/' '/MTATS_XCODE_PATH: /d' '/fetch-depth: /d'; do
  sed "$edit" "$CI" >"$T/ci.yml"
  same_settings "$T/ci.yml" "$RELEASE" >/dev/null && fail "a ci.yml changed with $edit should not pass"
done

# Equal is not enough: with no history there is no merge base, and check-lines.sh then has nothing to compare with.
full_history() { [[ "$(value "$1" "$2" fetch-depth)" == 0 ]]; }
pinned_history() { # <file> <job>
  full_history "$1" "$2" || fail "$(basename "$1"): job $2 must check out with fetch-depth: 0"
  sed 's/fetch-depth: 0$/fetch-depth: 1/' "$1" >"$T/depth.yml"
  full_history "$T/depth.yml" "$2" && fail "a $(basename "$1") with fetch-depth: 1 should not pass"
  return 0
}
pinned_history "$CI" build-test
pinned_history "$RELEASE" build-sign-notarize

artifact() { # <release file>: what the build job leaves in out/ is what the publish job finds in out/
  [[ "$(value "$1" build-sign-notarize name) $(value "$1" build-sign-notarize path)" == "release out/" \
    && "$(value "$1" publish name) $(value "$1" publish path)" == "release out" ]]
}
artifact "$RELEASE" || fail "release.yml must upload out/ and download into out, both as the artifact 'release'"
for edit in 's/path: out\/$/path: .build\//' 's/path: out$/path: artifact/' 's/^          name: release$/&d/'; do
  sed "$edit" "$RELEASE" >"$T/release.yml"
  artifact "$T/release.yml" && fail "a release.yml changed with $edit should not pass"
done

# The release and the site's deploy write the same feed, so they take turns; and neither may cancel the one that waits.
turns() { grep -A3 '^concurrency:$' "$1" | sed 's/ *#.*//' | tr -d '\n'; }
for file in "$RELEASE" "$ROOT/.github/workflows/site.yml"; do
  [[ "$(turns "$file")" == "concurrency:  group: release  cancel-in-progress: false  queue: max" ]] \
    || fail "$(basename "$file") must wait in the group 'release' with queue: max"
done

# A release tag cancels the optional runs of pull requests and no others.
FIRST="$ROOT/.github/workflows/release-first.yml"
optional_only() {
  [[ "$(grep -E '^ +for workflow in ' "$1" | sed 's/^ *//')" == "for workflow in hosted-look compare-look compare-helper; do" ]] \
    && grep -qF '/runs?event=pull_request&' "$1"
}
optional_only "$FIRST" || fail "release-first.yml must cancel only pull request runs of the three optional workflows"
for edit in 's/in hosted-look/in ci hosted-look/' 's/event=pull_request&//'; do
  sed "$edit" "$FIRST" >"$T/first.yml"; optional_only "$T/first.yml" && fail "a release-first.yml changed with $edit should not pass"
done

# One gate, and all of it: the whole line has to be there, without a `|| true` or another target.
gate() { [[ "$(grep -cE '^ +(- )?run: make gate$' "$1")" == 1 ]]; }
for f in "$CI" "$RELEASE"; do
  gate "$f" || fail "$(basename "$f") must run make gate, once"
  for edit in 's/make gate$/& || true/' 's/make gate$/&-light/' '/run: make gate$/d'; do
    sed "$edit" "$f" >"$T/gate.yml"; gate "$T/gate.yml" && fail "a $(basename "$f") changed with $edit should not pass"
  done
done
grep -qxF '  make gate || fail "the gate failed"' "$ROOT/Scripts/release-preflight.sh" || fail "release-preflight.sh must run make gate"

# The probe's build passes the same pinned linker check, so it selects the same Xcode.
XCODE=$(value "$CI" build-test MTATS_XCODE_PATH)
grep -qF "sudo xcode-select -s $XCODE" "$ROOT/.github/workflows/hosted-look.yml" || fail "hosted-look.yml must build the probe with $XCODE"

# Both files use the Xcode path, and neither reads a setting from a repository variable.
for f in "$CI" "$RELEASE"; do
  # shellcheck disable=SC2016  # text of the workflow, not expanded here
  grep -qF 'xcode-select -s "$MTATS_XCODE_PATH"' "$f" || fail "$(basename "$f") must select \$MTATS_XCODE_PATH"
  grep -q 'vars\.MTATS' "$f" && fail "$(basename "$f") reads a setting from a repository variable"
done
exit 0
