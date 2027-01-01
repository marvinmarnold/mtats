#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Goes through release.yml for a stable version, for the candidate that also writes the old beta feed
# and for any other candidate, without a pushed tag, a secret or an upload, so that a mistake in the
# release steps fails on a branch and does not burn a tag.
# Usage: rehearse-release.sh                 both halves on a Mac, in a throwaway clone of HEAD
#        rehearse-release.sh build <dir>     the macOS job; leaves its artifacts in <dir>
#        rehearse-release.sh publish <dir>   the Linux job, from those artifacts
#        rehearse-release.sh plan            what is done with each step of release.yml
#        rehearse-release.sh text <job> <step name>    the shell text it runs for a step
# CI calls the two halves. They commit, tag and write in the checkout they run in, so outside CI only
# the first form is allowed.
#
# The commands are not copied from release.yml: step() runs the text that is in the file. plan() must
# list every step of the file, so a new or renamed step fails until somebody decides about it here.
# So does a rehearsed step with something the rehearsal would ignore, such as an if: or a shell:.
set -euo pipefail
cd "$(dirname "$0")/.."
WORKFLOW="${RELEASE_WORKFLOW:-.github/workflows/release.yml}" # the variable is for tests
# Never published: publish.sh looks the name up in the live store. LAST_OLD stands in for
# MTATS_LAST_OLD_BETA_VERSION (release-env.sh), so the other two are not that version.
LAST_OLD=0.0.0-rc.1; CANDIDATE=0.0.0-rc.2; STABLE=0.0.0
BUILD_JOB=build-sign-notarize
fail() { echo "rehearsal: $*" >&2; exit 1; }

plan() { cat <<'PLAN'
build-sign-notarize|uses: actions/checkout|ci.yml does it itself, with the same depth
build-sign-notarize|run: sudo xcode-select -s "$MTATS_XCODE_PATH"|ci.yml does it itself, with the same value
build-sign-notarize|Validate tag, derive version|as is; the tag, the notes and main are local to the checkout
build-sign-notarize|Gate|as is for the first candidate; for the other two versions make gate-light, which leaves out the unit tests and the shell tests that no version changes
build-sign-notarize|Update guard|as is, against the live feed
build-sign-notarize|Import Developer ID|not rehearsable: needs the signing certificate
build-sign-notarize|Sign|stand-in: ad hoc identity
build-sign-notarize|Write notary key|not rehearsable: needs the notary key
build-sign-notarize|Notarize app|not rehearsable: needs the notary key
build-sign-notarize|DMG|stand-in: without the lines that sign, notarise and assess the DMG
build-sign-notarize|Appcast and latest.json|stand-in: a throwaway key, put in the app before it is signed
build-sign-notarize|uses: actions/upload-artifact|ci.yml uploads an artifact of its own, with both versions; a test pins the path
build-sign-notarize|Clean up secrets|not rehearsable: there are no secrets to remove
publish|uses: actions/checkout|ci.yml does it itself
publish|Channel and version|as is
publish|uses: actions/download-artifact|ci.yml downloads its own artifact; a test pins the path
publish|uses: actions/setup-node|ci.yml does it itself, with the same Node version
publish|Build site with published data|as is
publish|uses: google-github-actions/auth|not rehearsable: needs the cloud identity
publish|uses: google-github-actions/setup-gcloud|not rehearsable: needs the cloud identity
publish|Upload to bucket|stand-in: PUBLISH_DRY_RUN=1
publish|Deploy Hosting|not rehearsable: it deploys the site
publish|GitHub Release|not rehearsable: it creates a release; only its files are checked
PLAN
}
workflow_steps() { # "<job>|<name>" for every step of the workflow; without a name, its uses: or run: line
  awk '/^  [A-Za-z0-9_-]+:$/ { job = substr($1, 1, length($1) - 1) }
    /^      - / { s = substr($0, 9); sub(/^name: /, "", s); if (s ~ /^uses: /) sub(/@.*/, "", s); print job "|" s }' "$WORKFLOW"
}
# What step() would ignore in the steps it runs: every key but name:, env: and run:, and a run: that is
# neither a `|` block nor one line. Also defaults:, which can set a shell and a folder for all of them.
ignored_lines() {
  plan | awk '
    NR == FNR { split($0, row, "|"); if (row[3] ~ /^(as is|stand-in)/) rehearsed[row[1] "|" row[2]]; next }
    /^(    )?defaults:/ { print }
    /^  [A-Za-z0-9_-]+:$/ { job = substr($1, 1, length($1) - 1); step = "" }
    /^      - / { step = job "|" substr($0, 15); key = ""; next }
    !(step in rehearsed) || /^ *(#|$)/ { next }
    /^        [^ ]/ { key = $0; if (key !~ /^        (env:|run: \|$|run: [^|>])/) print step ":" key; next }
    /^         / && key !~ /^        (env:|run: \|$)/ { print step ":" $0 }' - "$WORKFLOW"
}
check_plan() {
  local ignored
  diff <(workflow_steps) <(plan | cut -d'|' -f1,2) >&2 \
    || fail "the steps of $WORKFLOW (<) and plan() (>) differ; decide here what the rehearsal does with each step"
  ignored=$(ignored_lines)
  [[ -z "$ignored" ]] || fail "$WORKFLOW has lines that the rehearsal would ignore:"$'\n'"$ignored"$'\n'"remove it, or handle it in step() and allow it in ignored_lines()"
}

step_text() { # <job> <step name>: the shell text of the step's run: key
  awk -v job="  $1:" -v name="      - name: $2" '
    /^  [A-Za-z0-9_-]+:$/ { in_job = ($0 == job) }
    /^      - / { in_step = (in_job && $0 == name); in_run = 0 }
    !in_step { next }
    in_run && (/^          / || /^ *$/) { print substr($0, 11); next }
    { in_run = 0 }
    /^        run: \|$/ { in_run = 1; next }
    /^        run: / { print substr($0, 14) }' "$WORKFLOW"
}
# Runs a step the way the runner does: `bash -e`, and what it writes to $GITHUB_ENV is set for the
# steps after it. Lines that match the third argument are left out.
step() { # <job> <step name> [<extended regex>]
  local text line start=$SECONDS
  text=$(step_text "$1" "$2")
  [[ -z "${3:-}" ]] || text=$(grep -vE -- "$3" <<<"$text")
  [[ -n "$text" ]] || fail "$WORKFLOW has no shell text for step '$2'"
  # shellcheck disable=SC2016  # a literal ${{
  [[ "$text" != *'${{'* ]] || fail "step '$2' uses a workflow expression; hand the value in through env: so that it can be rehearsed"
  echo "=== $VERSION: $2"
  printf '%s\n' "$text" >"$W/step.sh"; : >"$W/env"
  GITHUB_ENV="$W/env" bash -e "$W/step.sh" || fail "$VERSION: step '$2' failed"
  while IFS= read -r line; do export "${line?}"; done <"$W/env"
  echo "--- $((SECONDS - start)) s"
}

# The commit and the tag exist only in this checkout. Like a real one, the tag sits on a commit that
# adds the version's notes, so HEAD has an exact tag while the gate runs.
tag_release() {
  printf '# mtats %s\n\nA release rehearsal; this version is never published.\n\n- One <bullet> & more\n' "$VERSION" >"Releases/$VERSION.md"
  git add "Releases/$VERSION.md"; git commit -q -m "rehearsal: notes for $VERSION"
  git tag -a "v$VERSION" -m "mtats $VERSION"
  export GITHUB_REF_NAME="v$VERSION" GITHUB_SHA RUNNER_TEMP="$W/$VERSION"
  GITHUB_SHA=$(git rev-parse HEAD); mkdir -p "$RUNNER_TEMP"
}

build_half() {
  local dest="$1" max sig key feed old_beta
  git config user.name "release rehearsal"; git config user.email rehearsal@localhost
  # The tag must be on origin/main: this checkout becomes its own origin, with HEAD as main. It also
  # means that no push from here can reach GitHub.
  git checkout -q -B main; git remote set-url origin "$PWD"
  # The build number is the commit count, as in a release. A checkout older than the newest release
  # gets empty commits until its number is a new one.
  max=$(Scripts/appcast-guard.sh stable 999999999 | sed -nE 's/.* > ([0-9]+) on .*/\1/p')
  (( max > 0 )) || fail "no build number in the live feeds"
  while (( $(git rev-list --count HEAD) <= max )); do git commit -q --allow-empty -m "rehearsal: build number"; done
  # A key pair for this run only: the 32-byte seed the feed tool reads, and the public key for the app.
  key=$(swift -e 'import CryptoKit; import Foundation; let k = Curve25519.Signing.PrivateKey(); print(k.rawRepresentation.base64EncodedString(), k.publicKey.rawRepresentation.base64EncodedString())')

  export MTATS_LAST_OLD_BETA_VERSION="$LAST_OLD"
  for VERSION in "$LAST_OLD" "$CANDIDATE" "$STABLE"; do
    unset MTATS_VERSION MTATS_BUILD MTATS_CHANNEL MTATS_IDENTITY; rm -rf out
    tag_release
    step $BUILD_JOB "Validate tag, derive version"
    if [[ "$VERSION" == "$LAST_OLD" ]]; then
      step $BUILD_JOB "Gate"
    else
      # The unit tests do not depend on the version or the tag: once is enough.
      echo "=== $VERSION: Gate, without the unit tests"
      make gate-light || fail "$VERSION: make gate-light failed"
    fi
    step $BUILD_JOB "Update guard"
    Scripts/appcast-guard.sh "$MTATS_CHANNEL" "$max" 2>/dev/null && fail "the update guard accepts build $max, which is published"
    # The feed tool signs an item only if the key in the app matches; otherwise it just prints a warning.
    /usr/libexec/PlistBuddy -c "Set :SUPublicEDKey ${key#* }" .build/mtats.app/Contents/Info.plist
    export MTATS_IDENTITY="-"
    step $BUILD_JOB "Sign"
    step $BUILD_JOB "DMG" 'security |codesign |Scripts/notarize\.sh|spctl '
    Scripts/fetch-published.sh "https://storage.googleapis.com/mtats-releases/appcast.xml" "$RUNNER_TEMP/published.xml"
    old_beta=()
    if [[ "$VERSION" == "$LAST_OLD" ]]; then
      Scripts/fetch-published.sh "https://storage.googleapis.com/mtats-releases/beta/appcast.xml" "$RUNNER_TEMP/published-beta.xml"
      old_beta=("$RUNNER_TEMP/published-beta.xml")
    fi
    ED_KEY="${key% *}" step $BUILD_JOB "Appcast and latest.json"
    /usr/bin/python3 Scripts/check-rehearsed-feed.py "$RUNNER_TEMP/published.xml" out "$VERSION" "$MTATS_BUILD" "$MTATS_CHANNEL" \
      ${old_beta[@]+"${old_beta[@]}"}
    sig=$(.build/sparkle-tools/bin/sign_update -p --ed-key-file "$RUNNER_TEMP/ed.key" "out/mtats-$VERSION.dmg")
    for feed in out/appcast.xml ${old_beta[@]+out/beta/appcast.xml}; do
      grep -qF "sparkle:edSignature=\"$sig\"" "$feed" || fail "$VERSION: the signature in $feed is not the DMG's"
    done
    mkdir -p "$dest"; cp -R out "$dest/$VERSION"
  done
}

publish_half() {
  local src="$1" prefix f targets
  # Nothing here may upload or publish, also not on a Mac that is signed in to the cloud project.
  export PUBLISH_DRY_RUN=1
  mkdir "$W/bin"; for f in gcloud gsutil gh firebase; do
    printf '#!/bin/sh\necho "rehearsal: %s must not run" >&2; exit 1\n' $f >"$W/bin/$f"; chmod +x "$W/bin/$f"
  done
  export PATH="$W/bin:$PATH"
  export MTATS_LAST_OLD_BETA_VERSION="$LAST_OLD"
  Scripts/fetch-published.sh "https://storage.googleapis.com/mtats-releases/beta/appcast.xml" "$W/published-beta.xml"
  for VERSION in "$LAST_OLD" "$CANDIDATE" "$STABLE"; do
    unset MTATS_VERSION MTATS_CHANNEL; rm -rf out site/dist; cp -R "$src/$VERSION" out
    export GITHUB_REF_NAME="v$VERSION"
    step publish "Channel and version"
    step publish "Build site with published data"
    # The one feed is the new one for every release. The old beta feed is new for one version and
    # otherwise stays the published copy. Only a stable version changes the page and /download.
    cmp out/appcast.xml site/dist/appcast.xml || fail "$VERSION: the built site does not serve the new appcast.xml"
    if [[ "$VERSION" == "$LAST_OLD" ]]; then
      cmp out/beta/appcast.xml site/dist/beta/appcast.xml || fail "$VERSION: the built site does not serve the new beta/appcast.xml"
    else
      cmp "$W/published-beta.xml" site/dist/beta/appcast.xml || fail "$VERSION: the built beta/appcast.xml is not the published one"
    fi
    prefix=""; [[ "$VERSION" == "$STABLE" ]] || prefix=beta/
    for f in site/dist/index.html site/dist/latest.json site/firebase.json; do
      [[ -s "$f" ]] || fail "$VERSION: $f is missing"
      if [[ "$VERSION" == "$STABLE" ]]; then
        grep -qF "$VERSION" "$f" || fail "$f does not name the new stable version $VERSION"
      else
        ! grep -qF "$VERSION" "$f" || fail "$f names the candidate $VERSION; a candidate must not change it"
      fi
    done
    step publish "Upload to bucket" | tee "$W/upload.log"
    targets=("releases/mtats-$VERSION.dmg" "releases/mtats-$VERSION.dmg.sha256" appcast.xml)
    [[ "$VERSION" != "$LAST_OLD" ]] || targets+=(beta/appcast.xml)
    targets+=("${prefix}latest.json")
    diff <(grep -o 'gs://[^ ]*' "$W/upload.log") <(printf 'gs://mtats-releases/%s\n' "${targets[@]}") \
      || fail "$VERSION: unexpected upload targets"
    for f in "mtats-$VERSION.dmg" "mtats-$VERSION.dmg.sha256" "$VERSION.md"; do
      [[ -s "out/$f" ]] || fail "$VERSION: the GitHub Release step would not find out/$f"
    done
  done
}

HALF="${1:-}"
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
case "$HALF" in
  plan) check_plan; plan ;;
  text) step_text "${2:-}" "${3:-}" ;;
  build|publish)
    [[ -n "${2:-}" ]] || fail "usage: rehearse-release.sh $HALF <dir>"
    [[ "${GITHUB_ACTIONS:-}" == true || "${REHEARSAL_CLONE:-}" == 1 ]] \
      || fail "'$HALF' changes the checkout it runs in; outside CI run Scripts/rehearse-release.sh without arguments"
    check_plan
    "${HALF}_half" "$2"
    echo "rehearsal: the $HALF half passed in $SECONDS s" ;;
  "")
    [[ -z "$(git status --porcelain)" ]] || echo "rehearsal: uncommitted changes are not rehearsed, only HEAD" >&2
    git clone -q "$PWD" "$W/clone"
    for HALF in build publish; do REHEARSAL_CLONE=1 "$W/clone/Scripts/rehearse-release.sh" $HALF "$W/artifacts"; done ;;
  *) fail "usage: rehearse-release.sh [build <dir> | publish <dir> | plan | text <job> <step>]" ;;
esac
