#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# No script runs the binary of an mtats with the production identifier: macOS can file the app under the
# program that started it, and hide its menu bar items. Every line that names the folder of a bundle's
# executable is listed here with what it is for; a line that is not listed fails.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
fail() { echo "  $*" >&2; exit 1; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
EXE=Contents/MacOS # with the slash after it, this is what the test looks for

# <file>|<the whole line, without its indentation>; @ stands for the folder and its slash.
allowed() { sed "s|@|$EXE/|" <<'LIST'
Scripts/package-app.sh|HOST="$APP/@mtats"
Scripts/package-app.sh|OURS+=("$APP/Contents/Resources/Plugins/${widget}Widget.bundle/@${widget}Widget")
Scripts/build-plugin.sh|cp "${MTATS_BIN_DIR:?package-app.sh sets it}/lib${NAME}Widget.dylib" "$BUNDLE/@${NAME}Widget"
Scripts/build-plugin.sh|Scripts/set-rpaths.sh "$BUNDLE/@${NAME}Widget"
Scripts/check-bundle.sh|HOST="$APP/@mtats"
Scripts/check-widget.sh|bin="$b/@$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$PLIST")"
Scripts/check-bundle.sh|OURS+=("$b/@$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$b/Contents/Info.plist")")
Scripts/check-package.sh|for w in Agents CPU RAM GPU Network Disk Battery Checkup; do OURS+=("Resources/Plugins/${w}Widget.bundle/@${w}Widget"); done
Scripts/dev.sh|RUNNING="^$(sed 's/[][\.*^$+?(){}|]/\\&/g' <<<"$(pwd -P)")/\.build/mtats\.app/@mtats"
Scripts/smoke-test.sh|if "$T/other.app/@mtats" --smoke-test-exit-after=1 >"$LOG" 2>&1; then fail "the smoke flag works outside a .smoke copy"; fi
Scripts/smoke-test.sh|"$COPY/@mtats" --smoke-test-exit-after=12 >"$LOG" 2>&1 &
Scripts/ci/look.sh|EXE="$APP/@$(plist CFBundleExecutable)"
Scripts/ci/compare-look.sh|EXE="$APP/@$(/usr/libexec/PlistBuddy -c "Print :CFBundleExecutable" "$APP/Contents/Info.plist")"
Scripts/ci/look-places.sh|xcrun swiftc -O "$T/markers.swift" -o "$T/Markers.app/@markers"
Scripts/ci/look-places.sh|(cd "$APP/@" && mv "$(plist CFBundleExecutable)" "$2")
Scripts/ci/look-places.sh|EXE="$APP/@$(plist CFBundleExecutable)"
Scripts/ci/look-places.sh|APP="$NEW"; EXE="$APP/@$(plist CFBundleExecutable)"
Scripts/ci/lookup-quiet.sh|EXE="$APP/@$(plist CFBundleExecutable)"
Scripts/ci/restart-check.sh|EXE="$APP/@$(plist CFBundleExecutable)"
Scripts/ci/probe-app.sh|EXE="$APP/@$NAME"
Scripts/ci/probe-app.sh|lsof -nP -p "$PID" -Fn 2>/dev/null | sed -n 's/^n//p' | grep -F '.bundle/@' | grep -v '^/System/' |
Scripts/ci/probe-check.py|wanted = sorted("%s/Contents/Resources/Plugins/%s.bundle/@%s" % (app, w, w) for w in WIDGETS)
Scripts/tests/test-probe.sh|for w in Agents Battery CPU Checkup Disk GPU Network RAM; do echo "bundle $APP/Contents/Resources/Plugins/${w}Widget.bundle/@${w}Widget"; done
Scripts/tests/test-probe.sh|bundle /Users/x/Library/Application Support/mtats/Plugins/More.bundle/@More'
Scripts/check-panel-memory.sh|for _ in $(seq 20); do PID=$(pgrep -f "$COPY/@mtats" | head -1) && break; sleep 0.3; done
Scripts/tests/test-feed-step.sh|cp "$T/Dummy" "$app/@Dummy" # never run
Scripts/film/5-checkup.json|"path": "/Applications/Xcode.app/@Xcode",
LIST
}
named() ( # <repo>: "<file>|<line>" for every line that names the folder
  cd "$1" && grep -rIF -- "$EXE/" Scripts .github Makefile | sed -E 's/:[[:space:]]*/|/'
)
unlisted() { grep -vxF -f <(allowed) <(named "$1") || true; }

OUT=$(unlisted "$ROOT")
[[ -z "$OUT" ]] || fail "lines that this test does not list (start the app with open, or a smoke-copy.sh copy):"$'\n'"$OUT"
(( $(named "$ROOT" | wc -l) >= 7 )) || fail "the search does not find the lines that are there"
# The two lines that run something run a copy, in smoke-test.sh's temporary folder.
# shellcheck disable=SC2016  # text of smoke-test.sh, not expanded here
grep -qF 'T=$(mktemp -d); LOG="$T/log"; COPY="$T/mtats.app"; PID=""' "$ROOT/Scripts/smoke-test.sh" || fail "smoke-test.sh must run its copy in \$T"

# A new line fails wherever it is: in a script, in a file of its own, in the Makefile, in a workflow.
i=0
while IFS='|' read -r file line; do
  i=$((i + 1)); mkdir "$T/$i"; cp -R "$ROOT/Scripts" "$ROOT/Makefile" "$ROOT/.github" "$T/$i/"
  mkdir -p "$(dirname "$T/$i/$file")"; printf '%s\n' "${line/@/$EXE/}" >>"$T/$i/$file"
  [[ -n "$(unlisted "$T/$i")" ]] || fail "should not pass: $line in $file"
done <<'LINES'
Scripts/dev.sh|  .build/mtats.app/@mtats &
Scripts/smoke-test.sh|"$APP/@mtats" --smoke-test-exit-after=8 >"$LOG" 2>&1 &
Scripts/ci/new/start.py|subprocess.run(["/Applications/mtats.app/@mtats"])
Scripts/tests/test-new.sh|"$COPY/@mtats" --smoke-test-exit-after=8 >"$LOG" 2>&1 &
Makefile|	$(APP)/@mtats --version
.github/workflows/ci.yml|      - run: .build/mtats.app/@mtats
LINES
exit 0
