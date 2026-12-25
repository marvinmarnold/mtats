#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# check-feed.sh: what may be published as the one feed, and as the old beta feed.
set -euo pipefail
cd "$(dirname "$0")/../.."
fail() { echo "  $*" >&2; exit 1; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
BETA='<sparkle:channel>beta</sparkle:channel>'
item() { # <version> <build> [<extra elements>]
  cat <<XML
<item><title>$1</title><sparkle:version>$2</sparkle:version><sparkle:shortVersionString>$1</sparkle:shortVersionString>${3:-}
<enclosure url="https://mtats.app/releases/mtats-$1.dmg" length="4" sparkle:edSignature="sig-$2=="/></item>
XML
}
feed() { echo '<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" version="2.0"><channel>'; cat; echo '</channel></rss>'; }
# The newest item last: check-feed.sh goes by the build number, not by the order.
good() { { item 1.0.0 10; item 1.1.0-rc.1 11 "$BETA"; item 1.1.0-rc.2 12 "$BETA"; } | feed >"$T/feed.xml"; }
check() { Scripts/check-feed.sh "$@" >"$T/log" 2>&1; }
passes() { check "$@" || fail "should pass: $(cat "$T/log")"; }
refused() { # <expected words> <check-feed argument>...
  local words="$1"; shift
  check "$@" && fail "must fail: $words"
  grep -qF -- "$words" "$T/log" || fail "expected '$words', got: $(cat "$T/log")"
}
broken() { # <expected words> <sed script>: the good feed with one thing wrong
  good; sed "$2" "$T/feed.xml" >"$T/broken.xml"; cmp -s "$T/feed.xml" "$T/broken.xml" && fail "the edit for '$1' changes nothing"
  refused "$1" "$T/broken.xml" 1.1.0-rc.2
}

good; passes "$T/feed.xml" 1.1.0-rc.2
{ item 1.1.0-rc.2 12 "$BETA"; item 1.1.0 13; } | feed >"$T/feed.xml"; passes "$T/feed.xml" 1.1.0

# A prerelease item without the tag would be offered to every stable install.
broken "prerelease 1.1.0-rc.1 is not tagged beta" "s|<sparkle:shortVersionString>1.1.0-rc.1</sparkle:shortVersionString>$BETA|<sparkle:shortVersionString>1.1.0-rc.1</sparkle:shortVersionString>|"
broken "is not tagged beta" 's|>beta<|>nightly<|g'
broken "is not tagged beta" 's|<sparkle:channel>beta</sparkle:channel>|<channel>beta</channel>|g'
broken "is not tagged beta" "s|$BETA|$BETA$BETA|"
# Also when the version strings lost the suffix and only the download names the candidate.
{ item 1.0.0 10; item 1.1.0 11 | sed 's|mtats-1.1.0.dmg|mtats-1.1.0-rc.1.dmg|'; } | feed >"$T/feed.xml"
refused "prerelease 1.1.0 is not tagged beta" "$T/feed.xml" 1.1.0
# A tagged stable item would never reach a stable install.
{ item 1.0.0 10 "$BETA"; item 1.1.0 11; } | feed >"$T/feed.xml"
refused "1.0.0 is not a prerelease and carries the channel" "$T/feed.xml" 1.1.0

broken "the newest item, 1.1.0-rc.2, is not signed" 's|sparkle:edSignature="sig-12=="||'
broken "the newest item, 1.1.0-rc.2, is not signed" 's|sig-12==||'
broken "has no version or no build number" 's|<sparkle:version>11</sparkle:version>||'
broken "does not parse" 's|</channel></rss>||'
broken "is listed 2 times" 's|<sparkle:version>11</sparkle:version>|<sparkle:version>12</sparkle:version>|'
good; refused "the newest item is 1.1.0-rc.2 (build 12), not 1.1.0-rc.3" "$T/feed.xml" 1.1.0-rc.3
printf '' | feed >"$T/empty.xml"; refused "has no items" "$T/empty.xml" 1.0.0

# The old beta feed: older items are untagged prereleases by design; the newest must have no channel.
{ item 1.0.0-rc.1 9; item 1.1.0-rc.2 12; } | feed >"$T/old.xml"
passes --old-beta "$T/old.xml" 1.1.0-rc.2
refused "prerelease 1.0.0-rc.1 is not tagged beta" "$T/old.xml" 1.1.0-rc.2
good; refused "carries a channel" --old-beta "$T/feed.xml" 1.1.0-rc.2
sed 's|sparkle:edSignature="sig-12=="||' "$T/old.xml" >"$T/unsigned.xml"
refused "is not signed" --old-beta "$T/unsigned.xml" 1.1.0-rc.2
refused "the newest item is 1.1.0-rc.2" --old-beta "$T/old.xml" 1.2.0-rc.1
refused "usage" "$T/old.xml"
exit 0
