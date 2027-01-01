#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Structural assertions on release.yml and site.yml (no YAML parser needed: plain line order).
# The single-quoted patterns are text of other files. In `[[ ]] && (( )) || fail` either miss must fail.
# shellcheck disable=SC2016,SC2015
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
R="$ROOT/.github/workflows/release.yml"; S="$ROOT/.github/workflows/site.yml"
fail() { echo "  $*" >&2; exit 1; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
# The publish job of release.yml, from its key to the end of the file (it is the last job).
awk '/^  publish:/{p=1} p' "$R" >"$T/publish.yml"
[[ -s "$T/publish.yml" ]] || fail "release.yml has no publish job"
line() { grep -n -m1 -F -- "$2" "$1" | cut -d: -f1; }

# A value appended to $GITHUB_ENV is invisible to the step that wrote it. The publish job decides the
# site bootstrap flag and builds in the same step, so it must export the variable there.
grep -q 'export MTATS_SITE_BOOTSTRAP=1' "$R" || fail "release.yml must export MTATS_SITE_BOOTSTRAP=1 in the step that builds the site"

# I-3: no third-party npm code runs while GCP credentials exist; no GITHUB_TOKEN left in .git/config.
for f in "$T/publish.yml" "$S"; do
  n=$(basename "$f")
  a=$(line "$f" 'google-github-actions/auth@'); b=$(line "$f" 'npm run build'); c=$(line "$f" 'npm ci')
  [[ -n "$a" && -n "$b" && -n "$c" ]] || fail "$n: expected auth, npm ci and npm run build"
  (( c < a && b < a )) || fail "$n: npm ci / npm run build must run before google-github-actions/auth"
  grep -A3 'actions/checkout@' "$f" | grep -q 'persist-credentials: false' || fail "$n: checkout must set persist-credentials: false"
done

# I-4 / M-3: published data is fetched only through scripts where 404 is the only "not published yet".
for f in "$R" "$S"; do
  grep -q 'curl ' "$f" && fail "$(basename "$f"): fetch published data via Scripts/fetch-published.sh or Scripts/site-data.sh, not curl"
done
grep -q 'Scripts/site-data.sh site out' "$T/publish.yml" || fail "release.yml publish job must build site data with Scripts/site-data.sh"
grep -q 'Scripts/site-data.sh site' "$S" || fail "site.yml must build site data with Scripts/site-data.sh"
grep -q 'Scripts/fetch-published.sh .*appcast.xml" "$W/appcast.xml"' "$R" || fail "release.yml appcast step must use fetch-published.sh"

# The feeds are checked inside the step that makes them, before each is copied into the artifact.
o=$(line "$R" 'Scripts/check-feed.sh "$W/appcast.xml" "$MTATS_VERSION"'); c=$(line "$R" 'cp "$W/appcast.xml" out/appcast.xml')
[[ -n "$o" && -n "$c" ]] && (( o < c )) || fail "release.yml must run Scripts/check-feed.sh before the feed reaches out/"
o=$(line "$R" 'Scripts/check-feed.sh --old-beta "$OLD/appcast.xml"'); c=$(line "$R" 'cp "$OLD/appcast.xml" out/beta/appcast.xml')
[[ -n "$o" && -n "$c" ]] && (( o < c )) || fail "release.yml must check the old beta feed before it reaches out/"

# The publish job refuses a release older than what is published (site-data.sh with the artifact) in the
# step that builds the site, which comes before anything is uploaded or deployed.
s=$(line "$T/publish.yml" 'BOOT=$(Scripts/site-data.sh site out "$MTATS_CHANNEL")')
u=$(line "$T/publish.yml" 'Scripts/publish.sh'); d=$(line "$T/publish.yml" 'firebase deploy')
[[ -n "$s" && -n "$u" && -n "$d" ]] && (( s < u && s < d )) || fail "release.yml must run site-data.sh with the artifact before it uploads or deploys"
grep -qF '[[ -z "$ART" ]] || "$ROOT/Scripts/appcast-guard.sh" --artifact "$ART"' "$ROOT/Scripts/site-data.sh" \
  || fail "site-data.sh must refuse an artifact older than what is published"

# A stable tag is its newest candidate plus notes; checked before the tag run builds anything.
g=$(line "$R" 'Scripts/stable-guard.sh "$VERSION" "$GITHUB_SHA"'); b=$(line "$R" '- name: Gate')
[[ -n "$g" && -n "$b" ]] && (( g < b )) || fail "release.yml must run Scripts/stable-guard.sh in its tag validation"

# I-2: the GitHub Release step is re-runnable.
grep -q 'gh release view' "$T/publish.yml" || fail "GitHub Release step must check gh release view before creating"

# I-5: Hosting can be re-synced from the bucket without a commit.
grep -q '^  workflow_dispatch:' "$S" || fail "site.yml must offer workflow_dispatch"

# M-4: the signing keychain stays unlocked across a slow notarization.
grep -q 'set-keychain-settings -lut 21600' "$R" || fail "keychain lock timeout must be 21600 s"
u=$(grep -n 'security unlock-keychain' "$R" | tail -1 | cut -d: -f1)
d=$(line "$R" 'codesign --force --timestamp --sign "$MTATS_IDENTITY" "$DMG"')
n=$(line "$R" 'Scripts/notarize.sh .build/mtats.app')
[[ -n "$u" && -n "$d" && -n "$n" ]] && (( n < u && u < d )) || fail "re-unlock the keychain after app notarization, before DMG signing"
exit 0
