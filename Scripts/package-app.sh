#!/usr/bin/env bash
# Scripts/package-app.sh
# SPDX-License-Identifier: MIT
# Usage: package-app.sh [-c debug|release]   (default debug; Scripts/dev.sh uses the default)
set -euo pipefail
CONFIG=debug
while getopts "c:" opt; do case "$opt" in c) CONFIG="$OPTARG" ;; *) exit 2 ;; esac; done
case "$CONFIG" in debug|release) ;; *) echo "configuration must be debug or release" >&2; exit 2 ;; esac

# One binary for Apple silicon and Intel (ADR-0011). Each architecture is built on its own and the two are
# joined with lipo: a build of both at once is another build system's, with another layout.
PRODUCTS=(mtats mtats-agent libMTatsPluginKit.dylib)
for widget in Agents CPU RAM GPU Network Disk Battery Checkup; do
  PRODUCTS+=("lib${widget}Widget.dylib")
done
SLICES=.build/slices
rm -rf "$SLICES"
mkdir -p "$SLICES/universal"
for arch in arm64 x86_64; do
  swift build -c "$CONFIG" --arch "$arch"
  # The .build/<config> convenience symlink is not created by every toolchain (hosted runners lack it).
  BIN=$(swift build -c "$CONFIG" --arch "$arch" --show-bin-path)
  # Copied away at once: the next build may use the same folder.
  mkdir "$SLICES/$arch"
  for f in "${PRODUCTS[@]}"; do
    cp "$BIN/$f" "$SLICES/$arch/$f"
    # Load paths into the build differ between the two, and only a path that both have can be deleted later.
    Scripts/set-rpaths.sh "$SLICES/$arch/$f"
  done
done
for f in "${PRODUCTS[@]}"; do
  lipo -create "$SLICES/arm64/$f" "$SLICES/x86_64/$f" -output "$SLICES/universal/$f"
done
BIN_DIR="$SLICES/universal"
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

# The helper that Set up copies out. It loads nothing of ours, so it gets no load path at all.
mkdir -p "$APP/Contents/Helpers"
cp "$BIN_DIR/mtats-agent" "$APP/Contents/Helpers/mtats-agent"
Scripts/set-rpaths.sh "$APP/Contents/Helpers/mtats-agent"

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

OURS=("$HOST" "$APP/Contents/Frameworks/libMTatsPluginKit.dylib" "$APP/Contents/Helpers/mtats-agent")
for widget in Agents CPU RAM GPU Network Disk Battery Checkup; do
  OURS+=("$APP/Contents/Resources/Plugins/${widget}Widget.bundle/Contents/MacOS/${widget}Widget")
done
Scripts/stamp-sdk.sh "${OURS[@]}"

Scripts/sign-app.sh "$APP"
echo "Packaged $APP ($CONFIG)"
