#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Usage: check-panel-memory.sh <path/to/mtats.app>
# Row 21 of docs/budgets.md: the footprint of a compact copy 10 s after its panel was opened and closed 6 times,
# and at most one glass view left. Shows the panel, so it takes the keyboard. Needs accessibility for the caller.
set -euo pipefail
cd "$(dirname "$0")/.."
fail() { echo "check-panel-memory: $*" >&2; exit 1; }
[ $# = 1 ] || fail "usage: check-panel-memory.sh <path/to/mtats.app>"
ID=com.mtats.app.panelmemory.smoke
WORK=$(mktemp -d)
COPY="$WORK/mtats.app"
PID=""
cleanup() {
  [ -z "$PID" ] || kill "$PID" 2>/dev/null || true
  defaults delete "$ID" >/dev/null 2>&1 || true
  rm -rf "$WORK"
}
trap cleanup EXIT
trap 'exit 130' INT TERM
Scripts/smoke-copy.sh "$1" "$COPY" "$ID"
swiftc -o "$WORK/menubar" Scripts/ci/menubar.swift
open -n "$COPY" --args --smoke-test-exit-after=75 -SUEnableAutomaticChecks '<false/>' -publicIPLookupEnabled '<false/>' -compactMenuBar '<true/>'
for _ in $(seq 20); do PID=$(pgrep -f "$COPY/Contents/MacOS/mtats" | head -1) && break; sleep 0.3; done
[ -n "$PID" ] || fail "the copy did not start"
mb() { footprint "$PID" | awk '$1 == "phys_footprint:" { print ($3 == "KB" ? $2 / 1024 : $3 == "GB" ? $2 * 1024 : $2) }'; }
sleep 10
FRESH=$(mb)
for _ in 1 2 3 4 5 6; do
  "$WORK/menubar" press "$PID" 0; sleep 2
  "$WORK/menubar" press "$PID" 0; sleep 1.2
done
sleep 10
AGED=$(mb)
HEAP=$(heap -s "$PID")
OPENED=$(awk '$4 ~ /^(NSKVONotifying_)?NSPopover$/ { n += $1 } END { print n + 0 }' <<<"$HEAP")
GLASS=$(awk '/_NSCoreHostingView<NSGlassEffectView.RootView>/ { n += $1 } END { print n + 0 }' <<<"$HEAP")
echo "footprint: fresh $FRESH MB, after 6 openings $AGED MB (budget 24); popovers $OPENED, glass views $GLASS"
[ -n "$FRESH" ] && [ -n "$AGED" ] || fail "no footprint was read"
[ $((OPENED + GLASS)) -ge 1 ] || fail "no panel was opened"
[ "$GLASS" -le 1 ] || fail "$GLASS glass views are left: a popover is made for each opening"
awk -v aged="$AGED" 'BEGIN { exit !(aged <= 24) }' || fail "the footprint is above 24 MB"
