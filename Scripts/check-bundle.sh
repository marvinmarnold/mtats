#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Usage: check-bundle.sh <path/to/mtats.app> [--release] [--sparkle] [--signed]
#        check-bundle.sh --updater-version <path/to/Sparkle.framework>   only that part of --sparkle
set -euo pipefail
cd "$(dirname "$0")/.."
fail() { echo "check-bundle: $*" >&2; exit 1; }
# The framework must carry the version that Package.swift pins; the pin is not written here again.
check_updater_version() { # <path/to/Sparkle.framework, absolute or from the repo>
  local plist="$1/Versions/B/Resources/Info.plist" pin found
  pin=$(sed -nE 's#^ *url: ".*/Sparkle/releases/download/([^/"]+)/Sparkle-for-Swift-Package-Manager\.zip",$#\1#p' Package.swift)
  [[ -n "$pin" ]] || fail "no pinned updater version found in Package.swift"
  [[ -f "$plist" ]] || fail "no Info.plist in the updater framework: $plist"
  found=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist") || fail "no version in $plist"
  [[ "$found" == "$pin" ]] || fail "the updater framework is version $found, Package.swift pins $pin"
}
if [[ "${1:-}" == --updater-version ]]; then check_updater_version "${2:?usage: check-bundle.sh --updater-version <path/to/Sparkle.framework>}"; exit 0; fi
APP="$1"; shift
RELEASE=0; SPARKLE=0; SIGNED=0
for a in "$@"; do case "$a" in --release) RELEASE=1;; --sparkle) SPARKLE=1;; --signed) SIGNED=1;; *) echo "unknown flag $a" >&2; exit 2;; esac; done
HOST="$APP/Contents/MacOS/mtats"

[[ -f "$APP/Contents/Frameworks/libMTatsPluginKit.dylib" ]] || fail "libMTatsPluginKit.dylib not in Contents/Frameworks"
find "$APP/Contents/MacOS" -maxdepth 1 -name '*.dylib' 2>/dev/null | grep -q . && fail "a dylib is still in Contents/MacOS"
otool -L "$HOST" | grep -q "@rpath/libMTatsPluginKit.dylib" || fail "Host does not reference @rpath/libMTatsPluginKit.dylib"
source Scripts/lib-binary.sh
# Assigned first: a `for` list swallows the failure of a command substitution.
HOST_ARCHS=$(archs "$HOST")
for arch in $HOST_ARCHS; do
  RPATHS=$(rpaths "$HOST" "$arch")
  [[ "$RPATHS" == "@executable_path/../Frameworks" ]] || fail "Host rpaths must be exactly @executable_path/../Frameworks, got: $RPATHS"
  shares_kit "$HOST" "$arch" || fail "PluginEntry descriptor is not an undefined reference (ADR-0005 static-embedding regression)"
done
# Ours, not Sparkle's: the Host, the kit, the helper and the eight widgets.
HELPER="$APP/Contents/Helpers/mtats-agent"
[[ -x "$HELPER" ]] || fail "mtats-agent not in Contents/Helpers"
HELPER_LIBS=$(otool -arch all -L "$HELPER") || fail "otool cannot read the libraries of $HELPER"
grep -q '^[[:space:]]*@' <<<"$HELPER_LIBS" && fail "the helper must load nothing by an @ path: $HELPER_LIBS"
OURS=("$HOST" "$APP/Contents/Frameworks/libMTatsPluginKit.dylib" "$HELPER")
for b in "$APP"/Contents/Resources/Plugins/*.bundle; do
  OURS+=("$b/Contents/MacOS/$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$b/Contents/Info.plist")")
done
(( ${#OURS[@]} == 11 )) || fail "expected eleven binaries of our own (the Host, the kit, the helper, eight widgets), found ${#OURS[@]}"
STAMPS=(); if (( RELEASE )); then STAMPS=(--release); fi
Scripts/check-min-macos.sh ${STAMPS[@]+"${STAMPS[@]}"} "${OURS[@]}" \
  || fail "a binary is not built as Scripts/min-macos.txt, Scripts/linker-version.txt and ADR-0003 state"
# No load path into a build or toolchain folder, in any of the eleven.
for bin in "${OURS[@]}"; do
  for arch in $(archs "$bin"); do
    # Read first, filtered after: a filter that finds nothing may end in failure, a failed otool may not.
    paths=$(rpaths "$bin" "$arch") || fail "otool cannot read the load paths of $bin"
    libs=$(otool -arch "$arch" -L "$bin") || fail "otool cannot read the libraries of $bin"
    ABSOLUTE=$( { grep -vx /usr/lib/swift <<<"$paths"; awk 'NR > 1 { print $1 }' <<<"$libs" | grep -vE '^(/usr/lib/|/System/Library/)'; } | grep '^/' || true)
    [[ -z "$ABSOLUTE" ]] || fail "$bin has an absolute load path: $ABSOLUTE"
  done
done
for b in "$APP"/Contents/Resources/Plugins/*.bundle; do
  Scripts/check-widget.sh "$b" || fail "$(basename "$b") would not load as the Host loads it"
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
  check_updater_version "$APP/Contents/Frameworks/Sparkle.framework"
  otool -L "$HOST" | grep -q "@rpath/Sparkle.framework/Versions/B/Sparkle" || fail "Host does not link Sparkle"
fi
if (( SIGNED )); then
  codesign --verify --deep --strict "$APP" || fail "codesign --verify --deep --strict failed"
  ENT=$(codesign -d --entitlements - --xml "$APP" 2>/dev/null)
  [[ "$(grep -o '<key>[^<]*</key>' <<<"$ENT" | LC_ALL=C sort | tr -d '\n')" == "<key>com.apple.security.automation.apple-events</key><key>com.apple.security.cs.disable-library-validation</key>" ]] \
    || fail "entitlements must be exactly apple-events and disable-library-validation, got: $(grep -o '<key>[^<]*</key>' <<<"$ENT" | tr '\n' ' ')"
  SIGINFO=$(codesign -d --verbose=4 "$APP" 2>&1)
  grep -q 'flags=.*runtime' <<<"$SIGINFO" || fail "hardened runtime flag missing"
fi
echo "check-bundle: OK ($APP)"
