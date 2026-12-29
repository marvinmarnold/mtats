#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Scripts/min-macos.txt states the minimum macOS. The two package manifests and the example data cannot read
# it and the others must go on doing so: every place that states the minimum has to agree.
set -euo pipefail
cd "$(dirname "$0")/../.."
fail() { echo "  $*" >&2; exit 1; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
PAGE=site/src/pages/index.astro; DMG=Scripts/dmg/render-background.swift; KIT=Sources/MTatsPluginKit/Package.swift; EXAMPLE=site/src/data/latest.example.json; RELEASE=.github/workflows/release.yml
FILES=(Scripts/min-macos.txt Scripts/Host-Info.plist.template Package.swift "$KIT" README.md "$RELEASE" "$EXAMPLE" "$PAGE" "$DMG")
# Copied once: macOS checks a script that it has not seen before, which takes longer than running it.
mkdir "$T/repo"
tar -cf - Scripts/{min-macos,render-info-plist,version,check-min-macos}.sh | tar -xf - -C "$T/repo"

copy() { # a fresh copy of the files, to run and edit
  rm -rf "$T"/repo/{out,step.sh,Info.plist}
  tar -cf - "${FILES[@]}" | tar -xf - -C "$T/repo"
}
agree() ( # in the copy; prints the first place that disagrees
  cd "$T/repo"
  MIN=$(Scripts/min-macos.sh) || exit 1
  same() { # <place> <found> [<expected>]
    [[ -n "$2" ]] || { echo "$1: nothing found where the minimum macOS should be stated"; exit 1; }
    [[ "$2" == "${3:-$MIN}" ]] || { echo "$1: '$2' instead of '${3:-$MIN}'"; exit 1; }
  }
  json() { /usr/bin/python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["minimumSystemVersion"])' "$1"; }

  for manifest in Package.swift "$KIT"; do
    same "$manifest" "$(sed -nE 's/^ *platforms: \[\.macOS\("([^"]*)"\)\],$/\1/p' "$manifest")"
  done
  same "$EXAMPLE" "$(json "$EXAMPLE")"
  same README.md "$(sed -nE 's/^Requires macOS ([0-9.]+) or later.*/\1/p' README.md)" "${MIN%.0}"

  same "$DMG" "$(sed -nE 's/.*"Needs macOS ([0-9.]+) or later and Apple silicon".*/\1/p' "$DMG")" "${MIN%.0}"

  MTATS_VERSION=1.2.3 MTATS_BUILD=4 Scripts/render-info-plist.sh "$T/repo/Info.plist" release
  same "the rendered Info.plist" "$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' Info.plist)"

  # The lines of the release step that write latest.json, run as they stand in the workflow.
  awk '/<<PY > out\/latest\.json$/ { p = 1 } p { print substr($0, 11) } p && /^ *PY$/ { exit }' "$RELEASE" >step.sh
  mkdir out
  SIZE=1 SHA=0 MTATS_VERSION=1.2.3 MTATS_BUILD=4 MTATS_CHANNEL=stable bash -e step.sh
  same "the latest.json of $RELEASE" "$(json out/latest.json)"

  # The page prints the published minimum in the lede and above the button. Without published data it
  # takes the file's; it states no number of its own.
  same "$PAGE (places that print minOS)" "$(grep -c 'macOS {minOS} or later' "$PAGE")" 2
  same "$PAGE (numbers of its own)" "$(grep -cE "macOS [0-9]|minOS = .*'[0-9.]+'" "$PAGE")" 0
  same "$PAGE (reads the file)" "$(grep -c "^const minOS = .*'\.\./Scripts/min-macos\.txt'" "$PAGE")" 1
  same "$PAGE (drops a final .0)" "$(grep '^const minOS = ' "$PAGE" | grep -cF ".replace(/\\.0\$/, '');")" 1
)
copy; OUT=$(agree 2>&1) || fail "$OUT"

# The check notices each place that is changed by hand, and a place that is gone.
while IFS='|' read -r file edit; do
  copy; sed "$edit" "$file" >"$T/repo/$file"
  cmp -s "$file" "$T/repo/$file" && fail "the edit '$edit' changes nothing in $file"
  agree >/dev/null 2>&1 && fail "$file changed with '$edit' should not pass"
done <<'EDITS'
Scripts/min-macos.txt|s/.*/1.0/
Package.swift|s/\.macOS([^)]*)/.macOS("1.0")/
Package.swift|/platforms:/d
Sources/MTatsPluginKit/Package.swift|s/\.macOS([^)]*)/.macOS("1.0")/
Sources/MTatsPluginKit/Package.swift|/platforms:/d
Scripts/Host-Info.plist.template|s/__MIN_MACOS__/1.0/
Scripts/Host-Info.plist.template|/LSMinimumSystemVersion/d
.github/workflows/release.yml|s/"minimumSystemVersion": .*}/"minimumSystemVersion": "1.0"}/
.github/workflows/release.yml|/<<PY/d
site/src/data/latest.example.json|s/"minimumSystemVersion": "[^"]*"/"minimumSystemVersion": "1.0"/
site/src/pages/index.astro|/class="lede"/s/{minOS}/1/
site/src/pages/index.astro|/class="needs"/s/{minOS}/1/
site/src/pages/index.astro|s/^const minOS = .*/const minOS = '1';/
site/src/pages/index.astro|/^const minOS = /s/\.replace(.*;/;/
README.md|s/^Requires macOS [0-9]*/Requires macOS 1/
Scripts/dmg/render-background.swift|s/Needs macOS [0-9]*/Needs macOS 1/
EDITS

# A value file that is empty or holds something else stops every script that reads it, before it builds.
for value in '' 1 1.0.1 'macOS 1.0' $'1.0\n1.0'; do
  copy; printf '%s\n' "$value" >"$T/repo/Scripts/min-macos.txt"
  for reader in "render-info-plist.sh $T/out.plist release" "check-min-macos.sh /bin/ls"; do
    # shellcheck disable=SC2086  # intentional word splitting: a script and its arguments
    OUT=$(cd "$T/repo" && MTATS_VERSION=1.2.3 MTATS_BUILD=4 Scripts/$reader 2>&1) && fail "$reader should stop at the value '$value'"
    [[ "$OUT" == "min-macos: "* ]] || fail "$reader stopped at the value '$value' for another reason: $OUT"
  done
done
exit 0
