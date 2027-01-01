#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Usage: compare-helper.sh <folder with mtats-agent and its library> <work folder> <out-dir>
# Runs one build of mtats-agent against invented fixtures and leaves what each step printed, its exit code and every
# file of its HOME in <out-dir>/steps; compare_helper.py compares two such folders. Give both sides the same
# <work folder>, which is deleted first: the helper prints paths.
# Every call runs in a sandbox that kills the helper, and what it starts, at its first write outside that HOME, and
# that has no network. Its clock is real. Exit 0 also when steps failed: the comparison judges. It stops with an
# error when the sandbox does not hold.
set -euo pipefail
[[ "${CI:-}" == true ]] || { echo "compare-helper.sh: deletes its work folder; runs in CI only" >&2; exit 1; }
HERE=$(cd "$(dirname "$0")" && pwd)
BUILT=$(cd "$1" && pwd -P)
rm -rf "$2"; mkdir -p "$2" "$3/steps"
W=$(cd "$2" && pwd -P); OUT=$(cd "$3" && pwd -P)
H=$W/home; BIN=$W/bin
mkdir -p "$H/tmp" "$BIN" "$W/fake"
cp "$BUILT/mtats-agent" "$BUILT/libMTatsPluginKit.dylib" "$BIN/"
STATE="$H/Library/Application Support/mtats/agents"
NOW=$(date +%s)
PY=/usr/bin/python3

cat >"$W/sandbox.sb" <<S
(version 1)
(allow default)
(deny network*)
(deny file-write* (with send-signal SIGKILL))
(allow file-write* (subpath "$H") (literal "/dev/null") (literal "/dev/tty") (literal "/dev/dtracehelper"))
; Foundation stages an atomic write in the user's temporary folder, which it does not take from TMPDIR, and moves
; the file to its place. The end of this script checks that no file stays there.
(allow file-write* (regex #"^/private/var/folders/[^/]+/[^/]+/T/TemporaryItems(/NSIRD_mtats-agent_[^/]*(/.*)?)?$"))
S
# The sandbox is the proof that nothing outside is written, so it is tried first.
/usr/bin/sandbox-exec -f "$W/sandbox.sb" /usr/bin/touch "$H/inside" || { echo "compare-helper: the sandbox refuses HOME" >&2; exit 1; }
if /usr/bin/sandbox-exec -f "$W/sandbox.sb" /usr/bin/touch "$W/outside" 2>/dev/null || [[ -e "$W/outside" ]]; then
  echo "compare-helper: the sandbox lets a write outside HOME through" >&2; exit 1
fi
rm "$H/inside"

# A `claude` that lists invented sessions; the live one is whoever asks. A `tmux` that writes down what it is told.
cat >"$W/fake/claude" <<'S'
#!/bin/sh
printf '[%s,\n' '{"pid":'$PPID',"sessionId":"sess-live","name":"invented work","cwd":"/work/shop-api","status":"busy","kind":"interactive","startedAt":1600000000000}'
printf '%s,\n' '{"sessionId":"sess-wait","id":"job-1","name":"waits for an answer","cwd":"/work/site","state":"blocked","waitingFor":"a choice","kind":"background","startedAt":1600000100000}'
printf '%s]\n' '{"sessionId":"sess-gone","id":"job-2","cwd":"/work/old","state":"working","kind":"background"}'
S
cat >"$BIN/tmux" <<'S'
#!/bin/sh
shift 5 # -u -L <socket> -f <conf>
printf '%s\n' "$*" >>"$HOME/tmux.log"
case "$1" in
  has-session) [ -f "$HOME/.tmux-live" ] ;;
  list-windows) cat "$HOME/.tmux-windows" 2>/dev/null || true ;;
  list-clients) echo 100 ;;
  display-message) case "$*" in *" -p "*) echo /work ;; esac ;;
esac
S
chmod +x "$W/fake/claude" "$BIN/tmux"

# step <id> <stdin> <argument>...: one call. A setting for this call alone goes in the array EXTRA.
EXTRA=()
step() {
  local id=$1 code=0
  printf '%s' "$2" >"$W/stdin"; shift 2
  rm -f "$H/tmux.log"
  (cd "$H" && exec /usr/bin/perl -e 'alarm shift; exec @ARGV' 60 \
    /usr/bin/env -i HOME="$H" CFFIXED_USER_HOME="$H" TMPDIR="$H/tmp" PATH="$W/fake:/usr/bin:/bin" TZ=UTC \
    LANG=en_US.UTF-8 COLUMNS=100 SHELL=/bin/sh SWIFT_DETERMINISTIC_HASHING=1 ${EXTRA[@]+"${EXTRA[@]}"} \
    /usr/bin/sandbox-exec -f "$W/sandbox.sb" "$BIN/mtats-agent" "$@") <"$W/stdin" >"$W/stdout" 2>"$W/stderr" || code=$?
  EXTRA=()
  # A signal (the sandbox, the time limit, a crash) is no result.
  if ((code > 128)); then echo "ended by signal $((code - 128))" >"$OUT/steps/$id.fail"; echo "NO RESULT $id: signal $((code - 128))"; return; fi
  "$PY" "$HERE/compare_helper.py" record "$id" "$OUT" "$H" "$BIN" "$code" "$W/stdout" "$W/stderr"
  echo "step $id: exit $code"
}
# must <id> <why> <command>...: something that has to hold on either side, or the step has no result.
must() {
  local id=$1 why=$2; shift 2
  "$@" || { echo "$why" >"$OUT/steps/$id.fail"; echo "NO RESULT $id: $why"; }
}

# statusline
# The helper logs a reading only when its numbers are new, and the reset times are numbers too. So each call moves them on by
# a second: otherwise the same step is new or not, as a second happened to pass or not.
input() { # <session> <cost> <five hour %> <week %>; the limits reset about half a minute away from a full minute
  echo >>"$W/inputs"
  local now; now=$(($(date +%s) + $(wc -l <"$W/inputs")))
  printf '{"session_id":"%s","model":{"display_name":"Model X"},"effort":{"level":"high"},"cwd":"/work/shop-api","workspace":{"current_dir":"/work/shop-api"},"context_window":{"used_percentage":33,"total_input_tokens":1200,"total_output_tokens":300},"cost":{"total_cost_usd":%s},"rate_limits":{"five_hour":{"used_percentage":%s,"resets_at":%s},"seven_day":{"used_percentage":%s,"resets_at":%s}}}' \
    "$1" "$2" "$3" $((now + 7830)) "$4" $((now + 275430))
}
# shellcheck disable=SC2016  # the helper's own shell expands it
MINE='read -r line; printf "mine: %s" "${#line}"'
step statusline-normal "$(input sess-live 1.25 20 82)" statusline
AGAIN=$(input sess-live 1.75 21 84)
step statusline-again "$AGAIN" statusline
step statusline-wrapped "$AGAIN" statusline "$MINE" # the very same numbers: not logged twice
step statusline-empty "" statusline
step statusline-broken '{"session_id": ' statusline "$MINE"
step statusline-missing '{"session_id":"sess-bare"}' statusline
step statusline-bad-id '{"session_id":"../../etc","cwd":"/work/x"}' statusline

# bar. The list of sessions is one file; dated ahead, it is used and no second helper is started to rebuild it.
seed_agents() {
  mkdir -p "$STATE"
  cat >"$STATE/agents.cache" <<J
{"at":$((NOW + 3600)),"agents":[
 {"tool":"claude","id":"sess-live","name":"invented work","state":1,"subtasks":0,"live":true,"cwd":"/work/shop-api"},
 {"tool":"claude","id":"sess-ask","name":"a rather long name for a session that asks","state":0,"subtasks":0,"live":true,"waitingFor":"permission"},
 {"tool":"codex","id":"c-1","name":"shop-api","state":3,"subtasks":0,"live":true},
 {"tool":"antigravity","id":"a-1","name":"site","state":2,"subtasks":2,"live":true},
 {"tool":"claude","id":"old","name":"old job","state":3,"subtasks":0,"live":false}]}
J
}
SUB="$H/.claude/projects/-work-shop-api/sess-live/subagents"
mkdir -p "$SUB"
echo '{"description":"read the invented logs","agentType":"general-purpose"}' >"$SUB/agent-1.meta.json"
echo '{"agentType":"reviewer"}' >"$SUB/agent-2.meta.json"
echo '{"description":"over already","finished":true}' >"$SUB/agent-3.meta.json"
: >"$H/.claude/projects/-work-shop-api/sess-live.jsonl"
bar_input() { # made anew for each step: an old one could cross a full minute
  local line; line=$(input sess-live 1.75 21 84)
  echo "${line%\}},\"transcript_path\":\"$H/.claude/projects/-work-shop-api/sess-live.jsonl\"}"
}
AGY='{"product":"antigravity","session_id":"agy-1","model":{"id":"model-y"},"cwd":"/work/site","agent_state":"working","terminal_width":120,"context_window":{"used_percentage":61},"subagents":[{"status":"running","name":"tests","role":"runner"},{"status":"done","name":"x"}],"quota":{"model-5h":{"remaining_fraction":0.4},"model-weekly":{"remaining_fraction":0.9}}}'
seed_agents; step bar-claude "$(bar_input)" bar
seed_agents; EXTRA=(COLUMNS=44); step bar-narrow "$(bar_input)" bar
seed_agents; step bar-wrapped "$(bar_input)" bar --wrap "$MINE"
seed_agents; step bar-antigravity "$AGY" bar
mkdir -p "$H/.config/mtats"
echo '{"lines":["agents","session"],"colour":false,"links":false,"nameLength":6}' >"$H/.config/mtats/agent.json"
seed_agents; step bar-settings "$(bar_input)" bar
rm "$H/.config/mtats/agent.json"
seed_agents; step bar-empty "" bar
seed_agents; EXTRA=(NO_COLOR=1); step bar-broken "not json" bar

# refresh: what the bar starts behind its back, asking the fake claude.
rm -f "$STATE/agents.cache"
step refresh "" refresh
must refresh "the fake claude was not asked" grep -qF sess-wait "$STATE/agents.cache"
step bar-after-refresh "$(bar_input)" bar

# setup, on settings that hold other things, which must survive.
mkdir -p "$H/.claude" "$H/.gemini/antigravity-cli"
claude_settings="$H/.claude/settings.json"; agy_settings="$H/.gemini/antigravity-cli/settings.json"
fresh_settings() {
  rm -rf "$H/Library/Application Support/mtats/bin" "$STATE"/*.setup "$claude_settings".backup-* "$agy_settings".backup-*
  printf '%s\n' '{"model":"model-x","permissions":{"allow":["Bash(ls:*)"]},"statusLine":{"type":"command","command":"my-line --short","padding":2,"refreshInterval":30},"env":{"A":"1"}}' >"$claude_settings"
  printf '%s\n' '{"theme":"dark"}' >"$agy_settings"
  chmod 644 "$claude_settings" "$agy_settings"
  cp "$claude_settings" "$W/claude.before"; cp "$agy_settings" "$W/agy.before"
}
# kept: everything but the status line is as it was. back: all of it is.
same_json() { # <kept|back> <before> <now>
  "$PY" -I -c 'import json, sys
a, b = (json.load(open(p)) for p in sys.argv[2:])
if sys.argv[1] == "kept": a.pop("statusLine", None); b.pop("statusLine", None)
sys.exit(a != b)' "$@"
}
settings_are() { # <kept|back>
  same_json "$1" "$W/claude.before" "$claude_settings" && same_json "$1" "$W/agy.before" "$agy_settings"
}
fresh_settings
step setup-dry "" setup
must setup-dry "a run without --yes changed a settings file" settings_are back
step setup-yes "" setup --yes
must setup-yes "setup did not keep the other settings" settings_are kept
step setup-again "" setup --yes
must setup-again "a second setup did not keep the other settings" settings_are kept
step setup-undo "" setup --undo
must setup-undo "undo did not bring the settings back" settings_are back
step setup-undo-again "" setup --undo
fresh_settings
step setup-wrap "" setup --yes --wrap
must setup-wrap "setup --wrap did not keep the other settings" settings_are kept
step setup-wrap-again "" setup --yes --wrap
step setup-wrap-undo "" setup --undo
must setup-wrap-undo "undo after --wrap did not bring the settings back" settings_are back
# A person changes the status line between setup and undo.
fresh_settings
step setup-changed "" setup --yes
printf '%s\n' '{"statusLine":{"type":"command","command":"another-line"},"model":"model-z"}' >"$claude_settings"
step setup-changed-undo "" setup --undo
fresh_settings
echo '[not an object' >"$claude_settings"
step setup-broken "" setup --yes
step setup-bad-flag "" setup --nonsense
rm "$claude_settings"

step help "" --help
step no-command ""
step unknown-command "" frobnicate
step watch "" watch 1 0

# receipt
rm -rf "$STATE"; mkdir -p "$STATE"
step receipt-empty "" receipt
cat >"$STATE/load.json" <<'J'
{"100.1":{"key":"100.1","tool":"claude","folder":"shop-api","startedAt":1600000000,"lastSeen":1600003725,"cpuMs":754000,"footprint":0,"peakFootprint":1610612736,"processes":0,"peakProcesses":12,"ended":true},
 "200.1":{"key":"200.1","tool":"codex","folder":"site","startedAt":1600000000,"lastSeen":1600000042,"cpuMs":4200,"footprint":52428800,"peakFootprint":73400320,"processes":2,"peakProcesses":3,"ended":false}}
J
reading() { # <at> <session> <key> <cost> <week %>
  printf '{"at":%s,"sessionID":"%s","key":"%s","costUSD":%s,"weeklyPercent":%s,"resetsAt":1600600000,"limitAt":%s}\n' "$1" "$2" "$3" "$4" "$5" "$1"
}
{
  reading 1600000000 s-a 100.1 1.0 10; reading 1600000000 s-b 300.1 2.0 10
  reading 1600000100 s-a 100.1 2.5 13; reading 1600000200 s-b 300.1 2.5 13
  reading 1600000300 s-a 100.1 3.0 15
} >"$STATE/readings.jsonl"
step receipt "" receipt

# term, with the fake tmux beside the helper. No terminal: the picker reads what it is given and leaves at its end.
rm -rf "$STATE"; seed_agents
window() { local first=$1; shift; printf '%s' "$first"; printf '|:|%s' "$@"; printf '\n'; }
step term-start "" term
touch "$H/.tmux-live"
{
  window @0 0 1 "" home /work "" "" 0 0 1
  window @1 1 111 claude "invented work" /work/shop-api job-7 1600000000 0 1 ""
  window @2 2 222 codex "a shell of # and % marks" /work/site "" 1600000050 1 0 ""
} >"$H/.tmux-windows"
step term-attach "" term
seed_agents; step term-draw "" term draw
seed_agents; step term-list $'\r' term list
seed_agents; step term-go-next "" term go next
seed_agents; step term-go-number "" term go 2
seed_agents; step term-new "" term new
step term-quit-refused "" term quit
step term-quit-forced "" term quit --force
rm "$H/.tmux-live"
step term-quit-gone "" term quit
step term-unknown "" term nonsense

left=$(find "$(getconf DARWIN_USER_TEMP_DIR)/TemporaryItems" -path '*/NSIRD_mtats-agent_*' 2>/dev/null || true)
[[ -z "$left" ]] || { echo "compare-helper: the helper left files outside HOME: $left" >&2; exit 1; }
