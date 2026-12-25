#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
source "$ROOT/Scripts/tests/lib-product-tree.sh"
fail() { echo "  $*" >&2; exit 1; }
# A scratch repo, so the real tags do not matter (the gate runs this test in the release run too).
# Its history is a candidate, then the stable version's notes: what the stable-tag guard asks for.
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/repo/Releases" && cp -R "$ROOT/Scripts" "$T/repo/" && cd "$T/repo"
git init -q && git config user.email t@t && git config user.name t
product_tree 2000; echo 2069 >Scripts/line-ceiling.txt
git add -A && git commit -q -m candidate && git tag -a v9.9.8-rc.1 -m rc.1
echo notes >Releases/9.9.8.md; git add -A; git commit -q -m notes
printf '<?xml version="1.0"?><rss version="2.0"><channel><title>t</title></channel></rss>' >"$T/feed.xml"
GOOD="file://$T/feed.xml"
# The update guard (M-1) reads the channel appcast; tests feed it a local file instead of the bucket.
export APPCAST_FILE="$T/feed.xml"
run() { PREFLIGHT_SKIP_BUILD=1 "$@" ; }
# Fixture versions are never published: this one stands in for the candidate that closed the old beta feed.
export MTATS_LAST_OLD_BETA_VERSION=9.9.8-rc.1
printf '<rss><channel><item><sparkle:shortVersionString>9.9.8-rc.1</sparkle:shortVersionString></item></channel></rss>' >"$T/old-beta.xml"
export PREFLIGHT_OLD_BETA_URL="file://$T/old-beta.xml"

# Positive: valid version, notes exist, feed serves an appcast.
OUT=$(PREFLIGHT_SKIP_BUILD=1 PREFLIGHT_FEED_URL="$GOOD" Scripts/release-preflight.sh 9.9.8) || fail "valid case should pass"
grep -q 'git tag -a v9.9.8' <<<"$OUT" || fail "should print the tag command"

# Review Focus: refuse to tag while mtats.app does not serve a valid feed.
PREFLIGHT_SKIP_BUILD=1 PREFLIGHT_FEED_URL="https://mtats.invalid/appcast.xml" Scripts/release-preflight.sh 9.9.8 >/dev/null 2>&1 && fail "unreachable feed must fail"
printf 'not a feed' >"$T/bad.xml"
PREFLIGHT_SKIP_BUILD=1 PREFLIGHT_FEED_URL="file://$T/bad.xml" Scripts/release-preflight.sh 9.9.8 >/dev/null 2>&1 && fail "non-appcast body must fail"
PREFLIGHT_SKIP_BUILD=1 PREFLIGHT_FEED_URL="$GOOD" Scripts/release-preflight.sh 9.9.9 >/dev/null 2>&1 && fail "missing Releases/9.9.9.md must fail"
PREFLIGHT_FEED_URL="$GOOD" Scripts/release-preflight.sh not-a-version >/dev/null 2>&1 && fail "malformed version must fail"

# M-1: the update guard runs before the immutable tag exists, on the channel derived from the version.
COUNT=$(git rev-list --count HEAD)
printf '<rss><channel><item><sparkle:version>%s</sparkle:version></item></channel></rss>' "$COUNT" >"$T/same.xml"
PREFLIGHT_SKIP_BUILD=1 PREFLIGHT_FEED_URL="$GOOD" APPCAST_FILE="$T/same.xml" Scripts/release-preflight.sh 9.9.8 >/dev/null 2>&1 \
  && fail "build equal to the published build must fail preflight"
printf '<rss><channel><item><sparkle:version>%s</sparkle:version></item></channel></rss>' "$((COUNT - 1))" >"$T/lower.xml"
PREFLIGHT_SKIP_BUILD=1 PREFLIGHT_FEED_URL="$GOOD" APPCAST_FILE="$T/lower.xml" Scripts/release-preflight.sh 9.9.8 >/dev/null \
  || fail "build greater than the published build should pass"
# The stable-tag guard runs before the tag exists too: 9.9.7 has notes and no candidate.
echo notes >Releases/9.9.7.md
OUT=$(PREFLIGHT_SKIP_BUILD=1 PREFLIGHT_FEED_URL="$GOOD" Scripts/release-preflight.sh 9.9.7 2>&1) && fail "a stable version without a candidate must fail"
grep -q 'no tag v9.9.7-rc.N' <<<"$OUT" || fail "9.9.7 should fail in the stable-tag guard: $OUT"
# An rc is a beta release: it goes into the one feed, tagged, and is guarded against both published feeds.
echo notes >Releases/9.9.9-rc.1.md
OUT=$(PREFLIGHT_SKIP_BUILD=1 PREFLIGHT_FEED_URL="$GOOD" APPCAST_FILE="$T/lower.xml" Scripts/release-preflight.sh 9.9.9-rc.1 2>&1) \
  || fail "rc case should pass: $OUT"
grep -q 'on the published feeds' <<<"$OUT" || fail "an rc must be guarded against the published feeds: $OUT"
grep -qF '9.9.9-rc.1 will be written to appcast.xml (tagged beta) only' <<<"$OUT" || fail "it must say where an rc goes: $OUT"
# Until the candidate that closes the old beta feed is in that feed, no other candidate may be released.
preflight() { PREFLIGHT_SKIP_BUILD=1 PREFLIGHT_FEED_URL="$GOOD" MTATS_LAST_OLD_BETA_VERSION="$1" Scripts/release-preflight.sh "$2" 2>&1; }
# 9.9.8-rc.1 has a tag and is in the feed; 9.9.8-rc.7 gets a tag, as after a failed run, and is not.
git tag -a v9.9.8-rc.7 -m rc.7
OUT=$(preflight 9.9.8-rc.7 9.9.9-rc.1) && fail "another candidate before the last old-beta one is published must fail"
grep -qF 'not published yet: 9.9.8-rc.7 is not in beta/appcast.xml' <<<"$OUT" || fail "it failed for another reason: $OUT"
git tag -d v9.9.8-rc.7 >/dev/null
OUT=$(preflight 9.9.8-rc.1 9.9.9-rc.1) || fail "a candidate after the published last old-beta one should pass: $OUT"
OUT=$(PREFLIGHT_OLD_BETA_URL="file://$T/absent.xml" preflight 9.9.8-rc.1 9.9.9-rc.1) && fail "an unreadable old beta feed must fail"
grep -qF 'it is unknown whether the old beta feed is closed' <<<"$OUT" || fail "it failed for another reason: $OUT"
# That version itself passes while it is not published, and writes both feeds.
OUT=$(preflight 9.9.9-rc.1 9.9.9-rc.1) || fail "the last old-beta candidate itself should pass: $OUT"
grep -qF '9.9.9-rc.1 will be written to appcast.xml (tagged beta) and, for the last time, to beta/appcast.xml' <<<"$OUT" \
  || fail "it must name both feeds: $OUT"
# A stable version is never refused by this rule, published or not, readable or not.
OUT=$(PREFLIGHT_OLD_BETA_URL="file://$T/absent.xml" preflight 9.9.8-rc.7 9.9.8) || fail "a stable version must not need that feed: $OUT"
grep -qF '9.9.8 will be written to appcast.xml (no channel) only' <<<"$OUT" || fail "it must say where a stable version goes: $OUT"
# The rung of the version: 2000 lines are too many for a stable 0.2, and a candidate only hears it.
echo notes >Releases/0.2.999-rc.1.md; git add -A; git commit -q -m "0.2 candidate"
OUT=$(PREFLIGHT_SKIP_BUILD=1 PREFLIGHT_FEED_URL="$GOOD" Scripts/release-preflight.sh 0.2.999-rc.1 2>&1) || fail "a candidate over its rung should pass: $OUT"
grep -q '100 lines over, this candidate cannot become the stable release' <<<"$OUT" || fail "it must say how far the candidate is from its rung: $OUT"
git tag -a v0.2.999-rc.1 -m rc.1; echo notes >Releases/0.2.999.md; git add -A; git commit -q -m "0.2 notes"
OUT=$(PREFLIGHT_SKIP_BUILD=1 PREFLIGHT_FEED_URL="$GOOD" Scripts/release-preflight.sh 0.2.999 2>&1) && fail "a stable version over its rung must fail"
grep -q 'rung for 0.2: 1900, product code 2000' <<<"$OUT" || fail "0.2.999 failed for another reason: $OUT"
exit 0
