#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Usage: look.sh <mtats.app> <out-dir>
# Starts a packaged mtats the way a user does, looks at the menu bar, clicks every item and measures the cost.
# Leaves screenshots, logs, probe CSVs and results.md in <out-dir>. It is evidence, not a gate: it exits 0 when
# the look was completed, whatever it saw. It writes the app's preferences and clicks, so it runs in CI only.
set -euo pipefail
[[ "${CI:-}" == true ]] || { echo "look.sh: writes mtats' preferences and posts clicks; runs in CI only" >&2; exit 1; }
HERE=$(cd "$(dirname "$0")" && pwd)
APP=$(cd "$1" && pwd)
mkdir -p "$2/shots" "$2/data" "$2/logs" "$2/probe"
OUT=$(cd "$2" && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
WINDOW=60 # seconds in each probe window
PY=/usr/bin/python3

plist() { /usr/libexec/PlistBuddy -c "Print :$1" "$APP/Contents/Info.plist"; }
ID=$(plist CFBundleIdentifier)
EXE="$APP/Contents/MacOS/$(plist CFBundleExecutable)"

say() { printf '%s\n' "$*" | tee -a "$OUT/results.md"; }
section() { say ""; say "## $*"; say ""; }
limited() { /usr/bin/perl -e 'alarm shift; exec @ARGV' "$@"; } # seconds, command: a dialog must not hang the job

xcrun swiftc -O "$HERE/menubar.swift" -o "$T/menubar"
"$T/menubar" system >"$OUT/data/system.json"
read -r BAR_W SCREEN_H BAR_H < <($PY -c 'import json, sys
s = json.load(open(sys.argv[1]))["screens"][0]; print("%d %d %d" % (s["frame"]["w"], s["frame"]["h"], s["menuBarHeight"]))' "$OUT/data/system.json")

# The whole screen, and the menu bar alone (also as a bitmap look.py can read).
shot() {
  screencapture -x "$OUT/shots/$1.png"
  screencapture -x -R"0,0,$BAR_W,$BAR_H" "$OUT/shots/$1-bar.png"
  sips -s format bmp "$OUT/shots/$1-bar.png" --out "$T/$1.bmp" >/dev/null
}

# What the window server and accessibility say about the app now, kept under a name.
snapshot() {
  "$T/menubar" windows >"$OUT/data/$1-windows.json"
  "$T/menubar" items "$PID" >"$OUT/data/$1-ax.json" 2>"$OUT/data/$1-ax-error.txt" || echo '{}' >"$OUT/data/$1-ax.json"
  [[ -s "$OUT/data/$1-ax-error.txt" ]] || rm -f "$OUT/data/$1-ax-error.txt"
}

launch() {
  T0=$(date '+%Y-%m-%d %H:%M:%S')
  open "$APP" --args -SUEnableAutomaticChecks '<false/>'
  PID=""
  for _ in $(seq 20); do PID=$(pgrep -f "^$EXE" | head -1 || true); [[ -n "$PID" ]] && return; sleep 0.5; done
  say "The app did not start."; shot "no-start"; exit 1
}

quit_app() {
  "$T/menubar" quit "$PID" 2>"$T/quit-error" && return
  say "Polite quit failed: $(cat "$T/quit-error")"; kill "$PID" 2>/dev/null || true; sleep 2
}

probe() {
  local args=() name pid
  for name in MenuBarAgent ControlCenter SystemUIServer WindowServer; do
    pid=$(pgrep -x "$name" | head -1 || true)
    if [[ -n "$pid" ]]; then args+=("$name=$pid"); fi
  done
  if [[ -n "${2:-}" ]]; then args+=("mtats=$2"); fi
  sudo $PY "$HERE/probe.py" record "$WINDOW" "$OUT/probe/$1.csv" "${args[@]}"
}

# Drawn or not, from pixels: compares the menu bar now with the picture taken before the app ever ran.
look_at() {
  snapshot "$1"; shot "$1"
  $PY "$HERE/look.py" items "$OUT/data/$1-windows.json" "$OUT/data/$1-ax.json" "$PID" >"$T/$1.tsv"
  say "$($PY "$HERE/look.py" drawn "$T/$1.tsv" "$BAR_W" "$BAR_H" "$T/0-not-running.bmp" "$T/$1.bmp")"
}

# press <name> <x> <y>: one click, 2 s, a picture; prints the panel that is open afterwards.
press() {
  "$T/menubar" click "$2" "$3" 2>"$T/click-error" || { echo "click refused: $(cat "$T/click-error")"; return; }
  sleep 2
  screencapture -x "$OUT/shots/$1.png"
  snapshot "$1" >/dev/null
  $PY "$HERE/look.py" panel "$OUT/data/$1-windows.json" "$OUT/data/$1-ax.json" "$PID"
}

host_log() {
  local ours="eventMessage CONTAINS[c] \"$ID\" OR process == \"${EXE##*/}\""
  local host='process IN {"ControlCenter", "MenuBarAgent", "SystemUIServer"}'
  log show --start "$T0" --info --style compact --predicate "$ours" >"$OUT/logs/$1-mtats.txt" 2>&1 || true
  log show --start "$T0" --info --style compact --predicate "$host" >"$OUT/logs/$1-host.txt" 2>&1 || true
}

say "# The menu bar, seen from outside: $(basename "$APP") $(plist CFBundleShortVersionString) on ${ImageOS:-unknown image}"
section "Machine"
say "- Image: ${ImageOS:-?} ${ImageVersion:-?}; macOS $(sw_vers -productVersion) ($(sw_vers -buildVersion)); $(xcodebuild -version | paste -sd' ' -)"
say "- Hardware: $(sysctl -n hw.model), $(sysctl -n hw.ncpu) cores, $(($(sysctl -n hw.memsize) / 1073741824)) GB"
say "- Displays and permissions: $(tr -d ' \n' <"$OUT/data/system.json")"
MANAGERS=$( { ls /Applications ~/Applications 2>/dev/null; ps -Ao comm= | sed 's:.*/::'; } |
  grep -iE '^(bartender.*|ice|thaw|hidden bar|vanilla|dozer|barbee|ibar|tidybar)(\.app)?$' | sort -u | paste -sd, - || true)
say "- Menu bar managers: ${MANAGERS:-none found}"

section "App"
say '```'
say "$(spctl -a -vv "$APP" 2>&1 || true)"
say "$(vtool -show-build "$EXE" 2>&1 | sed 1d || true)"
say '```'

# Quiet before the first launch: no public IP lookup, no update check.
defaults write "$ID" publicIPLookupEnabled -bool false
defaults write "$ID" SUEnableAutomaticChecks -bool false

caffeinate -dimsu -w $$ &
sleep 20 # the compiler and the download are still settling
shot 0-not-running
probe 1-not-running

section "First launch, normal layout"
launch
(for _ in $(seq 60); do lsof -nP -a -p "$PID" -i || true; sleep 1; done >"$OUT/data/sockets.txt" 2>&1) &
SOCKETS=$!
sleep 20
look_at 1-normal
host_log 1-first-launch
wait "$SOCKETS"
say ""
say "Sockets in 60 s from launch: $(grep -c "^mtats" "$OUT/data/sockets.txt" || true) (lsof sees $(lsof -p "$PID" 2>/dev/null | wc -l | tr -d ' ') open files of this process)"
probe 2-normal "$PID"

section "Clicks, normal layout"
say "| Item | First click opened | After a second click |"
say "|---|---|---|"
N=0
while IFS=$'\t' read -r LABEL X Y W H _; do
  N=$((N + 1)); CX=$(bc <<<"$X + $W / 2"); CY=$(bc <<<"$Y + $H / 2")
  A=$(press "2-click-$N-first" "$CX" "$CY")
  B=$(press "2-click-$N-second" "$CX" "$CY")
  say "| $LABEL | $A | $B |"
  if [[ "$N" == 1 ]]; then
    A=$(press "2-outside-first" "$CX" "$CY")
    B=$(press "2-outside-second" "$((BAR_W / 4))" "$((SCREEN_H * 3 / 4))")
    say "| $LABEL, then a click on the desktop | $A | $B |"
  fi
done <"$T/1-normal.tsv"
quit_app

section "Compact layout"
defaults write "$ID" compactMenuBar -bool true
launch
sleep 20
look_at 3-compact
host_log 3-compact
probe 3-compact "$PID"
if IFS=$'\t' read -r LABEL X Y W H _ <"$T/3-compact.tsv"; then
  say ""
  say "One click 12 points from the left end of $LABEL opened: $(press 3-compact-click "$(bc <<<"$X + 12")" "$(bc <<<"$Y + $H / 2")")"
fi
quit_app
shot 4-after-quit
sleep 10
probe 4-not-running-again

section "Cost"
say "$($PY "$HERE/probe.py" summary "$OUT"/probe/*.csv)"
for w in 2-normal 3-compact 4-not-running-again; do
  say ""; say "$($PY "$HERE/probe.py" minus "$OUT/probe/1-not-running.csv" "$OUT/probe/$w.csv")"
done

section "What the menu bar host logged about $ID, first launch"
say '```'
say "$(grep -iF "$ID" "$OUT/logs/1-first-launch-host.txt" | cut -c1-400 | head -60 || true)"
say '```'
