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
exit 0
