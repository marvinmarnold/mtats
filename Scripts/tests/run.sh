#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Usage: run.sh [test...]   (default: all of Scripts/tests/test-*.sh)
#        run.sh --list versioned|serial
# A test here builds no app and starts none. What needs the package belongs in Scripts/check-package.sh
# or Scripts/smoke-test.sh, which the gate runs on the one package it makes.
# Tests run side by side, MTATS_TEST_JOBS at a time (default: the CPU count), each with a TMPDIR of its
# own. Each file's output is printed whole, after all have ended.
set -euo pipefail
cd "$(dirname "$0")/../.."
# What can read the version or a tag. With MTATS_SHELL_TESTS=versioned only these run: make gate-light and
# the rehearsal in ci.yml, both beside a run of all of them. test-shell-groups.sh keeps the list complete.
VERSIONED="feed-step min-macos publish release-env release-preflight release-workflow render-info-plist stable-guard version"
# One at a time, after the others: deadlines in seconds that a loaded machine would miss, signals on a
# terminal, and the preferences domain com.mtats.app.session-test.
SERIAL="session"
if [[ "${1:-}" == --list ]]; then
  case "${2:-}" in
    versioned) list=$VERSIONED ;; serial) list=$SERIAL ;; *) echo "usage: run.sh --list versioned|serial" >&2; exit 2 ;;
  esac
  for n in $list; do echo "Scripts/tests/test-$n.sh"; done
  exit
fi
which="${MTATS_SHELL_TESTS:-all}"
# CI exports release variables into the job environment; tests must control them.
unset MTATS_VERSION MTATS_BUILD MTATS_CHANNEL MTATS_IDENTITY MTATS_LAST_OLD_BETA_VERSION MTATS_SHELL_TESTS
if (($# == 0)); then
  case "$which" in
    all) set -- Scripts/tests/test-*.sh ;;
    versioned) set --; for n in $VERSIONED; do set -- "$@" "Scripts/tests/test-$n.sh"; done ;;
    *) echo "run.sh: MTATS_SHELL_TESTS must be all or versioned, not '$which'" >&2; exit 2 ;;
  esac
fi
D=$(mktemp -d); trap 'rm -rf "$D"' EXIT
# shellcheck disable=SC2016  # the inner shell expands it
ONE='mkdir "$0/tmp"; if TMPDIR="$0/tmp" bash "$(cat "$0/name")" >"$0/log" 2>&1; then : >"$0/ok"; fi'
parallel=(); serial=(); i=0
for t in "$@"; do
  i=$((i + 1)); mkdir "$D/$i"; printf '%s\n' "$t" >"$D/$i/name"
  n=${t##*/}; n=${n#test-}
  if [[ " $SERIAL " == *" ${n%.sh} "* ]]; then serial+=("$D/$i"); else parallel+=("$D/$i"); fi
done
# xargs rather than `&`, which would leave the tests unable to take SIGINT.
if ((${#parallel[@]})); then
  printf '%s\0' "${parallel[@]}" | xargs -0 -n 1 -P "${MTATS_TEST_JOBS:-$(getconf _NPROCESSORS_ONLN)}" bash -c "$ONE"
fi
for d in ${serial[@]+"${serial[@]}"}; do bash -c "$ONE" "$d"; done
failed=()
for ((n = 1; n <= i; n++)); do
  t=$(cat "$D/$n/name"); cat "$D/$n/log"
  if [[ -e "$D/$n/ok" ]]; then echo "PASS $t"; else echo "FAIL $t"; failed+=("$t"); fi
done
((${#failed[@]} == 0)) || { echo "run.sh: failed: ${failed[*]}" >&2; exit 1; }
