#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Usage: look.sh <mtats.app> <out-dir> [<older mtats.app>]
# Starts a packaged mtats the way a user does, looks at the menu bar, clicks every item and measures the cost.
# Leaves screenshots, logs, probe CSVs and results.md in <out-dir>. It exits 1 when a step missed. With an older
# build (0.2.0) it also tries the old saved keys, the upgrade from it and the saved places (look-places.sh).
# FIRST=compact makes the machine's first launch a compact one. It writes the app's preferences and clicks, so it runs in CI only. On a
# GitHub-hosted runner, and only there, it also switches Reduce Motion off for one pass.
set -euo pipefail
[[ "${CI:-}" == true ]] || { echo "look.sh: writes mtats' preferences and posts clicks; runs in CI only" >&2; exit 1; }
HERE=$(cd "$(dirname "$0")" && pwd)
APP=$(cd "$1" && pwd)
OLD=""; if [[ -n "${3:-}" ]]; then OLD=$(cd "$3" && pwd); fi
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

# press <name> <x> <y> [<ms held> [<x0> <y0>]]: one click, about 2 s, a picture; prints what the app has open afterwards.
press() {
  "$T/menubar" click "$2" "$3" "$PID" "${@:4}" >"$OUT/data/$1-timeline.txt" 2>"$T/click-error" || {
    echo "click refused: $(cat "$T/click-error")"; return; }
  after "$1"
}
# after <name>: a second later, a picture and what is open.
after() {
  sleep 1
  screencapture -x "$OUT/shots/$1.png"
  snapshot "$1"
  $PY "$HERE/look.py" panel "$OUT/data/$1-ax.json"
}

MISSES=0
ESCAPE=nothing # what Escape left open in this build
miss() { say "MISS: $*"; MISSES=$((MISSES + 1)); }
# expect <name> <open|closed|settings> <what>: the snapshot of that name is in that state, or the run fails at its end.
expect() {
  local why widgets=()
  [[ "$2" != open ]] || widgets=("${WIDGETS[@]}")
  why=$($PY "$HERE/look.py" check "$2" "$OUT/data/$1-ax.json" ${widgets[@]+"${widgets[@]}"} 2>&1) && return
  miss "$3: ${why#MISS: }"
}
WIDGETS=(mAgents CPU Checkup GPU Memory Network)

# items_are <name> <n> <what>: n items in the app's own list, each of them drawn.
items_are() {
  look_at "$1"
  local found
  found=$($PY "$HERE/look.py" drawn "$T/$1.tsv" "$OUT/data/$1-ax.json" "$BAR_W" "$BAR_H" "$T/$1.bmp" "$T/0-not-running.bmp" | tail -1)
  say "$3: $found"
  [[ "$found" == "Drawn: $2 of $2 items drawn; the app itself lists $2" ]] || miss "$3: not $2 drawn items"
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

# FIRST=compact: the machine's first launch of mtats is in compact layout.
if [[ "${FIRST:-normal}" == compact ]]; then defaults write "$ID" compactMenuBar -bool true; ITEMS=1; else ITEMS=5; fi

section "First launch (${FIRST:-normal} layout)"
start
sockets "$PID" 60 "$OUT/data/sockets.txt" &
SOCKETS=$!
sleep 20
items_are 1-first "$ITEMS" "First launch"
wait "$SOCKETS"
host_log 1-first-launch
say "Sockets from launch on: $(grep -c "^${EXE##*/}" "$OUT/data/sockets.txt" || true) in $(grep -cE '^[0-9:]{8}$' "$OUT/data/sockets.txt" || true) looks, one a second (lsof sees $(lsof -p "$PID" 2>/dev/null | wc -l | tr -d ' ') open files of this process); its own log lines about the network: $(grep -cE " ${EXE##*/}\[[^]]*\] .*com\.apple\.(network|CFNetwork)" "$OUT/logs/1-first-launch-mtats.txt" || true)"
probe 2-normal "$PID"
quit_for_good first
verdict 1-first "first launch"

# With Reduce Motion on, a panel closes without its animation, and then a second click can end differently.
motion() { "$T/menubar" system | $PY -c 'import json, sys; print("on" if json.load(sys.stdin)["reduceMotion"] else "off")'; }
DESKTOP="$((BAR_W / 4)) $((SCREEN_H * 3 / 4))"
centre() { bc <<<"$1 + $2 / 2"; }
# desktop <name>: a click away from everything.
desktop() {
  # shellcheck disable=SC2086  # two numbers
  press "$1" $DESKTOP >/dev/null
}
# twice <name> <what> <x> <y> [<ms held for the second>]: a click opens the panel, a second click closes it.
twice() {
  local first second
  first=$(press "$1-first" "$3" "$4"); second=$(press "$1-second" "$3" "$4" "${5:-80}")
  say "| $2 | $first | $($PY "$HERE/look.py" answer "$OUT/data/$1-second-timeline.txt"): $second |"
  expect "$1-first" open "$2, first click"
  expect "$1-second" closed "$2, second click"
  [[ "$second" == nothing ]] || desktop "$1-cleared"
}

# The clicks in the normal layout, on the four items of the app started last.
normal_clicks() { # name
  local n=0 label x y w h one="" two=""
  say "Reduce Motion: $(motion)"
  say ""
  say "| Item | Open after the first click | A second click |"
  say "|---|---|---|"
  while IFS=$'\t' read -r -u 3 label x y w h _; do
    n=$((n + 1)); place="$(centre "$x" "$w") $(centre "$y" "$h")"
    [[ -z "$one" ]] && one="$place"; [[ $n != 2 ]] || two="$place"
    # shellcheck disable=SC2086
    twice "$1-$n" "$label" $place
  done 3<"$T/$1.tsv"
  [[ -n "$one" ]] || { miss "no item to click"; return; }
  # shellcheck disable=SC2086
  twice "$1-long" "the first one, the second click held 1 s" $one 1000
  # shellcheck disable=SC2086
  press "$1-other-first" $one >/dev/null; expect "$1-other-first" open "first item"
  # shellcheck disable=SC2086
  press "$1-other" ${two:-$one} >/dev/null; expect "$1-other" open "a click on another item moves the panel"
  # shellcheck disable=SC2086
  press "$1-away-first" $one >/dev/null; expect "$1-away-first" open "first item"
  desktop "$1-away"; expect "$1-away" closed "a click on the desktop"
  if [[ "$(motion)" == off ]]; then
    # shellcheck disable=SC2086
    press "$1-fade-first" $one >/dev/null
    # The click before it goes to the empty menu bar, left of the leftmost item: after a click on the desktop
    # macOS 27 delivers no press to the menu bar for about half a second.
    # shellcheck disable=SC2086
    say "A press 0.3 s after a click on the empty menu bar, while the panel fades: $(press "$1-fade" $one 80 "$(bc <<<"${one% *} - 150")" "${one#* }")"
    expect "$1-fade" open "the press while the panel fades"
    desktop "$1-fade-cleared"
  fi
  # shellcheck disable=SC2086
  press "$1-escape-first" $one >/dev/null
  "$T/menubar" key 53 2>/dev/null || say "Escape was refused."
  ESCAPE=$(after "$1-escape")
  say "Escape with a panel open leaves: $ESCAPE (beside 0.2.0, if it was looked at, below)"
  desktop "$1-escape-cleared"
  # The keyboard step: what VoiceOver does, not what Return does.
  "$T/menubar" press "$PID" 0 2>"$T/press-error" || say "AXPress was refused: $(cat "$T/press-error")"
  say "AXPress on the first item opened: $(after "$1-axpress"). Return not proven."
  expect "$1-axpress" open "AXPress"
  desktop "$1-axpress-cleared"
  # shellcheck disable=SC2086
  press "$1-settings-first" $one >/dev/null
  if at=$($PY "$HERE/look.py" find "$OUT/data/$1-settings-first-ax.json" "Settings…"); then
    # shellcheck disable=SC2086
    say "Settings… in the footer opened: $(press "$1-settings" $at)"
    expect "$1-settings" settings "Settings… in the footer"
  else miss "no Settings… in the panel"; fi
}

# Reopening the app shows Settings, and its help button opens System Settings at the pane "Menu Bar".
reopen() { # name
  local at
  open "$APP" || true
  say "Opened again, the app shows: $(after "$1-reopen")"
  expect "$1-reopen" settings "opening the app again"
  # macOS 15 has no pane "Menu Bar": the button must be absent there (SettingsView.swift), and present from 26.
  if (($(sw_vers -productVersion | cut -d. -f1) < 26)); then
    if $PY "$HERE/look.py" find "$OUT/data/$1-reopen-ax.json" "Open Menu Bar Settings…" >/dev/null 2>&1; then miss "a help button on macOS 15"; fi
    return
  fi
  if ! at=$($PY "$HERE/look.py" find "$OUT/data/$1-reopen-ax.json" "Open Menu Bar Settings…"); then miss "no help button"; return; fi
  # shellcheck disable=SC2086
  press "$1-help" $at >/dev/null
  sleep 5
  "$T/menubar" windows >"$OUT/data/$1-help-windows.json"; shot "$1-help-pane"
  $PY "$HERE/look.py" window "$OUT/data/$1-help-windows.json" "System Settings" "Menu Bar" || miss "the help button did not open the pane Menu Bar"
  for pid in $(pgrep -x "System Settings" || true); do kill "$pid" 2>/dev/null || true; done
}

# compact_click <name> <label> <x>: one click, its place written with x and w, the item's left end and width.
# They are the app's own on both images (the item's window on 26 is 7 points wider a side) and are read right
# before the click, because the item moves with its figures.
echo '[]' >"$T/no-windows.json"
compact_click() {
  local x y w h at
  "$T/menubar" items "$PID" >"$T/now.json" || echo '{}' >"$T/now.json"
  IFS=$'\t' read -r _ x y w h _ < <($PY "$HERE/look.py" items "$T/no-windows.json" "$T/now.json" "$PID") || {
    miss "no click $2: the app's own frame was not read"; return; }
  at=$(bc <<<"x = $x; w = $w; $3")
  say "One click $2, at x $at (the item: x $x, $w wide), opened: $(press "$1" "$at" "$(centre "$y" "$h")")"
}
compact_clicks() { # name
  local side inset where
  # At the left stands mAgents, which without agents is only its icon (some 16 points): 8 points in is on it.
  for side in "left 8 x+8" "right 16 x+w-16"; do
    read -r side inset where <<<"$side"
    compact_click "$1-$side" "$inset points from the $side end" "$where"
    expect "$1-$side" open "compact, $side end"
    compact_click "$1-$side-second" "there again" "$where"
    expect "$1-$side-second" closed "compact, second click at the $side end"
    desktop "$1-$side-cleared"
  done
}

# One pass through both layouts with the setting of Reduce Motion as it is now.
clicks() { # name
  defaults write "$ID" compactMenuBar -bool false
  start; sleep 20
  items_are "$1-normal" 5 "Normal layout"
  normal_clicks "$1-normal"
  quit_app
  start; sleep 20
  reopen "$1-normal"
  quit_for_good "$1-normal"
  defaults write "$ID" compactMenuBar -bool true
  start; sleep 20
  items_are "$1-compact" 1 "Compact layout"
  say ""
  compact_clicks "$1-compact"
  quit_for_good "$1-compact"
}

section "Clicks"
clicks 2
probe 4-not-running-again
defaults write "$ID" compactMenuBar -bool true
start; sleep 20; host_log 3-compact; probe 3-compact "$PID"; quit_for_good compact-cost

section "Clicks again, with the usual animations"
# GitHub's images are built with Reduce Motion on; most people have it off. One try to switch it off, for this pass only.
# It is a setting of the machine, so it is written on a runner that is thrown away afterwards and nowhere else.
if [[ "${RUNNER_ENVIRONMENT:-}" != github-hosted ]]; then
  say "Not repeated: not a GitHub-hosted runner, so Reduce Motion is left as it is."
elif [[ "$(motion)" == off ]]; then
  say "Not repeated: Reduce Motion is off here, so the first pass shows it already."
else
  say "Changed on this runner, for this pass only: defaults write com.apple.universalaccess reduceMotion -bool false"
  say ""
  defaults write com.apple.universalaccess reduceMotion -bool false || say "The system refused it."
  if [[ "$(motion)" == off ]]; then
    clicks 5
  else
    say "Reduce Motion is still on, so this look only shows what a person who has it on sees. The press while the panel fades and the holds with animations are for the build machine."
  fi
  defaults write com.apple.universalaccess reduceMotion -bool true || true
  say ""
  say "Written back to true. Reduce Motion: $(motion)"
fi

if [[ -n "$OLD" ]]; then
  # shellcheck source=Scripts/ci/look-places.sh
  source "$HERE/look-places.sh"
fi

section "Quits"
# Ten more quits, every other one with the Settings window open (a second open of a running app shows it).
defaults write "$ID" compactMenuBar -bool false
for n in $(seq 10); do
  start; sleep 6
  if (( n % 2 == 0 )); then open "$APP" || true; sleep 3; fi
  quit_for_good "round-$n"
done
say "Of these 10 quits and those before them, mtats ran again by itself after $RELAUNCHED of them."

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

section "Result"
say "Misses: $MISSES"
((MISSES == 0))
