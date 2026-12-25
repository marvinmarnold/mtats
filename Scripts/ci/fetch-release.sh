#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Usage: fetch-release.sh <tag> <dest-dir>
# Downloads the DMG of a GitHub release, checks it against the published SHA-256, copies the app to
# <dest-dir>/mtats.app and requires that it is notarised: the checksum comes from the same release, so it proves
# the download and not the source. Needs `gh` with read access (GH_TOKEN and GH_REPO in CI).
set -euo pipefail
TAG="$1"; DEST="$2"
[[ "$TAG" =~ ^v[0-9]+\.[0-9]+\.[0-9]+(-rc\.[0-9]+)?$ ]] || { echo "fetch-release: bad tag: $TAG" >&2; exit 1; }
DMG="mtats-${TAG#v}.dmg"
T=$(mktemp -d)
trap 'hdiutil detach -quiet "$T/mnt" 2>/dev/null || true; rm -rf "$T"' EXIT
gh release download "$TAG" --dir "$T" --pattern "$DMG" --pattern "$DMG.sha256"
(cd "$T" && shasum -a 256 -c "$DMG.sha256")
/usr/bin/perl -e 'alarm shift; exec @ARGV' 120 hdiutil attach -quiet -readonly -nobrowse -mountpoint "$T/mnt" "$T/$DMG"
mkdir -p "$DEST"
ditto "$T/mnt/mtats.app" "$DEST/mtats.app"
spctl -a -vv "$DEST/mtats.app" 2>&1 | grep -F 'source=Notarized Developer ID' || { echo "fetch-release: the app is not notarised" >&2; exit 1; }
echo "fetch-release: $DEST/mtats.app"
