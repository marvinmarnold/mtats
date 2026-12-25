#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# site-data.sh (I-4): only a 404 is "no release yet"; any other fetch failure fails the deploy
# instead of silently shipping bootstrap mode or the empty placeholder feed.
set -euo pipefail
cd "$(dirname "$0")/../.."
fail() { echo "  $*" >&2; exit 1; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
source Scripts/tests/lib-fake-curl.sh
install_fake_curl "$T/bin"
export FAKE_CURL_ROOT="$T/srv" FAKE_CURL_LOG="$T/curl.log"
M="$FAKE_CURL_ROOT/mtats-releases"; mkdir -p "$M/beta"
feed() { echo "<rss><channel><title>$1</title><item><sparkle:version>$2</sparkle:version></item></channel></rss>"; }
STABLE_FEED=$(feed stable 50); BETA_FEED=$(feed beta 40); NEW_FEED=$(feed new 60); LAST_FEED=$(feed last-old-beta 60)
echo '{"version":"1.0.0"}' >"$M/latest.json"; echo "$STABLE_FEED" >"$M/appcast.xml"; echo "$BETA_FEED" >"$M/beta/appcast.xml"
site() { rm -rf "$T/site"; mkdir -p "$T/site/src/data" "$T/site/public/beta"
  echo placeholder >"$T/site/public/appcast.xml"; echo placeholder >"$T/site/public/beta/appcast.xml"; }
S="$T/site"

# Everything published: copied in, not bootstrap.
site; OUT=$(Scripts/site-data.sh "$S") || fail "all-200 should pass"
[[ -z "$OUT" ]] || fail "must not report bootstrap when latest.json exists: $OUT"
[[ "$(cat "$S/src/data/latest.json")" == '{"version":"1.0.0"}' ]] || fail "src/data/latest.json"
[[ "$(cat "$S/public/latest.json")" == '{"version":"1.0.0"}' ]] || fail "public/latest.json"
[[ "$(cat "$S/public/appcast.xml")" == "$STABLE_FEED" ]] || fail "public/appcast.xml"
[[ "$(cat "$S/public/beta/appcast.xml")" == "$BETA_FEED" ]] || fail "public/beta/appcast.xml"

# Nothing published yet (all 404): bootstrap, placeholders kept.
site; OUT=$(FAKE_CURL_ROOT="$T/empty" Scripts/site-data.sh "$S" 2>/dev/null) || fail "all-404 should pass"
[[ "$OUT" == bootstrap ]] || fail "404 on latest.json must report bootstrap, got: $OUT"
[[ ! -e "$S/src/data/latest.json" && ! -e "$S/public/latest.json" ]] || fail "bootstrap must not leave a latest.json"
[[ "$(cat "$S/public/appcast.xml")" == placeholder ]] || fail "404 appcast keeps the placeholder"

# Transient errors must fail the job (I-4), for each object.
for p in latest.json appcast.xml beta/appcast.xml; do
  for code in 503 000; do
    site; FAKE_CURL_CODES="mtats-releases/$p=$code" Scripts/site-data.sh "$S" >/dev/null 2>&1 \
      && fail "HTTP $code on $p must fail, not fall back"
  done
done

# Release job. appcast.xml is the one feed and comes from the artifact for both kinds of release;
# latest.json comes from it for a stable release only. The published feeds are read to refuse an old release.
A="$T/art"; mkdir -p "$A"; echo '{"version":"2.0.0"}' >"$A/latest.json"; echo "$NEW_FEED" >"$A/appcast.xml"

# 1. Stable: the artifact is the source for the stable data.
site
OUT=$(FAKE_CURL_CODES="mtats-releases/latest.json=503" Scripts/site-data.sh "$S" "$A" stable 2>/dev/null) \
  || fail "stable release must not fetch the latest.json it is about to publish"
[[ -z "$OUT" ]] || fail "stable release is never bootstrap, and prints nothing: $OUT"
[[ "$(cat "$S/src/data/latest.json")" == '{"version":"2.0.0"}' ]] || fail "stable: src/data/latest.json from artifact"
[[ "$(cat "$S/public/latest.json")" == '{"version":"2.0.0"}' ]] || fail "stable: public/latest.json from artifact"
[[ "$(cat "$S/public/appcast.xml")" == "$NEW_FEED" ]] || fail "stable: appcast from artifact"
[[ "$(cat "$S/public/beta/appcast.xml")" == "$BETA_FEED" ]] || fail "stable: old beta feed fetched"

# 2. A candidate: the one feed from the artifact, the stable page data and the old beta feed from the store.
site; OUT=$(Scripts/site-data.sh "$S" "$A" beta 2>/dev/null) || fail "beta release"
[[ "$(cat "$S/public/appcast.xml")" == "$NEW_FEED" ]] || fail "beta: the one feed from the artifact"
[[ "$(cat "$S/public/beta/appcast.xml")" == "$BETA_FEED" ]] || fail "beta: old beta feed stays the published one"
[[ "$(cat "$S/src/data/latest.json")" == '{"version":"1.0.0"}' ]] || fail "beta: stable latest.json fetched, not the rc's"
[[ "$(cat "$S/public/latest.json")" == '{"version":"1.0.0"}' ]] || fail "beta: public/latest.json"
for p in appcast.xml beta/appcast.xml; do
  site; FAKE_CURL_CODES="mtats-releases/$p=503" Scripts/site-data.sh "$S" "$A" beta >/dev/null 2>&1 \
    && fail "beta: a published $p that cannot be read must fail the job"
done

# 3. The candidate whose artifact has the old beta feed: both feeds from the artifact.
mkdir "$A/beta"; echo "$LAST_FEED" >"$A/beta/appcast.xml"
site; Scripts/site-data.sh "$S" "$A" beta >/dev/null 2>&1 || fail "the last old-beta release"
[[ "$(cat "$S/public/appcast.xml")" == "$NEW_FEED" ]] || fail "last old beta: the one feed from the artifact"
[[ "$(cat "$S/public/beta/appcast.xml")" == "$LAST_FEED" ]] || fail "last old beta: old beta feed from the artifact"

# An older release run again, after a newer one is out: nothing is put into the site, and the step of
# release.yml that runs this comes before every upload (test-release-workflow.sh), so none happens.
feed newer 90 >"$M/appcast.xml"
site; OUT=$(Scripts/site-data.sh "$S" "$A" beta 2>&1) && fail "an artifact older than the published feed must be refused"
grep -q 'a newer release is out' <<<"$OUT" || fail "refused for another reason: $OUT"
[[ "$(cat "$S/public/appcast.xml")" == placeholder && ! -e "$S/src/data/latest.json" ]] || fail "a refused release must leave the site alone"

Scripts/site-data.sh "$S" "$A" nightly >/dev/null 2>&1 && fail "unknown channel must fail"
exit 0
