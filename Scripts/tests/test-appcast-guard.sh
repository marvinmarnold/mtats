#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
set -euo pipefail
cd "$(dirname "$0")/../.."
F=Scripts/tests/fixtures/appcast-two-items.xml
fail() { echo "  $*" >&2; exit 1; }
APPCAST_FILE=$F Scripts/appcast-guard.sh stable 138 >/dev/null || fail "138 > 137 should pass"
APPCAST_FILE=$F Scripts/appcast-guard.sh stable 137 2>/dev/null && fail "equal build (re-tag of same commit) must fail"
APPCAST_FILE=$F Scripts/appcast-guard.sh stable 5 2>/dev/null && fail "lower build must fail"
E=$(mktemp); printf '<?xml version="1.0"?><rss version="2.0"><channel><title>mtats</title></channel></rss>' >"$E"
APPCAST_FILE=$E Scripts/appcast-guard.sh beta 1 >/dev/null || fail "empty feed should pass"
rm -f "$E"
Scripts/appcast-guard.sh nightly 1 2>/dev/null && fail "unknown channel must fail"

# Without the override both published feeds are read, and the build must be above both, for both kinds
# of release.
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
source Scripts/tests/lib-fake-curl.sh
install_fake_curl "$T/bin"
export FAKE_CURL_ROOT="$T/srv"; M="$FAKE_CURL_ROOT/mtats-releases"; mkdir -p "$M/beta"
feed() { printf '<rss><channel><item><sparkle:version>%s</sparkle:version></item></channel></rss>' "$1"; }
for pair in "50 20" "20 50"; do
  feed "${pair% *}" >"$M/appcast.xml"; feed "${pair#* }" >"$M/beta/appcast.xml"
  for channel in stable beta; do
    Scripts/appcast-guard.sh $channel 51 >/dev/null || fail "51 is above both feeds ($pair, $channel)"
    Scripts/appcast-guard.sh $channel 50 >/dev/null 2>&1 && fail "50 is published ($pair, $channel)"
    Scripts/appcast-guard.sh $channel 30 >/dev/null 2>&1 && fail "30 is below one feed ($pair, $channel)"
  done
done
for p in appcast.xml beta/appcast.xml; do
  for code in 503 000; do
    FAKE_CURL_CODES="mtats-releases/$p=$code" Scripts/appcast-guard.sh stable 99 >/dev/null 2>&1 \
      && fail "HTTP $code on $p must fail"
  done
done
echo '<html>sorry</html>' >"$M/beta/appcast.xml"
Scripts/appcast-guard.sh stable 99 >/dev/null 2>&1 && fail "a body that is no feed must fail"

# --artifact: a release about to be published must not be older than what is published.
A="$T/art"; mkdir "$A"; feed 80 >"$A/appcast.xml"
publish_guard() { Scripts/appcast-guard.sh --artifact "$A" 2>&1; }
for pair in "90 20" "20 90"; do
  feed "${pair% *}" >"$M/appcast.xml"; feed "${pair#* }" >"$M/beta/appcast.xml"
  OUT=$(publish_guard) && fail "build 80 over a published 90 ($pair) must be refused"
  grep -q 'build 90 is published, above 80' <<<"$OUT" || fail "refused for another reason: $OUT"
done
feed 80 >"$M/appcast.xml"; feed 70 >"$M/beta/appcast.xml"
publish_guard >/dev/null || fail "an equal build must pass: a publish that broke half way is run again"
feed 79 >"$M/appcast.xml"; publish_guard >/dev/null || fail "a newer build must pass"
# Not published yet (404) is not a failure; anything else that keeps a feed from being read is.
FAKE_CURL_ROOT="$T/empty" publish_guard >/dev/null || fail "feeds that never existed must pass"
for p in appcast.xml beta/appcast.xml; do
  for code in 403 503 000; do
    FAKE_CURL_CODES="mtats-releases/$p=$code" publish_guard >/dev/null && fail "HTTP $code on $p must fail"
  done
done
rm "$A/appcast.xml"; publish_guard >/dev/null && fail "an artifact without a feed must fail"
exit 0
