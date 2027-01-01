#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Usage: compare-mod.sh <mod with the hooks> <mod with the tests and fixtures> <out-dir>
# Runs one mod's tests on another's hooks with `claude plugin test` and leaves what it printed as the step
# mod-old-tests in <out-dir>/steps. `claude` runs on this machine alone, with an empty HOME: no account, no key.
set -euo pipefail
[[ "${CI:-}" == true ]] || { echo "compare-mod.sh: runs in CI only" >&2; exit 1; }
mkdir -p "$3/steps"
OUT=$(cd "$3" && pwd -P)/steps/mod-old-tests
# One place for every run, so that no path differs.
W=${RUNNER_TEMP:?}/mod-run
rm -rf "$W"; mkdir -p "$W/home"
cp -R "$1" "$W/mod"
rm -rf "$W/mod"/*.test.ts* "$W/mod/fixtures"
cp -R "$2"/*.test.ts* "$2/fixtures" "$W/mod/"
code=0
env -i HOME="$W/home" PATH="$PATH" TZ=UTC LANG=en_US.UTF-8 DISABLE_AUTOUPDATER=1 \
  claude plugin test "$W/mod" </dev/null >"$W/output" 2>&1 || code=$?
cat "$W/output"
# How long each test took differs from run to run.
{ sed -E 's/\[[0-9]+(\.[0-9]+)? ?(ms|s)\]/[<duration>]/g' "$W/output"; echo "exit $code"; } >"$OUT.note"
# A run that names no passed test has run none.
grep -qF '(pass)' "$OUT.note" || mv "$OUT.note" "$OUT.fail"
