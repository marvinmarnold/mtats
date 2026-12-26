#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Throwaway experiments on the status items (phase 3, item 3): the press, the places, the address. Never merged.
# $2 is the out folder; the released app in $1 is not used.
set -uo pipefail
[[ "${CI:-}" == true ]] || { echo "runs in CI only" >&2; exit 1; }
HERE=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$2/press" "$2/places" "$2/address"
OUT=$(cd "$2" && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
PARTS=${PARTS:-hidden}

say() { printf '%s\n' "$*" | tee -a "$OUT/results.md"; }
xcrun swiftc -O "$HERE/exp-standin.swift" -o "$T/standin" || exit 1
xcrun swiftc -O "$HERE/exp-drive.swift" -o "$T/drive" || exit 1
xcrun swiftc -O "$HERE/menubar.swift" -o "$T/menubar" || exit 1

# bundle <name> <identifier> [<variant>]
bundle() {
  local c="$T/$1.app/Contents"
  mkdir -p "$c/MacOS"; cp "$T/standin" "$c/MacOS/$1"
  cat >"$c/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>$2</string>
<key>CFBundleName</key><string>$1</string><key>CFBundleExecutable</key><string>$1</string>
<key>CFBundlePackageType</key><string>APPL</string><key>LSUIElement</key><true/>
<key>LSMinimumSystemVersion</key><string>26.0</string><key>Variant</key><string>${3:-none}</string></dict></plist>
P
  codesign -s - "$T/$1.app"
}

# start <name> <log> <mode>: sets PID
start() {
  open "$T/$1.app" --args "$2" "$3" || { sleep 3; open "$T/$1.app" --args "$2" "$3"; }
  PID=""
  for _ in $(seq 20); do PID=$(pgrep -x "$1" | head -1); [[ -n "$PID" ]] && return 0; sleep 0.5; done
  say "$1 did not start"; return 1
}
stop() { "$T/menubar" quit "$1" 2>/dev/null || kill "$1" 2>/dev/null; }

caffeinate -dimsu -w $$ &
say "# Status item experiments on ${ImageOS:-?} ${ImageVersion:-?}, macOS $(sw_vers -productVersion) ($(sw_vers -buildVersion))"
"$T/menubar" system >"$OUT/system.json"
say "$(tr -d ' \n' <"$OUT/system.json")"
read -r W H < <("$T/drive" screen)
DESK_X=$((W / 4)); DESK_Y=$((H * 3 / 4))
sleep 15

# ---- 1. the press ----
# item_at: sets X Y to the middle of the stand-in's item, as accessibility reports it now.
item_at() {
  read -r X Y < <("$T/menubar" items "$PID" | /usr/bin/python3 -I -c 'import json,sys
f = json.load(sys.stdin)["items"][0]["frame"]; print(int(f["x"] + f["w"] / 2), int(f["y"] + f["h"] / 2))')
}
# trial <tag> <x> <y> <hold ms>: one posted press; a row of trials.tsv: tag down up windows. Then the app logs its state.
trial() {
  printf '%s %s\n' "$1" "$("$T/drive" press "$2" "$3" "$4" "$PID")" >>"$TRIALS"
  kill -USR1 "$PID"; sleep 0.2
}
pairs() { # <motion> <hold ms> <count>: a press on a closed panel, then one on the open panel
  local n
  for n in $(seq "$3"); do
    item_at
    trial "$1 $2 closed $n" "$X" "$Y" "$2"
    trial "$1 $2 open $n" "$X" "$Y" "$2"
    # whatever is still open goes, so that the next pair starts closed
    if [[ "$("$T/drive" windows "$PID")" != 0 ]]; then trial "$1 $2 cleanup $n" "$DESK_X" "$DESK_Y" 80; fi
  done
}
press_mode() { # <mode> <motion on|off> <count>
  local dir="$OUT/press" tag="$1-motion-$2" n
  defaults write com.apple.universalaccess reduceMotion -bool "$([[ $2 == on ]] && echo true || echo false)"
  sleep 2
  TRIALS="$dir/$tag.trials"; : >"$TRIALS"
  start Press "$dir/$tag.log" "$1" || return
  sleep 5
  if [[ $1 == press-up ]]; then
    item_at
    for n in 1 2 3; do
      trial "$2 1000 closed $n" "$X" "$Y" 1000
      trial "$2 1000 open $n" "$X" "$Y" 1000
      if [[ "$("$T/drive" windows "$PID")" != 0 ]]; then trial "$2 1000 cleanup $n" "$DESK_X" "$DESK_Y" 80; fi
    done
  else
    pairs "$2" 80 "$3"
    pairs "$2" 1000 "$3"
    # control for the monitor: open, then press on the desktop
    for n in 1 2 3; do
      item_at
      trial "$2 80 clickaway-open $n" "$X" "$Y" 80
      trial "$2 80 clickaway-desktop $n" "$DESK_X" "$DESK_Y" 80
    done
    for n in $(seq "$3"); do
      printf '%s\n' "$2 ax closed $n $("$T/drive" axpress "$PID")" >>"$TRIALS"; kill -USR1 "$PID"; sleep 0.2
      printf '%s\n' "$2 ax open $n $("$T/drive" axpress "$PID")" >>"$TRIALS"; kill -USR1 "$PID"; sleep 0.2
      if [[ "$("$T/drive" windows "$PID")" != 0 ]]; then trial "$2 80 axcleanup $n" "$DESK_X" "$DESK_Y" 80; fi
    done
  fi
  screencapture -x "$dir/$tag.png"
  stop "$PID"; sleep 2; pkill -x Press; sleep 1
  say "press: $tag done, $(wc -l <"$TRIALS" | tr -d ' ') rows, $SECONDS s"
}
if [[ " $PARTS " == *" press "* ]]; then
  bundle Press test.exp.press
  for motion in on off; do
    press_mode press-down $motion 10
    press_mode press-up $motion 3
  done
  press_mode press-fallback off 10
  press_mode press-fallback on 5
  defaults write com.apple.universalaccess reduceMotion -bool true
fi

# ---- 2. the places ----
read_order() { # <pid>: the titles from left to right
  "$T/menubar" items "$1" | /usr/bin/python3 -I -c 'import json,sys
print("".join(i.get("title", "?")[:1] for i in sorted(json.load(sys.stdin)["items"], key=lambda i: i["frame"]["x"])))'
}
if [[ " $PARTS " == *" places "* ]]; then
  VARIANTS="none now later"
  for v in $VARIANTS; do bundle "P$v" "test.exp.places.$v" "$v"; done
  dir="$OUT/places"
  end=$((SECONDS + 600))
  for round in $(seq 20); do
    ((SECONDS < end)) || { say "places: out of time before round $round"; break; }
    for v in $VARIANTS; do
      id="test.exp.places.$v"
      defaults delete "$id" >/dev/null 2>&1
      n=700; for i in A B C D E; do defaults write "$id" "NSStatusItem Preferred Position $i" -float $n; n=$((n - 90)); done
    done
    for v in $VARIANTS; do start "P$v" "$dir/$v-$round-a.log" places; eval "PID_$v=\$PID"; done
    sleep 3
    for v in $VARIANTS; do p="PID_$v"; eval "start_$v=\$(read_order ${!p})"; done
    for v in $VARIANTS; do p="PID_$v"; kill -USR1 "${!p}"; done
    sleep 1; p=PID_none; echo "$round hidden $(read_order "${!p}")" >>"$dir/hidden.txt"
    sleep 3
    for v in $VARIANTS; do p="PID_$v"; eval "shown_$v=\$(read_order ${!p})"; done
    for v in $VARIANTS; do p="PID_$v"; stop "${!p}"; done
    sleep 2
    for v in $VARIANTS; do
      if pgrep -x "P$v" >/dev/null; then echo "$round $v came back" >>"$dir/relaunch.txt"; stop "$(pgrep -x "P$v" | head -1)"; sleep 1; pkill -x "P$v"; fi
      defaults export "test.exp.places.$v" - >"$dir/$v-$round-between.plist"
    done
    for v in $VARIANTS; do start "P$v" "$dir/$v-$round-b.log" places; eval "PID_$v=\$PID"; done
    sleep 3
    for v in $VARIANTS; do
      p="PID_$v"; s="start_$v"; h="shown_$v"
      echo "$round $v start=${!s} shown=${!h} restarted=$(read_order "${!p}")" >>"$dir/order.txt"
    done
    for v in $VARIANTS; do p="PID_$v"; stop "${!p}"; done
    sleep 2
    for v in $VARIANTS; do pkill -x "P$v" && echo "$round $v came back after the second quit" >>"$dir/relaunch.txt"; done
  done
  say "places: order.txt, after $SECONDS s"
  say '```'
  say "$(sed 's/^[0-9]* //' "$dir/order.txt" | sort | uniq -c)"
  say '```'
  say "Came back after a quit: $(cat "$dir/relaunch.txt" 2>/dev/null | wc -l | tr -d ' ')"
  say "Keys, round 1:"
  say '```'
  say "$(for f in "$dir"/*-1-a.log "$dir"/*-1-b.log; do echo "== ${f##*/}"; grep ' keys ' "$f"; done)"
  say '```'
fi

# cmd <pid> <log> <line>...: the stand-in of mode script runs these lines in one turn of its run loop.
cmd() {
  local p=$1 log=$2; shift 2
  printf '%s\n' "$@" >"$log.cmd"; kill -USR1 "$p"
}
# note <file> <round> <label> <pid>: the order on the bar now.
note() { sleep 1.5; echo "$2 $3 $(read_order "$4")" >>"$1"; }
if [[ " $PARTS " == *" places "* ]]; then
  # (a) items that nobody dragged: no saved place
  dir="$OUT/fresh"; mkdir -p "$dir"
  bundle Fresh test.exp.fresh
  for round in $(seq 6); do
    defaults delete test.exp.fresh >/dev/null 2>&1
    how=show; ((round > 3)) && how=spaced
    log="$dir/$round.log"
    start Fresh "$log" script || break
    sleep 1
    cmd "$PID" "$log" "make A B C D E"; note "$dir/order.txt" "$how" made-ABCDE "$PID"
    cmd "$PID" "$log" "hide A B C D E"; sleep 1
    cmd "$PID" "$log" "$how A B C D E"; sleep 1; note "$dir/order.txt" "$how" shown-ABCDE "$PID"
    cmd "$PID" "$log" "hide A B C D E"; sleep 1
    cmd "$PID" "$log" "$how C A E B D"; sleep 1; note "$dir/order.txt" "$how" shown-CAEBD "$PID"
    cmd "$PID" "$log" "keys end"; sleep 0.3
    stop "$PID"; sleep 2; pkill -x Fresh && sleep 1
  done
  say "never dragged: order on the bar, left to right (how shown, step, order), count of rounds first"
  say '```'
  say "$(sort "$dir/order.txt" | uniq -c)"
  say '```'
  say "Keys, round 1:"
  say '```'
  say "$(grep ' keys ' "$dir/1.log" | cut -c1-600)"
  say '```'

  # (b) the restart path: places, compact, quit, start in compact, switch to separate
  dir="$OUT/compact"; mkdir -p "$dir"
  for v in after first; do bundle "C$v" "test.exp.compact.$v"; done
  for round in $(seq 5); do
    for v in after first; do
      id="test.exp.compact.$v"; f="$dir/order.txt"
      defaults delete "$id" >/dev/null 2>&1
      n=700; for i in A B C D E; do defaults write "$id" "NSStatusItem Preferred Position $i" -float $n; n=$((n - 90)); done
      log="$dir/$v-$round-1.log"
      start "C$v" "$log" script || continue
      sleep 1
      cmd "$PID" "$log" "make A B C D E"; note "$f" "$v" 1-separate "$PID"
      cmd "$PID" "$log" "save" "make Z" "hide A B C D E" "restore"; note "$f" "$v" 2-compact "$PID"
      stop "$PID"; sleep 2; pkill -x "C$v" && { echo "$round $v came back" >>"$dir/relaunch.txt"; sleep 1; }
      defaults export "$id" - >"$dir/$v-$round-between.plist"
      log="$dir/$v-$round-2.log"
      start "C$v" "$log" script || continue
      sleep 1
      if [[ $v == after ]]; then
        cmd "$PID" "$log" "make Z"; note "$f" "$v" 3-restarted-compact "$PID"
        cmd "$PID" "$log" "save" "hide Z" "make A B C D E" "show A B C D E" "restore"
      else
        cmd "$PID" "$log" "make Z A B C D E"; note "$f" "$v" 3-restarted-compact "$PID"
        cmd "$PID" "$log" "save" "hide Z" "show A B C D E" "restore"
      fi
      note "$f" "$v" 4-switched "$PID"
      stop "$PID"; sleep 2; pkill -x "C$v" && { echo "$round $v came back" >>"$dir/relaunch.txt"; sleep 1; }
      log="$dir/$v-$round-3.log"
      start "C$v" "$log" script || continue
      sleep 1
      cmd "$PID" "$log" "make A B C D E"; note "$f" "$v" 5-next-start "$PID"
      stop "$PID"; sleep 2; pkill -x "C$v" && sleep 1
    done
  done
  say "restart path: variant, step, order on the bar; written order is ABCDE; count of rounds first"
  say '```'
  say "$(sort "$dir/order.txt" | sed 's/^/ /' | uniq -c | sort -k2,3)"
  say '```'
  say "Came back after a quit: $(cat "$dir/relaunch.txt" 2>/dev/null | wc -l | tr -d ' ')"
  say "Keys, round 1:"
  say '```'
  say "$(for f in "$dir"/*-1-[123].log; do echo "== ${f##*/}"; grep ' keys \| command ' "$f" | cut -c1-600; done)"
  say '```'
fi

# ---- the stored-hidden compact item, and way C with changes and quits 0.1 s apart ----
if [[ " $PARTS " == *" hidden "* ]]; then
  dir="$OUT/hidden"; mkdir -p "$dir"; order="$dir/order.txt"
  ALL="A B C D E"; PLACES="A=700 B=610 C=520 D=430 E=340"
  bundle Hkeep test.exp.hidden.keep C; bundle Hdrop test.exp.hidden.drop Cdrop
  for b in over overc quit quitc; do bundle "W$b" "test.exp.way.$b" C; done
  fresh() { # <identifier> <name=position>...
    local id="$1" p; shift
    defaults delete "$id" >/dev/null 2>&1
    for p in "$@"; do defaults write "$id" "NSStatusItem Preferred Position ${p%=*}" -float "${p#*=}"; done
  }
  begin() { log="$dir/$app-$round-$1.log"; start "$app" "$log" script; sleep 0.8; }
  gone() {
    local n
    for n in $(seq 15); do pgrep -x "$app" >/dev/null || break; sleep 0.2; done
    sleep 1.5
    pkill -x "$app" && { echo "$round $app still or again running" >>"$dir/relaunch.txt"; sleep 1; }
  }
  end_app() { stop "$PID"; gone; }
  see() { sleep 1.2; echo "$round $app $1 $(read_order "$PID")" >>"$order"; }
  kept() { # <identifier> <step>: are the five widget places still the ones written?
    defaults export "$1" - | /usr/bin/python3 -I -c 'import plistlib,sys
d = plistlib.loads(sys.stdin.buffer.read())
want = dict(A=700, B=610, C=520, D=430, E=340)
bad = [f"{k}={d.get(chr(32).join(["NSStatusItem", "Preferred", "Position", k]))}" for k, v in want.items() if d.get("NSStatusItem Preferred Position " + k) != v]
print("places kept" if not bad else "places WRONG " + " ".join(bad))' | sed "s/^/$round $app $2 /" >>"$order"
  }
  for round in $(seq 10); do
    ((SECONDS < 1500)) || { say "hidden: out of time before round $round"; break; }
    for v in keep drop; do
      app="H$v"; id="test.exp.hidden.$v"
      # shellcheck disable=SC2086
      fresh "$id" M=800 $PLACES N=270
      begin 1; cmd "$PID" "$log" "make M $ALL N Z"; sleep 1; cmd "$PID" "$log" "hide Z"; see 1-as-0.2; end_app
      defaults export "$id" - >"$dir/$app-$round-stored.plist"
      begin 2; cmd "$PID" "$log" "make M $ALL N"; see 2-separate
      cmd "$PID" "$log" "layout compact"; see 3-compact; cmd "$PID" "$log" "keys end"; sleep 0.3; end_app
      begin 3; cmd "$PID" "$log" "make M Z N"; see 4-next-start; end_app
    done
    for v in over overc quit quitc; do
      app="W$v"; id="test.exp.way.$v"
      # shellcheck disable=SC2086
      fresh "$id" $PLACES
      case $v in
        over)
          begin 1; cmd "$PID" "$log" "make $ALL"; see 1-start
          cmd "$PID" "$log" "layout compact" "then 0.1" "layout separate"; see 2-two-changes; kept "$id" 2; end_app
          begin 2; cmd "$PID" "$log" "make $ALL"; see 3-next-start; kept "$id" 3; end_app ;;
        overc)
          begin 1; cmd "$PID" "$log" "make Z"; see 1-start
          cmd "$PID" "$log" "layout separate" "then 0.1" "layout compact"; see 2-two-changes; kept "$id" 2
          cmd "$PID" "$log" "layout separate"; see 3-then-separate; kept "$id" 3; end_app
          begin 2; cmd "$PID" "$log" "make $ALL"; see 4-next-start; kept "$id" 4; end_app ;;
        quit)
          begin 1; cmd "$PID" "$log" "make $ALL"; see 1-start
          cmd "$PID" "$log" "layout compact" "then 0.1" quit; gone; kept "$id" 2
          begin 2; cmd "$PID" "$log" "make Z"; see 3-start-compact
          cmd "$PID" "$log" "layout separate"; see 4-separate; kept "$id" 4; end_app ;;
        quitc)
          begin 1; cmd "$PID" "$log" "make Z"; see 1-start
          cmd "$PID" "$log" "layout separate" "then 0.1" quit; gone; kept "$id" 2
          begin 2; cmd "$PID" "$log" "make $ALL"; see 3-start-separate; kept "$id" 3; end_app ;;
      esac
    done
  done
  say "app, step, order on the bar left to right (M, N: markers; Z: compact); count first; after $SECONDS s"
  say '```'
  say "$(sed 's/^[0-9]* //' "$order" | sort | uniq -c)"
  say '```'
  say "Still or again running after a quit: $(cat "$dir/relaunch.txt" 2>/dev/null | wc -l | tr -d ' ')"
  say "Keys, round 1:"
  say '```'
  say "$(for f in "$dir"/H*-1-[12].log "$dir"/W*-1-1.log; do echo "== ${f##*/}"; grep ' keys \| command ' "$f" | cut -c1-700; done)"
  say '```'
fi

# ---- 2, the four extra rounds: the 0.3 s variant, with the pending set ----
if [[ " $PARTS " == *" rounds "* ]]; then
  dir="$OUT/rounds"; mkdir -p "$dir"; order="$dir/order.txt"
  for b in never before after overlap quitsoon place noplace; do bundle "R$b" "test.exp.rounds.$b"; done
  fresh() { # <scenario> [<name=position>...]
    local id="test.exp.rounds.$1" p; shift
    defaults delete "$id" >/dev/null 2>&1
    for p in "$@"; do defaults write "$id" "NSStatusItem Preferred Position ${p%=*}" -float "${p#*=}"; done
  }
  begin() { log="$dir/$1-$round-$2.log"; start "R$1" "$log" script; sleep 0.8; } # <scenario> <process>
  gone() { # <scenario>: waits for an app that was told to quit; kills one that stays or comes back
    local n
    for n in $(seq 15); do pgrep -x "R$1" >/dev/null || break; sleep 0.2; done
    sleep 1.5
    pkill -x "R$1" && { echo "$round $1 still or again running" >>"$dir/relaunch.txt"; sleep 1; }
  }
  end_app() { stop "$PID"; gone "$1"; }
  see() { sleep 1.2; echo "$round $1 $2 $(read_order "$PID")" >>"$order"; }
  PLACES="A=700 B=610 C=520 D=430 E=340"
  ALL="A B C D E"
  for round in $(seq 20); do
    ((SECONDS < 1300)) || { say "rounds: out of time before round $round"; break; }
    fresh never
    begin never 1; cmd "$PID" "$log" "make $ALL"; see never 1-first-start
    cmd "$PID" "$log" keep "make Z" "hide $ALL"; see never 2-compact
    cmd "$PID" "$log" keep "hide Z" "show $ALL"; see never 3-shown-again
    end_app never

    for v in before after; do
      # shellcheck disable=SC2086
      fresh "$v" $PLACES
      begin "$v" 1; cmd "$PID" "$log" "make $ALL"; see "$v" 1-separate
      cmd "$PID" "$log" keep "make Z" "hide $ALL"; see "$v" 2-compact
      end_app "$v"
      begin "$v" 2; cmd "$PID" "$log" "make Z"; see "$v" 3-restarted-compact
      if [[ $v == before ]]; then
        cmd "$PID" "$log" keep "hide Z" "make $ALL" "show $ALL"
      else
        cmd "$PID" "$log" "make $ALL" "keys made, not yet read"
        cmd "$PID" "$log" keep "hide Z" "show $ALL"
      fi
      see "$v" 4-separate; end_app "$v"
      begin "$v" 3; cmd "$PID" "$log" "make $ALL"; see "$v" 5-next-start; end_app "$v"
    done

    # shellcheck disable=SC2086
    fresh overlap $PLACES
    begin overlap 1; cmd "$PID" "$log" "make $ALL"; see overlap 1-separate
    cmd "$PID" "$log" keep "make Z" "hide $ALL"; sleep 1
    cmd "$PID" "$log" keep "hide Z" "show $ALL" "then 0.1" keep "show Z" "hide $ALL"; sleep 1
    cmd "$PID" "$log" keep "hide Z" "show $ALL"; see overlap 2-two-changes-then-separate
    end_app overlap
    begin overlap 2; cmd "$PID" "$log" "make $ALL"; see overlap 3-next-start; end_app overlap

    # shellcheck disable=SC2086
    fresh quitsoon $PLACES
    begin quitsoon 1; cmd "$PID" "$log" "make $ALL"; see quitsoon 1-separate
    cmd "$PID" "$log" keep "make Z" "hide $ALL" "then 0.1" quit; gone quitsoon
    begin quitsoon 2; cmd "$PID" "$log" "make Z"; sleep 0.5
    cmd "$PID" "$log" keep "hide Z" "make $ALL" "show $ALL"; see quitsoon 2-after-quit-separate
    end_app quitsoon

    ((SECONDS < 1050 || round <= 5)) || continue
    for v in place noplace; do
      # shellcheck disable=SC2086
      fresh "$v" M=800 $PLACES N=270
      begin "$v" 1; cmd "$PID" "$log" "make M $ALL N"; see "$v" 1-separate
      if [[ $v == place ]]; then cmd "$PID" "$log" keep "give Z E" "make Z" "hide $ALL"
      else cmd "$PID" "$log" keep "make Z" "hide $ALL"; fi
      see "$v" 2-compact; end_app "$v"
    done
  done
  say "rounds: order on the bar (scenario, step, order), count first; after $SECONDS s"
  say '```'
  say "$(sed 's/^[0-9]* //' "$order" | sort | uniq -c)"
  say '```'
  say "Still or again running after a quit: $(cat "$dir/relaunch.txt" 2>/dev/null | wc -l | tr -d ' ')"
  say "Keys, round 1:"
  say '```'
  say "$(for f in "$dir"/*-1-[123].log; do echo "== ${f##*/}"; grep ' keys \| command ' "$f" | cut -c1-500; done)"
  say '```'
fi

# ---- 2, three ways to change the layout ----
if [[ " $PARTS " == *" layouts "* ]]; then
  dir="$OUT/layouts"; mkdir -p "$dir"; order="$dir/order.txt"
  WAYS="A B C"; KINDS="dragged never"
  for way in $WAYS; do for kind in $KINDS; do bundle "L$way$kind" "test.exp.layout.$way.$kind" "$way"; done; done
  ALL="A B C D E"
  fresh() { # <way> <kind>
    local id="test.exp.layout.$1.$2" n=700 i
    defaults delete "$id" >/dev/null 2>&1
    if [[ $2 == dragged ]]; then
      for i in $ALL; do defaults write "$id" "NSStatusItem Preferred Position $i" -float $n; n=$((n - 90)); done
    fi
  }
  begin() { log="$dir/$app-$round-$1.log"; start "$app" "$log" script; sleep 0.8; }
  end_app() {
    local n
    stop "$PID"
    for n in $(seq 15); do pgrep -x "$app" >/dev/null || break; sleep 0.2; done
    sleep 1
    pkill -x "$app" && { echo "$round $app still or again running" >>"$dir/relaunch.txt"; sleep 1; }
  }
  see() { echo "$round $way $kind $1 $(read_order "$PID")" >>"$order"; }
  for round in $(seq 15); do
    ((SECONDS < 1150)) || { say "layouts: out of time before round $round"; break; }
    for way in $WAYS; do for kind in $KINDS; do
      app="L$way$kind"; fresh "$way" "$kind"
      begin 1; cmd "$PID" "$log" "make $ALL"; sleep 1; see 0-first-start
      ((round > 3)) || { "$T/drive" watch "$PID" 2.5 >"$dir/$app-$round.watch" & WATCH=$!; sleep 0.3; }
      cmd "$PID" "$log" "layout compact"; sleep 1.2
      cmd "$PID" "$log" "layout separate"; sleep 1.2; see 1-there-and-back
      ((round > 3)) || wait "$WATCH"
      cmd "$PID" "$log" "layout compact" "layout separate"; sleep 1.2; see 2-both-in-one-turn
      end_app
      begin 2; cmd "$PID" "$log" "make $ALL"; sleep 1; see 3-next-start; end_app
    done; done
  done
  say "layouts: way, kind of items, step, order on the bar; count first; after $SECONDS s"
  say '```'
  say "$(sed 's/^[0-9]* //' "$order" | sort | uniq -c)"
  say '```'

  # One process changes its layout 15 times there and back: drawn, clicked, next start, the host's log.
  item_x() { # <title>: the middle of that item, or nothing
    "$T/menubar" items "$PID" | /usr/bin/python3 -I -c 'import json,sys
for i in json.load(sys.stdin)["items"]:
    f = i["frame"]
    if i.get("title") == sys.argv[1] and f["w"] > 0: print(int(f["x"] + f["w"] / 2), int(f["y"] + f["h"] / 2), int(f["w"]))' "$1"
  }
  round=end
  for way in $WAYS; do for kind in $KINDS; do
    app="L$way$kind"; fresh "$way" "$kind"
    since=$(date '+%Y-%m-%d %H:%M:%S')
    begin 1; cmd "$PID" "$log" "make $ALL"; sleep 1; see 4-long-start
    for n in $(seq 15); do
      cmd "$PID" "$log" "layout compact"; sleep 0.8
      cmd "$PID" "$log" "layout separate"; sleep 0.8
    done
    sleep 1; see 5-after-15
    screencapture -x "$dir/$app-after-15.png"
    "$T/menubar" items "$PID" >"$dir/$app-after-15.json"
    for i in $ALL; do
      read -r X Y WIDE < <(item_x "$i") || { echo "$way $kind $i not on the bar" >>"$dir/clicks.txt"; continue; }
      "$T/drive" press "$X" "$Y" 80 "$PID" >/dev/null
      if grep -q "clicked $i\$" "$log"; then r=clicked; else r=NO-ACTION; fi
      echo "$way $kind $i x=$X width=$WIDE $r" >>"$dir/clicks.txt"
      X=""
    done
    end_app
    begin 2; cmd "$PID" "$log" "make $ALL"; sleep 1; see 6-next-start; end_app
    log show --start "$since" --info --style compact \
      --predicate "process IN {\"ControlCenter\", \"MenuBarAgent\", \"SystemUIServer\"} AND eventMessage CONTAINS \"test.exp.layout.$way.$kind\"" >"$dir/$app-host.txt" 2>&1
    echo "$way $kind: host lines $(wc -l <"$dir/$app-host.txt" | tr -d ' '), refusals $(grep -ciE 'blocked|blocking|block ?list|(^|[^a-z])moving |isAllowed: false|not allowed' "$dir/$app-host.txt"), errors $(grep -cE ' [EF] ' "$dir/$app-host.txt")" >>"$dir/host.txt"
  done; done
  say "after 15 changes there and back in one process:"
  say '```'
  say "$(grep '^end ' "$order")"
  say "$(cat "$dir/clicks.txt")"
  say "$(cat "$dir/host.txt")"
  say '```'
  say "Still or again running after a quit: $(cat "$dir/relaunch.txt" 2>/dev/null | wc -l | tr -d ' ')"
fi

# ---- 2, over a start: compact, quit, start, separate ----
if [[ " $PARTS " == *" startover "* ]]; then
  dir="$OUT/startover"; mkdir -p "$dir"; order="$dir/order.txt"
  WAYS="after B C D"; KINDS="dragged never"; ALL="A B C D E"
  for way in $WAYS; do for kind in $KINDS; do
    v=$way; [[ $way == after ]] && v=A
    bundle "S$way$kind" "test.exp.start.$way.$kind" "$v"
  done; done
  begin() { log="$dir/$app-$round-$1.log"; start "$app" "$log" script; sleep 0.8; }
  end_app() {
    local n
    stop "$PID"
    for n in $(seq 15); do pgrep -x "$app" >/dev/null || break; sleep 0.2; done
    sleep 1
    pkill -x "$app" && { echo "$round $app still or again running" >>"$dir/relaunch.txt"; sleep 1; }
  }
  see() { sleep 1.2; echo "$round $way $kind $1 $(read_order "$PID")" >>"$order"; }
  for round in $(seq 12); do
    ((SECONDS < 1300)) || { say "startover: out of time before round $round"; break; }
    for way in $WAYS; do for kind in $KINDS; do
      app="S$way$kind"; id="test.exp.start.$way.$kind"
      defaults delete "$id" >/dev/null 2>&1
      if [[ $kind == dragged ]]; then
        n=700; for i in $ALL; do defaults write "$id" "NSStatusItem Preferred Position $i" -float $n; n=$((n - 90)); done
      fi
      begin 1; cmd "$PID" "$log" "make $ALL"; see 1-first-start
      if [[ $way == after ]]; then cmd "$PID" "$log" keep "make Z" "hide $ALL"; else cmd "$PID" "$log" "layout compact"; fi
      see 2-compact; end_app
      begin 2; cmd "$PID" "$log" "make Z"; sleep 0.8
      if [[ $way == after ]]; then
        cmd "$PID" "$log" "make $ALL"; sleep 0.5
        cmd "$PID" "$log" keep "hide Z" "show $ALL"
      else
        cmd "$PID" "$log" "layout separate"
      fi
      see 3-separate; end_app
      begin 3; cmd "$PID" "$log" "make $ALL"; see 4-next-start; end_app
    done; done
  done
  say "over a start: way, kind of items, step, order on the bar; count first; after $SECONDS s"
  say '```'
  say "$(sed 's/^[0-9]* //' "$order" | sort | uniq -c)"
  say '```'
  say "Still or again running after a quit: $(cat "$dir/relaunch.txt" 2>/dev/null | wc -l | tr -d ' ')"
fi

# ---- 4. the address ----
settings_front() { # <tag> <address>
  pkill -x "System Settings"; sleep 2
  open "$2"; echo "open exit $?" >"$OUT/address/$1.txt"
  sleep 10
  local p; p=$(pgrep -x "System Settings" | head -1)
  if [[ -n "$p" ]]; then "$T/drive" front "$p" >>"$OUT/address/$1.txt"; else echo "System Settings is not running" >>"$OUT/address/$1.txt"; fi
  screencapture -x "$OUT/address/$1.png"
  say "address $1: $(grep -m1 'FRONT WINDOW TITLE\|not running\|no window' "$OUT/address/$1.txt")"
}
if [[ " $PARTS " == *" address "* ]]; then
  bundle Standin test.exp.address
  start Standin "$OUT/address/standin.log" places
  settings_front control-displays "x-apple.systempreferences:com.apple.Displays-Settings.extension"
  settings_front control-bogus "x-apple.systempreferences:com.apple.NoSuchPane-Settings.extension"
  settings_front menubar "x-apple.systempreferences:com.apple.ControlCenter-Settings.extension"
  say '```'
  say "$(head -60 "$OUT/address/menubar.txt" | cut -c1-200)"
  say '```'
  pkill -x "System Settings"; stop "$PID"
fi
say "Done after $SECONDS s."
