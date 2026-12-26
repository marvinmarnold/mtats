#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# fetch-sparkle-tools.sh keeps tools of the pinned version and fetches again for any other. A stand-in
# curl serves a made-up archive; the copy of the script pins that archive's checksum.
set -euo pipefail
cd "$(dirname "$0")/../.."
fail() { echo "  $*" >&2; exit 1; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
# shellcheck source=Scripts/tests/lib-fake-curl.sh
source Scripts/tests/lib-fake-curl.sh
install_fake_curl "$T/fake"
export FAKE_CURL_ROOT="$T/server" FAKE_CURL_LOG="$T/curl.log"
VERSION=$(sed -nE 's/^SPARKLE_VERSION="([^"]+)"$/\1/p' Scripts/fetch-sparkle-tools.sh)
[[ -n "$VERSION" ]] || fail "no pinned version found"

mkdir -p "$T/archive/bin" "$T/server/sparkle-project/Sparkle/releases/download/$VERSION" "$T/repo/Scripts"
printf '#!/bin/sh\necho fetched\n' >"$T/archive/bin/generate_appcast"; chmod +x "$T/archive/bin/generate_appcast"
ARCHIVE="$T/server/sparkle-project/Sparkle/releases/download/$VERSION/Sparkle-$VERSION.tar.xz"
tar -cJf "$ARCHIVE" -C "$T/archive" ./bin
SHA=$(shasum -a 256 "$ARCHIVE" | cut -d' ' -f1)
sed "s/^SPARKLE_TOOLS_SHA256=.*/SPARKLE_TOOLS_SHA256=\"$SHA\"/" Scripts/fetch-sparkle-tools.sh >"$T/repo/Scripts/fetch-sparkle-tools.sh"
DEST="$T/repo/.build/sparkle-tools"

fetch() { : >"$T/curl.log"; bash "$T/repo/Scripts/fetch-sparkle-tools.sh" >"$T/out" 2>&1; }
downloads() { grep -c . "$T/curl.log" || true; }
good() { # <case>: fetched once, and the pinned version is recorded
  [[ "$(downloads)" == 1 ]] || fail "$1: expected one download, got $(downloads)"
  [[ -x "$DEST/bin/generate_appcast" && "$(cat "$DEST/version")" == "$VERSION" ]] || fail "$1: tools or recorded version missing"
}

fetch || fail "nothing there: $(cat "$T/out")"
good "nothing there"
fetch || fail "same version there: $(cat "$T/out")"
[[ "$(downloads)" == 0 ]] || fail "same version there: it was fetched again"
echo 0.0.1 >"$DEST/version"
fetch || fail "another version there: $(cat "$T/out")"
good "another version there"
mv "$DEST/version" "$T/old-version" # tools from before the script recorded a version
fetch || fail "no recorded version: $(cat "$T/out")"
good "no recorded version"
echo 0.0.1 >"$DEST/version"
echo "not the pinned archive" >>"$ARCHIVE"
fetch && fail "a wrong checksum should fail"
grep -q 'FAILED' "$T/out" || fail "a wrong checksum failed for another reason: $(cat "$T/out")"
[[ "$(cat "$DEST/version")" != "$VERSION" ]] || fail "a wrong checksum left the pinned version recorded"
exit 0
