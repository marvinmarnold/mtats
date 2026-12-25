#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Dry runs of the session script. Each must end by itself with no terminal attached, write exactly one
# complete answers file, start nothing, and leave nothing in the file that names the person or the network.
# Run with /bin/bash because that (3.2) is what the script meets on a stock Mac.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SCRIPT="$ROOT/Scripts/session.sh"
fail() { echo "  $*" >&2; exit 1; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT

for args in "" "c --dry-run" "a --dry-run --window" "a --dry-run --window 0" "a --dry-run --window x" "a --bogus"; do
  rc=0
  # shellcheck disable=SC2086  # the words of each case are the arguments
  HOME="$T" /bin/bash "$SCRIPT" $args </dev/null >/dev/null 2>&1 || rc=$?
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
  <key>CFBundleShortVersionString</key><string>9.8.7</string>
  <key>CFBundleVersion</key><string>654</string>
</dict></plist>
EOF

dry_run() { # session, app
  mkdir -p "$T/$1/Desktop" "$T/$1/share"
  HOME="$T/$1" MTATS_SESSION_FILM=no MTATS_SESSION_SHARE="$T/$1/share" MTATS_SESSION_APP="$2" \
    /bin/bash "$SCRIPT" "$1" --dry-run --window 1 </dev/null >"$T/$1/out" 2>&1
}
SECONDS=0
dry_run a "$T/none.app" & a=$!
dry_run b "$T/mtats.app" & b=$!
while kill -0 "$a" 2>/dev/null || kill -0 "$b" 2>/dev/null; do
  (( SECONDS < 55 )) || { kill "$a" "$b" 2>/dev/null; fail "a dry run was still going after 55 s"; }
  sleep 0.5
done
wait "$a" || fail "session a exited non-zero: $(tail -5 "$T/a/out")"
wait "$b" || fail "session b exited non-zero: $(tail -5 "$T/b/out")"
[[ ! -e "$T/launched" ]] || fail "a dry run started the app"

both="app-install app-start app-settings menubar-managers host-log menubar-switch s1-items-appear
  s1-separate-items s2-merges-by-itself s3-click-opens s3-second-click-closes s3-click-switches
  s3-click-outside-closes s4-overflow-arrow s5-return-opens compact-visible s3-compact-click-opens
  s5-compact-return-opens s7-switched-off s7-switched-on
  s6-probe-app-quit s6-probe-normal s6-probe-compact s6-probe-recording app-restored"
only_a="s3-compact-right-panel codex"
only_b="first-run-window agent-snapshot vm-file captures"

for s in a b; do
  shopt -s nullglob
  files=("$T/$s/Desktop"/*)
  copies=("$T/$s/share"/*)
  [[ ${#files[@]} == 1 && ${#copies[@]} == 1 ]] || fail "$s: want one file and one copy, got ${files[*]} and ${copies[*]}"
  f="${files[0]}"
  [[ "$(basename "$f")" =~ ^mtats-session-$s-[0-9]{4}-[0-9]{2}-[0-9]{2}-[0-9]{4}-dry-run\.txt$ ]] || fail "$s: file name $f"
  cmp -s "$f" "${copies[0]}" || fail "$s: the copy differs"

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
id 123E4567-E89B-12D3-A456-426614174000 /Volumes/Secret/x 26.6.2 09:19:04.585 zoology
EOF
)
want='<user> (<user>) opened /Users/<user>/x on <host>, <host>, <host>, zoeXo
via <address> and <address> from <address> by <email>
id <uuid> /Volumes/<volume>/x 26.6.2 09:19:04.585 zoology'
[[ "$got" == "$want" ]] || fail "redact gave: $got"
exit 0
