#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Usage: check-package.sh <path/to/mtats.app>
# The gate's checks on a release package that check-bundle.sh has passed: that check-bundle.sh would have
# noticed a bad one, what Sparkle ships with, and the DMG made from it. It writes only to copies.
set -euo pipefail
cd "$(dirname "$0")/.."
APP="$1"
fail() { echo "check-package: $*" >&2; exit 1; }
T=$(mktemp -d); trap 'hdiutil detach -quiet "$T/mnt" 2>/dev/null || true; rm -rf "$T"' EXIT

[[ ! -d "$APP/Contents/Frameworks/Sparkle.framework/Versions/B/XPCServices" ]] \
  || fail "XPCServices should be stripped (non-sandboxed host; spike (b))"
Scripts/fetch-sparkle-tools.sh >/dev/null
for t in generate_keys sign_update generate_appcast; do [[ -x ".build/sparkle-tools/bin/$t" ]] || fail "missing $t"; done

rejects() { # <expected words>: check-bundle.sh refuses the copy, and for that reason
  local out; out=$(Scripts/check-bundle.sh "$T/mtats.app" --release 2>&1) && fail "should be rejected: $1"
  grep -qF -- "$1" <<<"$out" || fail "expected '$1', got: $out"
}
# The minimum macOS of each of our eleven binaries, and no fewer than eleven.
OURS=(MacOS/mtats Frameworks/libMTatsPluginKit.dylib)
for w in Agents CPU RAM GPU Network Disk Battery Checkup; do OURS+=("Resources/Plugins/${w}Widget.bundle/Contents/MacOS/${w}Widget"); done
OURS+=(Helpers/mtats-agent)
for f in "${OURS[@]}"; do
  ditto "$APP" "$T/mtats.app"
  vtool -set-build-version macos 14.0 14.0 -replace -output "$T/old" "$T/mtats.app/Contents/$f" 2>/dev/null
  cat "$T/old" >"$T/mtats.app/Contents/$f"
  rejects "$f is stamped minos 14.0"
done
# And, as this package is a release, its SDK stamp and its linker, on the last of them.
MIN_MACOS=$(Scripts/min-macos.sh)
SDK_STAMP=$(Scripts/min-macos.sh sdk)
restamped() { # <sdk> <ld version> <expected words>
  ditto "$APP" "$T/mtats.app"
  vtool -set-build-version macos "$MIN_MACOS" "$1" -tool ld "$2" -replace -output "$T/old" "$T/mtats.app/Contents/${OURS[5]}" 2>/dev/null
  cat "$T/old" >"$T/mtats.app/Contents/${OURS[5]}"
  rejects "${OURS[5]} $3"
}
restamped 27.0 "$(<Scripts/linker-version.txt)" "is stamped sdk 27.0"
restamped "$SDK_STAMP" 1267.0 "was linked by ld 1267.0"
# One architecture missing, in a binary of ours and in a part of Sparkle.
for f in "${OURS[0]}" Frameworks/Sparkle.framework/Versions/B/Autoupdate; do
  ditto "$APP" "$T/mtats.app"
  lipo "$T/mtats.app/Contents/$f" -thin arm64 -output "$T/old"
  cat "$T/old" >"$T/mtats.app/Contents/$f"
  rejects "$f is built for arm64, not arm64 and x86_64"
done
ditto "$APP" "$T/mtats.app"; rm -r "$T/mtats.app/Contents/Resources/Plugins/GPUWidget.bundle"
rejects "found 10"
# A copy for the smoke test can never ship.
rm -r "$T/mtats.app"; Scripts/smoke-copy.sh "$APP" "$T/mtats.app"
rejects "CFBundleIdentifier must be com.mtats.app"

# The helper starts by itself, with nothing beside it: called without a command it says how.
HELP=$("$APP/Contents/Helpers/mtats-agent" 2>&1) && fail "the helper should end with its usage"
grep -q "usage: mtats-agent" <<<"$HELP" || fail "the packaged helper does not start: $HELP"

Scripts/make-dmg.sh "$APP" "$T/x.dmg"
hdiutil attach -quiet -nobrowse -mountpoint "$T/mnt" "$T/x.dmg"
[[ -d "$T/mnt/mtats.app" ]] || fail "app missing from DMG"
[[ "$(readlink "$T/mnt/Applications")" == "/Applications" ]] || fail "Applications symlink missing"
[[ -f "$T/mnt/.VolumeIcon.icns" ]] || fail "volume icon missing"
xattr -px com.apple.FinderInfo "$T/mnt" | tr -d ' \n' | grep -qi '^0000000000000000040' || fail "custom-icon flag missing"
# The designed window: its picture, its layout, and the one naming the other under this volume's name.
[[ -f "$T/mnt/.background/background.tiff" ]] || fail "window background missing"
[[ -f "$T/mnt/.DS_Store" ]] || fail "window layout missing"
VOLNAME=$(/usr/sbin/diskutil info -plist "$T/mnt" | plutil -extract VolumeName raw -)
/usr/bin/python3 Scripts/dmg/check-layout.py "$T/mnt" "$VOLNAME" || fail "window layout is wrong"
echo "check-package: OK ($APP)"
