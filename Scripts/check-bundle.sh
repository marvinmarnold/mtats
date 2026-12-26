#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Usage: check-bundle.sh <path/to/mtats.app> [--release] [--sparkle] [--signed]
set -euo pipefail
cd "$(dirname "$0")/.."
APP="$1"; shift
RELEASE=0; SPARKLE=0; SIGNED=0
for a in "$@"; do case "$a" in --release) RELEASE=1;; --sparkle) SPARKLE=1;; --signed) SIGNED=1;; *) echo "unknown flag $a" >&2; exit 2;; esac; done
HOST="$APP/Contents/MacOS/mtats"
fail() { echo "check-bundle: $*" >&2; exit 1; }

[[ -f "$APP/Contents/Frameworks/libMTatsPluginKit.dylib" ]] || fail "libMTatsPluginKit.dylib not in Contents/Frameworks"
ls "$APP/Contents/MacOS" | grep -q '\.dylib$' && fail "a dylib is still in Contents/MacOS"
otool -L "$HOST" | grep -q "@rpath/libMTatsPluginKit.dylib" || fail "Host does not reference @rpath/libMTatsPluginKit.dylib"
archs() { lipo -archs "$1" 2>/dev/null || fail "$1 is not a Mach-O file"; }
rpaths() { otool -arch "$2" -l "$1" | awk '$2 == "LC_RPATH" { getline; getline; print $2 }'; } # <binary> <arch>
# The kit's descriptor is imported: a binary that carries its own copy of the kit casts nothing across the seam.
shares_kit() { # <binary> <arch>
  local symbols
  # Captured first: `grep -q` closing the pipe early would SIGPIPE nm and fail under pipefail.
  symbols=$(nm -arch "$2" "$1" | xcrun swift-demangle)
  grep -Eq '^[[:space:]]+U protocol descriptor for MTatsPluginKit.PluginEntry$' <<<"$symbols"
}
# Assigned first: a `for` list swallows the failure of a command substitution.
HOST_ARCHS=$(archs "$HOST")
for arch in $HOST_ARCHS; do
  RPATHS=$(rpaths "$HOST" "$arch")
  [[ "$RPATHS" == "@executable_path/../Frameworks" ]] || fail "Host rpaths must be exactly @executable_path/../Frameworks, got: $RPATHS"
  shares_kit "$HOST" "$arch" || fail "PluginEntry descriptor is not an undefined reference (ADR-0005 static-embedding regression)"
done
# Ours, not Sparkle's: the Host, the kit and the four widgets.
OURS=("$HOST" "$APP/Contents/Frameworks/libMTatsPluginKit.dylib")
for b in "$APP"/Contents/Resources/Plugins/*.bundle; do
  OURS+=("$b/Contents/MacOS/$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$b/Contents/Info.plist")")
done
(( ${#OURS[@]} == 6 )) || fail "expected six binaries of our own (the Host, the kit, four widgets), found ${#OURS[@]}"
Scripts/check-min-macos.sh "${OURS[@]}" || fail "a binary is not built as Scripts/min-macos.txt and ADR-0003 state"
# No load path into a build or toolchain folder, in any of the six.
for bin in "${OURS[@]}"; do
  for arch in $(archs "$bin"); do
    ABSOLUTE=$( { rpaths "$bin" "$arch" | grep -vx /usr/lib/swift; otool -arch "$arch" -L "$bin" | awk 'NR > 1 { print $1 }' | grep -vE '^(/usr/lib/|/System/Library/)'; } | grep '^/' || true)
    [[ -z "$ABSOLUTE" ]] || fail "$bin has an absolute load path: $ABSOLUTE"
  done
done
# A widget, as the Host loads it: a library that reaches the shared kit through the Host's one load path,
# has its Core inside it and holds the class its Info.plist names. Each of these fails without an error.
for b in "$APP"/Contents/Resources/Plugins/*.bundle; do
  PLIST="$b/Contents/Info.plist"; name=$(basename "$b")
  bin="$b/Contents/MacOS/$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$PLIST")"
  class=$(/usr/libexec/PlistBuddy -c 'Print :NSPrincipalClass' "$PLIST")
  for arch in $(archs "$bin"); do
    header=$(otool -arch "$arch" -hv "$bin")
    grep -qw DYLIB <<<"$header" || fail "$name is not a dynamic library"
    [[ -z "$(rpaths "$bin" "$arch")" ]] || fail "$name has a load path of its own: $(rpaths "$bin" "$arch")"
    own=$(otool -arch "$arch" -D "$bin" | awk 'NR > 1')
    named=$(otool -arch "$arch" -L "$bin" | awk -v own="$own" 'NR > 1 && $1 != own && $1 ~ /^@/ { print $1 }')
    [[ "$named" == "@rpath/libMTatsPluginKit.dylib" ]] || fail "$name must name the kit and no other library of ours, got: $named"
    shares_kit "$bin" "$arch" || fail "$name does not import the kit's PluginEntry descriptor (it carries its own copy)"
    symbols=$(nm -arch "$arch" "$bin")
    grep -qE " [DS] _OBJC_CLASS_\\\$_${class}\$" <<<"$symbols" || fail "$name has no class $class, its NSPrincipalClass"
  done
done
[[ -f "$APP/Contents/Resources/AppIcon.icns" ]] || fail "AppIcon.icns missing from Contents/Resources"
PB=/usr/libexec/PlistBuddy
[[ "$($PB -c 'Print :CFBundleIdentifier' "$APP/Contents/Info.plist")" == com.mtats.app ]] || fail "CFBundleIdentifier must be com.mtats.app"
[[ "$($PB -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")" == "$(Scripts/version.sh version)" ]] || fail "CFBundleShortVersionString mismatch"
[[ "$($PB -c 'Print :CFBundleVersion' "$APP/Contents/Info.plist")" == "$(Scripts/version.sh build)" ]] || fail "CFBundleVersion mismatch"
[[ "$($PB -c 'Print :CFBundleIconFile' "$APP/Contents/Info.plist")" == "AppIcon" ]] || fail "CFBundleIconFile must be AppIcon"
if (( RELEASE )); then
  [[ "$($PB -c 'Print :SUFeedURL' "$APP/Contents/Info.plist")" == "https://mtats.app/appcast.xml" ]] || fail "release SUFeedURL"
else
  $PB -c 'Print :SUFeedURL' "$APP/Contents/Info.plist" >/dev/null 2>&1 && fail "debug bundle must not contain SUFeedURL"
fi
if (( SPARKLE )); then
  [[ -d "$APP/Contents/Frameworks/Sparkle.framework" ]] || fail "Sparkle.framework missing"
  otool -L "$HOST" | grep -q "@rpath/Sparkle.framework/Versions/B/Sparkle" || fail "Host does not link Sparkle"
fi
if (( SIGNED )); then
  codesign --verify --deep --strict "$APP" || fail "codesign --verify --deep --strict failed"
  ENT=$(codesign -d --entitlements - --xml "$APP" 2>/dev/null)
  [[ "$(grep -o '<key>[^<]*</key>' <<<"$ENT")" == "<key>com.apple.security.cs.disable-library-validation</key>" ]] \
    || fail "entitlements must be exactly disable-library-validation, got: $(grep -o '<key>[^<]*</key>' <<<"$ENT" | tr '\n' ' ')"
  SIGINFO=$(codesign -d --verbose=4 "$APP" 2>&1)
  grep -q 'flags=.*runtime' <<<"$SIGINFO" || fail "hardened runtime flag missing"
fi
echo "check-bundle: OK ($APP)"
