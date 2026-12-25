#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Usage: stable-guard.sh <version> <commit>
# A stable release X.Y.Z is its newest candidate plus its own notes: the newest tag vX.Y.Z-rc.N must
# exist, be an earlier commit on the same line as <commit>, and differ from it only under Releases/.
# A candidate version has nothing to check. Called by release-preflight.sh and by release.yml.
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="${1:-}"; COMMIT="${2:-}"
fail() { echo "stable-guard: $*" >&2; exit 1; }
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+-rc\.[0-9]+$ ]] && exit 0
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && -n "$COMMIT" ]] || { echo "usage: stable-guard.sh <version> <commit>" >&2; exit 2; }

# Highest N, compared as a number: rc.10 comes after rc.9.
N=$(git tag --list "v$VERSION-rc.*" | sed -nE "s/^v$VERSION-rc\.([0-9]+)$/\1/p" | sort -n | tail -1)
[[ -n "$N" ]] || fail "no tag v$VERSION-rc.N exists; a stable release is cut from a candidate"
RC="v$VERSION-rc.$N"
A=$(git rev-parse --verify "refs/tags/$RC^{commit}"); B=$(git rev-parse --verify "$COMMIT^{commit}")
[[ "$A" != "$B" ]] || fail "$VERSION and $RC are the same commit; the stable release needs a later one (it would share the candidate's build number)"
git merge-base --is-ancestor "$A" "$B" || fail "$RC is not an ancestor of $B"
git diff --quiet "$A" "$B" -- . ':(exclude)Releases' \
  || fail "$VERSION differs from $RC outside Releases/; cut a new candidate first: $(git diff --name-only "$A" "$B" -- . ':(exclude)Releases' | tr '\n' ' ')"
echo "stable-guard: $VERSION is $RC plus notes"
