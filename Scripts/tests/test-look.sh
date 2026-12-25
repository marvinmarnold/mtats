#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# The parts of Scripts/ci that decide something: rates from a probe CSV, drawn or not from a picture, what a click
# did, where the look refuses to run, and that its workflow is started by hand only.
set -euo pipefail
cd "$(dirname "$0")/../.."
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
PY=/usr/bin/python3
export PYTHONDONTWRITEBYTECODE=1

# Rates come from running totals: 60 ms in 10 s is 6 ms/s, whatever happened in between.
HEAD=t,process,pid,cpu_ms,interrupt_wakeups,idle_wakeups,footprint_mb
row() { echo "$1,$2,1,$3,$4,0,20"; }
{ echo $HEAD; for t in 0 1 2 3 4 5 6 7 8 9 10; do row $t Host $((100 + t)) $((t * 2)); done; } >"$T/1-off.csv"
{ echo $HEAD
  for t in 0 1 2 3 4 5 6 7 8 9; do row $t Host $((500 + t * 6)) $((t * 5)); row $t mtats $((t * t)) $t; done
  row 10 Host 560 50; } >"$T/2-on.csv"
$PY Scripts/ci/probe.py summary "$T/1-off.csv" "$T/2-on.csv" >"$T/summary.md"
grep -qF '| 1-off | Host | 1.00 | 1.00 | 2.00 | 0.00 | 20.0 | 10 |' "$T/summary.md"
grep -qF '| 2-on | Host | 6.00 | 6.00 | 5.00 | 0.00 | 20.0 | 10 |' "$T/summary.md"
grep -qF '| 2-on | mtats | 9.00 | 9.00 | 1.00 | 0.00 | 20.0 | 9 |' "$T/summary.md"
# Each window minus both readings without the app; the app itself has nothing to be subtracted from.
{ echo $HEAD; row 0 Host 0 0; row 10 Host 25 0; } >"$T/3-off.csv"
$PY Scripts/ci/probe.py compare "$T/1-off.csv" "$T/3-off.csv" "$T/2-on.csv" >"$T/compare.md"
grep -qF '| Host | 1.00 | 2.50 | 6.00 (+5.00, +3.50) |' "$T/compare.md"
[[ $(grep -c mtats "$T/compare.md") -eq 0 ]]
# A process that went away is marked, and its rate is taken over the time it was there.
{ echo $HEAD; row 0 Host 0 0; row 0 mtats 0 0; row 4 mtats 40 4; row 10 Host 10 0; } >"$T/4-gone.csv"
$PY Scripts/ci/probe.py summary "$T/4-gone.csv" | grep -qF '| 4-gone | mtats | 10.00 | 10.00 | 1.00 | 0.00 | 20.0 | 4 (went away) |'
# One reading gives no rate, and no zero either.
{ echo $HEAD; row 0 Host 0 0; row 0 mtats 5 5; row 10 Host 10 0; } >"$T/5-once.csv"
$PY Scripts/ci/probe.py summary "$T/5-once.csv" | grep -qF '| 5-once | mtats | n/a | n/a | n/a | n/a | 20.0 | 0 (went away) |'

# A 100 x 20 menu bar with marks (a 10 x 10 block) at the given left edges, over a given grey.
bar() { # <file> <grey> [x ...]
  $PY - "$@" <<'P'
import struct, sys
path, grey, marks = sys.argv[1], int(sys.argv[2]), [int(x) for x in sys.argv[3:]]
rows = b"".join(bytes(c for x in range(100) for c in [250 if any(m <= x < m + 10 for m in marks) and 5 <= y < 15 else grey] * 3 + [255])
                for y in range(20))
open(path, "wb").write(struct.pack("<2sIHHIIiiHHIIiiII", b"BM", 54 + len(rows), 0, 0, 54, 40, 100, 20, 1, 32, 0, len(rows), 0, 0, 0, 0) + rows)
P
}
item() { printf '%s\t%s\t0\t30\t20\ttest\n' "$1" "$2"; }
table() { $PY Scripts/ci/look.py drawn "$T/items.tsv" "$T/own.json" 100 20 "$T/with.bmp" "$T/before.bmp" "$T/quit.bmp"; }
verdict() { table | tail -1; }
echo '{"error": 0, "items": [{}, {}]}' >"$T/own.json"
bar "$T/before.bmp" 90 70
bar "$T/quit.bmp" 90 70
{ item cpu 0; item ram 30; } >"$T/items.tsv"
bar "$T/with.bmp" 90 10 40 70
[[ $(verdict) == "Drawn: 2 of 2 items drawn; the app itself lists 2" ]]
bar "$T/with.bmp" 90 10 70 # the window list claims ram, the picture does not show it
[[ $(verdict) == "Drawn: 1 of 2 items drawn; the app itself lists 2" ]]
bar "$T/with.bmp" 160 70 # the whole bar changed its grey: no marks
[[ $(verdict) == "Drawn: 0 of 2 items drawn; the app itself lists 2" ]]
bar "$T/with.bmp" 90 10 40 70 # something new at ram's place that is still there after the app has quit
bar "$T/quit.bmp" 90 40 70
[[ $(verdict) == "Drawn: 1 of 2 items drawn; the app itself lists 2" ]]
item clock 60 >"$T/items.tsv" # something else was already there before the app ran
bar "$T/with.bmp" 90 70
[[ $(verdict) == "Drawn: 0 of 1 items drawn; the app itself lists 2" ]]
item far 90 >"$T/items.tsv" # reaches past the display
[[ $(verdict) == "Drawn: 0 of 1 items drawn; the app itself lists 2" ]]
: >"$T/items.tsv"
[[ $(verdict) == "Drawn: no item found; the app itself lists 2" ]]
echo '{}' >"$T/own.json" # accessibility gave no answer: that is not "0 items"
[[ $(verdict) == "Drawn: no item found; the app's own list was not read" ]]
# Where the marks begin and end, so that an item cut off at one side shows.
item cpu 0 >"$T/items.tsv"
bar "$T/with.bmp" 90 10
bar "$T/quit.bmp" 90
grep -qF '| 16.7%, x 10 to 19 | yes |' < <(table)

# Items come from windows that are on screen, plus every item the app lists that none of those windows covers.
cat >"$T/ax.json" <<'J'
{"items": [{"title": "gear", "frame": {"x": 10, "y": 0, "w": 30, "h": 24}}]}
J
cat >"$T/windows.json" <<'J'
[{"pid": 7, "owner": "Host", "name": "mtats.widget.cpu", "layer": 25, "onScreen": true, "frame": {"x": 10, "y": 0, "w": 30, "h": 24}},
 {"pid": 7, "owner": "Host", "name": "mtats.compact", "layer": 25, "onScreen": false, "frame": {"x": 10, "y": 0, "w": 30, "h": 24}},
 {"pid": 7, "owner": "Host", "name": "Clock", "layer": 25, "onScreen": true, "frame": {"x": 50, "y": 0, "w": 30, "h": 24}}]
J
[[ $($PY Scripts/ci/look.py items "$T/windows.json" "$T/ax.json" 9) == $'mtats.widget.cpu\t10\t0\t30\t24\twindow of Host' ]]
# One of two items has no window: it is listed at the place the app gives, and the picture has no marks there.
cat >"$T/two.json" <<'J'
{"error": 0, "items": [{"title": "gear", "frame": {"x": 60, "y": 0, "w": 30, "h": 20}}, {"frame": {"x": 17, "y": 3, "w": 16, "h": 14}}]}
J
$PY Scripts/ci/look.py items "$T/windows.json" "$T/two.json" 9 >"$T/items.tsv"
[[ $(cat "$T/items.tsv") == $'mtats.widget.cpu\t10\t0\t30\t24\twindow of Host\ngear\t60\t0\t30\t20\taccessibility, no window' ]]
bar "$T/with.bmp" 90 20
cp "$T/two.json" "$T/own.json"
[[ $(verdict) == "Drawn: 1 of 2 items drawn; the app itself lists 2" ]]
echo '[]' >"$T/windows.json"
[[ $($PY Scripts/ci/look.py items "$T/windows.json" "$T/ax.json" 9) == $'gear\t10\t0\t30\t24\taccessibility' ]]

# What is open after a click, front to back.
echo '{}' >"$T/ax.json"
[[ $($PY Scripts/ci/look.py panel "$T/ax.json") == nothing ]]
cat >"$T/ax.json" <<'J'
{"panels": [{"frame": {"x": 1, "y": 2, "w": 286, "h": 203}, "content": {"role": "AXPopover", "children": [{"value": "CPU"}, {"value": "Total  31%"}]}},
            {"frame": {"x": 5, "y": 6, "w": 360, "h": 390}, "content": {}}]}
J
[[ $($PY Scripts/ci/look.py panel "$T/ax.json") == "CPU / Total  31% (286 x 203 at 1, 2); no text read (360 x 390 at 5, 6)" ]]

# What a second click did: the windows before the press and after each change, with the release in between.
answer() { printf '%s\n' "click at x 20, y 15" "$@" >"$T/timeline.txt"; $PY Scripts/ci/look.py answer "$T/timeline.txt"; }
OPEN="before the press: 40 1.0"
[[ $(answer "$OPEN" "11: 40 1.0" "37: none" "91: button released") == closed ]]
[[ $(answer "$OPEN" "14: none" "89: button released") == closed ]]
[[ $(answer "$OPEN" "11: 40 1.0" "37: none" "91: button released" "106: 40 1.0") == "closed and opened again" ]]
[[ $(answer "$OPEN" "8: 40 1.0" "114: button released") == "still open" ]]
[[ $(answer "before the press: none" "9: none" "85: button released" "130: 41 1.0") == "nothing was open before it" ]]
[[ $(answer) == "not seen" ]] # the click was refused

# look.sh writes the app's preferences: it stops before that outside CI, and while a copy of the app is running.
# The stand-ins make sure that a guard that fails goes no further than the first compile.
mkdir -p "$T/bin" "$T/Fake.app/Contents/MacOS"
cat >"$T/Fake.app/Contents/Info.plist" <<'J'
<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>com.mtats.look-test</string>
<key>CFBundleExecutable</key><string>fake</string></dict></plist>
J
# shellcheck disable=SC2016  # expanded by the stand-in
printf '#!/bin/sh\n[ "$*" != "find bundleid=$RUNNING" ] || echo "ASN:0x0-0x1-\\"fake\\":"\n' >"$T/bin/lsappinfo"
printf '#!/bin/sh\necho "got to the compiler" >&2; exit 1\n' >"$T/bin/xcrun"
chmod +x "$T/bin/"*
look() { env PATH="$T/bin:$PATH" "$@" Scripts/ci/look.sh "$T/Fake.app" "$T/look" 2>&1 || true; }
[[ $(look CI= RUNNING=none) == *"runs in CI only" ]]
[[ $(look CI=true RUNNING=com.mtats.look-test) == *"com.mtats.look-test is already running"* ]]
[[ $(look CI=true RUNNING=none) == "got to the compiler" ]]

# The hosted look is started by hand only (the file's other triggers are the probe's), sees no secret and may only read.
W=.github/workflows/hosted-look.yml
[[ $(grep -A1 '^  look:$' "$W" | tail -1) == "    if: github.event_name == 'workflow_dispatch' && inputs.run == 'look'" ]] ||
  { echo "  the look job must run by hand only" >&2; exit 1; }
[[ $(grep -ciE 'secrets|environment:' "$W") -eq 0 ]]
[[ $(grep -c 'permissions:' "$W") -eq 1 && $(grep -A2 '^permissions:$' "$W") == $'permissions:\n  contents: read\njobs:' ]]
