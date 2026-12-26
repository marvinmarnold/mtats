#!/usr/bin/env bash
# Scripts/build-plugin.sh
# SPDX-License-Identifier: MIT
set -euo pipefail

# Usage: build-plugin.sh <WidgetName>
# Assembles .build/plugins/<WidgetName>Widget.bundle from the library that the package manager built in
# MTATS_BIN_DIR. package-app.sh builds first and calls this.

NAME="$1"
BUNDLE=".build/plugins/${NAME}Widget.bundle"
rm -rf "$BUNDLE"
mkdir -p "$BUNDLE/Contents/MacOS"
cp "${MTATS_BIN_DIR:?package-app.sh sets it}/lib${NAME}Widget.dylib" "$BUNDLE/Contents/MacOS/${NAME}Widget"
# No load path of its own: the Host's one finds the kit.
Scripts/set-rpaths.sh "$BUNDLE/Contents/MacOS/${NAME}Widget"
cp "Plugins/${NAME}Widget/Info.plist" "$BUNDLE/Contents/Info.plist"
echo "Assembled $BUNDLE"
