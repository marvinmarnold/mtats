#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Usage: smoke-copy.sh <path/to/mtats.app> <dest.app> [identifier]
# A copy of a packaged mtats with an identifier (default com.mtats.app.smoke), and so preferences, of its
# own. Only the copy's outer bundle is signed again, ad hoc: that needs no signing identity.
set -euo pipefail
APP="$1"; DEST="$2"; ID="${3:-com.mtats.app.smoke}"
fail() { echo "smoke-copy: $*" >&2; exit 1; }
[[ "$ID" =~ ^com\.mtats\.app\.[A-Za-z0-9.-]+$ ]] || fail "the identifier must be com.mtats.app.<something>, not $ID"
[[ ! -e "$DEST" && ! -L "$DEST" ]] || fail "$DEST already exists"
ditto "$APP" "$DEST"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $ID" "$DEST/Contents/Info.plist"
# A test copy must not take the links of the real app.
/usr/libexec/PlistBuddy -c "Delete :CFBundleURLTypes" "$DEST/Contents/Info.plist" 2>/dev/null || true
OUT=$(codesign --force --options runtime --identifier "$ID" --entitlements "$(dirname "$0")/mtats.entitlements" --sign - "$DEST" 2>&1) \
  || fail "$OUT"
codesign --verify --deep --strict "$DEST"
