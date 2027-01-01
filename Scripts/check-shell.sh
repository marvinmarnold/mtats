#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Runs ShellCheck on every shell script git tracks, at one version: the one on PATH if it is that one,
# else the release of that version, fetched once and verified against a recorded SHA-256. The hosted
# macOS image has none, and another version reports other things.
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION=0.11.0
is_pinned() { local says; says=$("$1" --version 2>/dev/null) && grep -qxF "version: $VERSION" <<<"$says"; }

SC=$(command -v shellcheck || true)
if [[ -z "$SC" ]] || ! is_pinned "$SC"; then
  DEST=.build/shellcheck
  SC="$DEST/shellcheck-v$VERSION/shellcheck"
  if ! is_pinned "$SC"; then
    case "$(uname -m)" in
      arm64) ARCH=aarch64 SHA=339b930feb1ea764467013cc1f72d09cd6b869ebf1013296ba9055ab2ffbd26f ;;
      x86_64) ARCH=x86_64 SHA=c2c15e08df0e8fbc374c335b230a7ee958c313fa5714817a59aa59f1aa594f51 ;;
      *) echo "check-shell: no shellcheck $VERSION for $(uname -m)" >&2; exit 1 ;;
    esac
    mkdir -p "$DEST"
    curl -fsSL --retry 3 --connect-timeout 15 --max-time 120 -o "$DEST/shellcheck.tar.gz" "https://github.com/koalaman/shellcheck/releases/download/v$VERSION/shellcheck-v$VERSION.darwin.$ARCH.tar.gz"
    echo "$SHA  $DEST/shellcheck.tar.gz" | shasum -a 256 -c -
    tar -xzf "$DEST/shellcheck.tar.gz" -C "$DEST"
  fi
fi

# *.sh, and any other file whose first line names a shell.
files=()
while IFS= read -r f; do files+=("$f"); done < <({
  git ls-files '*.sh'
  git grep -nE '^#!.*[/ ](ba)?sh( |$)' | awk -F: '$2 == 1 { print $1 }'
} | sort -u)
((${#files[@]} > 0)) || { echo "check-shell: found no shell script" >&2; exit 1; }
"$SC" --norc -x "${files[@]}"
echo "check-shell: ${#files[@]} scripts pass shellcheck $VERSION"
