#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Usage: make-window.sh
# Remakes Resources/dmg/{background.tiff,DS_Store}, which make-dmg.sh copies into the image. Run it on a
# Mac when the design changes, with no volume called "mtats" mounted, and commit the two files. Neither
# the gate nor a release runs it, so its Python packages are never part of a release.
set -euo pipefail
cd "$(dirname "$0")/../.."
MNT=/Volumes/mtats # the picture is found by volume name and path, so this is where it must be made
[[ ! -e "$MNT" ]] || { echo "make-window: eject $MNT first" >&2; exit 1; }
T=$(mktemp -d); trap 'hdiutil detach -quiet "$MNT" 2>/dev/null || true; rm -rf "$T"' EXIT
python3 -m venv "$T/venv"
"$T/venv/bin/pip" install -q --require-hashes -r Scripts/dmg/requirements.txt
swift Scripts/dmg/render-background.swift "$T"
tiffutil -cathidpicheck "$T/background.png" "$T/background@2x.png" -out Resources/dmg/background.tiff
hdiutil create -quiet -volname mtats -size 10m -fs HFS+ "$T/rw.dmg"
hdiutil attach -quiet -nobrowse -noautoopen "$T/rw.dmg"
mkdir "$MNT/.background"
cp Resources/dmg/background.tiff "$MNT/.background/"
"$T/venv/bin/python" Scripts/dmg/make-layout.py "$MNT" "$PWD/Resources/dmg/DS_Store"
echo "Wrote Resources/dmg/background.tiff and Resources/dmg/DS_Store"
