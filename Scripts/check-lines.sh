#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Usage: check-lines.sh [--release <version>]
# Product code may not outgrow the number in Scripts/line-ceiling.txt. A change that needs room raises the
# number by exactly the lines it adds, so the diff of that one file says what the change costs.
# The agents plugin (Sources/AgentOpen, Sources/AgentsCore, Sources/AgentsSettings, Plugins/AgentsWidget) is counted by itself, against the number in
# Scripts/line-ceiling-agents.txt, and not in the app's count or its rungs.
# --release also looks at the rung for that version. Only release-preflight.sh uses it: a check that fires
# for the first time in a tag run burns the tag.
set -euo pipefail
cd "$(dirname "$0")/.."
NUMBER=Scripts/line-ceiling.txt
fail() { echo "check-lines: $*" >&2; exit 1; }

number() { # <file>
  local n; n=$(cat "$1") || exit 1
  [[ "$n" =~ ^[1-9][0-9]*$ ]] || fail "$NUMBER must hold one whole number and nothing else"
  echo "$n"
}
count() ( # <folder>: its lines of product code; finding (almost) nothing is a failure and not a small count
  cd "$1" || exit 1
  swift_files() { find "$1" -type f -name '*.swift' ! -path 'Sources/AgentOpen/*' ! -path 'Sources/AgentsCore/*' ! -path 'Sources/AgentsSettings/*' ! -path 'Plugins/AgentsWidget/*' 2>/dev/null || true; }
  for dir in Sources Plugins; do [[ -n "$(swift_files $dir)" ]] || fail "no Swift file under $dir/"; done
  [[ -f Package.swift ]] || fail "no Package.swift"
  files=$(swift_files Sources; swift_files Plugins; echo Package.swift; find Plugins -mindepth 2 -maxdepth 2 -type f -name Info.plist ! -path 'Plugins/AgentsWidget/*')
  n=$(wc -l <<<"$files"); (( n >= 15 )) || fail "only $((n)) files of product code found, expected at least 15"
  tr '\n' '\0' <<<"$files" | xargs -0 cat | wc -l | tr -d ' '
)

VERSION=""
if (( $# )); then
  [[ "$1" == --release && "${2:-}" =~ ^([0-9]+\.[0-9]+)\.[0-9]+(-rc\.[0-9]+)?$ ]] || fail "usage: check-lines.sh [--release <1.2.3 or 1.2.3-rc.1>]"
  VERSION="$2"; SERIES="${BASH_REMATCH[1]}"
fi

CEILING=$(number "$NUMBER")
COUNT=$(count .)
echo "product code: $COUNT lines, ceiling $CEILING, room $((CEILING - COUNT))"
(( COUNT <= CEILING )) || fail "$((COUNT - CEILING)) lines too many: remove code, or raise the number in $NUMBER by exactly the lines this change adds"
AGENTS=$({ find Sources/AgentOpen Sources/AgentsCore Sources/AgentsSettings Plugins/AgentsWidget -type f \( -name '*.swift' -o -name Info.plist \) -exec cat {} + 2>/dev/null || true; } | wc -l | tr -d ' ')
if (( AGENTS > 0 )); then
  NUMBER_AGENTS=$(number Scripts/line-ceiling-agents.txt)
  echo "agents plugin: $AGENTS lines, ceiling $NUMBER_AGENTS, room $((NUMBER_AGENTS - AGENTS))"
  (( AGENTS <= NUMBER_AGENTS )) || fail "the agents plugin is $((AGENTS - NUMBER_AGENTS)) lines too many for Scripts/line-ceiling-agents.txt"
fi

if BASE=$(git merge-base HEAD refs/remotes/origin/main 2>/dev/null) && git cat-file -e "$BASE:$NUMBER" 2>/dev/null; then
  T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
  git archive "$BASE" | tar -xf - -C "$T"
  OLD=$(number "$T/$NUMBER")
  if (( CEILING > OLD )); then
    OLD_COUNT=$(count "$T")
    (( CEILING - OLD == COUNT - OLD_COUNT )) \
      || fail "the number rises by $((CEILING - OLD)) ($OLD to $CEILING), product code by $((COUNT - OLD_COUNT)) ($OLD_COUNT to $COUNT): they must be the same"
  fi
else
  echo "check-lines: origin/main gives no earlier number, so a raise is not checked"
fi

[[ -n "$VERSION" ]] || exit 0
case "$SERIES" in 0.0|0.1) exit 0 ;; 0.2) RUNG=1900 ;; 0.3) RUNG=1608 ;; *) RUNG=3500 ;; esac
SAYS="rung for $SERIES: $RUNG, product code $COUNT:"
if [[ "$VERSION" == *-rc.* ]]; then
  # The code may still shrink in a later candidate; the stable version is refused below.
  if (( COUNT > RUNG )); then echo "$SAYS $((COUNT - RUNG)) lines over, this candidate cannot become the stable release as it is"
  elif (( CEILING > RUNG )); then echo "$SAYS within the rung, but $NUMBER still says $CEILING"
  else echo "$SAYS within the rung"; fi
else
  (( COUNT <= RUNG && CEILING <= RUNG )) || fail "$SAYS a stable $VERSION needs both that and the number in $NUMBER ($CEILING) within the rung"
  echo "$SAYS within the rung"
fi
