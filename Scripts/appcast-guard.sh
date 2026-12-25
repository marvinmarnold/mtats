#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Usage: appcast-guard.sh <stable|beta> <build>
# Fails unless <build> is greater than every sparkle:version in both published feeds, appcast.xml and
# the old beta/appcast.xml (Sparkle orders by CFBundleVersion; spec §Versioning). The first argument
# is the kind of release; it must be one of the two, and both kinds are held to both feeds.
# APPCAST_FILE replaces the two fetches with one local file, for tests.
set -euo pipefail
cd "$(dirname "$0")/.."
source Scripts/release-env.sh
CHANNEL="$1"; BUILD="$2"
case "$CHANNEL" in stable|beta) ;; *) echo "channel must be stable or beta" >&2; exit 2 ;; esac
if [[ -n "${APPCAST_FILE:-}" ]]; then
  FEEDS=("$APPCAST_FILE")
else
  T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
  FEEDS=("$T/appcast.xml" "$T/old-beta.xml")
  for f in appcast.xml:"${FEEDS[0]}" beta/appcast.xml:"${FEEDS[1]}"; do
    CODE=$(curl -s -o "${f#*:}" -w '%{http_code}' "https://storage.googleapis.com/$MTATS_BUCKET/${f%%:*}") \
      || { echo "appcast-guard: fetching ${f%%:*} failed" >&2; exit 1; }
    case "$CODE" in 200) ;; 404) : >"${f#*:}" ;; *) echo "appcast-guard: fetching ${f%%:*} returned HTTP $CODE" >&2; exit 1 ;; esac
  done
fi
MAX=$(/usr/bin/python3 - "${FEEDS[@]}" <<'PY'
import re, sys
nums = [0]
for path in sys.argv[1:]:
    text = open(path, encoding="utf-8").read()
    nums += [int(n) for n in re.findall(r"<sparkle:version>\s*(\d+)\s*</sparkle:version>", text)]
    nums += [int(n) for n in re.findall(r'sparkle:version="(\d+)"', text)]
print(max(nums))
PY
)
if (( BUILD <= MAX )); then
  echo "appcast-guard: build $BUILD is not greater than published build $MAX on the published feeds" >&2; exit 1
fi
echo "appcast-guard: build $BUILD > $MAX on the published feeds"
