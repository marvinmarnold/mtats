# SPDX-License-Identifier: MIT
# shellcheck shell=bash
# Sourced by look.sh when it has an older build (0.2.0): the old saved keys (step 7 of "The look" in
# docs/plans/phase-3-status-items.md), the upgrade from it (8) and the places a person gave (9). Uses look.sh's
# functions and variables. It replaces the app at one path, as an update does, and writes its preferences.
# look.sh sets what is used and not set here, and reads EXE.
# shellcheck disable=SC2154,SC2153,SC2086

NEW="$APP"
REAL=$(cd "$T" && pwd -P) # a process shows its path without the link in /var
MARK=com.mtats.look-markers
# install <app> [<bundle name>]: that build stands at the one install path, as after an update. macOS 27 keeps the
# places of items by bundle name in a store of its own, which wins over the written keys, and the steps before have
# filled it: with a name the machine has not seen (bundle and executable, signed again ad hoc) it holds nothing.
install() {
  INSTALL="$REAL/install${2:+-$2}/mtats.app"
  mkdir -p "${INSTALL%/*}"
  [[ ! -e "$INSTALL" ]] || mv "$INSTALL" "$T/replaced.$RANDOM$RANDOM"
  ditto "$1" "$INSTALL"
  APP="$INSTALL"
  if [[ -n "${2:-}" ]]; then
    (cd "$APP/Contents/MacOS/" && mv "$(plist CFBundleExecutable)" "$2")
    plutil -replace CFBundleExecutable -string "$2" "$APP/Contents/Info.plist"
    plutil -replace CFBundleName -string "$2" "$APP/Contents/Info.plist"
    codesign --force --deep --sign - "$APP" 2>>"$OUT/logs/codesign.txt" || miss "signing the copy named $2"
  fi
  EXE="$APP/Contents/MacOS/$(plist CFBundleExecutable)"
}
fresh() { # no stored settings but the two that keep the app quiet
  defaults delete "$ID" 2>/dev/null || true
  defaults write "$ID" publicIPLookupEnabled -bool false
  defaults write "$ID" SUEnableAutomaticChecks -bool false
}
run() { start; sleep 8; }
# order <name>: the items left to right, by the window names macOS 26 gives them; "unnamed" where there are none.
order() {
  look_at "$1"
  if grep -q '^mtats\.' "$T/$1.tsv"; then cut -f1 "$T/$1.tsv" | paste -sd' ' -; else echo unnamed; fi
}
# same <name> <wanted> <what>: the order is the wanted one. Unnamed items give pictures for a person instead.
same() {
  local now; now=$(order "$1")
  say "$3: $now"
  if [[ "$now" == unnamed ]]; then say "  (no window names on this image: read the order from shots/$1-bar.png)"
  elif [[ "$now" != "$2" ]]; then miss "$3: order $now, wanted $2"; fi
}
settings_open() { open "$APP" || true; after "$1" >/dev/null; expect "$1" settings "$1: Settings"; }
# tick <name> <label>: a click on the control of that name in the open Settings window.
tick() {
  local at
  at=$($PY "$HERE/look.py" find "$OUT/data/$1-ax.json" "$2") || { miss "nothing reads $2"; return; }
  press "$1-ticked" $at >/dev/null
}
choose() { "$T/menubar" choose "$PID" "$1" 2>"$T/choose-error" || miss "picking $1: $(cat "$T/choose-error")"; sleep 1; }

section "The old saved keys"
old_keys() { # name, what, build, items
  local n
  fresh
  defaults write "$ID" statusItemNamesMigrated -bool true
  for n in 0 1 2 3 4 5; do
    defaults write "$ID" "NSStatusItem Visible Item-$n" -bool false
    defaults write "$ID" "NSStatusItem VisibleCC Item-$n" -bool false
  done
  install "$3"
  run
  items_are "$1" "$4" "$2"
  quit_app
}
old_keys 7-old-keys-old "With Item-N stored as hidden, the older build" "$OLD" 5
old_keys 7-old-keys-new "With Item-N stored as hidden, this build" "$NEW" 5

section "Upgrade, one widget off and compact on"
fresh
defaults write "$ID" widget.gpu.enabled -bool false
defaults write "$ID" compactMenuBar -bool true
install "$OLD"
run; shot 8a-old; quit_app
install "$NEW"
run; items_are 8a-new 1 "After the update"
settings_open 8a-settings
choose "One item for each"; items_are 8a-each 4 "One item for each"
settings_open 8a-again; tick 8a-again GPU; items_are 8a-all 5 "The GPU widget on again"
quit_app

section "Upgrade, a dragged order and compact switched on and off"
# Two items of another app stand on both sides of mtats'. A larger place is farther to the left.
mkdir -p "$T/Markers.app/Contents/MacOS"
cat >"$T/markers.swift" <<'S'
import AppKit
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let items = ["left", "right"].map { name -> NSStatusItem in
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    item.autosaveName = name
    item.isVisible = true
    item.button?.title = name == "left" ? "L" : "R"
    return item
}
app.run()
S
# The helper is not mtats.
xcrun swiftc -O "$T/markers.swift" -o "$T/Markers.app/Contents/MacOS/markers"
cat >"$T/Markers.app/Contents/Info.plist" <<S
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>$MARK</string>
<key>CFBundleExecutable</key><string>markers</string><key>LSUIElement</key><true/></dict></plist>
S
# macOS rewrites a marker's place when its neighbours go, so they are placed anew each time.
markers_stop() { [[ -z "${MARKERS:-}" ]] || kill "$MARKERS" 2>/dev/null || true; MARKERS=""; sleep 2; }
markers_start() {
  markers_stop
  defaults write $MARK "NSStatusItem Preferred Position left" -float 600
  defaults write $MARK "NSStatusItem Preferred Position right" -float 200
  open "$T/Markers.app"; sleep 5
  MARKERS=$(pgrep -f "^$REAL/Markers.app" | head -1 || true)
  [[ -n "$MARKERS" ]] || miss "the marker app did not start"
}
MARKERS=""
markers_start
# x <pid>: the left ends of that app's items, one a line.
x_of() {
  "$T/menubar" items "$1" >"$T/x.json" 2>/dev/null || echo '{}' >"$T/x.json"
  $PY -c 'import json, sys
for i in json.load(open(sys.argv[1])).get("items", []): print(int(i["frame"]["x"]))' "$T/x.json" | sort -n
}
# between <name> <what>: mtats' one item stands between the markers, right of the left one.
between() {
  local left right here
  { read -r left; read -r right; } < <(x_of "$MARKERS"; echo)
  here=$(x_of "$PID" | head -1)
  shot "$1"
  { defaults read $MARK; defaults read "$ID" | grep 'NSStatusItem'; } >"$OUT/data/$1-places.txt" 2>&1 || true
  say "$2: left marker x $left, mtats x $here, right marker x $right"
  if ! { [[ -n "$left" && -n "$right" && -n "$here" ]] && ((left < here && here < right)); }; then miss "$2: mtats is not between the markers"; fi
}
places() { # the older build's places: each widget and the gear between the markers
  local i=0 name
  for name in widget.cpu widget.gpu widget.ram widget.network settings; do
    defaults write "$ID" "NSStatusItem Preferred Position mtats.$name" -float $((300 + 30 * i)); i=$((i + 1))
  done
}
fresh
places
install "$OLD" mtats8b
run
settings_open 8b-old; tick 8b-old "Compact menu bar"; settings_open 8b-old2; tick 8b-old2 "Compact menu bar"
shot 8b-old-after; quit_app
places # macOS forgets the places of items that 0.2.0 hid: the dragged order is what stands at the update
markers_start
install "$NEW" mtats8b
run; items_are 8b-new 5 "After the update"
settings_open 8b-settings
choose "One item for all"; items_are 8b-all 1 "One item for all"; between 8b-compact "One item for all"
quit_app; run; items_are 8b-restart 1 "After a quit and a start"; between 8b-restarted "After a quit and a start"
quit_app
markers_stop

section "Places, in the running app"
# Started with no -compactMenuBar argument, which would override what the picker writes.
ordered() { # name, "written" or "none"
  fresh
  if [[ "$2" == written ]]; then
    local i=0 name
    for name in network cpu gpu ram; do # left to right
      defaults write "$ID" "NSStatusItem Preferred Position mtats.widget.$name" -float $((440 - 40 * i)); i=$((i + 1))
    done
  fi
  install "$NEW" "mtats$1"
  run
  local first
  first=$(order "$1-first")
  say "Start, order $2: $first"
  if [[ "$2" == written && "$first" != unnamed ]]; then
    [[ "$first" == "mtats.widget.agents mtats.widget.network mtats.widget.cpu mtats.widget.gpu mtats.widget.ram" ]] || miss "the written order was not taken"
  fi
  settings_open "$1-settings"
  choose "One item for all"; items_are "$1-all" 1 "One item for all"
  choose "One item for each"; same "$1-each" "$first" "Back to one item for each"
  quit_app; run; same "$1-restart" "$first" "After a quit and a start"
  settings_open "$1-settings2"; choose "One item for all"; quit_app; run
  settings_open "$1-settings3"; choose "One item for each"; same "$1-over" "$first" "All, quit, start, each"
  settings_open "$1-settings4"; tick "$1-settings4" GPU; settings_open "$1-settings5"; tick "$1-settings5" GPU
  same "$1-widget" "$first" "A widget off and on again"
  quit_app
}
ordered 9-written written
ordered 9-none none

section "The older build and Escape"
fresh; install "$OLD"; run
items_are 9-old-escape 5 "The older build"
IFS=$'\t' read -r _ x y w h _ < <(tail -1 "$T/9-old-escape.tsv") # the rightmost: a widget, not the gear
opened=$(press 9-escape-old-first "$(centre "$x" "$w")" "$(centre "$y" "$h")")
say "A click on its rightmost item opened: $opened"
"$T/menubar" key 53 2>/dev/null || true
left=$(after 9-escape-old)
say "Escape leaves, in the older build: $left"
# A miss only if the older build closes and this one does not.
[[ $opened == nothing || $opened == "click refused"* || $left != nothing || $ESCAPE == nothing ]] ||
  miss "Escape closes the older build's panel and not this one's"
quit_app
APP="$NEW"
# shellcheck disable=SC2034  # look.sh, which sources this file, reads EXE
EXE="$APP/Contents/MacOS/$(plist CFBundleExecutable)"
