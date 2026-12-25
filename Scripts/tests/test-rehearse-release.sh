#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# The parts of rehearse-release.sh that need no build: it knows every step of release.yml, it does not
# touch a developer's checkout, and its feed check fails on a broken feed for the right reason.
set -euo pipefail
cd "$(dirname "$0")/../.."
fail() { echo "  $*" >&2; exit 1; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
W=.github/workflows/release.yml

# Drift: the rehearsal runs the text of release.yml, so what can drift is the list of steps, or a line
# of a step that the rehearsal would ignore.
PLAN=$(Scripts/rehearse-release.sh plan) || fail "the rehearsal's plan does not match $W"
while IFS='|' read -r job name how; do
  case "$how" in 'as is'*|stand-in*) grep -qE "step ('?$job|\\\$BUILD_JOB) \"$name\"" Scripts/rehearse-release.sh \
    || fail "the plan says '$how' for '$name', but the script never runs that step" ;; esac
done <<<"$PLAN"
FROM=$W # what edited() edits
edited() { sed "$2" "$FROM" >"$T/release.yml"; ! cmp -s "$FROM" "$T/release.yml" || fail "the edit for '$1' changes nothing"; }
drifted() { # <what> <sed script> <expected words>
  edited "$1" "$2"
  OUT=$(RELEASE_WORKFLOW="$T/release.yml" Scripts/rehearse-release.sh plan 2>&1) && fail "$1 must fail the rehearsal"
  grep -qF -- "$3" <<<"$OUT" || fail "$1 failed for another reason than '$3': $OUT"
}
drifted "a renamed step" 's/- name: Appcast and latest.json/- name: Appcast/' "differ; decide here"
drifted "a removed step" '/- name: Update guard/d' "differ; decide here"
drifted "a new step without a name" 's/^      - name: Update guard/      - run: echo new\
&/' "differ; decide here"
for key in 'if: false' 'continue-on-error: true' 'working-directory: site' 'shell: bash'; do
  drifted "a rehearsed step with $key" "s/^      - name: Update guard/&\\
        $key/" "Update guard:        $key"
done
drifted "a default shell" 's/^permissions:/defaults:\
  run:\
    shell: bash\
&/' "defaults:"
grep -qF 'remove it, or handle it in step() and allow it in ignored_lines()' <<<"$OUT" || fail "the refusal must say what to do: $OUT"

# How a step's text is read, on a small workflow with the same steps, so that these cases do not depend on
# what a step of release.yml says today.
FROM="$T/small.yml"
job=""; while IFS='|' read -r j name _; do
  [[ "$j" == "$job" ]] || { job=$j; printf '  %s:\n    steps:\n' "$j"; }
  case "$name" in
    "uses: "*) echo "      - $name@v1" ;;
    "run: "*) echo "      - $name" ;;
    Sign) printf '      - name: %s\n        run: |\n          echo first\n\n            echo indented\n          echo last\n' "$name" ;;
    *) printf '      - name: %s\n        run: echo one line\n' "$name" ;;
  esac
done <<<"$PLAN" >"$FROM"
RELEASE_WORKFLOW="$FROM" Scripts/rehearse-release.sh plan >/dev/null || fail "the small workflow should pass"
drifted "a folded run:" '/- name: Upload to bucket/,/run:/s/run: /run: >-\
          /' "Upload to bucket:        run: >-"
drifted "a second line after a one-line run:" '/- name: Upload to bucket/,/run:/s/run: .*/&\
          --more/' "Upload to bucket:          --more"
text() { RELEASE_WORKFLOW="$1" Scripts/rehearse-release.sh text build-sign-notarize "$2"; }
[[ "$(text "$FROM" "DMG")" == "echo one line" ]] || fail "wrong text for a one-line run:"
[[ "$(text "$FROM" "Sign")" == $'echo first\n\n  echo indented\necho last' ]] || fail "wrong text for a block: $(text "$FROM" "Sign")"
# A line of only spaces does not end a block, however short it is.
edited "a short blank line" 's/^          echo last/    \
&/'
diff <(text "$FROM" "Sign" | grep -v '^ *$') <(text "$T/release.yml" "Sign" | grep -v '^ *$') >&2 \
  || fail "a line of four spaces changes the text of a block"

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
broken "the new item says version 0.0.1"     appcast.xml 's/String>0\.0\.0</String>0.0.1</'
broken "the new item says 5 bytes"           appcast.xml 's/length="4" sparkle:edSignature="sig-10=/length="5" sparkle:edSignature="sig-10=/'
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
# Three newer items are not enough when one belongs to another group: here the new one, which needs a
# newer system, so build 7 has no reason to go.
broken "published item 0.1.1 is gone"        appcast.xml '1,/14\.0/s/14\.0/26.0/'
# Of a channel's items the feed tool keeps only the newest once an item without a channel, otherwise of
# the same group, is newer: then, and only then, fewer than three newer ones are left.
tagged() { sed "s|<title>$1</title>|&<sparkle:channel>beta</sparkle:channel>|"; }
good; feed 0.1.1:7 0.0.9:5 0.0.8:4 | tagged 0.0.9 | tagged 0.0.8 >"$T/published.xml"
feed 0.0.0:10 0.1.1:7 0.0.9:5 | tagged 0.0.9 >"$T/out/appcast.xml"
check || fail "the older tagged item may go when a newer untagged one exists: $(cat "$T/log")"
good; feed 0.1.1:3 0.0.9:5 0.0.8:4 | tagged 0.0.9 | tagged 0.0.8 >"$T/published.xml"
feed 0.0.0:10 0.1.1:3 0.0.9:5 | tagged 0.0.9 | tagged 0.0.0 >"$T/out/appcast.xml"
check && fail "a tagged item must not go while no untagged one is newer than the channel's newest"
grep -q 'published item 0.0.8 is gone' "$T/log" || fail "wrong reason: $(cat "$T/log")"
# The old beta feed: there only for the version that writes it, and held to the same comparison.
old_check() { /usr/bin/python3 Scripts/check-rehearsed-feed.py "$T/published.xml" "$T/out" 0.0.0 10 stable "$T/published-beta.xml" >"$T/log" 2>&1; }
both() { good; feed 0.0.5:6 >"$T/published-beta.xml"; mkdir "$T/out/beta"; feed 0.0.0:10 0.0.5:6 >"$T/out/beta/appcast.xml"; }
both; old_check || fail "a good old beta feed should pass: $(cat "$T/log")"
check && fail "a version that does not write the old beta feed must not have one"
grep -q 'must not write the old beta feed' "$T/log" || fail "wrong reason: $(cat "$T/log")"
both; feed 0.0.0:10 >"$T/out/beta/appcast.xml"
old_check && fail "an old beta feed that lost its published items must fail"
grep -q 'published item 0.0.5 is gone' "$T/log" || fail "wrong reason: $(cat "$T/log")"
both; feed 0.0.5:6 >"$T/out/beta/appcast.xml"
old_check && fail "an old beta feed without the new item must fail"
grep -q 'expected build 10 as the only new' "$T/log" || fail "wrong reason: $(cat "$T/log")"
good; old_check && fail "a missing old beta feed must fail"
grep -q 'does not parse' "$T/log" || fail "wrong reason: $(cat "$T/log")"
# A new item below the newest published build would never be offered.
good; feed 0.1.1:7 0.1.2:8 0.1.3:11 >"$T/published.xml"; feed 0.1.3:11 0.0.0:10 0.1.2:8 >"$T/out/appcast.xml"
check && fail "a build below the newest published one must fail"
grep -qF 'build 10 is not newer than published build 11' "$T/log" || fail "wrong reason: $(cat "$T/log")"
exit 0
