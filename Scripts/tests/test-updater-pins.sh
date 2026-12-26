#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# The updater is pinned twice: the framework in the app (Package.swift) and the feed tools of a tag run
# (fetch-sparkle-tools.sh). Both pins name one version, and check-bundle.sh wants that version in the app.
set -euo pipefail
cd "$(dirname "$0")/../.."
fail() { echo "  $*" >&2; exit 1; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
FILES=(Package.swift Scripts/fetch-sparkle-tools.sh)
package_pin() { sed -nE 's#^ *url: "https://github\.com/sparkle-project/Sparkle/releases/download/([^/"]+)/Sparkle-for-Swift-Package-Manager\.zip",$#\1#p' "$1/Package.swift"; }
tools_pin() { sed -nE 's/^SPARKLE_VERSION="([^"]+)"$/\1/p' "$1/Scripts/fetch-sparkle-tools.sh"; }
agree() { # <repo>; says why not
  local package tools
  package=$(package_pin "$1"); tools=$(tools_pin "$1")
  [[ -n "$package" ]] || { echo "Package.swift: no pinned version found"; return 1; }
  [[ -n "$tools" ]] || { echo "fetch-sparkle-tools.sh: no pinned version found"; return 1; }
  [[ "$package" == "$tools" ]] || { echo "Package.swift pins $package, fetch-sparkle-tools.sh pins $tools"; return 1; }
}
OUT=$(agree .) || fail "$OUT"

# The check notices each pin that is changed by hand, and each that is gone.
while IFS='|' read -r file edit; do
  rm -rf "$T/repo"; mkdir "$T/repo"
  tar -cf - "${FILES[@]}" | tar -xf - -C "$T/repo"
  sed "$edit" "$file" >"$T/repo/$file"
  cmp -s "$file" "$T/repo/$file" && fail "the edit '$edit' changes nothing in $file"
  agree "$T/repo" >/dev/null && fail "$file changed with '$edit' should not pass"
done <<'EDITS'
Package.swift|s#/download/[^/]*/#/download/0.0.1/#
Package.swift|/\/download\//d
Scripts/fetch-sparkle-tools.sh|s/^SPARKLE_VERSION=.*/SPARKLE_VERSION="0.0.1"/
Scripts/fetch-sparkle-tools.sh|/^SPARKLE_VERSION=/d
EDITS

# The version inside the app, on made-up framework folders.
framework() { # <name> <version>
  mkdir -p "$T/$1/Versions/B/Resources"
  /usr/libexec/PlistBuddy -c "Add :CFBundleShortVersionString string $2" "$T/$1/Versions/B/Resources/Info.plist" >/dev/null
}
PIN=$(package_pin .)
framework pinned "$PIN"
OUT=$(Scripts/check-bundle.sh --updater-version "$T/pinned" 2>&1) || fail "the pinned version should pass: $OUT"
framework old 2.10.0
OUT=$(Scripts/check-bundle.sh --updater-version "$T/old" 2>&1) && fail "another version than the pin should fail"
[[ "$OUT" == *"version 2.10.0"* && "$OUT" == *"pins $PIN"* ]] || fail "the message names not both versions: $OUT"
mkdir -p "$T/empty/Versions/B/Resources"
OUT=$(Scripts/check-bundle.sh --updater-version "$T/empty" 2>&1) && fail "a framework without an Info.plist should fail"
[[ "$OUT" == *"no Info.plist"* ]] || fail "a missing Info.plist failed for another reason: $OUT"
exit 0
