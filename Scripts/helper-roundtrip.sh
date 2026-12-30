#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Usage: helper-roundtrip.sh <path/to/mtats.app>
# Set up and Undo with the helper of a copy of the app, on a made-up home folder: the settings must come back.
set -euo pipefail
fail() { echo "helper-roundtrip: $*" >&2; exit 1; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
ditto "$1" "$T/mtats.app"
HOME_DIR="$T/home"; STATE="$HOME_DIR/support/agents"; SETTINGS="$HOME_DIR/.claude/settings.json"
mkdir -p "$HOME_DIR/.claude" "$STATE"
echo '{"model":"x","statusLine":{"type":"command","command":"echo mine","padding":1,"refreshInterval":30}}' >"$SETTINGS"
cp "$SETTINGS" "$T/original"
run() { env -i HOME="$HOME_DIR" MTATS_AGENT_DIR="$STATE" PATH=/usr/bin:/bin "$@"; }
HELPER="$T/mtats.app/Contents/Helpers/mtats-agent"
run "$HELPER" setup --yes --wrap >/dev/null || fail "setup failed"
[[ "$(run "$HELPER" setup --status)" == *"claude on"* ]] || fail "status is not on after setup"
# A fresh list, so that the bar starts no refresh and no real claude.
printf '{"at":%s,"agents":[]}' "$(date +%s)" >"$STATE/agents.cache"
OUT=$(run "$HOME_DIR/support/bin/mtats-agent" bar --wrap 'echo mine' <<<'{}') || fail "the installed copy does not run"
[[ "$OUT" == mine* ]] || fail "the former status line is not above the bar: $OUT"
run "$HELPER" setup --undo >/dev/null || fail "undo failed"
/usr/bin/python3 -I -c 'import json,sys; sys.exit(json.load(open(sys.argv[1])) != json.load(open(sys.argv[2])))' \
  "$T/original" "$SETTINGS" || fail "undo did not give the settings back"
echo "helper-roundtrip: OK"
