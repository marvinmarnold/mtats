#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Usage: fetch-release.sh <tag> <dest-dir>
# Downloads the DMG of a GitHub release, checks it against the published SHA-256 and copies the app to
# <dest-dir>/mtats.app. Needs `gh` with read access (GH_TOKEN and GH_REPO in CI).
set -euo pipefail
TAG="$1"; DEST="$2"
[[ "$TAG" =~ ^v[0-9]+\.[0-9]+\.[0-9]+(-rc\.[0-9]+)?$ ]] || { echo "fetch-release: bad tag: $TAG" >&2; exit 1; }
DMG="mtats-${TAG#v}.dmg"
T=$(mktemp -d)
trap 'hdiutil detach -quiet "$T/mnt" 2>/dev/null || true; rm -rf "$T"' EXIT
gh release download "$TAG" --dir "$T" --pattern "$DMG" --pattern "$DMG.sha256"
(cd "$T" && shasum -a 256 -c "$DMG.sha256")
hdiutil attach -quiet -readonly -nobrowse -mountpoint "$T/mnt" "$T/$DMG"
mkdir -p "$DEST"
ditto "$T/mnt/mtats.app" "$DEST/mtats.app"
echo "fetch-release: $DEST/mtats.app"
