#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# run.sh's groups. A test that reads a version variable, a tag or the release notes must be in the group that
# runs for every version; the release itself and the preflight must run every test. And run.sh, which runs
# files side by side, must fail and name the file when one fails.
set -euo pipefail
cd "$(dirname "$0")/../.."
fail() { echo "  $*" >&2; exit 1; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
# Written so that the pattern does not match its own line.
READS='MTATS_(VERSION|BUILD|CHANNEL|LAST_OLD_BETA_VERSION)|GITHUB_[R]EF|git (-C [^ ]+ )?(tag|describe)|release[-]env|version[.]sh|Releases[/]'
unlisted() { grep -lE "$READS" "$@" | grep -vxF -f <(Scripts/tests/run.sh --list versioned) -e Scripts/tests/test-shell-groups.sh || true; }
# This file holds samples of what the pattern finds, so it is left out.
OUT=$(unlisted Scripts/tests/test-*.sh Scripts/tests/lib-*.sh)
[[ -z "$OUT" ]] || fail "these read the version or a tag; add them to VERSIONED in run.sh (for a lib-*.sh: the tests that use it):"$'\n'"$OUT"
# shellcheck disable=SC2016  # text of a test, not expanded here
for line in 'echo "$MTATS_VERSION"' 'git tag -a v1 -m v1' 'git -C "$T" describe --exact-match' 'cat Releases/1.0.0.md'; do
  printf '%s\n' "$line" >"$T/new.sh"
  [[ -n "$(unlisted "$T/new.sh")" ]] || fail "not seen as reading the version or a tag: $line"
done
for group in versioned serial; do
  for t in $(Scripts/tests/run.sh --list $group); do [[ -f "$t" ]] || fail "run.sh lists $t, which is not there"; done
done
grep -qxF 'gate-light: export MTATS_SHELL_TESTS := versioned' Makefile || fail "make gate-light must run the versioned tests only"
! grep -q MTATS_SHELL_TESTS .github/workflows/release.yml || fail "a release must run every shell test"
grep -qxF 'unset MTATS_SHELL_TESTS' Scripts/release-preflight.sh || fail "the preflight must run every shell test"

! grep -q actions/cache .github/workflows/release.yml || fail "a release build must not use a cache"

printf 'echo alpha\n' >"$T/test-a.sh"; printf 'echo beta; exit 1\n' >"$T/test-b.sh"; printf 'echo gamma\n' >"$T/test-c.sh"
rc=0; OUT=$(MTATS_TEST_JOBS=2 Scripts/tests/run.sh "$T"/test-{a,b,c}.sh 2>&1) || rc=$?
[[ $rc == 1 ]] || fail "a failing file must fail the run, got $rc"
want="alpha
PASS $T/test-a.sh
beta
FAIL $T/test-b.sh
gamma
PASS $T/test-c.sh
run.sh: failed: $T/test-b.sh"
[[ "$OUT" == "$want" ]] || fail "unexpected output of run.sh:"$'\n'"$OUT"
