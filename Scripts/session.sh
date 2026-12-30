#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Usage: session.sh a|b|look [--dry-run] [--window SECONDS]
#
# look: the founder's four questions about the newest release candidate, asked before a stable release. It asks
# GitHub for the newest release, reads the installed version and whether Reduce Motion is on, and stops if that
# copy is not the newest. It restarts nothing.
#
# A short check of mtats on a real Mac by the person sitting at it: docs/session.md. It asks questions that
# take one key, measures while nobody touches the Mac, and writes one answers file. It reads and measures
# only: it installs nothing, changes no setting, sends nothing, and needs no password. It says before it does it
# that mtats is quit and started again, that System Settings opens, and that the screen is recorded (only with a
# y). The layout of mtats is chosen with launch arguments, which macOS does not store. At the end, also after
# Control-C, mtats runs (or not) as it was found, and the file says what was changed. The answers stay in one
# folder of this Mac; they are copied to another one only with a y to a question that names it.
#
# One file, stock macOS 15 or later only (bash 3.2, osascript, screencapture), so it runs without the repo.
#
# --dry-run answers every question with "s". It starts, quits and opens no app, records no screen, takes no
# picture and copies nothing. It does read this Mac's model and displays, the version and stored settings of the
# app, the names of running programs and five minutes of the system log, measure the process that draws the menu
# bar, and write its answers file. It does not look at a running mtats, unless MTATS_SESSION_APP names the copy.
# MTATS_SESSION_APP  the app to check, for tests (default /Applications/mtats.app)
#
# A virtual machine that shares a folder with this Mac can keep VM_FILE in a folder of that share (written by
# rename). The script offers to copy the answers to the folder of the newest such file, if that was written in the
# last 14 days, and session b waits for a fresh one in its shared-folder step.
#
# No `set -e`: a reading that fails is written down and the session goes on.
set -uo pipefail
exec 5>&1 # the terminal, for the last words: an interrupt can arrive while a command's output goes elsewhere

APP="${MTATS_SESSION_APP:-/Applications/mtats.app}"
APP_EXEC="$APP/Contents/MacOS/mtats"
BUNDLE_ID=$(defaults read "$APP/Contents/Info" CFBundleIdentifier 2>/dev/null || echo com.mtats.app)
SNAPSHOT_DIR="$HOME/Library/Application Support/mtats/agents"
VM_FILE=mtats-session-vm.json
SHARES="/Volumes/My Shared Files" # inside a virtual machine the shares are the folders in here
# Launch arguments for the two layouts (SettingsStore.compactMenuBar). '<true/>' is a boolean, "YES" is not.
NORMAL=(-compactMenuBar '<false/>')
COMPACT=(-compactMenuBar '<true/>')
NO_LOOKUP=(-publicIPLookupEnabled '<false/>')
FOUR_MODULES=(-refreshInterval 2 -widget.cpu.enabled '<true/>' -widget.gpu.enabled '<true/>'
  -widget.ram.enabled '<true/>' -widget.network.enabled '<true/>')
# Apps to compare with in session b, if already installed: name|path|process
COMPARE_TABLE='Stats|/Applications/Stats.app|Stats'
# Apps that move or hide menu bar items, by process name.
MANAGERS='Bartender.*|Ice|Thaw|Hidden Bar|Vanilla|Dozer|Barbee|iBar.*|SaneBar|Sane Bar|MenuBarX|Brow|Glow|Orbl'

usage() { echo "usage: session.sh a|b|look [--dry-run] [--window SECONDS]" >&2; exit 2; }
SESSION="${1:-}"; [[ "$SESSION" == a || "$SESSION" == b || "$SESSION" == look ]] || usage
shift
DRY=no; WINDOW=60
while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run) DRY=yes; shift ;;
    --window) [[ "${2:-}" =~ ^[1-9][0-9]{0,3}$ ]] || usage; WINDOW="$2"; shift 2 ;;
    *) usage ;;
  esac
done
SETTLE=10; [[ $DRY == yes ]] && SETTLE=0

# redact:begin  Everything written to the answers file goes through here except its first two lines.
SED=()
mask() { # text, label: a whole word, any case; two letters or fewer would hit ordinary words
  local start="" end=""
  [[ ${#1} -ge 3 ]] || return 0
  [[ "$1" == [A-Za-z0-9_]* ]] && start='[[:<:]]' # sed knows no word edge next to an accent or a bracket
  [[ "$1" == *[A-Za-z0-9_] ]] && end='[[:>:]]'
  SED+=(-e "s/$start$(printf '%s' "$1" | sed 's/[][\.*^$+?(){}|/]/\\&/g')$end/$2/gI")
}
while IFS= read -r name; do mask "$name" '<host>'; done < <( # the longest first: one can start with another
  { scutil --get ComputerName; scutil --get LocalHostName; scutil --get HostName; hostname; hostname -s; } 2>/dev/null |
    awk '{ print length($0) " " $0 }' | sort -rn | cut -d ' ' -f 2-)
mask "$(id -F 2>/dev/null)" '<user>'
for name in $(id -F 2>/dev/null) "$(id -un)" "$(basename "$HOME")"; do mask "$name" '<user>'; done
redact() {
  LC_ALL=C sed -E \
    -e 's/[[:alnum:]._%+-]+@[[:alnum:]-]+(\.[[:alnum:]-]+)+/<email>/g' \
    -e 's/[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}/<uuid>/g' \
    -e 's/([0-9A-Fa-f]{1,4}:){3,}[0-9A-Fa-f]{1,4}/<address>/g' \
    -e 's/[0-9A-Fa-f]{1,4}(:[0-9A-Fa-f]{1,4})*::[0-9A-Fa-f:]*/<address>/g' \
    -e 's/([0-9]{1,3}\.){3}[0-9]{1,3}/<address>/g' \
    -e 's#/Users/[^/[:space:]]+#/Users/<user>#g' \
    -e 's#/Volumes/[^/[:space:]]+#/Volumes/<volume>#g' ${SED[@]+"${SED[@]}"}
}
# redact:end

say() { printf '%s\n' "$@"; } # one line per argument
announce() { [[ $DRY == yes ]] || say "$@"; } # what is about to happen; in a dry run it does not

record() { # id, question, expected, answer, measured
  printf '\nstep: %s\nquestion: %s\nexpected: %s\nanswer: %s\nmeasured: %s\n' \
    "$1" "${2:-none}" "${3:-none}" "${4:-none}" "${5:-none}" | redact >> "$OUT"
}
attach() { redact | LC_ALL=C cut -c1-240 | sed 's/^/  > /' >> "$OUT"; } # log lines under the last record

limit() { # seconds, command...: stops a command that hangs, so that the session never does
  local left=$(( $1 * 5 )) pid
  shift
  "$@" & pid=$!
  while kill -0 "$pid" 2>/dev/null; do
    (( left == 0 )) && kill "$pid" 2>/dev/null
    (( left == -10 )) && kill -9 "$pid" 2>/dev/null
    left=$(( left - 1 )); sleep 0.2
  done
  wait "$pid" 2>/dev/null
}
stop() { # pid: ask, wait two seconds, insist; fails when it had already ended
  local i
  kill "$1" 2>/dev/null || return 1
  for (( i = 0; i < 8; i++ )); do kill -0 "$1" 2>/dev/null || break; sleep 0.25; done
  kill -9 "$1" 2>/dev/null; wait "$1" 2>/dev/null
  return 0
}

forget_keys() { # typed before the question was there; bash 3.2 cannot read without waiting
  local mode
  mode=$(stty -g <&3) || return
  stty -icanon -echo min 0 time 0 <&3; dd bs=4096 count=1 <&3 >/dev/null 2>&1; stty "$mode" <&3
}
KEY=s
ask_key() { # question [key that Return stands for]
  KEY=s
  [[ $DRY == yes ]] && return
  forget_keys
  printf '\n%s  [y/n/s] ' "$1"
  while :; do
    # A lost terminal must not become an answer or an endless loop.
    IFS= read -r -s -n 1 KEY <&3 || exit 1
    case "${KEY:-${2:-}}" in
      y|Y) KEY=y ;; n|N) KEY=n ;; s|S) KEY=s ;; *) continue ;;
    esac
    break
  done
  say "$KEY"
}
ask() { # id, expected, question [measured]
  ask_key "$3"
  record "$1" "$3" "$2" "$KEY" "${4:-}"
}
# What the shell cannot read, through the script host every Mac has. No Apple event is sent, so macOS asks
# for no permission.
helper() { limit "$1" osascript -l JavaScript "$TMP/helper.js" "${@:2}" 2>/dev/null; }
write_helper() {
  cat > "$TMP/helper.js" <<'EOF'
ObjC.import('AppKit'); ObjC.import('CoreGraphics');
ObjC.bindFunction('proc_pid_rusage', ['int', ['int', 'int', 'void *']]);
ObjC.bindFunction('mach_timebase_info', ['int', ['void *']]);
ObjC.bindFunction('CGPreflightScreenCaptureAccess', ['bool', []]);
ObjC.bindFunction('CGRequestScreenCaptureAccess', ['bool', []]);

// Little-endian numbers out of a C struct.
function reader(data) {
  const text = ObjC.unwrap(data.base64EncodedStringWithOptions(0)), out = [];
  const code = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
  let bits = 0, held = 0;
  for (const c of text) {
    if (c === '=') break;
    held = (held << 6 | code.indexOf(c)) & 0xffff; bits += 6;
    if (bits >= 8) { bits -= 8; out.push(held >> bits & 255); }
  }
  return (offset, size) => { let v = 0; for (let i = size - 1; i >= 0; i--) v = v * 256 + out[offset + i]; return v; };
}
// The kernel's own counters, so a busy Mac does not change them the way it changes a CPU percentage.
function usage(pid) {
  const data = $.NSMutableData.dataWithLength(1024);
  if (!(pid > 0) || $.proc_pid_rusage(pid, 4, data.mutableBytes) !== 0) return null;
  const at = reader(data);
  return { cpu: at(16, 8) + at(24, 8), idle: at(32, 8), interrupt: at(40, 8), memory: at(72, 8) };
}
function probe(seconds, targets) {
  const base = $.NSMutableData.dataWithLength(8); $.mach_timebase_info(base.mutableBytes);
  const at = reader(base), ms = at(0, 4) / at(4, 4) / 1e6, clock = () => $.NSProcessInfo.processInfo.systemUptime;
  const list = targets.map(t => { const i = t.lastIndexOf('='); return { name: t.slice(0, i), pid: +t.slice(i + 1) }; });
  const start = clock(), before = list.map(t => usage(t.pid));
  $.NSThread.sleepForTimeInterval(seconds);
  const after = list.map(t => usage(t.pid)), s = clock() - start;
  return list.map((t, i) => {
    const a = before[i], b = after[i], rate = k => ((b[k] - a[k]) / s).toFixed(2);
    if (!t.pid) return t.name + ' no process';
    if (!a) return t.name + ' unreadable';
    if (!b) return t.name + ' went away';
    return t.name + ' cpu_ms_per_s=' + ((b.cpu - a.cpu) * ms / s).toFixed(2) + ' interrupt_wakeups_per_s=' + rate('interrupt') +
      ' idle_wakeups_per_s=' + rate('idle') + ' footprint_mb=' + (b.memory / 1048576).toFixed(1) + ' seconds=' + s.toFixed(1);
  }).join('\n');
}
function displays() {
  const screens = ObjC.unwrap($.NSScreen.screens) || [];
  let notch = 'no', builtin = false; const outside = [];
  for (const s of screens) {
    const id = s.deviceDescription.objectForKey('NSScreenNumber').unsignedIntValue;
    if ($.CGDisplayIsBuiltin(id)) { builtin = true; if (s.safeAreaInsets.top > 0) notch = 'yes'; }
    else outside.push(s.frame.size.width + 'x' + s.frame.size.height);
  }
  if (!screens.length) return 'notch: unknown | external displays: unknown';
  return 'notch: ' + notch + (builtin ? '' : ' (no built-in display in use)') + ' | external displays: ' + outside.length +
    (outside.length ? ' (' + outside.join(', ') + ')' : '');
}
function windows() {
  return ObjC.deepUnwrap(ObjC.castRefToObject($.CGWindowListCopyWindowInfo(1, 0))).map(w => ({
    id: w.kCGWindowNumber, pid: w.kCGWindowOwnerPID, layer: w.kCGWindowLayer, name: w.kCGWindowName || '',
    x: w.kCGWindowBounds.X, y: w.kCGWindowBounds.Y, w: w.kCGWindowBounds.Width, h: w.kCGWindowBounds.Height }));
}
function join(list) {
  const x = Math.min(...list.map(r => r.x)), y = Math.min(...list.map(r => r.y));
  return { x, y, w: Math.max(...list.map(r => r.x + r.w)) - x, h: Math.max(...list.map(r => r.y + r.h)) - y };
}
// Our menu bar items on the main display, by the names the app gives them. macOS hides window names from a
// program without the screen recording permission; then there is no answer here.
function ownItems(all) {
  const main = $.CGDisplayBounds($.CGMainDisplayID()).size.width;
  return all.filter(w => w.name.startsWith('mtats.') && w.y >= 0 && w.y < 10 && w.x >= 0 && w.x < main);
}
// The answer to account/rateLimits/read: the windows and nothing else of it.
function limits(path) {
  const text = ObjC.unwrap($.NSString.stringWithContentsOfFileEncodingError(path, $.NSUTF8StringEncoding, null)) || '';
  const answers = text.split('\n').map(line => { try { return JSON.parse(line); } catch (e) { return null; } });
  const answer = answers.find(a => a && a.id === 1);
  if (!answer) return '';
  if (!answer.result) return 'refused, code=' + Number((answer.error || {}).code);
  const all = answer.result.rateLimitsByLimitId || { limit: answer.result.rateLimits }, out = [];
  Object.keys(all).forEach((id, n) => ['primary', 'secondary'].forEach(kind => {
    const w = (all[id] || {})[kind];
    if (w) out.push('limit_' + (n + 1) + ' ' + kind + ' used_percent=' + Number(w.usedPercent) + ' window_minutes=' +
      Number(w.windowDurationMins) + ' resets_at=' + Number(w.resetsAt));
  }));
  return out.join('; ') || 'answered, with no window in it';
}
const rectangle = r => [r.x, r.y, r.w, r.h].map(Math.round).join(',');
// "x,y,w,h" of our items (and the open panel), or "blocked" when anything else on screen would be in it.
function area(pid, withPanel) {
  const all = windows(), own = ownItems(all), panel = withPanel ? panelWindow(all, pid) : null;
  if (!own.length || (withPanel && !panel)) return 'none';
  const r = join(panel ? own.concat([panel]) : own);
  const meets = w => w.x < r.x + r.w && r.x < w.x + w.w && w.y < r.y + r.h && r.y < w.y + w.h;
  // Layers 20 to 24 are the Dock, Notification Center and the bar itself: transparent, as wide as the screen.
  // The top one is the mouse pointer, which is not in the pictures.
  const other = w => w.pid !== pid && !own.includes(w) && w.layer >= 0 && !(w.layer >= 20 && w.layer < 25) && w.layer < 2147483000;
  return all.some(w => other(w) && meets(w)) ? 'blocked' : rectangle(r);
}
// Under the menu bar of the main display; an alert of the app sits lower.
const panelWindow = (all, pid) => all.find(w => w.pid === pid && w.layer > 0 && w.h > 60 && w.y >= 0 && w.y < 60);
function run(argv) {
  const pid = +argv[1];
  switch (argv[0]) {
    case 'probe': return probe(+argv[1], argv.slice(2));
    case 'displays': return displays();
    case 'can-record': return $.CGPreflightScreenCaptureAccess() ? 'yes' : 'no';
    case 'ask-record': return String($.CGRequestScreenCaptureAccess());
    case 'items': return ownItems(windows()).map(w => w.name).sort().join(' ');
    case 'panel': { const p = panelWindow(windows(), pid); return p ? String(p.id) : ''; }
    case 'limits': return limits(argv[1]);
    case 'area': return area(pid, argv[2] === 'panel');
  }
}
EOF
}

app_pid() {
  [[ $DRY == yes && -z "${MTATS_SESSION_APP:-}" ]] && return
  pgrep -U "$(id -u)" -f "^$APP_EXEC" | head -1
}
APP_CHANGED=no      # yes once this script has quit or started mtats
KEEP_RUNNING=no     # yes when mtats ran before the session, or the person wants it to stay
SETTINGS_BEFORE=""
STARTED=""
quit_app() {
  local pid i
  [[ $DRY == yes ]] && return
  APP_CHANGED=yes
  pid=$(app_pid)
  for i in 1 2 3 4 5 6 7 8 9 10; do
    [[ -n "$pid" ]] && kill "$pid" 2>/dev/null
    pid=$(app_pid); [[ -z "$pid" ]] && return
    [[ $i == 1 ]] || sleep 0.5
  done
}
wait_for_app() { local i; for i in 1 2 3 4 5 6 7 8 9 10; do [[ -n "$(app_pid)" ]] && return; sleep 0.5; done; }
start_app() { # launch arguments; always with `open`, never the binary, so macOS lists mtats as itself
  [[ $DRY == yes ]] && return
  quit_app
  STARTED=$(date '+%Y-%m-%d %H:%M:%S')
  open -n -a "$APP" --args -SUEnableAutomaticChecks '<false/>' "$@"
  wait_for_app
}
stored() { [[ -d "$APP" ]] && defaults read "$BUNDLE_ID" "$@" 2>/dev/null; }
setting() { stored "$1" || echo unset; }
settings() {
  local id disabled=""
  for id in cpu gpu ram network; do [[ "$(setting "widget.$id.enabled")" == 0 ]] && disabled+="$id "; done
  echo "compact=$(setting compactMenuBar) interval=$(setting refreshInterval) switched_off=${disabled:-none}"
}
SWITCH=on # mtats in System Settings, Menu Bar: "asked" once the person is asked to switch it off, "off" once they did
switch_reminder() {
  case "$SWITCH" in
    off) say "" "mtats is still switched OFF in System Settings, Menu Bar: please switch it on again." ;;
    asked) say "" "If you switched mtats off in System Settings, Menu Bar, please switch it on again." ;;
  esac
}
restore_app() { # back to how it was found, and the proof in the file
  local i after changed="nothing" running="not running" switch="not left off"
  if [[ $APP_CHANGED == yes ]]; then
    changed="mtats was quit and started with launch arguments for the layout, which are not stored"
    # A copy that `open` is still starting has no process yet, and would come up after the quit.
    for i in 1 2 3 4 5 6; do [[ -n "$(app_pid)" ]] && break; sleep 0.5; done
    quit_app
    if [[ $KEEP_RUNNING == yes ]]; then
      open -a "$APP"; wait_for_app
      [[ -n "$(app_pid)" ]] || { sleep 2; open -a "$APP"; wait_for_app; }
      [[ -n "$(app_pid)" ]] || say "" "mtats did not start again. Please start it from the Applications folder."
    fi
  fi
  [[ -n "$(app_pid)" ]] && running="running"
  after=$(settings)
  if [[ "$after" == "$SETTINGS_BEFORE" ]]; then after="the same as before"; else after="differ, not by this script: $after"; fi
  [[ $SWITCH == off ]] && switch="LEFT OFF"; [[ $SWITCH == asked ]] && switch="perhaps left off"
  record app-restored "" "stored settings the same as before" "" "changed: $changed; now: $running; switch in System Settings, Menu Bar: $switch; stored settings before: $SETTINGS_BEFORE; after: $after"
}

SYSTEM_SETTINGS="" # who had it open first: "script" or "person"
open_system_settings() {
  local pane=com.apple.MenuBarSettings
  # The 26 address, which 15 gets too, was seen to work on 26.6; the 27 one is what another app ships, and a wrong one opens General.
  [[ "$(sw_vers -productVersion)" =~ ^(15|26)\. ]] && pane=com.apple.ControlCenter-Settings.extension
  if pgrep -U "$(id -u)" -x "System Settings" >/dev/null; then SYSTEM_SETTINGS=person
  else SYSTEM_SETTINGS=script; fi
  say "" "The script opens System Settings now."; sleep 1
  open "x-apple.systempreferences:$pane"
}
close_system_settings() {
  local pid
  if [[ $SYSTEM_SETTINGS == script ]]; then
    for pid in $(pgrep -U "$(id -u)" -x "System Settings"); do kill "$pid" 2>/dev/null; done
    say "" "System Settings, which this script opened, is closed."
  elif [[ $SYSTEM_SETTINGS == person ]]; then say "" "System Settings was open before the session, so it is left open."; fi
  SYSTEM_SETTINGS=""
}

menu_bar_host() { # the system process that draws the items: MenuBarAgent from macOS 27, Control Center before
  local name pid
  for name in MenuBarAgent ControlCenter; do
    pid=$(pgrep -U "$(id -u)" -x "$name" | head -1)
    [[ -n "$pid" ]] && { echo "$name=$pid"; return; }
  done
  echo "menu-bar-host=0"
}
items_on_screen() {
  if [[ $DRY == yes ]]; then echo "not looked at in a dry run"
  elif [[ $CAN_RECORD != yes ]]; then echo "not readable without the screen recording permission"
  else helper 15 items | grep . || echo "none found by name"; fi
}
probe() { # id, what is running, process=pid...
  local id="$1" what="$2" out line name pid
  shift 2
  # Into a file, not $(...): the shell could not be interrupted until the measurement had ended.
  helper $(( WINDOW + 30 )) probe "$WINDOW" "$@" > "$TMP/probe.txt"
  out=$(cat "$TMP/probe.txt")
  # Without the kernel counters, `top` still gives CPU (it may read every process) and idle wakeups.
  for line in "$@"; do
    name="${line%=*}"; pid="${line##*=}"
    if [[ "$pid" -gt 0 ]] && ! grep -q "^$name [cw]" <<<"$out"; then
      limit $(( WINDOW + 30 )) top -l 2 -s "$WINDOW" -pid "$pid" -stats cpu,idlew,time > "$TMP/top.txt" 2>/dev/null
      out+=$'\n'"$name top: $(tail -1 "$TMP/top.txt" | awk '{ print "cpu_percent=" $1 " idle_wakeups_total=" $2 " cpu_time=" $3 }')"
    fi
  done
  [[ $DRY == yes ]] && what+=" (dry run: nothing was started or quit, the numbers are of whatever was running)"
  record "$id" "" "" "" "$what; mtats items on screen: $(items_on_screen); load $(sysctl -n vm.loadavg | tr -d '{}' | xargs); $(grep . <<<"$out" | paste -s -d '|' - | sed 's/|/ | /g')"
}
own() { echo "mtats=$(app_pid | grep . || echo 0)"; }

log_lines() { # what the menu bar host and mtats logged about mtats since the last start, or in 5 minutes
  local file="$TMP/log.txt" since=(--last 5m)
  [[ -n "$STARTED" ]] && since=(--start "$STARTED")
  [[ $DRY == yes && -e "$TMP/lines.txt" ]] && return # nothing was restarted, so nothing new to read
  limit 45 log show "${since[@]}" --style compact --predicate \
    "eventMessage CONTAINS \"$BUNDLE_ID\" AND (process == \"MenuBarAgent\" OR process == \"ControlCenter\" OR process == \"mtats\")" \
    > "$file" 2>&1
  grep -E '^[0-9]{4}-' "$file" > "$TMP/lines.txt" || true
}
log_summary() {
  echo "lines=$(grep -c . "$TMP/lines.txt") blocked_list_lines=$(grep -ciE 'block(ed)? ?list' "$TMP/lines.txt")" \
    "compact_item_lines=$(grep -c 'mtats\.compact' "$TMP/lines.txt")"
}
log_excerpt() { # a line for each item with its state, and any that says an item is blocked
  {
    grep -iE 'block(ed)? ?list' "$TMP/lines.txt" | head -3
    grep -F 'Host properties initialized' "$TMP/lines.txt" | head -8
  } > "$TMP/excerpt.txt"
  [[ -s "$TMP/excerpt.txt" ]] || head -3 "$TMP/lines.txt" > "$TMP/excerpt.txt" # another macOS may word it otherwise
  attach < "$TMP/excerpt.txt"
}

SHARE=""
find_share() { # the folder of the newest VM_FILE, if that was written in the last 14 days
  local file written newest=$(( $(date +%s) - 14 * 86400 ))
  SHARE=""
  while IFS= read -r file; do
    [[ -f "$file" ]] || continue
    written=$(stat -f %m "$file") || continue
    (( written >= newest )) && { newest=$written; SHARE=$(dirname "$file"); }
  done < <(
    printf '%s\n' "$SHARES"/*/"$VM_FILE" "$SHARES"/*/*/"$VM_FILE"
    limit 10 mdfind -name "$VM_FILE" 2>/dev/null | grep "/$VM_FILE\$")
}

TMP=""; OUT=""; FILES=(); TTY_MODE=""
END=""    # "complete" or "stopped early", once the answers file is closed
COPIED="" # what became of the copy: yes, no, failed, nowhere; empty when it was not offered
COMPARE_WAS_RUNNING=""; COMPARE_STARTED="" # its path if this script quit it, its process if it started it
stoppable() { trap 'exit 130' INT; trap 'exit 131' QUIT; trap 'exit 143' TERM HUP; }
unstoppable() { trap '' INT QUIT TERM HUP; }

wrap_up() { # how it ended: stops what still runs, puts everything back and closes the answers file, once
  local pid
  [[ -z "$END" ]] || return
  unstoppable; END="$1" # in this order: a signal in between would end the script with nothing put back
  for pid in $(jobs -p); do stop "$pid"; done
  [[ -n "$TMP" ]] && pkill -f "$TMP/" # a measurement or a recording that is still going
  stop_codex
  [[ -n "$SETTINGS_BEFORE" ]] && restore_app
  [[ -n "$COMPARE_WAS_RUNNING" ]] && open -a "$COMPARE_WAS_RUNNING"
  [[ -n "$COMPARE_STARTED" ]] && quit_compared "$COMPARE_STARTED"
  close_system_settings
  switch_reminder
  [[ -n "$OUT" ]] && printf '\nend: %s\n' "$END" >> "$OUT"
}
offer_copy() { # only with a y, and only when the answers file is complete
  local file
  [[ $DRY == no ]] || return 0
  find_share
  [[ -n "$SHARE" ]] || { COPIED=nowhere; return; }
  say "" "The answers are complete, in $OUT" "You can open that file and read it before you answer the last question."
  ask_key "Copy the answers${FILES[0]+ and the pictures} to $SHARE, where the agents can read them?"
  [[ $KEY == y ]] || { COPIED=no; return; }
  unstoppable; COPIED=yes
  for file in "$OUT" ${FILES[@]+"${FILES[@]}"}; do limit 60 cp -n "$file" "$SHARE/" 2>/dev/null || COPIED=failed; done
}
last_words() {
  local folder names
  [[ -n "$OUT" ]] || return
  folder=$(dirname "$OUT"); names=$(basename "$OUT" .txt)
  if [[ $END == complete ]]; then say "" "The answers are in $OUT"; else say "" "Stopped early. The answers so far are in $OUT"; fi
  case "$COPIED" in
    yes) say "They were copied to $SHARE" ;;
    no) say "Nothing was copied: everything stays in $folder." ;;
    failed) say "Not everything could be copied to $SHARE. It is all still in $folder, in the files that start with \"$names\"." ;;
    nowhere) say "Nothing was copied: no folder shared with a virtual machine was found. To hand the answers over, drag the files that start with \"$names\" into that folder." ;;
    *) say "Nothing was copied." ;;
  esac
}
finish() {
  exec 1>&5
  trap - EXIT; unstoppable
  IFS=$' \t\n' # Control-C during `IFS= read` leaves it empty in bash 3.2
  [[ -n "$TTY_MODE" ]] && stty "$TTY_MODE" <&3 2>/dev/null # and the terminal without an echo
  wrap_up "stopped early"
  last_words
  [[ -n "$TMP" ]] && rm -rf "$TMP"
}

begin() {
  if [[ $DRY == no ]]; then
    { exec 3</dev/tty; } 2>/dev/null || { say "Please run this in a Terminal window." >&2; exit 1; }
    TTY_MODE=$(stty -g <&3)
    if [[ ! -d "$APP" ]]; then
      say "mtats is not in the Applications folder. Drag it there from the disk image, start it, then paste the line again." >&2; exit 1
    fi
    if [[ -n "$(pgrep -U "$(id -u)" -x mtats)" && -z "$(app_pid)" ]]; then
      say "The mtats that is running is not the one in the Applications folder. Quit it, start that one, then paste the line again." >&2; exit 1
    fi
  fi
  TMP=$(mktemp -d) || exit 1
  trap finish EXIT; stoppable
  write_helper
  if [[ $DRY == yes ]]; then say "mtats session $SESSION, dry run: nothing is asked, started, quit, opened or recorded."
  else
    say "mtats session $SESSION. Answer with one key: y (yes), n (no) or s (skip). Control-C stops." \
        "If a key does nothing, click this window first."
  fi
}
open_answers() {
  local name version dir
  name="mtats-session-$SESSION-$(date +%Y-%m-%d-%H%M%S)"; [[ $DRY == yes ]] && name+="-dry-run"
  announce "" "If macOS asks whether this window may use the Desktop folder, click Allow."
  for dir in "$HOME/Desktop" "$HOME"; do
    [[ -d "$dir" && ! -e "$dir/$name.txt" ]] || continue
    limit 60 touch "$dir/$name.txt" 2>/dev/null && { OUT="$dir/$name.txt"; break; }
  done
  [[ -n "$OUT" ]] || { say "Could not write a file on the Desktop. Please paste the line again." >&2; exit 1; }
  version="$(sw_vers -productVersion) ($(sw_vers -buildVersion))"
  {
    echo "mtats session $SESSION | $(sysctl -n hw.model) | $(sysctl -n machdep.cpu.brand_string) | macOS $version | $(helper 15 displays | grep . || echo 'notch: unknown | external displays: unknown')"
    echo "dry run: $DRY | window: $WINDOW s | started $(date '+%Y-%m-%d %H:%M')"
  } >> "$OUT"
}

precheck() {
  local where="not installed" pid parent started="not running" beta=off managers
  SETTINGS_BEFORE=$(settings)
  if [[ -d "$APP" ]]; then
    where="version=$(defaults read "$APP/Contents/Info" CFBundleShortVersionString 2>/dev/null) build=$(defaults read "$APP/Contents/Info" CFBundleVersion 2>/dev/null)"
    if [[ "$APP" == /Applications/* ]]; then where+=" in=/Applications"; else where+=" in=another-folder"; fi
    # A browser marks what it downloads, and a drag out of the disk image keeps the mark.
    if xattr -p com.apple.quarantine "$APP" >/dev/null 2>&1; then where+=" downloaded=yes"; else where+=" downloaded=no-mark"; fi
    if codesign --verify "$APP" 2>/dev/null; then where+=" signature=valid"; else where+=" signature=not-valid"; fi
  fi
  record app-install "" "installed from the disk image into /Applications" "" "$where"

  pid=$(app_pid)
  if [[ $DRY == yes && -z "${MTATS_SESSION_APP:-}" ]]; then started="not looked at in a dry run"
  elif [[ -n "$pid" ]]; then
    KEEP_RUNNING=yes
    parent=$(ps -o ppid= -p "$pid" | tr -d ' ')
    # Finder, `open` and a login item all go through launchd. A direct start from a shell does not, and then
    # macOS can file mtats under the terminal in its Menu Bar list.
    if [[ "$parent" == 1 ]]; then started="running, started by Finder, open or login"; else started="running, started by another program"; fi
    started+=", for $(ps -o etime= -p "$pid" | tr -d ' ')"
  elif [[ $DRY == no ]]; then
    say "" "mtats is not running, so the script starts it now."
    APP_CHANGED=yes; open -a "$APP"; wait_for_app; sleep 3
    started="was not running, started by this script with open"
    ask_key "Shall mtats stay on after the session?"
    [[ $KEY == y ]] && KEEP_RUNNING=yes
    started+=", stay on afterwards: $KEEP_RUNNING"
  fi
  record app-start "" "started from Finder or with open" "" "$started"

  # With the beta setting on, this Mac gets every release candidate by itself.
  [[ "$(setting updateChannel)" == beta ]] && beta=on
  record app-settings "" "beta_updates=on" "" "beta_updates=$beta $SETTINGS_BEFORE items_marked_hidden=$(stored | grep -cE 'NSStatusItem Visible.* = 0;')"

  managers=$(ps -axo comm= | sed 's#.*/##' | grep -xE "$MANAGERS" | sort -u | paste -s -d ',' -)
  record menubar-managers "" "none running" "" "${managers:-none running}"

  log_lines
  record host-log "" "no blocked_list_lines" "" "last 5 minutes, before anything was touched: $(log_summary)"
  [[ -s "$TMP/lines.txt" ]] || head -2 "$TMP/log.txt" | attach
  log_excerpt

  [[ $DRY == yes ]] || open_system_settings
  ask menubar-switch y "In System Settings, choose Menu Bar on the left and scroll down to the list of apps. Is mtats switched on there?"
}

CAN_RECORD=no # the permission of macOS; names of items and pictures need it too
RECORD=""     # "yes", or why the fourth measurement runs without a recording
# Records the whole screen until stop_recorder. Stopping it this way leaves no film on the disk. Its own time
# limit is not used: that counts frames, so on a still screen it never comes.
RECORDER=""
start_recorder() { screencapture -x -v "$TMP/film.mov" </dev/null >/dev/null 2>&1 & RECORDER=$!; sleep 3; }
stop_recorder() { # fails when it was no longer recording
  local ran=0
  stop "$RECORDER" || ran=1
  RECORDER=""; rm -f "$TMP/film.mov"
  return $ran
}
recording_permission() { # first of all, because a new permission needs a new start of Terminal
  if [[ $DRY == yes ]]; then RECORD="recording skipped: dry run"; return; fi
  CAN_RECORD=$(helper 15 can-record | grep -x yes || echo no)
  if [[ $CAN_RECORD == no ]]; then
    ask_key "macOS does not let Terminal record the screen. The session works without it, but one measurement then runs without a recording$([[ $SESSION == b ]] && echo ' and no pictures are taken'). Do you want to allow it now?"
    if [[ $KEY == y ]]; then
      say "" "macOS now asks for it in a window of its own."
      helper 60 ask-record >/dev/null
      say "In System Settings, under Screen & System Audio Recording, switch on Terminal. Then quit Terminal, open it again and paste the line again." \
          "This run stops here. Nothing was recorded and no file was written."
      exit 0
    fi
    RECORD="recording skipped: no permission"; return
  fi
  say "" "One measurement near the end shows what mtats costs while the screen is recorded. For it the script records the" \
    "WHOLE SCREEN, not only mtats, for about $(( WINDOW + 5 )) seconds, while you are asked to leave the Mac alone. Before that it" \
    "records the whole screen for 3 seconds, right after this question, to see that it works. Each film stays in a" \
    "temporary folder on this Mac ($TMP) and is deleted when its step ends."
  ask_key "May it record the whole screen for this? (n or s: it measures without a recording)"
  if [[ $KEY != y ]]; then RECORD="recording skipped: the person did not want it"; return; fi
  start_recorder
  if stop_recorder; then RECORD=yes; say "It works. That film is deleted."
  else CAN_RECORD=no; RECORD="recording skipped: it did not work when tried"; say "It does not work here, so nothing is recorded."; fi
}

steps() {
  # The first question comes before the first restart, so that it is about the start the person made.
  ask s1-items-appear y "Look at the right end of the menu bar. Do you see mtats there (processor, memory, network)?" "items on screen: $(items_on_screen)"
  [[ $SESSION == b ]] && ask first-run-window y "When this mtats started for the first time, did a small window ask \"Can you see it in your menu bar?\""

  announce "" "From here on the script quits mtats and starts it again a few times. Its items vanish for a moment each time." \
    "The first time is now."
  [[ $DRY == yes ]] || sleep 3
  start_app "${NORMAL[@]}"
  ask s1-separate-items y "mtats was started again in its normal layout. Do you see several separate mtats items?"
  log_lines
  ask s3-click-opens y "Click the processor item. Does a panel open under it?"
  ask s3-second-click-closes y "Click the same item again. Does the panel close?"
  ask s3-second-long-closes y "Open it again, then click the item and hold the button for a second. Does the panel close and stay closed?"
  ask s3-other-item-closes y "Open the panel again, then click another mtats item. Does the panel close?"
  ask s3-click-outside-closes y "With a panel open, click in this window. Does the panel close?"
  ask s4-overflow-arrow "n, unless the bar is full" "Does the menu bar show an arrow that hides items, with mtats behind it?"
  ask s5-return-opens y "Press Control-F8 (on some keyboards fn-Control-F8), go to an mtats item with the arrow keys, press Return. Does its panel open?"

  start_app "${COMPACT[@]}"
  ask compact-visible y "mtats was started again in its compact layout. Do you see one single item with all the numbers?"
  ask s3-compact-click-opens y "Click the memory number in it. Does a panel open?"
  ask s5-compact-return-opens y "Close it, press Control-F8, go to the mtats item, press Return. Does a panel open?"

  if [[ $SESSION == a ]]; then
    # Without the layout argument, so that "Automatic" and the person's own choice count.
    start_app
    ask s8-notch-automatic "y on a Mac whose only display has a notch" "mtats was started again with your own settings. With \"Automatic\" in its Settings, on a display with a notch: is there one item, in sight?"
    ask s8-menubar-pane y "In mtats' Settings, click \"Open Menu Bar Settings…\". Does System Settings open at Menu Bar, with mtats in a list of apps?"
    ask s8-mirrored-display "s without a second display" "With a second display mirrored (s if you have none): does mtats still show?"
    ask s8-upgrade y "If this Mac ran 0.2.0 with one widget switched off and compact on: did the one item stay after the update, and every item after \"One item for each\" with the widget on again? (s if not)"
  fi

  SWITCH=asked
  ask_key "One switch to try: turn mtats OFF in System Settings, Menu Bar. Press y when it is off, or s to skip this."
  if [[ $KEY == y ]]; then
    SWITCH=off
    start_app; say "Wait 15 seconds."; sleep 15
    log_lines
    ask s7-switched-off n "mtats was started again. Is any mtats item in the menu bar?" "since the restart: $(log_summary)"
    log_excerpt
    ask s7-switched-on y "Now switch mtats ON again in the same place. Are the items back?"
    if [[ $KEY == y ]]; then SWITCH=on; else switch_reminder; fi
  else
    SWITCH=on
    record s7-switched-off "With mtats switched off in System Settings, Menu Bar, and started again: is any item in the menu bar?" n s
    record s7-switched-on "With mtats switched on again: are the items back?" y s
  fi
}

# The tool's own documented status call, over its standard input and output: say hello, wait for the answer,
# ask for the limits, wait, close. Only percent used, window length and reset time are kept. The tool asks its
# own server, as it does when the person uses it; this script reads no sign-in and sends nothing itself.
stop_codex() { # it ends when its input closes; make sure, also after Control-C
  local pid
  pid=$(cat "$TMP/codex.pid" 2>/dev/null) || return
  stop "$pid"; rm -f "$TMP/codex.pid"
}
codex_status() {
  local bin="" out="$TMP/codex.txt" candidate pid i
  for candidate in "$(type -P codex)" /opt/homebrew/bin/codex /usr/local/bin/codex "$HOME/.local/bin/codex"; do
    [[ -x "$candidate" ]] && { bin="$candidate"; break; }
  done
  [[ -n "$bin" ]] || { echo "not run: no codex command found"; return; }
  : > "$out"
  # shellcheck disable=SC2094  # reading the answers while they arrive is the point
  {
    echo '{"method":"initialize","id":0,"params":{"clientInfo":{"name":"mtats-session","title":"mtats session","version":"1"}}}'
    for (( i = 0; i < 40; i++ )); do grep -q '"id": *0' "$out" && break; sleep 0.25; done
    echo '{"method":"initialized","params":{}}'
    echo '{"method":"account/rateLimits/read","id":1}'
    for (( i = 0; i < 80; i++ )); do grep -q '"id": *1' "$out" && break; sleep 0.25; done
  } 2>/dev/null | "$bin" app-server > "$out" 2>/dev/null &
  pid=$!; echo "$pid" > "$TMP/codex.pid"
  for (( i = 0; i < 140; i++ )); do kill -0 "$pid" 2>/dev/null || break; sleep 0.25; done
  stop_codex
  helper 15 limits "$out" | grep . || echo "no answer from the status call"
}
codex_question() {
  local question="Optional: do you use Codex on this Mac and are you signed in? With y the script runs its status call once. (Return skips)"
  ask_key "$question" s
  if [[ $KEY == y ]]; then record codex "$question" "none, optional" y "$(codex_status)"
  else record codex "$question" "none, optional" "$KEY" "not run"; fi
}

agent_snapshot() {
  local question="Click mtats and look for your coding agent's limits in the panel. Do you see them?" files=() file newest="" stream denied refusal='deny\(|Refusing|authValue=0'
  for file in "$SNAPSHOT_DIR"/*.json; do
    [[ -f "$file" ]] || continue
    files+=("$file"); [[ -z "$newest" || "$file" -nt "$newest" ]] && newest="$file"
  done
  if [[ -z "$newest" ]]; then record agent-snapshot "$question" y s "not asked, no snapshot file on this Mac"; return; fi
  if [[ $DRY == yes ]]; then record agent-snapshot "$question" y s "files=${#files[@]}, not read in a dry run"; return; fi
  # The log is open before mtats starts and reads the file, so a refusal cannot be missed.
  log stream --style compact --predicate \
    "(process == \"tccd\" AND eventMessage CONTAINS \"$BUNDLE_ID\") OR (eventMessage CONTAINS \"mtats\" AND eventMessage CONTAINS \"deny(\")" \
    > "$TMP/stream.txt" 2>&1 &
  stream=$!
  sleep 2; start_app
  ask_key "$question"
  sleep 2; kill "$stream" 2>/dev/null; wait "$stream" 2>/dev/null
  grep -E '^[0-9]{4}-' "$TMP/stream.txt" > "$TMP/lines.txt"
  denied=$(grep -cE "$refusal" "$TMP/lines.txt")
  record agent-snapshot "$question" "y, and denied=0" "$KEY" "files=${#files[@]} newest_age_s=$(( $(date +%s) - $(stat -f %m "$newest") )) newest_bytes=$(stat -f %z "$newest") log_lines=$(grep -c . "$TMP/lines.txt") denied=$denied"
  grep -E "$refusal" "$TMP/lines.txt" | head -5 | attach
}

vm_file() {
  local question="Is a virtual machine running on this Mac now, with a folder it shares with the Mac?" start i found="no fresh file within 60 s"
  ask_key "$question"
  if [[ $KEY == y ]]; then
    find_share
    if [[ -z "$SHARE" ]]; then found="shared folder not found"
    else
      say "Looking for a file from the virtual machine, up to 60 seconds."
      start=$(date +%s)
      for (( i = 0; i <= 60; i++ )); do
        if [[ -r "$SHARE/$VM_FILE" && $(stat -f %m "$SHARE/$VM_FILE" 2>/dev/null || echo 0) -ge $start ]]; then
          found="fresh file after $(( $(date +%s) - start )) s, bytes=$(stat -f %z "$SHARE/$VM_FILE")"; break
        fi
        sleep 1
      done
    fi
    record vm-file "$question" "y, and a fresh file within 60 s" y "$found"
  else record vm-file "$question" "y, and a fresh file within 60 s" "$KEY" "not run"; fi
}

shot() { # name, screencapture arguments...
  local file="${OUT%.txt}-$1"
  shift
  limit 60 screencapture -x "$@" "$file" >/dev/null 2>&1
  if [[ -s "$file" ]]; then FILES+=("$file"); SHOTS+="${file##*/} "; else SHOTS+="(${file##*-} failed) "; fi
}
SHOTS=""
shot_items() { # name: only when nothing but our items is in the crop
  local at; at=$(helper 15 area "$(app_pid)")
  if [[ "$at" == *,* ]]; then shot "$1" -R "$at"; else SHOTS+="($1 not taken: ${at:-no answer}) "; fi
}
captures() {
  local panel="" i at question="Three pictures and a film of ten seconds, of mtats in the menu bar and its panel only, for its web page. They stay next to the answers. Is the top right corner of the screen free of other windows and icons? (n takes none)"
  if [[ $CAN_RECORD == no || $DRY == yes ]]; then
    record captures "$question" "y, three pictures and one film" s "not taken: $([[ $DRY == yes ]] && echo 'dry run' || echo 'no screen recording permission')"; return
  fi
  ask_key "$question"
  if [[ $KEY == y ]]; then
    # No public address in a picture. The local one can be in a panel that lists the network: see the record.
    start_app "${COMPACT[@]}" "${NO_LOOKUP[@]}"; sleep 5; shot_items compact.png
    start_app "${NORMAL[@]}" "${NO_LOOKUP[@]}"; sleep 5; shot_items normal.png
    # Memory: its panel holds no network address, and is wide enough to reach under a neighbour of the last item.
    say "Now click the memory item and leave the panel open until this window says so. The pictures are taken by themselves."
    for (( i = 0; i < 60; i++ )); do panel=$(helper 10 panel "$(app_pid)"); [[ -n "$panel" ]] && break; sleep 0.5; done
    if [[ -n "$panel" ]]; then
      sleep 1; shot panel.png -o -l"$panel" # the panel's own pixels, without what is behind it
      at=$(helper 15 area "$(app_pid)" panel)
      if [[ "$at" != *,* ]]; then SHOTS+="(film without the panel: ${at:-no answer}) "; at=$(helper 15 area "$(app_pid)"); fi
      # The time limit works here: the numbers in the picture change every second or two.
      if [[ "$at" == *,* ]]; then shot clip.mov -v -V 10 -R "$at"; else SHOTS+="(clip.mov not taken: ${at:-no answer}) "; fi
      say "Done, you can close the panel."
      SHOTS+="(before use, check the panel in them for a local network address) "
    else SHOTS+="(panel.png and clip.mov not taken: no panel opened) "; fi
  fi
  record captures "$question" "y, three pictures and one film" "$KEY" "$(xargs <<<"${SHOTS:-none taken}")"
}

COMPARE=""
compare_question() { # one line of the table that is installed and that the person has set up; asked once
  local line name path
  while IFS= read -r line <&4; do
    IFS='|' read -r name path _ <<<"$line"
    [[ -d "$path" ]] || continue
    ask_key "$name is on this Mac. For a fair comparison set it to processor, graphics, memory and network only, each every 2 seconds. The script then quits and starts it. Is it ready?"
    [[ $KEY == y ]] && COMPARE="$line"
    return
  done 4<<<"$COMPARE_TABLE"
}
quit_compared() { local pid; for pid in $(pgrep -U "$(id -u)" -x "$1"); do kill "$pid"; done; }

windows() {
  local host name path process count=4
  [[ -n "$COMPARE" ]] && count=6
  IFS='|' read -r name path process <<<"$COMPARE"
  if [[ $DRY == yes ]]; then say "Four short measurements of what is running now."
  else
    say "" "The questions about mtats are over. Hands off for about $(( (count * (WINDOW + SETTLE + 3) + 59) / 60 )) minutes: please do not touch the Mac. mtats is quit and" \
      "started a few more times, and the display stays on."
    [[ $RECORD == yes ]] && say "In measurement 4 the WHOLE SCREEN is recorded for about $(( WINDOW + 5 )) seconds, as you allowed. The film is deleted right after."
    say "You can walk away now. At the end a last question may wait here: whether the answers may be copied."
    caffeinate -d -i -w $$ & # a sleeping display would stop what is measured; ends with this script
  fi
  [[ $SWITCH == on ]] && close_system_settings # else the person still needs it
  if [[ -n "$COMPARE" && -n "$(pgrep -U "$(id -u)" -x "$process")" ]]; then COMPARE_WAS_RUNNING="$path"; quit_compared "$process"; fi

  host=$(menu_bar_host)
  quit_app; sleep "$SETTLE"; say "1 of $count"
  probe s6-probe-app-quit "mtats quit" "$(own)" "$host"
  start_app "${NORMAL[@]}"; sleep "$SETTLE"; say "2 of $count"
  probe s6-probe-normal "normal layout" "$(own)" "$host"
  start_app "${COMPACT[@]}"; sleep "$SETTLE"; say "3 of $count"
  probe s6-probe-compact "compact layout" "$(own)" "$host"
  start_app "${NORMAL[@]}"; sleep "$SETTLE"
  if [[ $RECORD == yes ]]; then
    say "4 of $count, the whole screen is recorded"
    start_recorder
    probe s6-probe-recording "normal layout, screen recording on" "$(own)" "$host"
    if stop_recorder; then echo "the recording ran through the whole window"
    else echo "the recording failed, so this window had none"; fi | attach
  else
    say "4 of $count"
    probe s6-probe-recording "normal layout, $RECORD" "$(own)" "$host"
  fi

  [[ -n "$COMPARE" ]] || return 0
  start_app "${NORMAL[@]}" "${FOUR_MODULES[@]}"; sleep "$SETTLE"; say "5 of $count"
  probe compare-mtats "mtats, four modules every 2 s" "$(own)" "$host"
  quit_app; [[ -n "$COMPARE_WAS_RUNNING" ]] || COMPARE_STARTED="$process"
  open -a "$path"; COMPARE_WAS_RUNNING=""; sleep "$(( SETTLE + 3 ))"; say "6 of $count"
  probe "compare-$name" "$name $(defaults read "$path/Contents/Info" CFBundleShortVersionString 2>/dev/null), four modules every 2 s as set by the person" \
    "$name=$(pgrep -U "$(id -u)" -x "$process" | head -1 | grep . || echo 0)" "$host"
  [[ -n "$COMPARE_STARTED" ]] && quit_compared "$COMPARE_STARTED"; COMPARE_STARTED=""
}

# The founder's look before a stable release: four questions, each no asked once more. No restart, no measurement.
look_ask() { # id, question
  ask "$1" y "$2"
  [[ "$KEY" == n ]] && ask "$1-again" y "Once more: $2"
}
newest_release() {
  limit 30 curl -fsSL "https://api.github.com/repos/marvinmarnold/mtats/releases?per_page=1" 2>/dev/null |
    sed -n 's/.*"tag_name": *"v\([^"]*\)".*/\1/p' | head -1
}
look_mode() {
  local installed newest="not asked in a dry run" motion
  open_answers
  SETTINGS_BEFORE=$(settings)
  installed=$(defaults read "$APP/Contents/Info" CFBundleShortVersionString 2>/dev/null)
  [[ $DRY == yes ]] || newest=$(newest_release)
  motion=$(defaults read com.apple.universalaccess reduceMotion 2>/dev/null)
  record look-build "" "the newest release candidate" "" "installed=${installed:-unknown} newest=${newest:-unknown} reduce_motion=${motion:-unset}"
  say "" "Installed: mtats ${installed:-unknown}."
  if [[ $DRY == no && "$installed" != "$newest" ]]; then
    say "The newest is ${newest:-not readable (is the Mac online?)}. Click \"Update available\" in mtats' panel or Settings" \
        "(or \"Check for Updates…\"), then Install. When mtats is back, paste the line again."
    wrap_up "stopped early"; return
  fi
  look_ask look-items "Are mtats' items in the menu bar? If not, does opening mtats again show Settings with the help row?"
  look_ask look-click-opens "Click an mtats item. Does the panel open?"
  look_ask look-second-click "Click the same item again. Does the panel close?"
  look_ask look-click-elsewhere "Open it once more, then click somewhere else. Does the panel close?"
  wrap_up complete
  stoppable
  offer_copy
}

# main: nothing above does more than read this Mac's names. The test loads it without what follows.
begin
if [[ $SESSION == look ]]; then look_mode; exit 0; fi
recording_permission
open_answers
precheck
steps
# Everything that needs the person comes before the long measurement, so that they can walk away from it.
if [[ $SESSION == a ]]; then codex_question; else agent_snapshot; vm_file; captures; compare_question; fi
ask wrong-key n "Did you press a wrong key anywhere? (y puts a note in the answers)"
windows
wrap_up complete
stoppable
offer_copy
