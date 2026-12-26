#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Usage: look.sh <mtats.app> <out-dir>
# Starts a packaged mtats the way a user does, looks at the menu bar, clicks every item and measures the cost.
# Leaves screenshots, logs, probe CSVs and results.md in <out-dir>. It is evidence, not a gate: it exits 0 when
# the look was completed, whatever it saw. It writes the app's preferences and clicks, so it runs in CI only. On a
# GitHub-hosted runner, and only there, it also switches Reduce Motion off for one pass.
set -euo pipefail
[[ "${CI:-}" == true ]] || { echo "look.sh: writes mtats' preferences and posts clicks; runs in CI only" >&2; exit 1; }
HERE=$(cd "$(dirname "$0")" && pwd)
APP=$(cd "$1" && pwd)
plist() { /usr/libexec/PlistBuddy -c "Print :$1" "$APP/Contents/Info.plist"; }
ID=$(plist CFBundleIdentifier)
EXE="$APP/Contents/MacOS/$(plist CFBundleExecutable)"
# A running copy means that this is somebody's Mac, and the preferences are theirs.
[[ -z "$(lsappinfo find "bundleid=$ID")" ]] || { echo "look.sh: $ID is already running here; not touching its preferences" >&2; exit 1; }
mkdir -p "$2/shots" "$2/data" "$2/logs" "$2/probe"
OUT=$(cd "$2" && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
WINDOW=60 # seconds in each probe window
PY=/usr/bin/python3
# shellcheck source=Scripts/ci/app.sh
source "$HERE/app.sh" # launch, quit_app, probe, sockets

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

# Quits the app and says whether it runs again by itself: 3 s in quit_app, then 5 more. If it does, who started it is
# kept (and the first two times the system's log), and the new process is quit too, so that the next pass starts its own.
RELAUNCHED=0
quit_for_good() {
  local since again
  since=$(date '+%Y-%m-%d %H:%M:%S')
  quit_app
  for _ in 1 2 3 4 5; do again=$(pgrep -f "^$EXE" || true); [[ -n "$again" ]] && break; sleep 1; done
  [[ -n "$again" ]] || return 0
  RELAUNCHED=$((RELAUNCHED + 1))
  say "NOT A PASS: after the quit of process $PID ($1), mtats runs as: $(ps -o pid=,ppid=,lstart= -p "${again//$'\n'/,}" | tr -s ' ' | tr '\n' ';' || true)"
  ((RELAUNCHED > 2)) || limited 30 log show --start "$since" --info --debug --style compact --predicate 'eventMessage CONTAINS[c] "com.mtats.app" OR eventMessage CONTAINS "mtats.app" OR process == "mtats"' >"$OUT/logs/relaunch-$1.txt" 2>&1 || true
  for again in $again; do "$T/menubar" quit "$again" 2>/dev/null || kill "$again" 2>/dev/null || true; done
  sleep 5
}

start() { launch || { say "The app did not start."; shot no-start; host_log no-start; exit 1; }; }

# Where the items are, and a picture. The verdict waits until the app has quit and the bar is empty again.
look_at() {
  snapshot "$1"; shot "$1"
  $PY "$HERE/look.py" items "$OUT/data/$1-windows.json" "$OUT/data/$1-ax.json" "$PID" >"$T/$1.tsv"
}
verdict() {
  shot "$1-after-quit"
  section "Drawn or not, $2"
  say "$($PY "$HERE/look.py" drawn "$T/$1.tsv" "$OUT/data/$1-ax.json" "$BAR_W" "$BAR_H" "$T/$1.bmp" "$T/0-not-running.bmp" "$T/$1-after-quit.bmp")"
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
start
sockets "$PID" 60 "$OUT/data/sockets.txt" &
SOCKETS=$!
sleep 20
look_at 1-normal
wait "$SOCKETS"
host_log 1-first-launch
say "Sockets from launch on: $(grep -c "^${EXE##*/}" "$OUT/data/sockets.txt" || true) in $(grep -cE '^[0-9:]{8}$' "$OUT/data/sockets.txt" || true) looks, one a second (lsof sees $(lsof -p "$PID" 2>/dev/null | wc -l | tr -d ' ') open files of this process); its own log lines about the network: $(grep -cE " ${EXE##*/}\[[^]]*\] .*com\.apple\.(network|CFNetwork)" "$OUT/logs/1-first-launch-mtats.txt" || true)"
probe 2-normal "$PID"

section "Clicks, normal layout"
# With Reduce Motion on, a panel closes without its animation, and then a second click can end differently.
motion() { "$T/menubar" system | $PY -c 'import json, sys; print("on" if json.load(sys.stdin)["reduceMotion"] else "off")'; }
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
# click_items <name> <items>: each item of $T/<items>.tsv twice. The gear opens a window that stays, so it is left
# to the caller: GEAR is its place, LAST that of the last item clicked.
click_items() {
  local n=0 label x y w h place
  GEAR=""; LAST=""
  say "Reduce Motion: $(motion)"
  say ""
  say "| Item | Open after the first click | A second click |"
  say "|---|---|---|"
  while IFS=$'\t' read -r -u 3 label x y w h _; do
    n=$((n + 1)); place="$(centre "$x" "$w") $(centre "$y" "$h")"
    if [[ $(bc <<<"$x < 0 || $x + $w > $BAR_W || $y < 0 || $y + $h > $SCREEN_H") == 1 ]]; then
      say "| $label | not clicked: outside the screen | |"; continue; fi
    case "$label" in *settings | ⚙) GEAR="$place"; continue ;; esac
    LAST="$place"
    # shellcheck disable=SC2086
    click_twice "$1-$n" "$label" $place
  done 3<"$T/$2.tsv"
}
click_items 2-click 1-normal
# shellcheck disable=SC2086
if [[ -n "$LAST" ]]; then click_twice 2-outside "the last one again, then a click on the desktop" $LAST $DESKTOP; fi
# shellcheck disable=SC2086
if [[ -n "$GEAR" ]]; then click_twice 2-gear "the gear" $GEAR; fi
quit_for_good normal
verdict 1-normal "normal layout"

section "Clicks, compact layout"
# compact_click <name> <label> <x>: one click, its place written with x and w, the item's left end and width.
# They are the app's own on both images (the item's window on 26 is 7 points wider a side) and are read right
# before the click, because the item moves with its figures.
echo '[]' >"$T/no-windows.json"
compact_click() {
  local x y w h at
  "$T/menubar" items "$PID" >"$T/now.json" || echo '{}' >"$T/now.json"
  IFS=$'\t' read -r _ x y w h _ < <($PY "$HERE/look.py" items "$T/no-windows.json" "$T/now.json" "$PID") || {
    say "No click $2: the app's own frame was not read."; return; }
  at=$(bc <<<"x = $x; w = $w; $3")
  say "One click $2, at x $at (the item: x $x, $w wide), opened: $(press "$1" "$at" "$(centre "$y" "$h")")"
  say ""
}
defaults write "$ID" compactMenuBar -bool true
start
sleep 20
look_at 3-compact
host_log 3-compact
probe 3-compact "$PID"
compact_click 3-compact-left "near the left end (the CPU indicator)" "x + 16"
# shellcheck disable=SC2086
press 3-compact-cleared $DESKTOP >/dev/null
compact_click 3-compact-right "near the right end (the middle of the gear)" "x + w - 7"
quit_for_good compact
verdict 3-compact "compact layout"
probe 4-not-running-again

section "Quits"
# Ten more quits, every other one with the Settings window open (a second open of a running app shows it).
defaults write "$ID" compactMenuBar -bool false
for n in $(seq 10); do
  start; sleep 6
  if (( n % 2 == 0 )); then open "$APP" || true; sleep 3; fi
  quit_for_good "round-$n"
done
say "Of these 10 quits and the two before them, mtats ran again by itself after $RELAUNCHED of them."

section "Clicks again, with the usual animations"
# GitHub's images are built with Reduce Motion on; most people have it off. One try to switch it off, for this pass only.
# It is a setting of the machine, so it is written on a runner that is thrown away afterwards and nowhere else.
if [[ "${RUNNER_ENVIRONMENT:-}" != github-hosted ]]; then
  say "Not repeated: not a GitHub-hosted runner, so Reduce Motion is left as it is."
elif [[ "$(motion)" == off ]]; then
  say "Not repeated: Reduce Motion is off here, so the first table shows it already."
else
  say "Changed on this runner, for this pass only: defaults write com.apple.universalaccess reduceMotion -bool false"
  say ""
  defaults write com.apple.universalaccess reduceMotion -bool false || say "The system refused it."
  if [[ "$(motion)" == off ]]; then
    defaults write "$ID" compactMenuBar -bool false
    start # a new process, so that the app starts with the setting as it is now
    sleep 20
    look_at 5-animated
    click_items 5-click 5-animated
    quit_app
  else
    say "Reduce Motion is still on, so this look only shows what a person who has it on sees."
  fi
  defaults write com.apple.universalaccess reduceMotion -bool true || true
  say ""
  say "Written back to true. Reduce Motion: $(motion)"
fi

section "Cost"
say "$($PY "$HERE/probe.py" compare "$OUT/probe/1-not-running.csv" "$OUT/probe/4-not-running-again.csv" "$OUT/probe/2-normal.csv" "$OUT/probe/3-compact.csv")"
say ""
say "$($PY "$HERE/probe.py" summary "$OUT"/probe/*.csv)"

section "What the menu bar host logged"
say "Its list of apps allowed in the menu bar, after the first launch:"
say '```'
say "$(cat "$OUT"/data/1-first-launch-allowed-*.txt 2>/dev/null | head -60 || true)"
say '```'
REFUSED='blocked|blocking|block ?list|(^|[^a-z])moving |isAllowed: false|not allowed' # not "Removing"
for LAUNCH in 1-first-launch 3-compact; do
  HOST="$OUT/logs/$LAUNCH-host.txt"
  say "Lines about blocking, moving or not allowing an item, $LAUNCH: $(grep -ciE "$REFUSED" "$HOST" || true)"
  say '```'
  say "$(grep -iE "$REFUSED" "$HOST" | cut -c1-300 | head -20 || true)"
  say '```'
done
say "Lines about taking the app and its items in, first launch:"
say '```'
say "$(grep -E '\[com\.apple\.(menubar:(statusItems|statusItemApplications|scenes)|controlcenter:appStatusItems|ControlCenter:SystemItemMenuBarPreferences)\]' "$OUT/logs/1-first-launch-host.txt" | cut -c1-300 | head -40 || true)"
say '```'
