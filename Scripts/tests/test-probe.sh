#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# The probe: what its checker fails on, what counts as opening the network, where probe-app.sh refuses to run,
# and what the workflow that runs them may do.
# shellcheck disable=SC2016  # the sed programs and the awk rule below are meant as written
set -euo pipefail
cd "$(dirname "$0")/../.."
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
PY=/usr/bin/python3
export PYTHONDONTWRITEBYTECODE=1
# A bare `[[ ]]` that is false does not stop a script under macOS's bash 3.2, so every check goes through this.
fail() { echo "  $*" >&2; exit 1; }
is() { [[ "$1" == "$2" ]] || fail "got '$1', expected '$2'"; }
has() { [[ "$1" == *"$2"* ]] || fail "expected '$2' in: $1"; }

# A recording as probe.py writes it: <file> <interrupt wakeups a second> [<seconds covered>]
recording() {
  { echo t,process,pid,cpu_ms,interrupt_wakeups,idle_wakeups,footprint_mb,threads
    awk -v rate="$2" -v n="${3:-60}" 'BEGIN { for (t = 0; t <= n; t++) {
      printf "%d,WindowServer,7,%d,%d,0,50,9\n", t, 1000 + 7 * t, t
      printf "%d,MenuBarAgent,8,%d,%d,0,30,4\n", t, t, t
      printf "%d,mtats,42,%d,%d,0,18.5,5\n", t, 100 + 8 * t, 500 + int(rate * t) } }'
  } >"$1"
}
APP=/tmp/a/mtats.app
facts() { # the facts of a good run
  cat <<F
version 0.1.3
image macos26 1
layout normal
interval 1
record_seconds 120
helper_pid 77
window_seconds 60
timers 1
ticks_from app
ticks_reported 60
app $APP
pid 42
instrument CHAN
instrument NPOLICY
menubar_items 5
F
  for n in 1 2 3 4 5 6 7 end; do echo "look $n files 90"; done
  for w in Agents Battery CPU Checkup Disk GPU Network RAM; do echo "bundle $APP/Contents/Resources/Plugins/${w}Widget.bundle/Contents/MacOS/${w}Widget"; done
}
facts >"$T/good.txt"
# The recording of connections as nettop writes it: <samples> [<a line of the last sample>...]
connections() {
  local n=$1; shift
  for _ in $(seq "$n"); do printf ',bytes_in,bytes_out,\napsd.378,9869,198518,\nrequest.77,9749,2737,\n'; done
  [[ $# == 0 ]] || printf '%s\n' "$@"
}
connections 120 >"$T/net.csv"
recording "$T/ten.csv" 10
recording "$T/twenty.csv" 20
# A ceiling of the test's own: the number in docs/budgets.md changes without these fixtures changing.
BUDGETS=$T/budgets.md
printf '%s\n' '# Budgets' 'CI ceiling: 15 interrupt wakeups a second. The sentence after it is not read.' >"$BUDGETS"

# judge <csv> [<sed program on the good facts> [<budgets>]]: sets OUT and STATUS
judge() {
  sed -e "${2:-}" "$T/good.txt" >"$T/facts.txt"
  STATUS=0; OUT=$($PY Scripts/ci/probe-check.py "$1" "$T/facts.txt" "${3:-$BUDGETS}" 2>&1) || STATUS=$?
}
passes() { judge "$@"; [[ $STATUS == 0 ]] || fail "should pass ($*): $OUT"; has "$OUT" PASS; }
refuses() { # <words> <judge arguments...>: it fails, and says why in one FAIL line
  local words=$1; shift
  judge "$@"
  [[ $STATUS == 1 ]] || fail "should fail with '$words' ($*), ended $STATUS: $OUT"
  is "$(grep -c '^FAIL: ' <<<"$OUT")" 1
  has "$(grep '^FAIL: ' <<<"$OUT")" "$words"
}

# This repo's file has a ceiling the checker can read, whatever the number is, at both speeds.
$PY - <<'P' || fail "the checker cannot read the ceiling in docs/budgets.md"
import importlib.util
spec = importlib.util.spec_from_file_location("check", "Scripts/ci/probe-check.py")
check = importlib.util.module_from_spec(spec)
spec.loader.exec_module(check)
assert check.ceiling("docs/budgets.md", 1) > 0 and check.ceiling("docs/budgets.md", 2) > 0
assert "\nCI ceiling at 2 s: " in open("docs/budgets.md").read()
P

# Under a ceiling of 15, about 10 a second passes and 20 does not.
passes "$T/ten.csv"
has "$OUT" "| interrupt wakeups a second | 10.00 |"
has "$OUT" "| ceiling | 15 |"
has "$OUT" "| ticks seen / expected | 60 / 60 (from app) |"
has "$OUT" "| network lines in 8 listings | none |"
has "$OUT" "| loaded plugin bundles | AgentsWidget, BatteryWidget, CPUWidget, CheckupWidget, DiskWidget, GPUWidget, NetworkWidget, RAMWidget |"
for line in "result interrupt_wakeups_per_s 10.00" "result cpu_ms_per_s 8.00" "result footprint_mb 18.50" "result threads 5.00" \
  "result windowserver_with_app 7.00" "result menubar_process_with_app 1.00" "result windowserver_after_quit n/a"; do
  grep -qxF "$line" "$T/facts.txt" || fail "no '$line' in the facts"
done
refuses "20.00 interrupt wakeups a second, above the ceiling of 15" "$T/twenty.csv"
recording "$T/quit.csv" 0 20
STATUS=0; $PY Scripts/ci/probe-check.py "$T/ten.csv" "$T/facts.txt" "$BUDGETS" "$T/quit.csv" >"$T/out" || STATUS=$?
is "$STATUS" 0
grep -qF '| WindowServer CPU ms/s, after quit | 7.00 |' "$T/out" || fail "no after-quit figure"

# The waits are shown and handed on, and never a reason to fail, measured or not.
passes "$T/ten.csv" '$a\
time launch_items_ms 999999\
untimed panel_open_ms no panel'
has "$OUT" "| ms from process start to menu bar items | 999999 |"
has "$OUT" "| ms from click to panel with content | not measured: no panel |"
grep -qx "result launch_items_ms 999999" "$T/facts.txt" || fail "the wait is not in the facts"

# Ticks: the app's own count, one for each firing of its clock. 80% of 60 is 48.
passes "$T/ten.csv" 's/^ticks_reported .*/ticks_reported 48/'
refuses "did not sample: 40 ticks seen, under 80% of the 60 expected" "$T/ten.csv" 's/^ticks_reported .*/ticks_reported 40/'
refuses "did not sample: 0 ticks" "$T/ten.csv" 's/^ticks_reported .*/ticks_reported 0/'
refuses "holds no tick count" "$T/ten.csv" '/^ticks_reported /d'
refuses "holds no tick count" "$T/ten.csv" 's/^ticks_reported .*/ticks_reported /'
refuses "holds no tick count" "$T/ten.csv" '/^ticks_reported /p'
# A recording without a count still hands on its other figures.
grep -qx "result interrupt_wakeups_per_s 10.00" "$T/facts.txt" || fail "no figures from a recording without a count"
# At 2 s half as many are expected.
passes "$T/ten.csv" 's/^interval 1/interval 2/
s/^ticks_reported .*/ticks_reported 30/'
refuses "20 ticks seen, under 80% of the 30 expected" "$T/ten.csv" 's/^interval 1/interval 2/
s/^ticks_reported .*/ticks_reported 20/'
# The wakeups stand in for nothing: a source that is not the app's count is refused.
refuses "ticks_from in the facts file is app" "$T/ten.csv" 's/^ticks_from .*/ticks_from interrupt_wakeups/'

# The network, and an instrument that cannot see it.
refuses "opened the network: 9u IPv4" "$T/ten.csv" '$a\
network 9u IPv4'
refuses "opened the network: 4u NPOLICY" "$T/ten.csv" '$a\
network 4u NPOLICY'
refuses "the instrument is blind" "$T/ten.csv" '/^instrument /d'
refuses "not listed throughout" "$T/ten.csv" '/^look end /d'
refuses "not listed throughout" "$T/ten.csv" '/^look 3 /d'
refuses "not listed throughout" "$T/ten.csv" 's/^look 3 files 90/look 3 files 0/'
refuses "not listed throughout" "$T/ten.csv" '/^look /d'

# The recording of connections, read from beside the facts: one connection of the app fails, however short, and so
# does a recording that does not show the helper's request, or one that is cut off.
connections 120 'mtats.42,4096,512,' >"$T/net.csv"
refuses "the app made a connection: mtats.42,4096,512," "$T/ten.csv"
connections 120 | grep -v '^request' >"$T/net.csv"
refuses "does not show the helper's request" "$T/ten.csv"
connections 80 >"$T/net.csv"
refuses "holds 80 samples, not the 120" "$T/ten.csv"
connections 120 'mtats.420,1,1,' 'x.142,1,1,' >"$T/net.csv"
passes "$T/ten.csv"
connections 120 >"$T/net.csv"
refuses "must say helper_pid once" "$T/ten.csv" '/^helper_pid /d'

# The ten minutes with the lookup on.
printf '%s\n' 'version 0.2.0' 'pid 42' 'helper_pid 77' 'record_seconds 640' 'alive_seconds 600' \
  'ticks_reported 300' 'bundle /tmp/a/mtats.app/Contents/Resources/Plugins/NetworkWidget.bundle/x' >"$T/quiet.txt"
quiet() { STATUS=0; OUT=$($PY Scripts/ci/probe-check.py --quiet "$T/${1:-quiet.txt}" "$T/quiet.csv" 2>&1) || STATUS=$?; }
connections 640 >"$T/quiet.csv"; quiet; is "$STATUS" 0; has "$OUT" PASS
connections 640 'mtats.42,4096,512,' >"$T/quiet.csv"; quiet; is "$STATUS" 1; has "$OUT" "the app made a connection"
connections 640 | grep -v '^request' >"$T/quiet.csv"; quiet; is "$STATUS" 1; has "$OUT" "does not show the helper's request"
connections 640 >"$T/quiet.csv"
sed 's/^ticks_reported .*/ticks_reported 240/' "$T/quiet.txt" >"$T/slow.txt"; quiet slow.txt; is "$STATUS" 0
sed 's/^ticks_reported .*/ticks_reported 200/' "$T/quiet.txt" >"$T/slow.txt"; quiet slow.txt; is "$STATUS" 1; has "$OUT" "200 ticks seen, under 80% of the 300 expected"
grep -v '^ticks' "$T/quiet.txt" >"$T/still.txt"; quiet still.txt; is "$STATUS" 1; has "$OUT" "holds no tick count"
grep -v '^bundle' "$T/quiet.txt" >"$T/unloaded.txt"; quiet unloaded.txt; is "$STATUS" 1; has "$OUT" "Network's widget was not loaded"
# A release from before the tick count still fails for its connection, named first.
connections 640 'mtats.42,4096,512,' >"$T/quiet.csv"; quiet still.txt; is "$STATUS" 1
has "$(grep -m1 '^FAIL: ' <<<"$OUT")" "the app made a connection"
connections 640 >"$T/quiet.csv"
grep -v '^alive' "$T/quiet.txt" >"$T/dead.txt"; quiet dead.txt; is "$STATUS" 1; has "$OUT" "must say alive_seconds once"
sed 's/^alive_seconds .*/alive_seconds 60/' "$T/quiet.txt" >"$T/short.txt"; quiet short.txt; is "$STATUS" 1; has "$OUT" "watched for 60 s, not 600"
rm "$T/quiet.csv"; quiet; is "$STATUS" 1; has "$OUT" "No such file"
grep -qF -- '-publicIPLookupEnabled '"'"'<true/>'"'" Scripts/ci/lookup-quiet.sh || fail "lookup-quiet.sh does not switch the lookup on"
has "$(CI='' Scripts/ci/lookup-quiet.sh "$T" "$T/q" 2>&1 || true)" "runs in CI only"

# The bundles: a fifth, one missing, none, and one of the four from somewhere else.
refuses "not exactly" "$T/ten.csv" '$a\
bundle /Users/x/Library/Application Support/mtats/Plugins/More.bundle/Contents/MacOS/More'
refuses "not exactly" "$T/ten.csv" '/GPUWidget/d'
refuses "not exactly" "$T/ten.csv" '/^bundle /d'
refuses "not exactly" "$T/ten.csv" "s|^bundle $APP\\(.*RAMWidget\\)\$|bundle /tmp/b/mtats.app\\1|"

# The ceiling line: gone, twice, and the one for 2 s.
grep -v '^CI ceiling' "$BUDGETS" >"$T/none.md"
refuses "has no line 'CI ceiling" "$T/ten.csv" '' "$T/none.md"
cat "$BUDGETS" "$BUDGETS" >"$T/twice.md"
refuses "more than one line" "$T/ten.csv" '' "$T/twice.md"
{ cat "$BUDGETS"; echo; echo "CI ceiling at 2 s: 8 interrupt wakeups a second"; } >"$T/two.md"
passes "$T/ten.csv" '' "$T/two.md"
refuses "above the ceiling of 8" "$T/ten.csv" 's/^interval 1/interval 2/' "$T/two.md"
refuses "above the ceiling of 15" "$T/twenty.csv" 's/^interval 1/interval 2/'

# Nothing measured is never a pass.
: >"$T/empty"
refuses "not the whole window" "$T/empty"
head -1 "$T/ten.csv" >"$T/header.csv"
refuses "0 readings of the app" "$T/header.csv"
grep -v ',mtats,' "$T/ten.csv" >"$T/no-app.csv"
refuses "0 readings of the app" "$T/no-app.csv"
recording "$T/short.csv" 10 40
refuses "over 40 s, not the whole window" "$T/short.csv"
refuses "No such file" "$T/missing.csv"
refuses "not of the app's process" "$T/ten.csv" 's/^pid 42/pid 43/'
refuses "must say pid once" "$T/ten.csv" '/^pid /d'
refuses "must say timers once" "$T/ten.csv" '/^timers /d'
refuses "whole number above 0" "$T/ten.csv" 's/^timers 1/timers 0/'
refuses "not the 60 s" "$T/ten.csv" 's/^window_seconds 60/window_seconds 5/'
refuses "ticks_from" "$T/ten.csv" 's/^ticks_from .*/ticks_from nowhere/'
refuses "must say menubar_items once" "$T/ten.csv" '/^menubar_items /d'
refuses "must say interval once" "$T/ten.csv" 'd'

# The recorder counts threads.
sleep 5 & SLEEPER=$!
$PY Scripts/ci/probe.py record 1 "$T/self.csv" "sleep=$SLEEPER"
kill "$SLEEPER" 2>/dev/null || true
wait "$SLEEPER" 2>/dev/null || true
is "$(head -1 "$T/self.csv" | tr -d '\r')" t,process,pid,cpu_ms,interrupt_wakeups,idle_wakeups,footprint_mb,threads
is "$(tail -1 "$T/self.csv" | tr -d '\r' | cut -d, -f8)" 1

# The smoke test's CPU check: a recording of 3 s against 50 ms of CPU a second.
# cpu <ms in each second> [<last second recorded>]
cpu() {
  { echo t,process,pid,cpu_ms,interrupt_wakeups,idle_wakeups,footprint_mb,threads
    awk -v ms="$1" -v n="${2:-3}" 'BEGIN { for (t = 0; t <= n; t++) printf "%.3f,mtats,42,%.3f,0,0,18.5,5\n", t, 900 + ms * t }'
  } >"$T/cpu.csv"
}
checked() { STATUS=0; OUT=$($PY Scripts/ci/probe.py check "$T/${1:-cpu.csv}" 3 50 2>&1) || STATUS=$?; }
unread() { checked "${2:-}"; is "$STATUS" 1; has "$OUT" "$1"; }
cpu 13; checked; is "$STATUS" 0; is "$OUT" 13.00
cpu 50; checked; is "$STATUS" 0; is "$OUT" 50.00
cpu 51; unread "CPU 51.00 ms/s exceeds the budget of 50 ms/s"
unread "no CPU reading" missing.csv
: >"$T/cpu.csv"; unread "no CPU reading"
cpu 13 -1; unread "no CPU reading"
cpu 13 0; unread "cut short: 1 readings"
cpu 13 2; unread "cut short: 3 readings over 2.0 s"
cpu 13; sed 's/^0\.000,/0.400,/' "$T/cpu.csv" >"$T/late.csv"; checked late.csv; is "$STATUS" 0
cpu 13; sed 's/^0\.000,/1.000,/' "$T/cpu.csv" >"$T/span.csv"; unread "cut short: 4 readings over 2.0 s" span.csv
cpu 13; echo 3.5,mtats,42 >>"$T/cpu.csv"; unread "no CPU reading"
cpu 13; sed 's/^1\.000,mtats/1.000,other/' "$T/cpu.csv" >"$T/two.csv"; unread "no one process" two.csv
grep -qF 'probe.py record 3 "$T/cpu.csv" "mtats=$PID"' Scripts/smoke-test.sh || fail "the smoke test does not record the CPU"
grep -qF 'probe.py check "$T/cpu.csv" 3 50 2>&1) || fail "$CPU"' Scripts/smoke-test.sh || fail "the smoke test does not fail on its CPU check"

# What counts as the network, the same here as in the smoke test.
# shellcheck source=Scripts/ci/app.sh
source Scripts/ci/app.sh
line() { printf 'mtats 42 runner %s %s 0x1 0t0 name\n' "$1" "$2"; }
listing() { line txt REG; line 3u IPv4; line 4u IPv6; line 5u NPOLICY; line 6u CHAN; line 7u unix; line 8u KQUEUE; }
is "$(listing | network_lines | awk '{ print $5 }' | paste -sd, -)" IPv4,IPv6,NPOLICY,CHAN
is "$(line 1u REG | network_lines)" ""
for f in Scripts/ci/app.sh Scripts/smoke-test.sh; do
  grep -qF '$5 ~ /^(IPv4|IPv6|NPOLICY|CHAN)$/' "$f" || fail "$f: the rule for the network differs"
done

# probe-app.sh starts the app under its real identifier: not outside CI, and not beside a running copy.
mkdir -p "$T/bin" "$T/Fake.app/Contents/MacOS"
cat >"$T/Fake.app/Contents/Info.plist" <<'J'
<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>com.mtats.probe-test</string>
<key>CFBundleExecutable</key><string>fake</string></dict></plist>
J
# shellcheck disable=SC2016  # expanded by the stand-in
printf '#!/bin/sh\n[ "$*" != "find bundleid=$RUNNING" ] || echo "ASN:0x0-0x1-\\"fake\\":"\n' >"$T/bin/lsappinfo"
printf '#!/bin/sh\necho "got to the compiler" >&2; exit 1\n' >"$T/bin/xcrun"
chmod +x "$T/bin/"*
start() { env PATH="$T/bin:$PATH" "$@" Scripts/ci/probe-app.sh "$T/Fake.app" "$T/probe" 2>&1 || true; }
has "$(start CI= RUNNING=none)" "runs in CI only"
has "$(start CI=true RUNNING=com.mtats.probe-test)" "com.mtats.probe-test is already running here"
is "$(start CI=true RUNNING=none)" "got to the compiler"

# The workflow: never on a push (a release tag follows one and needs the Macs), the four job names, one build for both launches, no secret, may only read, actions pinned.
W=.github/workflows/hosted-look.yml
is "$(sed -n '/^on:$/,/^[a-z]/p' "$W" | grep -E '^  [^ ]' | tr -d ' ' | paste -sd' ' -)" "pull_request: workflow_dispatch:"
is "$(grep -cE '^  (probe-build|probe-launch|probe-lookup-quiet|intel):$' "$W")" 4
is "$(grep -oE 'job: probe-macos-[0-9]+, image: [a-z0-9-]+' "$W" | paste -sd';' -)" \
  "job: probe-macos-15, image: macos-15;job: probe-macos-26, image: macos-26;job: probe-macos-27, image: xcode-27"
is "$(grep -cF 'needs: probe-build' "$W")" 3
grep -qF "inputs.speed || '2 1'" "$W" || fail "a pull request records both speeds, 2 s first"
is "$(grep -ciE 'secrets|environment:|pull_request_target' "$W")" 0
is "$(grep -c 'permissions:' "$W")" 1
is "$(grep -A2 '^permissions:$' "$W")" $'permissions:\n  contents: read\njobs:'
is "$(grep 'uses:' "$W" | grep -cvE 'uses: [a-z-]+/[a-z-]+@[0-9a-f]{40} # v[0-9]+(\.[0-9]+)*$')" 0
