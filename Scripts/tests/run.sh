#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Usage: run.sh [test...]   (default: all of Scripts/tests/test-*.sh)
# A test here builds no app and starts none. What needs the package belongs in Scripts/check-package.sh
# or Scripts/smoke-test.sh, which the gate runs on the one package it makes.
set -euo pipefail
cd "$(dirname "$0")/../.."
# CI exports release variables into the job environment; tests must control them.
unset MTATS_VERSION MTATS_BUILD MTATS_CHANNEL MTATS_IDENTITY MTATS_LAST_OLD_BETA_VERSION
(($#)) || set -- Scripts/tests/test-*.sh
status=0
for t in "$@"; do
  if bash "$t"; then echo "PASS $t"; else echo "FAIL $t"; status=1; fi
done
exit $status
