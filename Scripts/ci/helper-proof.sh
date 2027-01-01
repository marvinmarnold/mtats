#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# SPIKE, never merged. Usage: helper-proof.sh <mtats.app> <out-dir>
# One control round with today's popover (-spike 0), then three with the panel drawn by the helper (-spike 4). TextEdit is
# in front; clicks and keys are posted as real events. Writes results.md, screenshots and one log a round into <out-dir>.
# It exits 1 only when it could not run. It writes preferences and posts clicks, so it runs in CI only.
set -uo pipefail
[[ "${CI:-}" == true ]] || { echo "helper-proof.sh: writes mtats' preferences and posts clicks; runs in CI only" >&2; exit 1; }
HERE=$(cd "$(dirname "$0")" && pwd)
APP=$(cd "$1" && pwd) || exit 1
plist() { /usr/libexec/PlistBuddy -c "Print :$1" "$APP/Contents/Info.plist"; }
ID=$(plist CFBundleIdentifier)
EXE="$APP/Contents/MacOS/$(plist CFBundleExecutable)"
[[ -z "$(lsappinfo find "bundleid=$ID")" ]] || { echo "helper-proof.sh: $ID is already running here; not touching its preferences" >&2; exit 1; }
mkdir -p "$2/shots" "$2/data" || exit 1
OUT=$(cd "$2" && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
PY=/usr/bin/python3
RESULTS="$OUT/results.md"
: >"$RESULTS"
say() { printf '%s\n' "$*" | tee -a "$RESULTS"; }
# shellcheck source=Scripts/ci/app.sh
source "$HERE/app.sh" # launch, quit_app

xcrun swiftc -O "$HERE/menubar.swift" -o "$T/menubar" || exit 1
"$T/menubar" widen || true
sleep 3
"$T/menubar" system >"$OUT/data/system.json" || exit 1
read -r SCREEN_W SCREEN_H < <($PY -c 'import json, sys
s = json.load(open(sys.argv[1]))["screens"][0]["frame"]; print("%d %d" % (s["w"], s["h"]))' "$OUT/data/system.json")

cat >"$T/q.py" <<'EOF'
import json, sys

def windows(path):
    try:
        return json.load(open(path))
    except Exception:
        return []

def visible(w):
    return w["onScreen"] and w["frame"]["h"] > 60

def plain(w):  # ordinary, modal and floating windows; not the Dock, the menu bar or a panel at pop-up level
    return visible(w) and 0 <= w["layer"] < 20

def texts(node):
    out = [str(node[k]) for k in ("title", "value", "description") if node.get(k)]
    for child in node.get("children", []):
        out += texts(child)
    return out

def walk(node):
    yield node
    for child in node.get("children", []):
        yield from walk(child)

cmd, path = sys.argv[1], sys.argv[2]
if cmd == "panel":  # a window of the pid on screen, over 60 high, at menu bar level or above (an alert, layer 8, is none)
    sys.exit(0 if any(w["pid"] == int(sys.argv[3]) and visible(w) and w["layer"] >= 20 for w in windows(path)) else 1)
if cmd == "front":  # the first plain window is the pid's
    first = next((w for w in windows(path) if plain(w)), None)
    sys.exit(0 if first and first["pid"] == int(sys.argv[3]) else 1)
if cmd in ("has", "frame"):
    mine = [w for w in windows(path) if w["pid"] == int(sys.argv[3]) and plain(w)]
    if mine and cmd == "frame":
        f = mine[0]["frame"]
        print("%d %d %d %d" % (f["x"], f["y"], f["w"], f["h"]))
    sys.exit(0 if mine else 1)
if cmd == "find":  # the middle of the smallest element below 80 high whose own text holds the words
    want = sys.argv[3]
    try:
        ax = json.load(open(path))
    except Exception:
        sys.exit(1)
    found = [n["frame"] for p in ax.get("panels", []) for n in walk(p.get("content", {}))
             if "frame" in n and n["frame"]["h"] < 80 and any(want in t for t in [str(n.get(k, "")) for k in ("title", "value", "description")])]
    if not found:
        sys.exit(1)
    f = min(found, key=lambda f: f["w"] * f["h"])
    print("%d %d" % (f["x"] + f["w"] / 2, f["y"] + f["h"] / 2))
EOF

defaults write com.apple.TextEdit NSQuitAlwaysKeepsWindows -bool false || true
defaults write com.apple.TextEdit NSShowAppCentricOpenPanelInsteadOfUntitledFile -bool false || true
defaults write com.apple.TextEdit RichText -int 0 || true
printf 'proof line\n' >"$T/proof.txt"
# So that no welcome opens by itself; test f3 takes it away.
defaults write "$ID" welcomed -bool true || exit 1

ROUND=control; SPIKE=0; LOG=""; PID=""; TPID=""; NOTE=""; MARK=0
shot() { screencapture -x "$OUT/shots/$ROUND-$1.png" || true; }
wins() { "$T/menubar" onscreen >"$T/w.json" 2>/dev/null || echo '[]' >"$T/w.json"; }
front() { "$T/menubar" front 2>/dev/null || echo "0 -"; }
front_id() { local f; f=$(front); echo "${f#* }"; }
# The process that draws the panel: the app, or its helper.
draw() {
  if [[ "$SPIKE" == 0 ]]; then echo "$PID"; else pgrep -P "$PID" -f Helpers/Panel.app | head -1; fi
}
prefix() { if [[ "$SPIKE" == 0 ]]; then echo app; else echo helper; fi; }

start() {
  local extra=()
  [[ "${ACTIVATE:-0}" != 0 ]] && extra=(-spikeActivate "$ACTIVATE")
  launch -spike "$SPIKE" -spikeLinks YES -spikeLog "$LOG" -compactMenuBar '<true/>' -publicIPLookupEnabled '<false/>' ${extra[@]+"${extra[@]}"} || return 1
  sleep 10
}
stop() {
  if [[ -n "$PID" ]]; then quit_app; kill -9 "$PID" 2>/dev/null || true; fi
  pkill -f "$APP/Contents/Helpers/Panel.app" 2>/dev/null || true
  PID=""
}
restart() { stop; start || { say "note $ROUND the app did not start"; return 1; }; }
# A window left by an earlier test would take the place of TextEdit: start again.
clean() {
  wins
  local d; d=$(draw || true)
  if [[ -z "$PID" ]] || ! kill -0 "$PID" 2>/dev/null || "$PY" "$T/q.py" has "$T/w.json" "$PID" || { [[ -n "$d" ]] && "$PY" "$T/q.py" has "$T/w.json" "$d"; }; then restart; fi
}

# TextEdit in front with proof.txt.
textedit() {
  local i
  for i in 1 2 3; do
    open -a TextEdit "$T/proof.txt" || true
    sleep 2
    TPID=$(pgrep -x TextEdit | head -1 || true)
    [[ -n "$TPID" && "$(front_id)" == com.apple.TextEdit ]] && return 0
  done
  return 1
}
# The text with an x behind it, so that the shell does not cut the last newline off.
content() { "$T/menubar" text "$TPID" 2>/dev/null && echo x; }

# Reads the item's place into IX, IY (16 points from its left end).
item() {
  "$T/menubar" items "$PID" >"$T/now.json" 2>/dev/null || echo '{}' >"$T/now.json"
  echo '[]' >"$T/none.json"
  local x y w h _
  IFS=$'\t' read -r _ x y w h _ < <($PY "$HERE/look.py" items "$T/none.json" "$T/now.json" "$PID" | head -1) || return 1
  IX=$(bc <<<"$x + 16"); IY=$(bc <<<"$y + $h / 2")
}
click() { "$T/menubar" click "$1" "$2" "$PID" >>"$OUT/data/$ROUND-clicks.txt" 2>&1; }
key() { "$T/menubar" key "$1" 2>>"$OUT/data/$ROUND-clicks.txt"; sleep 0.7; }
shown() { local d; d=$(draw || true); [[ -n "$d" ]] || return 1; wins; "$PY" "$T/q.py" panel "$T/w.json" "$d"; }
open_panel() {
  item || { NOTE="the item's place was not read"; return 2; }
  click "$IX" "$IY"
  sleep 0.5
  shown || { NOTE="no panel after a click on the item"; return 1; }
}
# at <words>: the middle of the panel's element with these words, into RX RY.
at() {
  local d; d=$(draw || true)
  [[ -n "$d" ]] || return 1
  "$T/menubar" items "$d" >"$T/panel.json" 2>/dev/null || return 1
  cp "$T/panel.json" "$OUT/data/$ROUND-panel-ax.json"
  RX=""
  read -r RX RY < <($PY "$T/q.py" find "$T/panel.json" "$1")
  [[ -n "${RX:-}" ]]
}
mark() { MARK=$(wc -l <"$LOG" 2>/dev/null | tr -d ' ' || echo 0); }
since() { tail -n "+$((MARK + 1))" "$LOG" 2>/dev/null || true; }
result() { # letter PASS|FAIL|NONE what
  say "$1 $ROUND $2 $3"
  if [[ "$2" != PASS ]]; then wins; cp "$T/w.json" "$OUT/data/$ROUND-$1-windows.json"; since >"$OUT/data/$ROUND-$1-log.txt"; shot "$1-end"; fi
}
begin() { # letter
  NOTE=""
  clean || { result "$1" NONE "the app did not start"; return 1; }
  textedit || { result "$1" NONE "TextEdit not in front ($(front_id))"; return 1; }
  mark
}
cannot_open() { # letter, code of open_panel
  if [[ "$2" == 2 ]]; then result "$1" NONE "$NOTE"; else result "$1" FAIL "$NOTE"; fi
}

test_a() {
  begin a || return 0
  local before after d links l36 opened=no ok=yes why=""
  before=$(content) || { result a NONE "TextEdit's text not read"; return; }
  before=${before%x}
  open_panel; local rc=$?; shot a-1-open
  [[ $rc == 0 ]] || { cannot_open a $rc; return; }
  key 125; key 125; shot a-2-down; key 36; sleep 3; shot a-3-return
  wins
  if "$PY" "$T/q.py" has "$T/w.json" "$PID"; then
    key 53; sleep 1; wins
    # Sparkle's window stays after Escape: a fresh start, so that no button of it is ever pressed.
    if "$PY" "$T/q.py" has "$T/w.json" "$PID"; then restart; fi
  fi
  textedit || true
  open_panel; rc=$?; shot a-4-again
  if [[ $rc != 0 ]]; then ok=no; why="second opening: $NOTE;"; else key 53; sleep 1.5; fi
  shot a-5-escape
  if shown; then ok=no; why="$why panel still shown after Escape;"; fi
  textedit || true
  after=$(content) || after="?x"
  after=${after%x}
  links=$(since | grep -E "^$(prefix) [0-9]+ key 125 link=mtats" | wc -l | tr -d ' ')
  l36=$(since | sed -nE "s/^$(prefix) [0-9]+ key 36 link=(mtats[^ ]*)$/\1/p" | head -1)
  [[ "$links" -ge 2 ]] || { ok=no; why="$why $links Down keys with a link logged;"; }
  [[ -n "$l36" ]] || { ok=no; why="$why no Return with a link logged;"; }
  if [[ -n "$l36" ]] && since | grep -qE "^app [0-9]+ open $l36\$"; then opened=yes; fi
  [[ $opened == yes ]] || { ok=no; why="$why the chosen link was not opened;"; }
  since | grep -qE "^$(prefix) [0-9]+ key 53" || { ok=no; why="$why no Escape logged;"; }
  [[ "$after" == "$before" ]] || { ok=no; why="$why TextEdit's text changed;"; }
  if [[ $ok == yes ]]; then result a PASS "Down, Down, Return ($l36 opened), Escape; text unchanged"; else result a FAIL "$why"; fi
}

test_b() {
  begin b || return 0
  local rc x y w h why="" ok=yes
  open_panel; rc=$?
  [[ $rc == 0 ]] || { cannot_open b $rc; return; }
  wins
  read -r x y w h < <($PY "$T/q.py" frame "$T/w.json" "$TPID") || { result b NONE "TextEdit's window not found"; return; }
  click "$((x + 30))" "$((y + h - 30))"; sleep 1; shot b-1-elsewhere
  if shown; then ok=no; why="a click in TextEdit did not close it;"; key 53; fi
  textedit || true
  open_panel; rc=$?; shot b-2-open
  [[ $rc == 0 ]] || { result b FAIL "$why second opening: $NOTE"; return; }
  item && click "$IX" "$IY"
  sleep 1; shot b-3-again
  if shown; then ok=no; why="$why a second click on the item did not close it (or reopened);"; fi
  sleep 1.5
  if shown; then ok=no; why="$why shown again later;"; key 53; fi
  if [[ $ok == yes ]]; then result b PASS "closed by a click elsewhere and by a second click, stayed closed"; else result b FAIL "$why"; fi
}

test_c() {
  begin c || return 0
  local rc before after f
  before=$(content) || { result c NONE "TextEdit's text not read"; return; }
  before=${before%x}
  open_panel; rc=$?; shot c-1-open
  [[ $rc == 0 ]] || { cannot_open c $rc; return; }
  key 53; sleep 1; shot c-2-escape
  key 0; sleep 1; shot c-3-letter
  f=$(front_id)
  after=$(content) || after="?x"
  after=${after%x}
  if $PY -c 'import sys
b, a = sys.argv[1].lower(), sys.argv[2].lower()
sys.exit(0 if len(a) == len(b) + 1 and any(a[:i] + a[i+1:] == b and a[i] == "a" for i in range(len(a))) else 1)' "$before" "$after" && [[ "$f" == com.apple.TextEdit ]]; then
    result c PASS "one letter more in TextEdit, front $f"
  else
    result c FAIL "text was '${before//$'\n'/ }' then '${after//$'\n'/ }', front $f"
  fi
}

test_d() {
  begin d || return 0
  local x y w h why="" ok=yes
  "$T/menubar" fullscreen "$TPID" 1 2>>"$OUT/data/$ROUND-clicks.txt" || { result d NONE "TextEdit refused full screen"; return; }
  sleep 4; shot d-1-full
  wins
  read -r x y w h < <($PY "$T/q.py" frame "$T/w.json" "$TPID")
  if [[ -z "${w:-}" || $w -lt $((SCREEN_W - 2)) || $h -lt $((SCREEN_H - 60)) ]]; then
    result d NONE "TextEdit did not go full screen (${w:-?} x ${h:-?})"
  elif ! item; then
    result d NONE "the item's place was not read in full screen"
  else
    # In several steps: one jump to the edge does not bring the menu bar out everywhere.
    local to
    for to in 300 40 6 1 0; do "$T/menubar" move "$IX" "$to"; sleep 0.2; done
    sleep 1.5; shot d-2-bar
    if ! item; then
      result d NONE "the item's place was not read at the top edge"
    else
      click "$IX" "$IY"; sleep 1; shot d-3-click
      if ! shown; then ok=no; why="no panel;"; fi
      wins
      w=0; h=0
      read -r x y w h < <($PY "$T/q.py" frame "$T/w.json" "$TPID")
      [[ ${w:-0} -ge $((SCREEN_W - 2)) && ${h:-0} -ge $((SCREEN_H - 60)) ]] || { ok=no; why="$why TextEdit's window no longer on screen at full size;"; }
      if [[ $ok == yes ]]; then result d PASS "panel over full-screen TextEdit"; else result d FAIL "$why"; fi
      key 53; sleep 1
    fi
  fi
  "$T/menubar" move "$((SCREEN_W / 2))" "$((SCREEN_H / 2))"
  "$T/menubar" fullscreen "$TPID" 0 2>>"$OUT/data/$ROUND-clicks.txt" || true
  sleep 4; shot d-4-left
}

test_e() {
  pkill -x Terminal 2>/dev/null || true
  begin e || return 0
  local rc t0 took="" i
  open_panel; rc=$?
  [[ $rc == 0 ]] || { cannot_open e $rc; return; }
  at proof-terminal || { shot e-1-open; result e NONE "the row proof-terminal was not found"; key 53; return; }
  shot e-1-open
  t0=$($PY -c 'import time; print(time.time())')
  click "$RX" "$RY"
  for i in $(seq 16); do
    if [[ "$(front_id)" == com.apple.Terminal ]]; then took=$($PY -c 'import sys, time; print("%.1f" % (time.time() - float(sys.argv[1]) - 0.3))' "$t0"); break; fi
    sleep 0.5
  done
  shot e-2-row
  if [[ -n "$took" ]] && $PY -c 'import sys; sys.exit(0 if float(sys.argv[1]) <= 3.0 else 1)' "$took"; then
    result e PASS "Terminal in front after $took s"
  else
    result e FAIL "front after the row: $(front_id), Terminal ${took:+after $took s}${took:-not in front}; log: $(since | grep -c ' open mtats') open lines"
  fi
  pkill -x Terminal 2>/dev/null || true
}
# Recorded only: can a shell bring Terminal in front on this image at all?
osascript_terminal() {
  pkill -x Terminal 2>/dev/null || true
  sleep 1
  textedit || true
  local rc=0
  /usr/bin/perl -e 'alarm shift; exec @ARGV' 15 osascript -e 'tell application "Terminal" to activate' 2>>"$OUT/data/$ROUND-clicks.txt" || rc=$?
  sleep 2
  shot e-3-osascript
  say "e-osascript $ROUND NONE recorded only: osascript exit $rc, front $(front_id)"
  pkill -x Terminal 2>/dev/null || true
}

# settings_in_front <letter> <how>
settings_in_front() {
  local d line
  d=$(draw || true)
  line=$(since | grep -E "^$(prefix) [0-9]+ settings " | tail -1)
  wins
  shot "$1-settings"
  if [[ -n "$d" && "$(front)" == "$d "* ]] && "$PY" "$T/q.py" front "$T/w.json" "$d" && [[ "$line" == *"key=mtats Settings"* ]]; then
    result "$1" PASS "Settings in front ($2), ${line#* * }"
  else
    result "$1" FAIL "$2: front $(front_id), draws pid ${d:-none}, log: ${line:-no settings line}"
  fi
}
test_f1() {
  restart || { result f1 NONE "the app did not start"; return 0; }
  textedit || { result f1 NONE "TextEdit not in front"; return 0; }
  mark
  open "$APP" || true
  sleep 4
  settings_in_front f1 "by opening the app"
}
test_f2() {
  restart || { result f2 NONE "the app did not start"; return 0; }
  textedit || { result f2 NONE "TextEdit not in front"; return 0; }
  mark
  local rc; open_panel; rc=$?
  [[ $rc == 0 ]] || { cannot_open f2 $rc; return; }
  at "Settings…" || { result f2 NONE "the button Settings… was not found"; return; }
  click "$RX" "$RY"; sleep 3
  settings_in_front f2 "by the panel's button"
}
test_f3() {
  stop
  defaults delete "$ID" 2>/dev/null || true
  textedit || true
  mark
  start || { result f3 NONE "the app did not start"; return 0; }
  settings_in_front f3 "at first launch"
}

# app_in_front: the front app is mtats and its window is the first plain one.
app_in_front() { wins; [[ "$(front)" == "$PID "* ]] && "$PY" "$T/q.py" front "$T/w.json" "$PID"; }

test_f4() {
  restart || { result f4 NONE "the app did not start"; return 0; }
  textedit || { result f4 NONE "TextEdit not in front"; return 0; }
  mark
  local rc i ok=no; open_panel; rc=$?
  [[ $rc == 0 ]] || { cannot_open f4 $rc; return; }
  at proof-update || { result f4 NONE "the row proof-update was not found"; return; }
  click "$RX" "$RY"
  for i in $(seq 18); do
    if app_in_front; then ok=yes; break; fi
    sleep 0.5
  done
  shot f4-window
  if [[ $ok == yes ]]; then result f4 PASS "a window of the app in front after proof-update"; else result f4 FAIL "front $(front_id)"; fi
  key 53; sleep 1
}
test_f5() {
  restart || { result f5 NONE "the app did not start"; return 0; }
  textedit || { result f5 NONE "TextEdit not in front"; return 0; }
  mark
  local rc ok=yes why=""; open_panel; rc=$?
  [[ $rc == 0 ]] || { cannot_open f5 $rc; return; }
  at proof-alert || { result f5 NONE "the row proof-alert was not found"; return; }
  click "$RX" "$RY"; sleep 3
  app_in_front || { ok=no; why="alert not in front, front $(front_id);"; }
  shot f5-alert
  key 36; sleep 2
  since | grep -q "alert answer=cancel" || { ok=no; why="$why no 'alert answer=cancel' in the log;"; }
  if [[ $ok == yes ]]; then result f5 PASS "alert in front, Return said Cancel"; else result f5 FAIL "$why"; fi
}
# After the alert's Cancel, the next key lands in what was in front before.
test_h() {
  restart || { result h NONE "the app did not start"; return 0; }
  textedit || { result h NONE "TextEdit not in front"; return 0; }
  mark
  local rc before after f; open_panel; rc=$?
  [[ $rc == 0 ]] || { cannot_open h $rc; return; }
  textedit_text=$(content) || { result h NONE "TextEdit's text not read"; return; }
  before=${textedit_text%x}
  at proof-alert || { result h NONE "the row proof-alert was not found"; return; }
  click "$RX" "$RY"; sleep 3; shot h-1-alert
  key 36; sleep 2; shot h-2-cancel
  key 0; sleep 1; shot h-3-letter
  f=$(front_id)
  after=$(content) || after="?x"
  after=${after%x}
  if $PY -c 'import sys
b, a = sys.argv[1].lower(), sys.argv[2].lower()
sys.exit(0 if len(a) == len(b) + 1 and any(a[:i] + a[i+1:] == b and a[i] == "a" for i in range(len(a))) else 1)' "$before" "$after" && [[ "$f" == com.apple.TextEdit ]] && since | grep -q "alert answer=cancel"; then
    result h PASS "Cancel, then one letter more in TextEdit, front $f"
  else
    result h FAIL "text was '${before//$'\n'/ }' then '${after//$'\n'/ }', front $f, $(since | grep -c 'alert answer=cancel') Cancel in the log"
  fi
  # An alert that is still open would keep the app from quitting.
  if since | grep -q "alert active" && ! since | grep -q "alert answer"; then kill -9 "$PID" 2>/dev/null || true; fi
}
test_g() {
  restart || { result g NONE "the app did not start"; return 0; }
  textedit || { result g NONE "TextEdit not in front"; return 0; }
  mark
  local rc; open_panel; rc=$?
  [[ $rc == 0 ]] || { cannot_open g $rc; return; }
  at proof-terminal || { result g NONE "the row proof-terminal was not found"; return; }
  "$T/menubar" move "$RX" "$RY"; sleep 3
  shot g-hover
  say "g $ROUND NONE recorded only: see $ROUND-g-hover.png"
  key 53
}

for ROUND in control 1 2 3; do
  if [[ $ROUND == control ]]; then SPIKE=0; else SPIKE=4; fi
  LOG="$OUT/$ROUND.log"; : >"$LOG"; MARK=0
  stop
  start || { say "note $ROUND the app did not start"; [[ $ROUND == control ]] && exit 1; continue; }
  shot 0-started
  for t in a b c d e f1 f2 f3 f4 f5 h g; do "test_$t"; done
  osascript_terminal
  stop
done

$PY - "$RESULTS" >"$T/table.md" <<'EOF'
import sys
rounds, seen = ["control", "1", "2", "3"], {}
for line in open(sys.argv[1]):
    p = line.split(" ", 3)
    if len(p) > 2 and p[1] in rounds and p[2] in ("PASS", "FAIL", "NONE"):
        seen[(p[0], p[1])] = p[2]
print("\n| test | control | 1 | 2 | 3 |\n|---|---|---|---|---|")
for letter in "a b c d e f1 f2 f3 f4 f5 h g".split():
    print("| %s | %s |" % (letter, " | ".join(seen.get((letter, r), "-") for r in rounds)))
EOF
cat "$T/table.md" | tee -a "$RESULTS"
