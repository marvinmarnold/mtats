#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# A mod could read a conversation or call out. Ours does neither.
set -euo pipefail
cd "$(dirname "$0")/../.."
if grep -rnE 'session\.(messages|append)|transcript|\$\.http' mods --exclude-dir=types; then
  echo "  mods must not read a transcript or make a request" >&2; exit 1
fi
# The mod's test draws the very cache the app's tests encode.
if [[ -f Tests/Fixtures/agents.cache.json ]]; then
  sed '1s/^export default //' mods/mtats/fixtures/agents.cache.ts | cmp - Tests/Fixtures/agents.cache.json >&2 || { echo "  copy Tests/Fixtures/agents.cache.json into the mod" >&2; exit 1; }
fi
# The same for the made-up days the score is checked against.
if [[ -f Tests/Fixtures/score.json ]]; then
  sed '1s/^export default //' mods/mtats/fixtures/score.ts | cmp - Tests/Fixtures/score.json >&2 || { echo "  copy Tests/Fixtures/score.json into the mod" >&2; exit 1; }
fi
grep -q 'register' mods/mtats/hooks/band.tsx || { echo "  mods/mtats/hooks/band.tsx is missing" >&2; exit 1; }
