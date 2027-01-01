#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Usage: check-widget.sh <path/to/Name.bundle>
# A widget, as the Host loads it: a library that reaches the shared kit through the Host's one load path,
# has its Core inside it and holds the class its Info.plist names. Each of these fails without an error.
set -euo pipefail
fail() { echo "check-widget: $*" >&2; exit 1; }
# shellcheck source=Scripts/lib-binary.sh
source "$(dirname "$0")/lib-binary.sh"
b="$1"; name=$(basename "$b")
PLIST="$b/Contents/Info.plist"
bin="$b/Contents/MacOS/$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$PLIST")"
class=$(/usr/libexec/PlistBuddy -c 'Print :NSPrincipalClass' "$PLIST")
# Assigned first: a `for` list and a `[[ ]]` swallow the failure of a command substitution.
ARCHS=$(archs "$bin")
for arch in $ARCHS; do
  header=$(otool -arch "$arch" -hv "$bin")
  grep -qw DYLIB <<<"$header" || fail "$name is not a dynamic library"
  paths=$(rpaths "$bin" "$arch")
  [[ -z "$paths" ]] || fail "$name has a load path of its own: $paths"
  own=$(otool -arch "$arch" -D "$bin" | awk 'NR > 1')
  named=$(otool -arch "$arch" -L "$bin" | awk -v own="$own" 'NR > 1 && $1 != own && $1 ~ /^@/ { print $1 }')
  [[ "$named" == "@rpath/libMTatsPluginKit.dylib" ]] || fail "$name must name the kit and no other library of ours, got: $named"
  shares_kit "$bin" "$arch" || fail "$name does not import the kit's PluginEntry descriptor (it carries its own copy)"
  symbols=$(nm -arch "$arch" "$bin")
  grep -qE " [DS] _OBJC_CLASS_\\\$_${class}\$" <<<"$symbols" || fail "$name has no class $class, its NSPrincipalClass"
done
