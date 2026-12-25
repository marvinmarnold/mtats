#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Usage: check-leaks.sh <command> [args...]
# Runs a command (the unit tests) and fails if it leaves a new preference file of a test behind. Only new
# ones count: another checkout may have left some.
set -euo pipefail
PREFERENCES="${LEAKS_DIR:-$HOME/Library/Preferences}" # the variable is for tests
files() { find "$PREFERENCES" -maxdepth 1 -name 'mtats.tests.*' | sort; }
BEFORE=$(files)
"$@"
AFTER=$(files)
NEW=$(comm -13 <(echo "$BEFORE") <(echo "$AFTER"))
[[ -z "$NEW" ]] || { printf 'check-leaks: the tests left preference files behind; use temporaryDefaults():\n%s\n' "$NEW" >&2; exit 1; }
