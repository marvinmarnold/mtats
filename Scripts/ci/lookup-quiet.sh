#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Usage: lookup-quiet.sh <mtats.app> <out-dir>
# With the public IP lookup on and no panel opened, the app must make no connection in ten minutes, with its clock
# running and Network's widget loaded. A helper's one request shows first that the recording sees one. It starts the app under its real identifier: in CI only.
set -euo pipefail
[[ "${CI:-}" == true ]] || { echo "lookup-quiet.sh: starts mtats under its real identifier; runs in CI only" >&2; exit 1; }
fail() { echo "lookup-quiet.sh: $*" >&2; exit 1; }
HERE=$(cd "$(dirname "$0")" && pwd)
APP=$(cd "$1" && pwd -P)
plist() { /usr/libexec/PlistBuddy -c "Print :$1" "$APP/Contents/Info.plist"; }
# shellcheck disable=SC2034 # read by app.sh
EXE="$APP/Contents/MacOS/$(plist CFBundleExecutable)"
[[ -z "$(lsappinfo find "bundleid=$(plist CFBundleIdentifier)")" ]] || fail "the app is already running here"
mkdir -p "$2"
OUT=$(cd "$2" && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
SECONDS_QUIET=600
RECORD=$((SECONDS_QUIET + 40)) # from before the helper's request until after the app's ten minutes
# shellcheck source=Scripts/ci/app.sh
source "$HERE/app.sh" # launch, quit_app
say() { printf '%s\n' "$*" >&2; }
FACTS="$OUT/facts.txt"; : >"$FACTS"
fact() { printf '%s\n' "$*" >>"$FACTS"; }

xcrun swiftc -O "$HERE/menubar.swift" -o "$T/menubar"
xcrun swiftc -O "$HERE/request.swift" -o "$T/request"
caffeinate -dimsu -w $$ &
sleep 20 # the compiler and the download are still settling

"$HERE/net-record.sh" "$RECORD" "$OUT/net.csv" &
RECORDER=$!
sleep 3
"$T/request" https://mtats.app/ >"$T/answer" &
fact "helper_pid $!"
for _ in $(seq 20); do [[ -s "$T/answer" ]] && break; sleep 1; done
[[ -s "$T/answer" ]] || fail "the helper's request was not answered"
# shellcheck disable=SC2034 # read by app.sh
OPEN_OPTIONS=(-n --stdout "$OUT/app.out" --stderr "$OUT/app.err")
# --print-ticks comes after the last pair; a release from before it ignores the word.
launch -publicIPLookupEnabled '<true/>' --print-ticks || fail "the app did not start"
fact "version $(plist CFBundleShortVersionString)"
fact "pid $PID"
fact "record_seconds $RECORD"
sleep "$SECONDS_QUIET"
kill -0 "$PID" 2>/dev/null || fail "the app did not live for ten minutes"
kill -0 "$RECORDER" 2>/dev/null || fail "the recording ended before the ten minutes did"
fact "alive_seconds $SECONDS_QUIET"
TICKS=$(sed -n 's/^MTATS_TICKS: \([0-9][0-9]*\)$/\1/p' "$OUT/app.out" | tail -1)
[[ -z "$TICKS" ]] || fact "ticks_reported $TICKS"
lsof -nP -p "$PID" -Fn 2>/dev/null | sed -n 's/^n//p' | grep -F '/NetworkWidget.bundle/' | sort -u | sed 's/^/bundle /' >>"$FACTS" || true
wait "$RECORDER"
quit_app
"$HERE/probe-check.py" --quiet "$FACTS" "$OUT/net.csv"
