#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Usage: make-dmg.sh <path/to/mtats.app> <out.dmg>
# Drag-to-Applications image with the app icon as the volume icon (spec 2026-10-17 §7.2). Its window is
# designed: Resources/dmg holds the picture and the Finder layout, made by Scripts/dmg/make-window.sh, so
# no Finder is scripted here. The layout finds the picture by volume name, which therefore has no version.
set -euo pipefail
APP="$1"; OUT="$2"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
STAGE=$(mktemp -d); MNT=$(mktemp -d); RW="$STAGE.rw.dmg"
# hdiutil can find a volume busy just after it was written (seen on the hosted macOS 27 image), so it is tried again.
# Not -quiet, which would hide why it failed.
retry() { local i; for i in 1 2 3 4; do "$@" >/dev/null && return 0; sleep 3; done; "$@" >/dev/null; }
cleanup() { hdiutil detach -quiet "$MNT" 2>/dev/null || true; rm -rf "$STAGE" "$MNT" "$RW"; }
trap cleanup EXIT
ditto "$APP" "$STAGE/mtats.app"
ln -s /Applications "$STAGE/Applications"
cp "$ROOT/Resources/AppIcon.icns" "$STAGE/.VolumeIcon.icns"
mkdir "$STAGE/.background"
cp "$ROOT/Resources/dmg/background.tiff" "$STAGE/.background/"
cp "$ROOT/Resources/dmg/DS_Store" "$STAGE/.DS_Store"
retry hdiutil create -volname mtats -srcfolder "$STAGE" -fs HFS+ -format UDRW -ov "$RW"
hdiutil attach -nobrowse -noautoopen -mountpoint "$MNT" "$RW" >/dev/null
# Finder's kHasCustomIcon flag (0x0400) lives at byte offset 8 of the 32-byte com.apple.FinderInfo attribute.
xattr -wx com.apple.FinderInfo \
  "0000000000000000040000000000000000000000000000000000000000000000" "$MNT"
retry hdiutil detach "$MNT"
rm -f "$OUT"
retry hdiutil convert "$RW" -format UDZO -ov -o "$OUT"
echo "Created $OUT"
