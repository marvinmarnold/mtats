#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# The feed step of release.yml, run as it is written, release after release, with the real feed tool,
# a key pair of this run and archives of a dummy app. The archives are zips, which need no hdiutil: the one
# change to the step's text is that name. The published feeds are the ones the step made
# before, served by the fake curl. It shows what only the feed tool decides: which items it tags, and
# that a run of candidates does not push the newest stable release out of the feed.
set -euo pipefail
cd "$(dirname "$0")/../.."
ROOT=$PWD
fail() { echo "  $*" >&2; exit 1; }
Scripts/fetch-sparkle-tools.sh
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
source Scripts/tests/lib-fake-curl.sh
install_fake_curl "$T/bin"
export FAKE_CURL_ROOT="$T/srv"; M="$FAKE_CURL_ROOT/mtats-releases"; mkdir -p "$M/beta"
export MTATS_LAST_OLD_BETA_VERSION=9.1.0-rc.1
export CFFIXED_USER_HOME="$T/home"; mkdir "$CFFIXED_USER_HOME" # the feed tool keeps a cache

# A copy of what the step reads, so that it writes nothing into the checkout.
R="$T/repo"; mkdir -p "$R/Releases" "$R/.build"
cp -R Scripts "$R/"; ln -s "$ROOT/.build/sparkle-tools" "$R/.build/sparkle-tools"
Scripts/rehearse-release.sh text build-sign-notarize "Appcast and latest.json" | sed 's/\.dmg/.zip/g' >"$T/step.sh"
[[ -s "$T/step.sh" ]] || fail "release.yml has no feed step"

KEY=$(swift -e 'import CryptoKit; import Foundation; let k = Curve25519.Signing.PrivateKey(); print(k.rawRepresentation.base64EncodedString(), k.publicKey.rawRepresentation.base64EncodedString())')
OTHER_KEY=$(head -c 32 /dev/urandom | base64) # any 32 bytes are a private key; this one is not the app's
printf 'int main(void){return 0;}\n' >"$T/main.c"
MIN=$(cat Scripts/min-macos.txt)
clang -arch arm64 -arch x86_64 "-mmacosx-version-min=$MIN" -o "$T/Dummy" "$T/main.c"

image() { # <version> <build>: $T/images/<version>.zip, a signed dummy app with the public key
  local app="$T/apps/$1/Dummy.app"
  mkdir -p "$app/Contents/MacOS" "$T/images"
  cp "$T/Dummy" "$app/Contents/MacOS/Dummy" # never run
  cat >"$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Dummy</string><key>CFBundleIdentifier</key><string>example.mtats.feedstep</string>
<key>CFBundleName</key><string>Dummy</string><key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$1</string><key>CFBundleVersion</key><string>$2</string>
<key>LSMinimumSystemVersion</key><string>$MIN</string>
<key>SUFeedURL</key><string>https://example.invalid/appcast.xml</string><key>SUPublicEDKey</key><string>${KEY#* }</string>
</dict></plist>
PLIST
  codesign -s - --force "$app" 2>/dev/null
  ditto -c -k --keepParent "$app" "$T/images/$1.zip"
}
step() { # <version> <build> [<private key>]: runs the step; leaves $R/out, and its output in $T/log
  local version="$1" channel=stable
  [[ "$version" != *-rc.* ]] || channel=beta
  [[ -f "$T/images/$version.zip" ]] || image "$version" "$2"
  rm -rf "$R/out" "$T/runner"; mkdir -p "$R/out" "$T/runner"
  cp "$T/images/$version.zip" "$R/out/mtats-$version.zip"
  (cd "$R/out" && shasum -a 256 "mtats-$version.zip" >"mtats-$version.zip.sha256")
  printf '# mtats %s\n\n- One thing.\n' "$version" >"$R/Releases/$version.md"
  (cd "$R" && RUNNER_TEMP="$T/runner" MTATS_VERSION="$version" MTATS_BUILD="$2" MTATS_CHANNEL="$channel" \
    ED_KEY="${3:-${KEY% *}}" bash -e "$T/step.sh") >"$T/log" 2>&1
}
publish() { # what publish.sh uploads of the feeds
  cp "$R/out/appcast.xml" "$M/appcast.xml"
  [[ ! -f "$R/out/beta/appcast.xml" ]] || cp "$R/out/beta/appcast.xml" "$M/beta/appcast.xml"
}
release() { step "$@" || fail "$1: the feed step failed: $(cat "$T/log")"; publish; }
items() { # <feed>: "<version>:<channel or ->" for each item, newest first
  /usr/bin/python3 - "$1" <<'PY'
import sys, xml.etree.ElementTree as ET
S = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
items = sorted(ET.parse(sys.argv[1]).getroot().iter("item"), key=lambda i: -int(i.findtext(S + "version")))
print(" ".join(f"{i.findtext(S + 'shortVersionString')}:{i.findtext(S + 'channel') or '-'}" for i in items))
PY
}
expect() { [[ "$(items "$1")" == "$2" ]] || fail "expected '$2' in ${1#"$T/"}, found '$(items "$1")'"; }

release 9.0.0 10
expect "$M/appcast.xml" "9.0.0:-"
[[ ! -e "$R/out/beta" ]] || fail "a stable release must not make the old beta feed"

# The version that closes the old beta feed: tagged in the one feed, untagged in the old one.
printf '<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" version="2.0"><channel><title>Dummy</title></channel></rss>\n' >"$M/beta/appcast.xml"
release 9.1.0-rc.1 11
expect "$M/appcast.xml" "9.1.0-rc.1:beta 9.0.0:-"
expect "$M/beta/appcast.xml" "9.1.0-rc.1:-"
cp "$M/beta/appcast.xml" "$T/closed.xml"

# Three more candidates on top: the feed tool keeps three tagged items, and the stable one stays.
for n in 2 3 4; do
  release "9.1.0-rc.$n" $((10 + n))
  [[ ! -e "$R/out/beta" ]] || fail "rc.$n must not make the old beta feed"
done
expect "$M/appcast.xml" "9.1.0-rc.4:beta 9.1.0-rc.3:beta 9.1.0-rc.2:beta 9.0.0:-"
cmp "$T/closed.xml" "$M/beta/appcast.xml" || fail "a later candidate changed the old beta feed"

# A stable release over them: untagged, and the channel keeps only its newest item.
release 9.1.0 15
expect "$M/appcast.xml" "9.1.0:- 9.1.0-rc.4:beta 9.0.0:-"

# The step fails, and leaves no feed to upload, rather than publish what no install may be given.
refused() { # <expected words> <step argument>...
  local words="$1"; shift
  step "$@" && fail "the step must fail: $words"
  grep -qF -- "$words" "$T/log" || fail "expected '$words', got: $(cat "$T/log")"
  [[ ! -e "$R/out/appcast.xml" ]] || fail "a refused feed reached out/"
}
# Signed with a key that is not the app's: the feed tool only warns and writes an unsigned item.
refused "the newest item, 9.2.0-rc.1, is not signed" 9.2.0-rc.1 16 "$OTHER_KEY"
# The published feed already lists this candidate untagged: the feed tool does not add the tag.
release 9.2.0-rc.2 17
sed 's|<sparkle:channel>beta</sparkle:channel>||' "$M/appcast.xml" >"$T/untagged.xml"; cp "$T/untagged.xml" "$M/appcast.xml"
refused "is not tagged beta" 9.2.0-rc.2 17
exit 0
