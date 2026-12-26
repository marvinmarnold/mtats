#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Usage: set-rpaths.sh <binary> [<load path>]
# Deletes every load path of a binary that was just copied out of the build, then adds the one given.
# What the linker left points into build and toolchain folders, and library validation is off for this app.
set -euo pipefail
BIN="$1"
# Every slice is read (plain `otool -l` shows one). One deletion removes a path from every slice; a path that
# only some slices have makes install_name_tool fail, which stops the script.
PATHS=$(otool -arch all -l "$BIN" | awk '$2 == "LC_RPATH" { getline; getline; print $2 }' | sort -u)
for p in $PATHS; do install_name_tool -delete_rpath "$p" "$BIN"; done
[[ -z "${2:-}" ]] || install_name_tool -add_rpath "$2" "$BIN"
