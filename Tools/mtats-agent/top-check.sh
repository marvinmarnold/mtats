#!/bin/sh
# Builds the helper and runs top-check.py (`mtats top`). Needs tmux 3.4 or newer on PATH or in MTATS_TMUX.
set -eu
cd "$(dirname "$0")/../.."
tmux=${MTATS_TMUX:-$(command -v tmux || true)}
[ -n "$tmux" ] || { echo "top-check: needs tmux on PATH or in MTATS_TMUX" >&2; exit 1; }
swift build --product mtats-agent >/dev/null
scratch=$(mktemp -d "${TMPDIR:-$HOME}/mtats-top-check.XXXXXX")
exec python3 -I Tools/mtats-agent/top-check.py "$(swift build --show-bin-path)/mtats-agent" "$tmux" "$scratch"
