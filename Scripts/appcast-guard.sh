#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Usage: appcast-guard.sh <stable|beta> <build>
#        appcast-guard.sh --artifact <dir>
# Both read the builds (sparkle:version; Sparkle orders by CFBundleVersion; spec §Versioning) of both
# published feeds, appcast.xml and the old beta/appcast.xml. A feed that never existed (404) has none;
# any other failure to read one, also a body that is no feed, fails.
# The first form, for a build that is not published yet: <build> must be greater than every one of them.
# The first argument is the kind of release; both kinds are held to both feeds.
# The second, for a release artifact about to be published: no published build may be greater than the
# highest in <dir>/appcast.xml. Re-running an older release would put its older feed over the newer one.
# Equal passes, so that a publish that broke half way can be run again.
# APPCAST_FILE replaces the two fetches with one local file, for tests.
set -euo pipefail
cd "$(dirname "$0")/.."
source Scripts/release-env.sh
case "${1:-}" in stable|beta|--artifact) ;; *) echo "channel must be stable or beta" >&2; exit 2 ;; esac
max_build() { # <feed>...: the highest build in them, 0 without any
  /usr/bin/python3 - "$@" <<'PY'
import re, sys
nums = [0]
for path in sys.argv[1:]:
    text = open(path, encoding="utf-8").read()
    if "<rss" not in text:
        sys.exit(f"appcast-guard: {path} is not a feed")
    nums += [int(n) for n in re.findall(r"<sparkle:version>\s*(\d+)\s*</sparkle:version>", text)]
    nums += [int(n) for n in re.findall(r'sparkle:version="(\d+)"', text)]
print(max(nums))
PY
}
FEEDS=()
if [[ -n "${APPCAST_FILE:-}" ]]; then
  FEEDS=("$APPCAST_FILE")
else
  T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
  for f in appcast.xml:"$T/appcast.xml" beta/appcast.xml:"$T/old-beta.xml"; do
    CODE=$(curl -s --retry 3 --retry-delay 2 --max-time 60 -o "${f#*:}" -w '%{http_code}' "https://storage.googleapis.com/$MTATS_BUCKET/${f%%:*}") \
      || { echo "appcast-guard: fetching ${f%%:*} failed" >&2; exit 1; }
    case "$CODE" in 200) FEEDS+=("${f#*:}") ;; 404) ;; *) echo "appcast-guard: fetching ${f%%:*} returned HTTP $CODE" >&2; exit 1 ;; esac
  done
fi
MAX=$(max_build ${FEEDS[@]+"${FEEDS[@]}"})
if [[ "$1" == --artifact ]]; then
  OWN=$(max_build "$2/appcast.xml")
  if (( MAX > OWN )); then
    echo "appcast-guard: build $MAX is published, above $OWN, the newest of this release: a newer release is out, and publishing this one would take it back" >&2; exit 1
  fi
  echo "appcast-guard: nothing published is newer than build $OWN"
  exit 0
fi
BUILD="$2"
if (( BUILD <= MAX )); then
  echo "appcast-guard: build $BUILD is not greater than published build $MAX on the published feeds" >&2; exit 1
fi
echo "appcast-guard: build $BUILD > $MAX on the published feeds"
