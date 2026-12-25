#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# The version that closes the old beta feed is written once, in release-env.sh, and has its notes.
set -euo pipefail
cd "$(dirname "$0")/../.."
fail() { echo "  $*" >&2; exit 1; }
unset MTATS_LAST_OLD_BETA_VERSION
source Scripts/release-env.sh
V="$MTATS_LAST_OLD_BETA_VERSION"
[[ "$V" =~ ^[0-9]+\.[0-9]+\.[0-9]+-rc\.[0-9]+$ ]] || fail "MTATS_LAST_OLD_BETA_VERSION must name a candidate: '$V'"
[[ -s "Releases/$V.md" ]] || fail "Releases/$V.md is missing"
FOUND=$(grep -rnF -- "$V" Scripts .github Sources) || fail "$V is not in any script"
[[ $(wc -l <<<"$FOUND") -eq 1 && "$FOUND" == Scripts/release-env.sh:* ]] \
  || fail "$V must be written in one line of Scripts/release-env.sh and nowhere else:"$'\n'"$FOUND"
[[ "$(MTATS_LAST_OLD_BETA_VERSION=1.2.3-rc.4; source Scripts/release-env.sh; echo "$MTATS_LAST_OLD_BETA_VERSION")" == 1.2.3-rc.4 ]] \
  || fail "the environment must be able to set it"
exit 0
