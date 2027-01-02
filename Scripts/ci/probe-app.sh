#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Usage: probe-app.sh <mtats.app> <out-dir> [1|2: seconds between samples] [normal|compact]
# Starts a packaged mtats the way a user does and records what it costs for 60 s. It only records: facts.txt and
# probe/*.csv in <out-dir> are for probe-check.py. The settings go in through the argument domain, so nothing is
# stored. After the recordings it starts the app once more for times.swift, which times the waits a user sees. It starts the app under its real identifier, so it runs in CI only.
set -euo pipefail
[[ "${CI:-}" == true ]] || { echo "probe-app.sh: starts mtats under its real identifier; runs in CI only" >&2; exit 1; }
fail() { echo "probe-app.sh: $*" >&2; exit 1; }
HERE=$(cd "$(dirname "$0")" && pwd)
APP=$(cd "$1" && pwd -P)
INTERVAL=${3:-1}; LAYOUT=${4:-normal}
[[ "$INTERVAL" == 1 || "$INTERVAL" == 2 ]] || fail "the interval is 1 or 2, not $INTERVAL"
case "$LAYOUT" in normal) COMPACT='<false/>' ;; compact) COMPACT='<true/>' ;; *) fail "the layout is normal or compact, not $LAYOUT" ;; esac
plist() { /usr/libexec/PlistBuddy -c "Print :$1" "$APP/Contents/Info.plist"; }
ID=$(plist CFBundleIdentifier)
NAME=$(plist CFBundleExecutable)
EXE="$APP/Contents/MacOS/$NAME"
[[ -z "$(lsappinfo find "bundleid=$ID")" ]] || fail "$ID is already running here"
mkdir -p "$2/probe"
OUT=$(cd "$2" && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
WINDOW=60 # seconds in the recording
RECORD=120 # samples of the connections, one a second: from before the helper's request until after the window
PY=/usr/bin/python3
TIMERS=1  # the app's one sampling clock, whose ticks it counts itself
# shellcheck source=Scripts/ci/app.sh
source "$HERE/app.sh" # launch, quit_app, probe, network_lines

say() { printf '%s\n' "$*" >&2; }
FACTS="$OUT/facts.txt"; : >"$FACTS"
fact() { printf '%s\n' "$*" >>"$FACTS"; }

xcrun swiftc -O "$HERE/menubar.swift" -o "$T/menubar"
xcrun swiftc -O "$HERE/request.swift" -o "$T/request"
xcrun swiftc -O "$HERE/times.swift" -o "$T/times"

fact "version $(plist CFBundleShortVersionString)"
fact "cdhash $(codesign -dvvv "$APP" 2>&1 | sed -n 's/^CDHash=//p')"
fact "sdk $(vtool -show-build "$EXE" | awk '$1 == "sdk" { print $2; exit }')"
fact "image ${ImageOS:-unknown} ${ImageVersion:-unknown}"
fact "macos $(sw_vers -productVersion)"
fact "interval $INTERVAL"
fact "layout $LAYOUT"
fact "window_seconds $WINDOW"
fact "timers $TIMERS"
fact "ticks_from app"
fact "app $APP"

# The instrument first: a process that has made a request like the app's must show in the listing.
for url in https://api.ipify.org https://icanhazip.com; do
  "$T/request" "$url" >"$T/answer" &
  HELPER=$!
  for _ in $(seq 30); do [[ -s "$T/answer" ]] && break; kill -0 "$HELPER" 2>/dev/null || break; sleep 1; done
  if [[ -s "$T/answer" ]]; then
    lsof -nP -p "$HELPER" 2>/dev/null | network_lines | awk '{ print "instrument", $5 }' | sort -u >>"$FACTS" || true
  fi
  kill "$HELPER" 2>/dev/null || true
  wait "$HELPER" 2>/dev/null || true
  [[ ! -s "$T/answer" ]] || break
done
[[ -s "$T/answer" ]] || fail "the instrument could not be tried: neither address answered"

caffeinate -dimsu -w $$ &
sleep 20 # the compiler and the download are still settling

# Every connection, from before the app: a helper's one request to the project's site shows that it is seen.
"$HERE/net-record.sh" "$RECORD" "$OUT/net.csv" &
RECORDER=$!
sleep 3
"$T/request" https://mtats.app/ >"$T/site" &
fact "helper_pid $!"
for _ in $(seq 20); do [[ -s "$T/site" ]] && break; sleep 1; done
[[ -s "$T/site" ]] || fail "the helper's request was not answered"
fact "record_seconds $RECORD"

SETTINGS=(-publicIPLookupEnabled '<false/>' -refreshInterval "<integer>$INTERVAL</integer>" -compactMenuBar "$COMPACT")
OPEN_OPTIONS=(-n --stdout "$OUT/app.out" --stderr "$OUT/app.err") # what the app prints is kept from the start
# --print-ticks comes after the last pair: before one, it could be read as a key.
if launch "${SETTINGS[@]}" --print-ticks; then
  fact "open_output kept"
else
  OPEN_OPTIONS=(-n)
  launch "${SETTINGS[@]}" --print-ticks || fail "the app did not start"
  fact "open_output refused"
fi
[[ $(pgrep -f "^$EXE" | wc -l) -eq 1 ]] || fail "more than one copy of the app runs"
fact "pid $PID"

# listing <label>: how many files of the app lsof saw (none: it saw nothing at all), and those of the network.
listing() {
  local files
  files=$(lsof -nP -p "$PID" 2>/dev/null || true)
  fact "look $1 files $(grep -c "^$NAME " <<<"$files" || true)"
  network_lines <<<"$files" | awk '{ print "network", $4, $5 }' >>"$FACTS" || true
}
# The app's last count when the recording of it opens and when it closes: their difference is the ticks seen.
last_tick() { sed -n 's/^MTATS_TICKS: \([0-9][0-9]*\)$/\1/p' "$OUT/app.out" 2>/dev/null | tail -1 || true; }
AT_OPEN="" AT_CLOSE=""
window_edge() { case "$1 $2" in "open with-app") AT_OPEN=$(last_tick) ;; "close with-app") AT_CLOSE=$(last_tick) ;; esac; }

( for n in 1 2 3 4 5 6 7; do listing "$n"; sleep 10; done ) &
LOOKS=$!
probe with-app "$PID" # waits 10 s, then records the app and the menu bar's processes
[[ -z "$AT_OPEN" || -z "$AT_CLOSE" ]] || fact "ticks_reported $((AT_CLOSE - AT_OPEN))"
wait "$LOOKS"
listing end
kill -0 "$PID" 2>/dev/null || fail "the app did not live to the end of the recording"
kill -0 "$RECORDER" 2>/dev/null || fail "the recording of connections ended before the window did"
wait "$RECORDER"

# The plugin bundles the process has mapped, from outside; macOS's own are not plugins of ours.
lsof -nP -p "$PID" -Fn 2>/dev/null | sed -n 's/^n//p' | grep -F '.bundle/Contents/MacOS/' | grep -v '^/System/' |
  sort -u | sed 's/^/bundle /' >>"$FACTS" || true
if "$T/menubar" items "$PID" >"$T/items.json" 2>"$T/items-error"; then
  fact "menubar_items $($PY -c 'import json, sys; print(len(json.load(open(sys.argv[1]))["items"]))' "$T/items.json")"
else
  say "The items were not read: $(cat "$T/items-error")"
  fact "menubar_items unknown"
fi

quit_app
WINDOW=20 probe after-quit
# The waits, from a second start after every recording, so that the asking adds nothing to what was measured. They are
# facts only: nothing here fails the run.
/usr/bin/perl -e 'alarm shift; exec @ARGV' 90 "$T/times" "$APP" "$EXE" -SUEnableAutomaticChecks '<false/>' "${SETTINGS[@]}" >>"$FACTS" ||
  say "The waits were not all timed."
PID=$(pgrep -f "^$EXE" | head -1 || true)
[[ -z "$PID" ]] || quit_app
echo "probe-app.sh: recorded in $OUT"
