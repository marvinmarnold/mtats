#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Usage: restart-check.sh <mtats.app> <out-dir>
# The restart after use (ADR-0014), three times over: the panel is opened and closed, and with nobody at the machine
# a new process takes the old one's place. 10 s and 60 s later one process runs, it is the same, Settings is closed and
# the items stand where they stood. Footprint, 10 s after, median of the three: 12 MB at most.
# It clicks and writes the app's preferences, so it runs in CI only.
set -euo pipefail
[[ "${CI:-}" == true ]] || { echo "restart-check.sh: writes mtats' preferences and posts clicks; runs in CI only" >&2; exit 1; }
HERE=$(cd "$(dirname "$0")" && pwd)
APP=$(cd "$1" && pwd)
plist() { /usr/libexec/PlistBuddy -c "Print :$1" "$APP/Contents/Info.plist"; }
ID=$(plist CFBundleIdentifier)
EXE="$APP/Contents/MacOS/$(plist CFBundleExecutable)"
mkdir -p "$2"
OUT=$(cd "$2" && pwd)
T=$(mktemp -d)
running() { pgrep -f "^$EXE" || true; }
# shellcheck disable=SC2154 # p is set by the loop itself
trap 'for p in $(running); do kill "$p" 2>/dev/null || true; done; rm -rf "$T"' EXIT
fail() { echo "restart-check: $*" >&2; screencapture -x "$OUT/failed.png" || true; exit 1; }
xcrun swiftc -O "$HERE/menubar.swift" -o "$T/menubar"
[[ -z "$(running)" ]] || fail "mtats already runs"
defaults write "$ID" welcomed -bool true
# places <name>: where the app's items stand, and a picture; fails when Settings or a panel is open.
places() {
  screencapture -x "$OUT/$1.png"
  "$T/menubar" items "$(running)" | tee "$OUT/$1.json" | /usr/bin/python3 -I -c '
import json, sys
s = json.load(sys.stdin)
assert s["items"] and not s["panels"], "no items, or a window is open: %d items, %d windows" % (len(s["items"]), len(s["panels"]))
print(" ".join("%d,%d" % (i["frame"]["x"], i["frame"]["w"]) for i in sorted(s["items"], key=lambda i: i["frame"]["x"])))'
}
# same <before> <after>: as many items, each with its right edge where it was. 12 points are allowed: an item is as wide as the
# number it shows at that moment (seen: 61 and 64), which moves those to its left. Two items that changed places differ by more.
same() {
  /usr/bin/python3 -I -c '
import sys
a, b = ([sum(map(int, i.split(","))) for i in s.split()] for s in sys.argv[1:])
sys.exit(not (len(a) == len(b) and all(abs(x - y) <= 12 for x, y in zip(a, b))))' "$1" "$2"
}
open "$APP" --args -SUEnableAutomaticChecks '<false/>' -publicIPLookupEnabled '<false/>' -restartAfterQuiet 5
sleep 10
[[ "$(running | wc -l | tr -d ' ')" == 1 ]] || fail "the app did not start once"
FOOTPRINTS=()
for round in 1 2 3; do
  OLD=$(running)
  BEFORE=$(places "$round-before") || fail "round $round: before"
  "$T/menubar" press "$OLD" 0; sleep 2
  "$T/menubar" press "$OLD" 0
  for _ in $(seq 60); do NEW=$(running); [[ -n "$NEW" && "$NEW" != "$OLD" ]] && break; sleep 0.5; done
  [[ -n "$NEW" && "$NEW" != "$OLD" ]] || fail "round $round: no new process within 30 s"
  sleep 10
  NEW=$(running)
  [[ "$(wc -w <<<"$NEW" | tr -d ' ')" == 1 && "$NEW" != "$OLD" ]] || fail "round $round: 10 s after, running: $NEW"
  AFTER=$(places "$round-10s") || fail "round $round: 10 s after"
  same "$BEFORE" "$AFTER" || fail "round $round: places before $BEFORE, after $AFTER"
  MB=$(footprint "$NEW" | awk '$1 == "phys_footprint:" { print ($3 == "KB" ? $2 / 1024 : $3 == "GB" ? $2 * 1024 : $2) }')
  [[ -n "$MB" ]] || fail "no footprint was read"
  FOOTPRINTS+=("$MB")
  sleep 50
  [[ "$(running)" == "$NEW" ]] || fail "round $round: 60 s after, without use, running: $(running)"
  places "$round-60s" >/dev/null || fail "round $round: 60 s after"
  echo "round $round: process $OLD, then $NEW, $MB MB; items at $AFTER"
done
MEDIAN=$(printf '%s\n' "${FOOTPRINTS[@]}" | sort -n | sed -n 2p)
echo "restart-check: footprint after a restart, median of 3: $MEDIAN MB (limit 12)"
awk -v mb="$MEDIAN" 'BEGIN { exit !(mb <= 12) }' || fail "the footprint is above 12 MB"
