#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Usage: compare-look.sh <mtats.app> <out-dir> <name>
# One journey through one build, as a person would click it: the menu bar items, each panel, click away, Escape,
# Settings, Disk and Battery on, a graph, compact on and off, a restart, quit. It runs a re-signed copy with the
# identifier com.mtats.app.cmp-<name>, and so preferences of its own (a new name each time). Each step leaves
# <out-dir>/steps/<id>.json, .note or .fail and a screenshot; compare_look.py compares two such folders.
# It posts clicks and writes preferences, so it runs in CI only. Exit 0 also when steps failed: the comparison judges.
set -euo pipefail
[[ "${CI:-}" == true ]] || { echo "compare-look.sh: writes preferences and posts clicks; runs in CI only" >&2; exit 1; }
HERE=$(cd "$(dirname "$0")" && pwd)
T=$(mktemp -d); T=$(cd "$T" && pwd -P); trap 'rm -rf "$T"' EXIT
mkdir -p "$2/steps" "$2/shots"
OUT=$(cd "$2" && pwd)
ID="com.mtats.app.cmp-$3"
"$HERE/../smoke-copy.sh" "$1" "$T/mtats.app" "$ID"
APP="$T/mtats.app"
EXE="$APP/Contents/MacOS/$(/usr/libexec/PlistBuddy -c "Print :CFBundleExecutable" "$APP/Contents/Info.plist")"
PY=/usr/bin/python3
# shellcheck source=Scripts/ci/app.sh
source "$HERE/app.sh" # launch, quit_app
say() { printf '%s\n' "$*"; }

xcrun swiftc -O "$HERE/menubar.swift" -o "$T/menubar"
# Room for every item, and a click on the desktop that leaves the windows where they are.
"$T/menubar" widen || say "The display stays as it is."
defaults write com.apple.WindowManager EnableStandardClickToShowDesktop -bool false
killall WindowManager 2>/dev/null || true
sleep 5
read -r BAR_W SCREEN_H < <("$T/menubar" system | $PY -c 'import json, sys
f = json.load(sys.stdin)["screens"][0]["frame"]; print(int(f["w"]), int(f["h"]))')

ax() { "$T/menubar" items "$PID" >"$T/ax.json" 2>"$T/ax-error" || echo '{}' >"$T/ax.json"; }
shot() { screencapture -x "$OUT/shots/$1.png"; }
failed() { say "NO RESULT $1: $2"; echo "$2" >"$OUT/steps/$1.fail"; shot "$1"; }
keep() { cp "$T/ax.json" "$OUT/steps/$1.json"; shot "$1"; say "step $1"; }
click() { "$T/menubar" click "$1" "$2" "$PID" >"$T/timeline" 2>&1 || say "click refused: $(cat "$T/timeline")"; sleep 1; }
away() { click $((BAR_W / 4)) $((SCREEN_H * 3 / 4)); }
closed() { ax; $PY "$HERE/look.py" check closed "$T/ax.json" >/dev/null 2>"$T/why"; }
# ready <id> panel|settings: waits until the window is there, filled and the same twice, and keeps it.
ready() {
  local why
  ax
  for _ in $(seq 10); do
    cp "$T/ax.json" "$T/before.json"; sleep 2.5; ax
    why=$($PY "$HERE/compare_look.py" ready "$2" "$T/ax.json" "$T/before.json" 2>&1) && { keep "$1"; return 0; }
  done
  cp "$T/ax.json" "$OUT/steps/$1.ax"
  failed "$1" "$why"; return 1
}
# items_step <id>: the menu bar items by name, left to right, and the number the app lists; also in $T/items.tsv.
items_step() {
  ax
  "$T/menubar" windows >"$T/windows.json"
  $PY "$HERE/compare_look.py" items "$T/windows.json" >"$T/items.tsv"
  if [[ -s "$T/items.tsv" ]]; then
    { cut -f1 "$T/items.tsv"
      $PY -c 'import json, sys; print("the app lists %d" % len(json.load(open(sys.argv[1])).get("items", [])))' "$T/ax.json"
    } >"$OUT/steps/$1.note"
    shot "$1"; say "step $1: $(paste -sd' ' "$OUT/steps/$1.note")"
    # An item that the app has and the bar does not show is not a result, on either side.
    if [[ "$(wc -l <"$T/items.tsv" | tr -d ' ')" != "$(tail -1 "$OUT/steps/$1.note" | cut -d' ' -f4)" ]]; then
      mv "$OUT/steps/$1.note" "$OUT/steps/$1.seen"; failed "$1" "not every item is in the menu bar: $(paste -sd' ' "$OUT/steps/$1.seen")"
    fi
  else failed "$1" "no menu bar item is on screen"; fi
}
# press_item <name>: a click on the item where it is now; an item may have moved since the last look.
press_item() {
  local x y w h
  "$T/menubar" windows >"$T/windows.json"
  IFS=$'\t' read -r _ x y w h < <($PY "$HERE/compare_look.py" items "$T/windows.json" | awk -F'\t' -v n="$1" '$1 == n') ||
    { say "no item $1 to click"; return 0; }
  click "$(bc <<<"$x + $w / 2")" "$(bc <<<"$y + $h / 2")"
}
# find_click <text>: a click on the first element of the last snapshot that reads <text>.
find_click() {
  local at
  at=$($PY "$HERE/look.py" find "$T/ax.json" "$1" 2>"$T/why") || return 1
  # shellcheck disable=SC2086  # two numbers
  click $at
}
# on <id> <name>: the switch or the first segment of that name in Settings on, and the items after it.
on() {
  local state
  ax; state=$($PY "$HERE/compare_look.py" checked "$T/ax.json" "$2")
  # A Mac with no battery has no such switch: that is what it shows, and it is compared.
  if [[ "$state" == none && "$2" == Battery ]]; then echo "no Battery switch" >"$OUT/steps/$1.note"; return; fi
  [[ "$state" == 0 ]] || { failed "$1" "the $2 switch reads $state before the click"; return; }
  find_click "$2" || { failed "$1" "nothing reads $2"; return; }
  sleep 3; ax
  state=$($PY "$HERE/compare_look.py" checked "$T/ax.json" "$2")
  [[ "$state" == 1 ]] || { failed "$1" "the $2 switch reads $state after the click"; return; }
  ready "$1" settings || true
  items_step "items-$1"
}
# page <id> <name>: another page of Settings; its button comes first in the window, before a switch of the same name.
page() {
  find_click "$2" || { failed "$1" "nothing reads $2"; return; }
  ax
  [[ "$($PY "$HERE/compare_look.py" checked "$T/ax.json" "$2")" == 1 ]] || { failed "$1" "the page $2 did not open"; return; }
  ready "$1" settings || true
}
# pick <id> <entry of the layout picker>
pick() {
  "$T/menubar" choose "$PID" "$2" 2>"$T/why" || { failed "$1" "picking $2: $(cat "$T/why")"; return; }
  sleep 3
  ready "$1" settings || true
  items_step "items-$1"
}
start() {
  launch || { failed "$1" "the app did not start"; exit 0; }
  sleep 10 # first figures, and two samples for a graph
}
stop() {
  quit_app
  sleep 3
  local again
  again=$(pgrep -f "^$EXE" || true)
  if [[ -z "$again" ]]; then echo "quit, and not running again" >"$OUT/steps/$1.note"
  else failed "$1" "still or again running after the quit"; for p in $again; do kill "$p" 2>/dev/null || true; done; sleep 3; fi
}

defaults write "$ID" publicIPLookupEnabled -bool false
defaults write "$ID" SUEnableAutomaticChecks -bool false
caffeinate -dimsu -w $$ &
start items
items_step items
cp "$T/items.tsv" "$T/first.tsv"

while IFS=$'\t' read -r -u 3 item _; do
  press_item "$item"
  ready "panel-$item" panel || true
  away
  if closed; then echo "nothing open" >"$OUT/steps/away-$item.note"; else failed "away-$item" "a click away left: $(cat "$T/why")"; fi
  press_item "$item"; sleep 1; ax
  if $PY "$HERE/compare_look.py" ready panel "$T/ax.json" "$T/ax.json" 2>&1 | grep -q '^no panel'; then
    failed "escape-$item" "no panel to close with Escape"
  else
    "$T/menubar" key 53 2>/dev/null || say "Escape was refused"
    sleep 1.5
    if closed; then echo "nothing open" >"$OUT/steps/escape-$item.note"; else failed "escape-$item" "Escape left: $(cat "$T/why")"; fi
  fi
  away
done 3<"$T/first.tsv"

# Settings, by the footer of a panel, and its pages.
press_item "$(head -1 "$T/first.tsv" | cut -f1)"; sleep 1; ax
find_click "Settings…" || say "no Settings… in a panel"
if ready settings settings; then
  page settings-agents mAgents
  page settings-general General
  page settings-back "Menu Bar"
  on disk-on Disk
  on battery-on Battery
  on graph-on Graph
  pick compact-on "One item for all"
  press_item "$(head -1 "$T/items.tsv" | cut -f1)"
  ready panel-compact panel || true
  away
  pick compact-off "One item for each"
  ax; keep settings-before-restart
  items_step items-before-restart
fi
stop quit-first

start items-after-restart
items_step items-after-restart
open "$APP" || true # a second open shows Settings
ready settings-after-restart settings || true
stop quit
