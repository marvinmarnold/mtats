#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# The parts of rehearse-release.sh that need no build: it knows every step of release.yml, it does not
# touch a developer's checkout, and its feed check fails on a broken feed for the right reason.
set -euo pipefail
cd "$(dirname "$0")/../.."
fail() { echo "  $*" >&2; exit 1; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
W=.github/workflows/release.yml

# Drift: the rehearsal runs the text of release.yml, so what can drift is the list of steps.
PLAN=$(Scripts/rehearse-release.sh plan) || fail "the rehearsal's plan does not match $W"
while IFS='|' read -r job name how; do
  case "$how" in 'as is'*|stand-in*) grep -qE "step ('?$job|\\\$BUILD_JOB) \"$name\"" Scripts/rehearse-release.sh \
    || fail "the plan says '$how' for '$name', but the script never runs that step" ;; esac
done <<<"$PLAN"
drifted() { # <what> <sed script>
  sed "$2" "$W" >"$T/release.yml"; cmp -s "$W" "$T/release.yml" && fail "the edit for '$1' changes nothing"
  RELEASE_WORKFLOW="$T/release.yml" Scripts/rehearse-release.sh plan >/dev/null 2>&1 && fail "$1 must fail the rehearsal"
  return 0
}
drifted "a renamed step" 's/- name: Appcast and latest.json/- name: Appcast/'
drifted "a removed step" '/- name: Update guard/d'
drifted "a new step without a name" 's/^      - name: Update guard/      - run: echo new\
&/'

# The halves commit and tag in the checkout they run in: refused outside CI and the script's own clone.
for half in build publish; do
  OUT=$(env -u GITHUB_ACTIONS -u REHEARSAL_CLONE Scripts/rehearse-release.sh $half "$T/artifacts" 2>&1) && fail "'$half' must be refused here"
  grep -q 'changes the checkout' <<<"$OUT" || fail "'$half' was refused for another reason: $OUT"
done

# The feed check. Published: builds 7, 8 and 9. The release adds build 10, and the feed tool lets go of 7.
item() { # <version> <build>
  cat <<XML
<item><title>$1</title><sparkle:version>$2</sparkle:version><sparkle:shortVersionString>$1</sparkle:shortVersionString>
<sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion><description><![CDATA[<h2>mtats $1</h2>]]></description>
<enclosure url="https://mtats.app/releases/mtats-$1.dmg" length="4" sparkle:edSignature="sig-$2=="/></item>
XML
}
feed() { # <version>:<build>...
  echo '<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" version="2.0"><channel>'
  local i; for i in "$@"; do item "${i%:*}" "${i#*:}"; done
  echo '</channel></rss>'
}
good() {
  rm -rf "$T/out"; mkdir "$T/out"; printf 'dmg\n' >"$T/out/mtats-0.0.0.dmg"
  feed 0.1.1:7 0.1.2:8 0.1.3:9 >"$T/published.xml"
  feed 0.0.0:10 0.1.3:9 0.1.2:8 >"$T/out/appcast.xml"
  cat >"$T/out/latest.json" <<JSON
{"version": "0.0.0", "build": 10, "channel": "stable", "url": "https://mtats.app/releases/mtats-0.0.0.dmg", "sizeBytes": 4,
 "sha256": "$(shasum -a 256 "$T/out/mtats-0.0.0.dmg" | cut -d' ' -f1)", "publishedAt": "2026-10-12T00:00:00+00:00",
 "minimumSystemVersion": "14.0"}
JSON
}
check() { /usr/bin/python3 Scripts/check-rehearsed-feed.py "$T/published.xml" "$T/out" 0.0.0 10 stable >"$T/log" 2>&1; }
broken() { # <expected words> <file> <sed script>
  good; sed "$3" "$T/out/$2" >"$T/edited"; cmp -s "$T/edited" "$T/out/$2" && fail "the edit for '$1' changes nothing"
  mv "$T/edited" "$T/out/$2"
  check && fail "must fail: $1"
  grep -qF "$1" "$T/log" || fail "expected '$1', got: $(cat "$T/log")"
}
good; check || fail "a good feed should pass: $(cat "$T/log")"
grep -q '0.1.1 left the feed' "$T/log" || fail "the item the feed tool let go of must be named: $(cat "$T/log")"

broken "does not parse"                      appcast.xml 's/<\/channel>//'
broken "is gone from the feed"               appcast.xml 's/<sparkle:version>8</<sparkle:version>6</'
broken "published item 0.1.3 was changed"    appcast.xml 's/sig-9/other/'
broken "expected build 10 as the only new"   appcast.xml 's/<sparkle:version>10</<sparkle:version>11</'
broken "the new item downloads from"         appcast.xml 's/releases\/mtats-0\.0\.0/release\/mtats-0.0.0/'
broken "the new item is not signed"          appcast.xml 's/sparkle:edSignature="sig-10=="//'
broken "does not carry the release notes"    appcast.xml 's/<h2>mtats 0\.0\.0<\/h2>//'
broken "latest.json: sha256"                 latest.json 's/"sha256"/"sha"/'
broken "latest.json: sizeBytes"              latest.json 's/"sizeBytes": 4/"sizeBytes": 5/'
broken "latest.json: minimumSystemVersion"   latest.json 's/14\.0/13.0/'
broken "latest.json: publishedAt"            latest.json 's/2026-10-12T/soon/'
# The feed step starting from an empty feed is the failure that would drop every earlier release.
good; feed 0.0.0:10 >"$T/out/appcast.xml"; check && fail "a feed that lost every published item must fail"
grep -q 'is gone from the feed' "$T/log" || fail "wrong reason: $(cat "$T/log")"
exit 0
