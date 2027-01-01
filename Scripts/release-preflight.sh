#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Usage: release-preflight.sh <version>   e.g. 0.1.0 or 0.1.0-rc.1
# Run locally before pushing a release tag (spec §Testing). Prints the tag command on success.
# PREFLIGHT_SKIP_BUILD=1, PREFLIGHT_FEED_URL, PREFLIGHT_OLD_BETA_URL (and appcast-guard.sh's APPCAST_FILE) exist for tests.
# PREFLIGHT_SKIP_BUILD=1 skips everything that needs the real repo: the gate, the checks of main and
# for a stable version, fetching the tags. No test runs those.
set -euo pipefail
cd "$(dirname "$0")/.."
source Scripts/release-env.sh
unset MTATS_SHELL_TESTS
VERSION="${1:-}"
fail() { echo "preflight: $*" >&2; exit 1; }
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-rc\.[0-9]+)?$ ]] || fail "version must look like 1.2.3 or 1.2.3-rc.1"
[[ -s "Releases/${VERSION}.md" ]] || fail "Releases/${VERSION}.md is missing or empty"
# A stable version is compared with its newest candidate below, which another machine may have tagged.
[[ "$VERSION" == *-rc.* || "${PREFLIGHT_SKIP_BUILD:-0}" == 1 ]] || git fetch -q --tags origin || fail "could not fetch the tags"
git rev-parse -q --verify "refs/tags/v$VERSION" >/dev/null && fail "tag v$VERSION already exists"
# Old beta installs read only the old beta feed, and the one version that closes it moves them on. A
# candidate released before it is in that feed would never reach them. A tag is not enough: its run may
# have failed.
LAST_OLD="$MTATS_LAST_OLD_BETA_VERSION"
if [[ "$VERSION" == *-rc.* && "$VERSION" != "$LAST_OLD" ]]; then
  OLD_BETA_URL="${PREFLIGHT_OLD_BETA_URL:-https://storage.googleapis.com/$MTATS_BUCKET/beta/appcast.xml}"
  OLD_BETA=$(curl -fsS --max-time 15 "$OLD_BETA_URL") \
    || fail "could not read $OLD_BETA_URL, so it is unknown whether the old beta feed is closed"
  grep -qF "<sparkle:shortVersionString>$LAST_OLD</sparkle:shortVersionString>" <<<"$OLD_BETA" \
    || fail "the candidate that closes the old beta feed is not published yet: $LAST_OLD is not in beta/appcast.xml"
fi
Scripts/stable-guard.sh "$VERSION" HEAD || fail "stable-tag guard failed for $VERSION"
Scripts/check-lines.sh --release "$VERSION" || fail "too much product code for $VERSION"
FEED_URL="${PREFLIGHT_FEED_URL:-https://mtats.app/appcast.xml}"
FEED=$(curl -fsS --max-time 15 "$FEED_URL") || fail "$FEED_URL is not reachable — finish Phase 5 before tagging"
grep -q '<rss' <<<"$FEED" || fail "$FEED_URL does not look like an appcast"
# The workflow's update guard, run here too: once the tag is pushed its name is burned (immutable).
CHANNEL=stable; [[ "$VERSION" == *-rc.* ]] && CHANNEL=beta
Scripts/appcast-guard.sh "$CHANNEL" "$(git rev-list --count HEAD)" || fail "update guard failed for $CHANNEL"
if [[ "${PREFLIGHT_SKIP_BUILD:-0}" != 1 ]]; then
  [[ "$(git branch --show-current)" == main ]] || fail "not on main"
  git fetch -q origin main
  [[ "$(git rev-parse HEAD)" == "$(git rev-parse origin/main)" ]] || fail "main is not up to date with origin/main"
  [[ -z "$(git status --porcelain)" ]] || fail "working tree is not clean"
  make gate || fail "the gate failed"
fi
if [[ "$VERSION" == "$LAST_OLD" ]]; then
  echo "preflight: $VERSION will be written to appcast.xml (tagged beta) and, for the last time, to beta/appcast.xml (untagged)"
elif [[ "$VERSION" == *-rc.* ]]; then
  echo "preflight: $VERSION will be written to appcast.xml (tagged beta) only"
else
  echo "preflight: $VERSION will be written to appcast.xml (no channel) only"
fi
echo "preflight OK. Tag with:"
echo "  git tag -a v$VERSION -m \"mtats $VERSION\" && git push origin v$VERSION"
