# SPDX-License-Identifier: MIT
# shellcheck shell=bash
# Start, quit and measure a packaged app on a CI machine. To be sourced; look.sh does.
# The caller sets: APP and EXE (the bundle and its executable), HERE (this folder), T (a temporary folder with
# menubar.swift compiled to $T/menubar), OUT (holds probe/), WINDOW (seconds in a probe window), PY (python3),
# and say, a function that prints one line of the results.
# launch [<app argument>...] sets PID, and T0, the time it began. It starts the app the way a user does and returns 1
# if none appears. A caller may set the array OPEN_OPTIONS: what `open` gets before the app.
# shellcheck disable=SC2034,SC2153,SC2120  # T0 is for the caller; the capitals are set there; look.sh gives no argument

launch() {
  T0=$(date '+%Y-%m-%d %H:%M:%S')
  local line=(${OPEN_OPTIONS[@]+"${OPEN_OPTIONS[@]}"} "$APP" --args -SUEnableAutomaticChecks '<false/>' -restartAfterQuiet 0 "$@")
  # Right after a quit the system can still answer "no such process" (-600): once more after a pause.
  open "${line[@]}" || { sleep 5; open "${line[@]}" || true; }
  PID=""
  for _ in $(seq 20); do PID=$(pgrep -f "^$EXE" | head -1 || true); [[ -n "$PID" ]] && return; sleep 0.5; done
  return 1
}

quit_app() {
  "$T/menubar" quit "$PID" 2>"$T/quit-error" || { say "Polite quit failed: $(cat "$T/quit-error")"; kill "$PID" 2>/dev/null || true; }
  sleep 3
}

# window_edge <open|close> <window name>: a caller may redefine it, to note something at both ends of a window.
window_edge() { :; }

# probe <window name> [<pid of the app>]: the menu bar's processes, and the app if it runs, into $OUT/probe/<name>.csv
probe() {
  sleep 10 # a screenshot keeps the window server busy for some seconds after it is taken
  local args=() name pid
  for name in MenuBarAgent ControlCenter SystemUIServer WindowServer; do
    pid=$(pgrep -x "$name" | head -1 || true)
    if [[ -n "$pid" ]]; then args+=("$name=$pid"); fi
  done
  if [[ -n "${2:-}" ]]; then args+=("mtats=$2"); fi
  window_edge open "$1"
  sudo "$PY" "$HERE/probe.py" record "$WINDOW" "$OUT/probe/$1.csv" "${args[@]}"
  window_edge close "$1"
}

# network_lines: of an `lsof -nP -p` listing on stdin, the lines that say the process has opened the network. The
# system's network code holds an NPOLICY and a CHAN file instead of a socket that `lsof -i` would list, and they stay
# open after the request. The same rule stands in Scripts/smoke-test.sh.
network_lines() { awk '$5 ~ /^(IPv4|IPv6|NPOLICY|CHAN)$/'; }

# sockets <pid> <samples> <file>: once a second the time, then what lsof finds, with the process's whole name (lsof
# cuts it to nine characters by itself). A socket that lives between two samples, or in a helper process, is not seen.
sockets() {
  for _ in $(seq "$2"); do date '+%H:%M:%S'; lsof +c 0 -nP -a -p "$1" -i || true; sleep 1; done >"$3" 2>&1
}
