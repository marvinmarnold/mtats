#!/bin/sh
# Builds the helper and runs top-check.py (`mtats top`) and term-check.py. Needs tmux 3.4 or newer on PATH or in MTATS_TMUX.
# MTATS_CHECK_REAL=1 MTATS_CHECK_FOLDER=<a folder Claude Code trusts> adds one real, tiny chat.
# MTATS_CHECK_SAMPLE=<file> keeps the results and the rendered screens.
set -eu
cd "$(dirname "$0")/../.."
tmux=${MTATS_TMUX:-$(command -v tmux)}
swift build --product mtats-agent >/dev/null
scratch=$(mktemp -d "${TMPDIR:-$HOME}/mtats-term-check.XXXXXX")
python3 -I Tools/mtats-agent/top-check.py "$(swift build --show-bin-path)/mtats-agent" "$tmux" "$scratch"
exec python3 -I Tools/mtats-agent/term-check.py "$(swift build --show-bin-path)/mtats-agent" "$tmux" "$scratch" ${MTATS_CHECK_SAMPLE:+"$MTATS_CHECK_SAMPLE"}
