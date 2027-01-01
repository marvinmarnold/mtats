#!/usr/bin/env bash
# Scripts/package-app.sh
# SPDX-License-Identifier: MIT
# Usage: package-app.sh [-c debug|release]   (default debug; Scripts/dev.sh uses the default)
set -euo pipefail
CONFIG=debug
while getopts "c:" opt; do case "$opt" in c) CONFIG="$OPTARG" ;; *) exit 2 ;; esac; done
case "$CONFIG" in debug|release) ;; *) echo "configuration must be debug or release" >&2; exit 2 ;; esac

# The same flags on both calls. arm64 only: without --arch, what gets two architectures depends on the toolchain.
FLAGS=(-c "$CONFIG" --arch arm64)
swift build "${FLAGS[@]}"
# The .build/<config> convenience symlink is not created by every toolchain (hosted runners lack it).
BIN_DIR=$(swift build "${FLAGS[@]}" --show-bin-path)
export MTATS_BIN_DIR="$BIN_DIR"
for widget in Agents CPU RAM GPU Network Disk Battery Checkup; do
  Scripts/build-plugin.sh "$widget"
done

SPARKLE_FW=$(find .build/artifacts -type d -path '*Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework' 2>/dev/null | head -1)
[[ -n "$SPARKLE_FW" ]] || { echo "package-app.sh: Sparkle.framework not found under .build/artifacts" >&2; exit 1; }

APP=".build/mtats.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Frameworks" "$APP/Contents/Resources/Plugins"

# The kit is a package of its own, so the Host that SwiftPM links uses @rpath/libMTatsPluginKit.dylib.
# It comes with load paths into the build and the toolchain; a shipped one has exactly one.
HOST="$APP/Contents/MacOS/mtats"
cp "$BIN_DIR/mtats" "$HOST"
Scripts/set-rpaths.sh "$HOST" "@executable_path/../Frameworks"

Scripts/render-info-plist.sh "$APP/Contents/Info.plist" "$CONFIG"

for widget in Agents CPU RAM GPU Network Disk Battery Checkup; do
  cp -R ".build/plugins/${widget}Widget.bundle" "$APP/Contents/Resources/Plugins/"
done
cp "$BIN_DIR/libMTatsPluginKit.dylib" "$APP/Contents/Frameworks/"
# It names no library by @rpath, and below macOS 26 its build adds a load path into the toolchain.
Scripts/set-rpaths.sh "$APP/Contents/Frameworks/libMTatsPluginKit.dylib"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
ditto "$SPARKLE_FW" "$APP/Contents/Frameworks/Sparkle.framework"
# mtats is not sandboxed; Sparkle's XPC services exist only for sandboxed hosts (spec spike (b) outcome).
rm -rf "$APP/Contents/Frameworks/Sparkle.framework/Versions/B/XPCServices"

OURS=("$HOST" "$APP/Contents/Frameworks/libMTatsPluginKit.dylib")
for widget in Agents CPU RAM GPU Network Disk Battery Checkup; do
  OURS+=("$APP/Contents/Resources/Plugins/${widget}Widget.bundle/Contents/MacOS/${widget}Widget")
done
Scripts/stamp-sdk.sh "${OURS[@]}"

# SPIKE: the panel helper is the app's own binary in a bundle of its own.
H="$APP/Contents/Helpers/Panel.app"
mkdir -p "$H/Contents/MacOS"
cp "$HOST" "$H/Contents/MacOS/mtats"
Scripts/set-rpaths.sh "$H/Contents/MacOS/mtats" "@executable_path/../../../../Frameworks"
cp "$APP/Contents/Info.plist" "$H/Contents/Info.plist"
PB=/usr/libexec/PlistBuddy
$PB -c "Set :CFBundleIdentifier com.mtats.app.panel" -c "Set :CFBundleName mtats Panel" "$H/Contents/Info.plist"
$PB -c "Delete :CFBundleURLTypes" "$H/Contents/Info.plist"
$PB -c "Delete :SUFeedURL" "$H/Contents/Info.plist" 2>/dev/null || true # a debug build has none

Scripts/sign-app.sh "$APP"
echo "Packaged $APP ($CONFIG)"
