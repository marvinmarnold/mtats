#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Fetches Sparkle's CLI tools (generate_keys, sign_update, generate_appcast) at the version
# pinned in Package.swift, verified against a recorded SHA-256.
set -euo pipefail
cd "$(dirname "$0")/.."
SPARKLE_VERSION="2.11.1"
SPARKLE_TOOLS_SHA256="d1ab0b72bb04127d1bc3c530a65521a69399149c772d18937e4b5a18a73ade98"
DEST=.build/sparkle-tools
# "version" beside the tools says what was unpacked: tools of another version than the pin are fetched again.
[[ -x "$DEST/bin/generate_appcast" && "$(cat "$DEST/version" 2>/dev/null)" == "$SPARKLE_VERSION" ]] && exit 0
mkdir -p "$DEST"
# Everything happens in a new folder of this run; tools already there are moved into it, not deleted.
WORK=$(mktemp -d "$DEST/fetch.XXXXXX")
curl -fsSL -o "$WORK/sparkle.tar.xz" "https://github.com/sparkle-project/Sparkle/releases/download/$SPARKLE_VERSION/Sparkle-$SPARKLE_VERSION.tar.xz"
echo "$SPARKLE_TOOLS_SHA256  $WORK/sparkle.tar.xz" | shasum -a 256 -c -
tar -xJf "$WORK/sparkle.tar.xz" -C "$WORK" ./bin
: >"$DEST/version"
[[ ! -e "$DEST/bin" ]] || mv "$DEST/bin" "$WORK/old-bin"
mv "$WORK/bin" "$DEST/bin"
echo "$SPARKLE_VERSION" >"$DEST/version"
echo "Fetched Sparkle $SPARKLE_VERSION tools into $DEST"
