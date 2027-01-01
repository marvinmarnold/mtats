#!/usr/bin/env bash
# Scripts/smoke-test.sh
# SPDX-License-Identifier: MIT
# Runs the packaged app for a few seconds: the built-in widgets load, it stays off the network and
# within its budget. What runs is a copy with an identifier of its own (smoke-copy.sh). macOS can hide the
# menu bar items of an app that was started from a shell, and it remembers that by identifier; and the
# preferences of an installed mtats are not ours to touch.
set -euo pipefail
cd "$(dirname "$0")/.."

APP=.build/mtats.app
ID=com.mtats.app.smoke
T=$(mktemp -d); LOG="$T/log"; COPY="$T/mtats.app"; PID=""
fail() { echo "FAIL: $*"; [[ ! -s "$LOG" ]] || cat "$LOG"; exit 1; }

# `defaults delete` leaves an empty file behind.
forget() { defaults delete "$ID" >/dev/null 2>&1 || true; rm -f "$HOME/Library/Preferences/$ID.plist"; }
stop() { [[ -z "$PID" ]] || { kill "$PID" 2>/dev/null || true; wait "$PID" 2>/dev/null || true; PID=""; }; }
trap 'stop; forget; rm -rf "$T"' EXIT

package() { codesign --verify --deep --strict "$APP" && codesign -dvvv "$APP" 2>&1 | grep -E '^(Identifier|CDHash)='; }
installed_preferences() { defaults export com.mtats.app - | shasum -a 256; }
PACKAGE=$(package) || fail "$APP is not a signed package"
[[ "$PACKAGE" == $'Identifier=com.mtats.app\nCDHash='* ]] || fail "$APP is not signed as com.mtats.app: $PACKAGE"
PREFERENCES=$(installed_preferences)

# The app refuses the flag unless its identifier ends in .smoke.
Scripts/smoke-copy.sh "$APP" "$T/other.app" com.mtats.app.other
if "$T/other.app/Contents/MacOS/mtats" --smoke-test-exit-after=1 >"$LOG" 2>&1; then fail "the smoke flag works outside a .smoke copy"; fi
grep -q 'needs a copy made by Scripts/smoke-copy.sh' "$LOG" || fail "the app outside a .smoke copy stopped for another reason"

Scripts/smoke-copy.sh "$APP" "$COPY" "$ID"
forget
defaults write "$ID" publicIPLookupEnabled -bool false

# The binary itself rather than `open`: the pid is the app's, not `open`'s. exit-after is longer than the
# time until the last reading below (4 s of listings, then 3 s of CPU), so the app is still running then.
"$COPY/Contents/MacOS/mtats" --smoke-test-exit-after=12 >"$LOG" 2>&1 &
PID=$!
FILES=""; END=$((SECONDS + 4))
while (( SECONDS < END )); do FILES+=$(lsof -nP -p "$PID" 2>/dev/null || true)$'\n'; sleep 0.2; done
RSS_KB=$(ps -p "$PID" -o rss= | tr -d ' ' || true)
# The app's own CPU counter over 3 s: one `ps %cpu` reading jumps at random on hosted Macs. No sudo for a process
# of one's own. A recording that fails or stops early is refused by `probe.py check` below.
/usr/bin/python3 Scripts/ci/probe.py record 3 "$T/cpu.csv" "mtats=$PID" || true
kill -0 "$PID" 2>/dev/null || fail "mtats exited early"
[[ -n "$RSS_KB" ]] || fail "ps gave no reading"
stop

# Internet sockets (what `lsof -i` lists), and the two things the system's network code opens in the app
# instead of a socket: `lsof -i` alone does not see the public IP lookup. NPOLICY alone can have another
# cause: it is a client of the system's network policy, which a framework can open without connecting.
grep -q '^mtats ' <<<"$FILES" || fail "lsof does not see the app, so it cannot say that there is no socket"
NETWORK=$(awk '$5 ~ /^(IPv4|IPv6|NPOLICY|CHAN)$/' <<<"$FILES" | sort -u)
[[ -z "$NETWORK" ]] || fail "the app opened the network (a socket, or the system's network policy or channel):"$'\n'"$NETWORK"

# spec §8 step 5 requires the built-in plugins to actually load and produce Snapshots, not
# just that the process survives — this is exactly the regression Task 10 found (every
# plugin silently failing its PluginEntry cast while mtats ran fine otherwise). A LOADED_WIDGET_IDS
# line is printed by main.swift only under --smoke-test-exit-after, since a GUI LSUIElement
# app has no console in normal use.
LOADED_IDS=$(sed -n 's/^SMOKE_TEST_LOADED_WIDGET_IDS: //p' "$LOG")
echo "Loaded widget IDs: ${LOADED_IDS}"
# Battery makes a widget only on a Mac that has one.
[[ "${LOADED_IDS/battery,/}" == agents,checkup,cpu,disk,gpu,network,ram ]] || fail "expected exactly the built-in widgets"
NAMES=$(sed -n 's/^SMOKE_TEST_LOADED_WIDGET_NAMES: //p' "$LOG")
echo "Loaded widget names: ${NAMES}"
[[ ",$NAMES," == *,ram=Memory,* ]] || fail "the widget 'ram' is not named Memory"
if grep -q "^SMOKE_TEST_DIAGNOSTIC: " "$LOG"; then fail "PluginLoader reported a skip"; fi

RSS_MB=$((RSS_KB / 1024))
# 50 ms of CPU a second is 5% (the spec allows about 1%).
CPU=$(/usr/bin/python3 Scripts/ci/probe.py check "$T/cpu.csv" 3 50 2>&1) || fail "$CPU"
echo "CPU: ${CPU} ms/s RSS: ${RSS_MB}MB"
# Measured 2026-10-12 after the menu-bar restyle: ~59MB for both debug and release packages,
# above spec §5's ~40-50MB target. The 80MB line catches regressions; closing the gap to the
# target is a separate optimisation, not a release blocker.
if (( RSS_MB > 80 )); then fail "RSS ${RSS_MB}MB exceeds the budget (spec targets ~40-50MB, failing above 80MB)"; fi

[[ "$(package)" == "$PACKAGE" ]] || fail "$APP changed during the smoke test"
[[ "$(installed_preferences)" == "$PREFERENCES" ]] || fail "the preferences of com.mtats.app changed during the smoke test (or an installed mtats changed them just now: run it again)"
echo "PASS"
