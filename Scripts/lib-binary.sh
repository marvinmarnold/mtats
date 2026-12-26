# SPDX-License-Identifier: MIT
# shellcheck shell=bash
# Sourced by check-bundle.sh and check-widget.sh, which define fail.
archs() { lipo -archs "$1" 2>/dev/null || fail "$1 is not a Mach-O file"; }
rpaths() { otool -arch "$2" -l "$1" | awk '$2 == "LC_RPATH" { getline; getline; print $2 }'; } # <binary> <arch>
# The kit's descriptor is imported: a binary that carries its own copy of the kit casts nothing across the seam.
shares_kit() { # <binary> <arch>
  local symbols
  # Captured first: `grep -q` closing the pipe early would SIGPIPE nm and fail under pipefail.
  symbols=$(nm -arch "$2" "$1" | xcrun swift-demangle)
  grep -Eq '^[[:space:]]+U protocol descriptor for MTatsPluginKit.PluginEntry$' <<<"$symbols"
}
