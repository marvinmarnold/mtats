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
  # Right after a quit the system can still answer "no such process" (-600): once more after a pause.
  open "$APP" --args -SUEnableAutomaticChecks '<false/>' || { sleep 5; open "$APP" --args -SUEnableAutomaticChecks '<false/>' || true; }
  PID=""
  for _ in $(seq 20); do PID=$(pgrep -f "^$EXE" | head -1 || true); [[ -n "$PID" ]] && return; sleep 0.5; done
  say "The app did not start."; shot no-start; host_log no-start; exit 1
}

quit_app() {
  "$T/menubar" quit "$PID" 2>"$T/quit-error" || { say "Polite quit failed: $(cat "$T/quit-error")"; kill "$PID" 2>/dev/null || true; }
  sleep 3
}

probe() {
  sleep 10 # a screenshot keeps the window server busy for some seconds after it is taken
  local args=() name pid
  for name in MenuBarAgent ControlCenter SystemUIServer WindowServer; do
    pid=$(pgrep -x "$name" | head -1 || true)
    if [[ -n "$pid" ]]; then args+=("$name=$pid"); fi
  done
  if [[ -n "${2:-}" ]]; then args+=("mtats=$2"); fi
  sudo $PY "$HERE/probe.py" record "$WINDOW" "$OUT/probe/$1.csv" "${args[@]}"
}

# Where the items are, and a picture. The verdict waits until the app has quit and the bar is empty again.
look_at() {
  snapshot "$1"; shot "$1"
  $PY "$HERE/look.py" items "$OUT/data/$1-windows.json" "$OUT/data/$1-ax.json" "$PID" >"$T/$1.tsv"
}
verdict() {
  shot "$1-after-quit"
  section "Drawn or not, $2"
  say "$($PY "$HERE/look.py" drawn "$T/$1.tsv" "$BAR_W" "$BAR_H" "$T/$1.bmp" "$T/0-not-running.bmp" "$T/$1-after-quit.bmp")"
}

# press <name> <x> <y>: one click, about 2 s, a picture; prints what the app has open afterwards.
press() {
  "$T/menubar" click "$2" "$3" "$PID" >"$OUT/data/$1-timeline.txt" 2>"$T/click-error" || {
    echo "click refused: $(cat "$T/click-error")"; return; }
  sleep 1
  screencapture -x "$OUT/shots/$1.png"
  snapshot "$1"
  $PY "$HERE/look.py" panel "$OUT/data/$1-ax.json"
}

host_log() {
  local file name
  # The system's own list of apps allowed in the menu bar (System Settings, Menu Bar).
  for file in "$HOME/Library/Group Containers"/*/Library/Preferences/*controlcenter*.plist \
              "$HOME/Library/Group Containers"/*/Library/Preferences/*[mM]enu[bB]ar*.plist; do
    [[ -f "$file" ]] || continue
    name=$(basename "$file" .plist)
    limited 10 plutil -p "$file" >"$OUT/data/$1-list-$name.txt" 2>&1 || true
    limited 10 plutil -extract trackedApplications raw -o "$T/tracked" "$file" >/dev/null 2>&1 || continue
    base64 -D <"$T/tracked" | plutil -p - >"$OUT/data/$1-allowed-$name.txt" 2>&1 || true
  done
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

section "First launch"
launch
(for _ in $(seq 60); do lsof -nP -a -p "$PID" -i || true; sleep 1; done >"$OUT/data/sockets.txt" 2>&1) &
SOCKETS=$!
sleep 20
look_at 1-normal
wait "$SOCKETS"
host_log 1-first-launch
say "Sockets in 60 s from launch: $(grep -c "^mtats" "$OUT/data/sockets.txt" || true) (lsof sees $(lsof -p "$PID" 2>/dev/null | wc -l | tr -d ' ') open files of this process); its own log lines about the network: $(grep -cE " ${EXE##*/}\[[^]]*\] .*com\.apple\.(network|CFNetwork)" "$OUT/logs/1-first-launch-mtats.txt" || true)"
probe 2-normal "$PID"

section "Clicks, normal layout"
say "| Item | Open after the first click | A second click |"
say "|---|---|---|"
DESKTOP="$((BAR_W / 4)) $((SCREEN_H * 3 / 4))"
centre() { bc <<<"$1 + $2 / 2"; }
# click_twice <name> <label> <x> <y> [<x2> <y2>]: the second click lands on the same place unless told otherwise.
# Whatever is still open afterwards is sent away by a click on the desktop, so each item starts from nothing.
click_twice() {
  local first second
  first=$(press "$1-first" "$3" "$4"); second=$(press "$1-second" "${5:-$3}" "${6:-$4}")
  say "| $2 | $first | $($PY "$HERE/look.py" answer "$OUT/data/$1-second-timeline.txt"): $second |"
  # shellcheck disable=SC2086  # two numbers
  if [[ "$second" != nothing ]]; then press "$1-cleared" $DESKTOP >/dev/null; fi
}
N=0; GEAR=""; LAST=""
while IFS=$'\t' read -r LABEL X Y W H _; do
  N=$((N + 1)); PLACE="$(centre "$X" "$W") $(centre "$Y" "$H")"
  case "$LABEL" in *settings | ⚙) GEAR="$PLACE"; continue ;; esac # opens a window that stays: last
  LAST="$PLACE"
  # shellcheck disable=SC2086
  click_twice "2-click-$N" "$LABEL" $PLACE
done <"$T/1-normal.tsv"
# shellcheck disable=SC2086
if [[ -n "$LAST" ]]; then click_twice 2-outside "the last one again, then a click on the desktop" $LAST $DESKTOP; fi
# shellcheck disable=SC2086
if [[ -n "$GEAR" ]]; then click_twice 2-gear "the gear" $GEAR; fi
quit_app
verdict 1-normal "normal layout"

section "Clicks, compact layout"
defaults write "$ID" compactMenuBar -bool true
launch
sleep 20
look_at 3-compact
host_log 3-compact
probe 3-compact "$PID"
if IFS=$'\t' read -r LABEL X Y W H _ <"$T/3-compact.tsv"; then
  CY=$(centre "$Y" "$H")
  say "One click near the left end of $LABEL (the CPU figure) opened: $(press 3-compact-left "$(bc <<<"$X + 16")" "$CY")"
  # shellcheck disable=SC2086
  press 3-compact-cleared $DESKTOP >/dev/null
  say ""
  say "One click near its right end (the gear) opened: $(press 3-compact-right "$(bc <<<"$X + $W - 12")" "$CY")"
fi
quit_app
verdict 3-compact "compact layout"
probe 4-not-running-again

section "Cost"
say "$($PY "$HERE/probe.py" compare "$OUT/probe/1-not-running.csv" "$OUT/probe/4-not-running-again.csv" "$OUT/probe/2-normal.csv" "$OUT/probe/3-compact.csv")"
say ""
say "$($PY "$HERE/probe.py" summary "$OUT"/probe/*.csv)"

section "What the menu bar host logged on the first launch"
say "Its list of apps allowed in the menu bar, after that launch:"
say '```'
say "$(cat "$OUT"/data/1-first-launch-allowed-*.txt 2>/dev/null | head -60 || true)"
say '```'
HOST="$OUT/logs/1-first-launch-host.txt"
REFUSED='blocked|blocking|block ?list|moving |isAllowed: false|not allowed'
say "Lines about blocking, moving or not allowing an item: $(grep -ciE "$REFUSED" "$HOST" || true)"
say '```'
say "$(grep -iE "$REFUSED" "$HOST" | cut -c1-300 | head -20 || true)"
say '```'
say "Lines about taking the app and its items in:"
say '```'
say "$(grep -E '\[com\.apple\.(menubar:(statusItems|statusItemApplications|scenes)|controlcenter:appStatusItems|ControlCenter:SystemItemMenuBarPreferences)\]' "$HOST" | cut -c1-300 | head -40 || true)"
say '```'
