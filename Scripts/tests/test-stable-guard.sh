#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# stable-guard.sh in a scratch repo: a stable version must be its newest candidate plus notes.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
fail() { echo "  $*" >&2; exit 1; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir "$T/repo" && cd "$T/repo" && git init -q && git config user.email t@t && git config user.name t
mkdir Scripts Releases && cp "$ROOT/Scripts/stable-guard.sh" Scripts/
commit() { echo "$2" >"$1"; git add -A; git commit -q -m "$1"; }
passes() { Scripts/stable-guard.sh "$@" >"$T/out" 2>&1 || fail "$* should pass: $(cat "$T/out")"; }
refuses() { # <expected words> <version> <commit>
  local want="$1"; shift
  if Scripts/stable-guard.sh "$@" >"$T/out" 2>&1; then fail "$* should be refused ($want)"; fi
  grep -q "$want" "$T/out" || fail "$* was refused for another reason than '$want': $(cat "$T/out")"
}
commit code one
passes 1.2.3-rc.1 HEAD # a candidate has nothing to check, tag or no tag
refuses 'no tag v1.2.3-rc.N' 1.2.3 HEAD
git tag -a v1.2.3-rc.9 -m rc.9
refuses 'the same commit' 1.2.3 HEAD
commit Releases/1.2.3.md notes
passes 1.2.3 HEAD
refuses 'no tag v1.2.4-rc.N' 1.2.4 HEAD # another version's candidate does not count
git tag v1.2.5-rc.2-rc.7
refuses 'no tag v1.2.5-rc.N' 1.2.5 HEAD # a malformed tag is not a candidate

# A change outside Releases/, also when a note changes with it.
commit code two
refuses 'outside Releases/.* code' 1.2.3 HEAD

# The newest candidate counts, and rc.10 is newer than rc.9.
git tag -a v1.2.3-rc.10 -m rc.10
passes 1.2.3-rc.10 HEAD
commit Releases/1.2.3.md 'better notes'
passes 1.2.3 HEAD
grep -q 'rc\.10 ' "$T/out" || fail "should compare with rc.10: $(cat "$T/out")"

# A candidate on another line of history.
git checkout -q -b side HEAD~1 && git commit -q --allow-empty -m side && git tag -a v1.2.3-rc.11 -m rc.11
refuses 'not an ancestor' 1.2.3 '@{-1}'

Scripts/stable-guard.sh 1.2 HEAD >/dev/null 2>&1 && fail "a malformed version must fail"
exit 0
