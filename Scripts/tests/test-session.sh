#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# The session script: two dry runs, and its functions on a pseudo-terminal with keys pressed. The script itself
# runs only with --dry-run. Whatever could reach an app, the screen, the system log or the preferences of the
# real mtats is a stand-in here, so this is safe on any Mac. Run with /bin/bash because that (3.2) is what the
# script meets on a stock Mac.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SCRIPT="$ROOT/Scripts/session.sh"
fail() { echo "  $*" >&2; exit 1; }
T=$(mktemp -d)
cleanup() { # what a failed test leaves running ends before its folder goes
  local pids; pids=$(jobs -p)
  # shellcheck disable=SC2086  # one word per process
  [[ -z "$pids" ]] || { pkill -KILL -f "$T/" || true; kill $pids 2>/dev/null || true; wait; } 2>/dev/null # expect ignores a mere stop
  rm -rf "$T"
}
trap cleanup EXIT

# Stand-ins. Each writes its name and arguments to $CALLS.
mkdir "$T/bin"
for name in open screencapture caffeinate mdfind log defaults; do
  { echo '#!/bin/sh'; echo "echo \"$name \$*\" >> \"\$CALLS\""; } > "$T/bin/$name"; chmod +x "$T/bin/$name"
done
# shellcheck disable=SC2016  # the stand-in expands it
echo ': > "$CALLS.started.$$"; exec sleep 60' >> "$T/bin/screencapture" # records until it is stopped
# shellcheck disable=SC2016  # the stand-in expands it
echo 'cat "$LOG_LINES"' >> "$T/bin/log"
# Reads files (the app's Info.plist) but no preferences.
# shellcheck disable=SC2016
echo 'case "$2" in /*) exec /usr/bin/defaults "$@" ;; esac; exit 1' >> "$T/bin/defaults"
export PATH="$T/bin:/usr/bin:/bin:/usr/sbin:/sbin" LOG_LINES="$T/log-lines" CALLS="$T/calls"
{
  echo 'Timestamp Ty Process[PID:TID]'
  for i in 1 2 3 4 5 6 7 8 9 10 11 12; do
    echo "2026-01-02 03:04:05.678 Df ControlCenter[1:2] Host properties initialized; (bid:com.mtats.app.session-test-Item-$i) /Users/guest.q/x"
    echo "2026-01-02 03:04:05.678 Df ControlCenter[1:2] on the block list 10.1.2.3 $i"
    echo "2026-01-02 03:04:05.678 Df ControlCenter[1:2] something else $i"
  done
} > "$LOG_LINES"

for args in "" "c --dry-run" "a --dry-run --window" "a --dry-run --window 0" "a --dry-run --window x" "a --bogus"; do
  rc=0
  # shellcheck disable=SC2086  # the words of each case are the arguments
  HOME="$T" MTATS_SESSION_APP="$T/none.app" /bin/bash "$SCRIPT" $args </dev/null >/dev/null 2>&1 || rc=$?
  [[ $rc == 2 ]] || fail "usage error '$args' should exit 2, got $rc"
done

# An app that exists but must not be started: a dry run that launches it leaves the marker behind.
mkdir -p "$T/mtats.app/Contents/MacOS"
printf '#!/bin/sh\ntouch "%s/launched"\n' "$T" > "$T/mtats.app/Contents/MacOS/mtats"
chmod +x "$T/mtats.app/Contents/MacOS/mtats"
cat > "$T/mtats.app/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>com.mtats.app.session-test</string>
  <key>CFBundleShortVersionString</key><string>9.8.7</string>
  <key>CFBundleVersion</key><string>654</string>
</dict></plist>
EOF

dry_run() { # session, app; run in the background, where `exec` makes the script the process to stop
  mkdir -p "$T/$1/Desktop"
  export HOME="$T/$1" MTATS_SESSION_APP="$2" CALLS="$T/$1/calls"
  exec /bin/bash "$SCRIPT" "$1" --dry-run --window 1 </dev/null >"$T/$1/out" 2>&1
}
SECONDS=0
dry_run a "$T/none.app" & a=$!
dry_run b "$T/mtats.app" & b=$!

# The functions of the script, loaded as a dry run and without its last part, then driven as in a real session.
cat > "$T/functions.sh" <<'EOF'
SCRIPT="$1" T="$2" CASE="$3"; HERE="$T/$CASE"; mkdir -p "$HERE/Desktop" "$HERE/shares/vm" "$HERE/found"
export CALLS="$HERE/calls" HOME="$T" MTATS_SESSION_APP="$T/mtats.app"
set -- a --dry-run --window 1
eval "$(sed '/^# main:/,$d' "$SCRIPT")"
eval "real_$(declare -f helper)"; eval "real_$(declare -f unstoppable)"
# Control-C from inside a command that hangs: the signal goes to the whole process group, as the key does.
# shellcheck disable=SC2016  # the inner shell expands it
hang() { exec /bin/sh -c 'echo $$ > "$0"; kill -INT 0; exec /bin/sleep 15' "$HERE/hanging.pid"; }
# start_recorder gives the recorder 3 s to start. Here that is a wait for the stand-in to say that it has: on a loaded
# runner 0.05 s stopped it before it had written its call.
[[ "$CASE" == limit ]] || sleep() {
  local i=0
  if [[ -n "${RECORDER:-}" ]]; then while [[ ! -e "$CALLS.started.$RECORDER" ]] && (( i++ < 100 )); do command sleep 0.05; done; fi
  command sleep 0.05
}
app_pid() { echo 1; }
quit_app() { echo "QUIT"; }; start_app() { echo "START"; }; wait_for_app() { :; }
pgrep() { cat "$HERE/settings.pid" 2>/dev/null; } # System Settings, as far as anything here can tell
pkill() { :; }; osascript() { :; }
helper() { case "$2" in can-record) echo yes ;; items) echo mtats.widget.cpu ;; probe) echo "mtats cpu_ms_per_s=1" ;; esac; }
mdfind() { echo "$HERE/found/$VM_FILE"; }
SHARES="$HERE/shares"
middle() { # in the middle of a session: mtats restarted, its switch off, System Settings open, a recording on
  trap finish EXIT; stoppable
  SETTINGS_BEFORE=$(settings); OUT="$HERE/Desktop/answers.txt"; : > "$OUT"
  APP_CHANGED=yes; KEEP_RUNNING=yes; SWITCH=off; SYSTEM_SETTINGS=script
  command sleep 60 & echo $! > "$HERE/settings.pid"; disown
  start_recorder; echo "$RECORDER" > "$HERE/recorder.pid"
}
finished() { # the answers are complete
  OUT="$HERE/Desktop/answers.txt"; echo first > "$OUT"; FILES=("$HERE/Desktop/answers-panel.png"); echo picture > "${FILES[0]}"
  SYSTEM_SETTINGS=person; command sleep 60 & echo $! > "$HERE/person.pid"; disown
  trap finish EXIT; wrap_up complete; stoppable; offer_copy
}
if [[ "$CASE" == limit ]]; then
  limit 5 true; echo "ended $?"; limit 5 false; echo "failed $?"
  limit 1 /bin/sleep 30; echo "slow $?"
  limit 1 /bin/bash -c 'trap "" TERM; while :; do /bin/sleep 0.2; done'; echo "stubborn $?"
  exit
fi
DRY=no; exec 3</dev/tty; TTY_MODE=$(stty -g <&3); TMP=$(mktemp -d "$HERE/tmp.XXXXXX")
case "$CASE" in
  keys)
    ask_key "first?"; echo "got <$KEY>"
    ask_key "second?" s; echo "got <$KEY>"
    echo "now early"; command sleep 0.6; ask_key "third?"; echo "got <$KEY>" ;;
  interrupt|quit) middle; ask_key "stop me" ;;
  log) middle; log() { hang; }; log_lines ;; # stopped while the system log is read
  measure) middle; helper() { real_helper "$@"; }; osascript() { hang; }; probe s6 x mtats=1 ;;
  top) middle; helper() { :; }; top() { hang; }; probe s6 x mtats=1 ;; # the helper gave nothing, so `top` measures
  early) # a signal while the end is being written down
    middle; unstoppable() { unstoppable() { real_unstoppable; }; kill -INT $$; real_unstoppable; }; wrap_up complete ;;
  copy-*) # two marker files: the newer one counts, wherever it is
    touch -t "$(date -v-13d +%Y%m%d%H%M)" "$HERE/shares/vm/$VM_FILE"; touch -t "$(date -v-2d +%Y%m%d%H%M)" "$HERE/found/$VM_FILE"
    finished ;;
  stale) touch -t "$(date -v-15d +%Y%m%d%H%M)" "$HERE/found/$VM_FILE"; finished ;;
  record-*) recording_permission; echo "RECORD <$RECORD>"; windows ;;
  switch) # stopped right after the person has switched mtats off
    middle; SWITCH=on; ask() { [[ "$1" != s7-switched-off ]] || kill -INT $$; ask_key "$3"; }; steps ;;
  steps) OUT="$HERE/Desktop/answers.txt"; : > "$OUT"; CAN_RECORD=yes; steps; echo "SWITCH <$SWITCH>" ;;
esac
EOF
# Waits for each text and presses the key next to it (expect wants the braces over several lines); "*" as the text answers every question the same way.
cat > "$T/drive.exp" <<'EOF'
set timeout 20
trap SIG_DFL {INT QUIT} ;# ignored in what a script starts in the background, and inherited
lassign $argv script tmp case
spawn -noecho /bin/bash -c {trap : INT QUIT; mode() { stty -a | tr " " "\n" | grep -xE -e "-?(echo|icanon)"; }; before=$(mode)
  /bin/bash "$1/functions.sh" "$0" "$1" "$2"; rc=$?
  for pid in "$1/$2"/*.pid; do kill -0 "$(cat "$pid")" 2>/dev/null && echo "STILL RUNNING: $pid"; done
  [[ "$(mode)" == "$before" ]] && echo "TERMINAL AS BEFORE"; exit $rc} $script $tmp $case
foreach {text key} [lrange $argv 3 end] {
  if {$text eq "*"} {
    expect {
      -ex {[y/n/s] } { send -- $key; exp_continue }
      eof { exit [lindex [wait] 3] }
      timeout { exit 99 }
    }
  }
  expect {
    -ex $text { after 400; send -- $key }
    eof { exit 98 }
    timeout { exit 99 }
  }
}
expect {
  eof {}
  timeout { exit 99 }
}
exit [lindex [wait] 3]
EOF
drive() { # case, then text and key in turn
  local rc=0
  mkdir -p "$T/$1"
  /usr/bin/expect -f "$T/drive.exp" "$SCRIPT" "$T" "$@" > "$T/$1/screen" 2>&1 < /dev/null || rc=$?
  tr -d '\r' < "$T/$1/screen" > "$T/$1/text"; echo "exit $rc" >> "$T/$1/text"
}
drive keys 'first?  [y/n/s]' $'xq\ry' 'second?  [y/n/s]' $'\r' 'now early' n 'third?  [y/n/s]' y &
drive interrupt 'stop me  [y/n/s]' $'\003' &
drive quit 'stop me  [y/n/s]' $'\034' &
drive copy-yes '[y/n/s]' y &
drive copy-no '[y/n/s]' n &
drive copy-stop '[y/n/s]' $'\003' &
drive stale &
drive record-yes '[y/n/s]' y &
drive record-no '[y/n/s]' n &
drive steps '*' y &
drive switch '*' y &
drive log &
drive early &
timed() { local from=$SECONDS; drive "$1"; echo $(( SECONDS - from )) > "$T/$1/took"; }
timed measure &
timed top &
mkdir "$T/limit"; /bin/bash "$T/functions.sh" "$SCRIPT" "$T" limit > "$T/limit/text" 2>/dev/null &

while [[ -n "$(jobs -pr)" ]]; do
  (( SECONDS < 55 )) || fail "still going after 55 s: $(jobs -r | cut -c 1-200)"
  sleep 0.2
done
mkdir -p "$T/lk/Desktop"
HOME="$T/lk" MTATS_SESSION_APP="$T/mtats.app" CALLS="$T/lk/calls" /bin/bash "$SCRIPT" look --dry-run </dev/null >"$T/lk/out" 2>&1 || fail "look: $(tail -5 "$T/lk/out")"
[[ "$(sed -n 's/^step: //p' "$T/lk/Desktop"/* | grep -c '^look-')" == 5 ]] || fail "look: not the build and four questions: $(cat "$T/lk/out"; ls "$T/lk/Desktop"; cat "$T/lk/Desktop"/*)"
if grep -q '^curl \|^open ' "$T/lk/calls"; then fail "look: a dry run asked the net or opened something"; fi
wait "$a" || fail "session a exited non-zero: $(tail -5 "$T/a/out")"
wait "$b" || fail "session b exited non-zero: $(tail -5 "$T/b/out")"
[[ ! -e "$T/launched" ]] || fail "a dry run started the app"
for s in a b; do # the log is read once; reading an Info.plist is the only other call
  grep -vE '^defaults read /' "$T/$s/calls" | grep -v '^defaults read com.mtats.app.session-test' > "$T/$s/other" || true
  [[ "$(grep -c '^log show ' "$T/$s/other")" == 1 && "$(grep -c . "$T/$s/other")" == 1 ]] || fail "$s: a dry run called $(cat "$T/$s/other")"
  tail -1 "$T/$s/out" | grep -q '^Nothing was copied.$' || fail "$s: last words: $(tail -1 "$T/$s/out")"
done

both="app-install app-start app-settings menubar-managers host-log menubar-switch s1-items-appear
  s1-separate-items s3-click-opens s3-second-click-closes s3-second-long-closes s3-other-item-closes
  s3-click-outside-closes s4-overflow-arrow s5-return-opens compact-visible s3-compact-click-opens
  s5-compact-return-opens s7-switched-off s7-switched-on wrong-key
  s6-probe-app-quit s6-probe-normal s6-probe-compact s6-probe-recording app-restored"
only_a="s8-notch-automatic s8-menubar-pane s8-mirrored-display s8-upgrade codex"
only_b="first-run-window agent-snapshot vm-file captures"

for s in a b; do
  shopt -s nullglob
  files=("$T/$s/Desktop"/*)
  [[ ${#files[@]} == 1 ]] || fail "$s: want one file, got ${files[*]}"
  f="${files[0]}"
  [[ "$(basename "$f")" =~ ^mtats-session-$s-[0-9]{4}-[0-9]{2}-[0-9]{2}-[0-9]{6}-dry-run\.txt$ ]] || fail "$s: file name $f"

  head -1 "$f" | grep -qE "^mtats session $s \| [A-Za-z]+[0-9]+,[0-9]+ \| [^|]+ \| macOS [0-9.]+ \([0-9A-Za-z]+\) \| notch: (yes|no|unknown)[^|]* \| external displays: ([0-9]+|unknown)" \
    || fail "$s: first line: $(head -1 "$f")"
  [[ "$(tail -1 "$f")" == "end: complete" ]] || fail "$s: last line: $(tail -1 "$f")"

  # Every record is the same five lines in the same order; log lines follow, marked with "  > ".
  awk '
    /^step: /     { if (want) bad(); want = 1; next }
    want == 1     { if (!/^question: ./) bad(); want = 2; next }
    want == 2     { if (!/^expected: ./) bad(); want = 3; next }
    want == 3     { if (!/^answer: ./) bad(); want = 4; next }
    want == 4     { if (!/^measured: ./) bad(); want = 0; next }
    NR > 2 && !/^$/ && !/^  > / && !/^end: complete$/ { bad() }
    function bad() { print "  line " NR ": " $0 > "/dev/stderr"; exit 1 }
    END { if (want) exit 1 }' "$f" || fail "$s: a record has the wrong shape"

  want="$both"; if [[ $s == a ]]; then want+=" $only_a"; else want+=" $only_b"; fi
  # shellcheck disable=SC2086  # one id per word
  diff <(printf '%s\n' $want | sort) <(sed -n 's/^step: //p' "$f" | sort) >&2 || fail "$s: the set of steps is not the expected one"
  # Asked and skipped, or measured: a dry run never holds a y or an n.
  grep -E '^answer: ' "$f" | grep -vqE '^answer: (s|none)$' && fail "$s: a dry run recorded a real answer"

  for secret in "$(id -un)" "$(id -F)" "$(hostname)" "$(scutil --get LocalHostName 2>/dev/null || true)" "$T"; do
    [[ ${#secret} -ge 3 ]] || continue
    tail -n +3 "$f" | grep -qiwF -- "$secret" && fail "$s: the file names the person or the Mac"
  done
  grep -qE '([0-9]{1,3}\.){3}[0-9]{1,3}|([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}|/Users/[^<]' "$f" && fail "$s: the file holds an address or a home path"
done
grep -A4 '^step: app-install$' "$T"/a/Desktop/* | grep -q '^measured: not installed' || fail "a: the missing app is not recorded"
grep -A4 '^step: app-install$' "$T"/b/Desktop/* | grep -q 'version=9.8.7 build=654' || fail "b: version and build are not recorded"
for s in a b; do
  grep -A4 '^step: app-settings$' "$T/$s"/Desktop/* | grep -qE '^measured: beta_updates=(on|off) compact=' || fail "$s: the beta setting is not recorded"
  grep -A4 '^step: app-restored$' "$T/$s"/Desktop/* | grep -q '^measured: changed: nothing; .*after: the same as before$' || fail "$s: a dry run changed something"
  grep -A4 '^step: s6-probe-recording$' "$T/$s"/Desktop/* | grep -q 'recording skipped: dry run' || fail "$s: a dry run does not say that it recorded nothing"
  # An excerpt of the log: three lines about blocking and eight items at most, each once.
  [[ "$(grep -A20 '^step: host-log$' "$T/$s"/Desktop/* | grep -c '^  > ')" == 11 ]] || fail "$s: the log excerpt is not 11 lines"
  grep -A4 '^step: s6-probe-normal$' "$T/$s"/Desktop/* | grep -q 'mtats no process' || fail "$s: a dry run measured an mtats nobody named"
done

# The filter that keeps names and addresses out, on lines a system log could hold. The stubs stand for a Mac
# whose names hold what trips a pattern: accents, brackets, a dot.
# shellcheck disable=SC1112  # macOS itself puts the curly apostrophe into a Mac's name
got=$(/bin/bash -c '
  id() { case "$1" in -F) echo "Zoë Ölmar" ;; -un) echo zoe.o ;; esac; }
  scutil() { [[ "$2" == ComputerName ]] && echo "Zoë’s Mac (2)" || echo zoes-mac; }
  hostname() { echo zoes-mac.example; }
  HOME=/Users/zoe.o
  '"$(sed -n '/^# redact:begin/,/^# redact:end/p' "$SCRIPT")"'
  redact' <<'EOF'
zoe.o (Zoë Ölmar) opened /Users/zoe.o/x on Zoë’s Mac (2), ZOES-MAC, zoes-mac.example, zoeXo
via 192.168.7.21 and fe80::1c2b:3d4e from 0a:1b:2c:3d:4e:5f by someone@example.com
id 123E4567-E89B-12D3-A456-426614174000 /Users/guest.q/y /Volumes/Secret/x 26.6.2 09:19:04.585 zoology
EOF
)
want='<user> (<user>) opened /Users/<user>/x on <host>, <host>, <host>, zoeXo
via <address> and <address> from <address> by <email>
id <uuid> /Users/<user>/y /Volumes/<volume>/x 26.6.2 09:19:04.585 zoology'
[[ "$got" == "$want" ]] || fail "redact gave: $got"

# Keys: others are ignored, Return counts only where it is given a meaning, and what is typed early is dropped.
[[ "$(grep -o 'got <.>' "$T/keys/text" | tr -d '\n')" == "got <y>got <s>got <y>" ]] || fail "keys: $(cat "$T/keys/text")"
[[ "$(cat "$T/limit/text")" == $'ended 0\nfailed 1\nslow 143\nstubborn 137' ]] || fail "limit: $(cat "$T/limit/text")"

says() { grep -qF -- "$2" "$T/$1/text" || fail "$1: no \"$2\" in: $(cat "$T/$1/text")"; }
for s in "interrupt 130" "quit 131" "switch 130" "log 130" "measure 130" "top 130" "early 130"; do # stopped in the middle: everything is put back, nothing is copied
  c="${s% *}"
  says "$c" "exit ${s#* }"; says "$c" "TERMINAL AS BEFORE"; says "$c" "Nothing was copied."
  says "$c" "mtats is still switched OFF in System Settings, Menu Bar"
  grep -qxF "open -a $T/mtats.app" "$T/$c/calls" || fail "$c: mtats was not started again"
  if grep -F "STILL RUNNING" "$T/$c/text" >&2; then fail "$c: left something running"; fi
  f="$T/$c/Desktop/answers.txt"
  [[ "$(tail -1 "$f")" == "end: stopped early" && "$(grep -c '^end: ' "$f")" == 1 ]] || fail "$c: $(cat "$f")"
  grep -q '^measured: changed: mtats was quit .*now: running; switch in System Settings, Menu Bar: LEFT OFF;' "$f" || fail "$c: $(cat "$f")"
  [[ -z "$(find "$T/$c" -name 'tmp.*')" ]] || fail "$c: the temporary folder is still there"
done

for c in measure top; do # at once, not when the 15 s of the measurement are over
  (( $(cat "$T/$c/took") < 10 )) || fail "$c: an interrupt waited for the measurement: $(cat "$T/$c/took") s"
done

# The copy: only with a y, to the folder that the question names, and never from an old marker file.
to="$T/copy-yes/found"
says copy-yes "to $to, where the agents can read them?"; says copy-yes "exit 0"
[[ "$(grep -A1 "^The answers are in" "$T/copy-yes/text" | tail -1)" == "They were copied to $to" ]] || fail "copy-yes: $(cat "$T/copy-yes/text")"
for f in answers.txt answers-panel.png; do cmp -s "$T/copy-yes/Desktop/$f" "$to/$f" || fail "copy-yes: $f was not copied"; done
says copy-no "System Settings was open before the session, so it is left open."; says copy-no "STILL RUNNING: $T/copy-no/person.pid"
says copy-no "Nothing was copied: everything stays in $T/copy-no/Desktop."
says copy-stop "Nothing was copied."; says copy-stop "exit 130"; grep -q '^end: complete$' "$T/copy-stop/Desktop/answers.txt" || fail "copy-stop: the file is not closed"
says stale "Nothing was copied: no folder shared"
if grep -qF '[y/n/s]' "$T/stale/text"; then fail "stale: asked about a folder nobody writes to"; fi
[[ -z "$(find "$T/copy-no" "$T/copy-stop" "$T/stale" -name 'answers*' ! -path '*/Desktop/*')" ]] || fail "copied without a y"

# The recording: said before it is made, made only with a y, and said again before the person walks away.
says record-yes "RECORD <yes>"; says record-yes "the whole screen is recorded"
[[ "$(grep -c '^screencapture ' "$T/record-yes/calls")" == 2 ]] || fail "record-yes: $(cat "$T/record-yes/calls")"
[[ "$(grep -nE 'WHOLE SCREEN|got it|It works|walk away|4 of 4' "$T/record-yes/text" | cut -d : -f 2 | cut -c 1-12 | paste -s -d '|' -)" \
  == "WHOLE SCREEN|It works. Th|In measureme|You can walk|4 of 4, the " ]] || fail "record-yes: order: $(cat "$T/record-yes/text")"
says record-no "RECORD <recording skipped: the person did not want it>"
if grep -q '^screencapture ' "$T/record-no/calls"; then fail "record-no: recorded all the same"; fi

# A whole set of answers: the first restart is announced, and the switch counts as on again.
says steps "SWITCH <on>"; [[ "$(grep -nE '^The first time is now|^START' "$T/steps/text" | head -1)" == *"first time"* ]] || fail "steps: restarted without a word"
