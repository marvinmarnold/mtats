#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Builds debug then release on the same checkout (Review Focus: the release relink must not
# pick up debug objects), then checks the release bundle.
set -euo pipefail
cd "$(dirname "$0")/../.."
Scripts/package-app.sh -c debug >/dev/null
Scripts/check-bundle.sh .build/mtats.app
Scripts/package-app.sh -c release >/dev/null
Scripts/check-bundle.sh .build/mtats.app --release

# check-bundle.sh looks at the minimum macOS of each of our six binaries, and at no fewer than six.
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
rejects() { # <expected words>
  local out; out=$(Scripts/check-bundle.sh "$T/mtats.app" --release 2>&1) && { echo "  should be rejected: $1" >&2; exit 1; }
  grep -qF -- "$1" <<<"$out" || { echo "  expected '$1', got: $out" >&2; exit 1; }
}
OURS=(MacOS/mtats Frameworks/libMTatsPluginKit.dylib)
for w in CPU RAM GPU Network; do OURS+=("Resources/Plugins/${w}Widget.bundle/Contents/MacOS/${w}Widget"); done
for f in "${OURS[@]}"; do
  ditto .build/mtats.app "$T/mtats.app"
  vtool -set-build-version macos 14.0 14.0 -replace -output "$T/old" "$T/mtats.app/Contents/$f" 2>/dev/null
  cat "$T/old" >"$T/mtats.app/Contents/$f"
  rejects "$f is stamped minos 14.0"
done
rm -r "$T/mtats.app/Contents/Resources/Plugins/GPUWidget.bundle"
rejects "found 5"
Scripts/smoke-test.sh
