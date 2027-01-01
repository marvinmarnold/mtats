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
# The version the code says it is, which the lines compare with the one on disk.
v=$(sed -n 's/.*"version": "\([^"]*\)".*/\1/p' mods/mtats/.claude-plugin/plugin.json)
grep -qx "export const VERSION = '$v'" mods/mtats/hooks/version.ts || { echo "  set VERSION in mods/mtats/hooks/version.ts to $v" >&2; exit 1; }
# An install from this repository reads the marketplace file at its root, which has to lead to the mod.
grep -q '"source": "./mods/mtats"' .claude-plugin/marketplace.json || { echo "  .claude-plugin/marketplace.json must name ./mods/mtats" >&2; exit 1; }
# The app and the mod remove day files at the same age.
kept=$(sed -n 's/.*static let keptDays = \([0-9]*\).*/\1/p' Plugins/AgentsWidget/DailySummary.swift)
grep -qx "export const KEPT_DAYS = $kept" mods/mtats/hooks/band.tsx || { echo "  set KEPT_DAYS in mods/mtats/hooks/band.tsx to $kept" >&2; exit 1; }
grep -q 'register' mods/mtats/hooks/band.tsx || { echo "  mods/mtats/hooks/band.tsx is missing" >&2; exit 1; }
