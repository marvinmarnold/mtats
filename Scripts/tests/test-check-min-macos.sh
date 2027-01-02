#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# check-min-macos.sh, the check that check-bundle.sh runs on every binary we build, on tiny ones with one
# slice and with two. check-package.sh does the same with the binaries of a real bundle.
set -euo pipefail
cd "$(dirname "$0")/../.."
fail() { echo "  $*" >&2; exit 1; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
MIN_MACOS=$(Scripts/min-macos.sh)
SDK_STAMP=$(Scripts/min-macos.sh sdk)

echo 'int main(void) { return 0; }' >"$T/main.c"
clang -target "arm64-apple-macosx$MIN_MACOS" -o "$T/good-arm64" "$T/main.c"
clang -target "x86_64-apple-macosx$MIN_MACOS" -o "$T/good-x86_64" "$T/main.c"
lipo -create "$T/good-arm64" "$T/good-x86_64" -output "$T/good"
vtool -set-build-version macos 14.0 14.0 -replace -output "$T/old" "$T/good" 2>/dev/null
vtool -show-build "$T/old" | grep -q 'minos 14\.0' || fail "the fixture is not stamped 14.0"
# The right minimum macOS with another SDK, so that only the SDK can be at fault. vtool cannot edit an
# object file, so the slices below get theirs from the compiler.
sdk() { vtool -set-build-version macos "$MIN_MACOS" "$1" -replace -output "$2" "$3" 2>/dev/null; }
for v in 14.0 9.0 26.10 27.1; do sdk "$v" "$T/sdk$v" "$T/good"; vtool -show-build "$T/sdk$v" | grep -q "sdk $v\$" || fail "the fixture is not sdk $v"; done
sdk 0.0 "$T/nosdk" "$T/good"
vtool -show-build "$T/nosdk" | grep -q 'sdk n/a' || fail "the fixture still has an SDK"
# Not linked, so that no SDK has to support both architectures.
for arch in arm64 x86_64; do
  clang -target "$arch-apple-macosx$MIN_MACOS" -c -o "$T/$arch" "$T/main.c"
  clang -target "$arch-apple-macosx14.0" -c -o "$T/$arch-old" "$T/main.c"
  clang -target "$arch-unknown-none-macho" -c -o "$T/$arch-none" "$T/main.c"
  clang -target "$arch-apple-macosx$MIN_MACOS" -Xclang -target-sdk-version=14.0 -c -o "$T/$arch-oldsdk" "$T/main.c"
done
two() { lipo -create "$T/$1" "$T/$2" -output "$T/$1+$2"; echo "$T/$1+$2"; }

accepts() { Scripts/check-min-macos.sh "$@" || fail "should pass: $*"; }
rejects() { # <expected words> <binary>...
  local out; out=$(Scripts/check-min-macos.sh "${@:2}" 2>&1) && fail "should be rejected: $1"
  grep -qF -- "$1" <<<"$out" || fail "expected '$1', got: $out"
}
# lipo names x86_64 first, so a universal fixture fails on that slice.
accepts "$T/good"
accepts "$T/sdk26.10" "$T/sdk27.1"
rejects "sdk 14.0 (x86_64), older than $SDK_STAMP" "$T/sdk14.0"
rejects "sdk 9.0 (x86_64), older than $SDK_STAMP" "$T/sdk9.0"
rejects "has no SDK version (x86_64)" "$T/nosdk"
rejects "sdk 14.0 (arm64), older than" "$(two arm64-oldsdk x86_64)"
rejects "sdk 14.0 (x86_64), older than" "$(two arm64 x86_64-oldsdk)"
accepts "$(two arm64 x86_64)"
rejects "built for arm64, not arm64 and x86_64" "$T/good-arm64"
rejects "built for x86_64, not arm64 and x86_64" "$T/good-x86_64"
rejects "minos 14.0 (x86_64), not $MIN_MACOS" "$T/old"
rejects "minos 14.0 (x86_64), not $MIN_MACOS" "$T/good" "$T/old"
rejects "minos 14.0 (arm64), not $MIN_MACOS" "$(two arm64-old x86_64)"
rejects "minos 14.0 (x86_64), not $MIN_MACOS" "$(two arm64 x86_64-old)"
rejects "is stamped minos 14.0" "$(two arm64-old x86_64-old)"
rejects "no minimum macOS (arm64)" "$(two arm64-none x86_64)"
rejects "no minimum macOS (x86_64)" "$(two arm64 x86_64-none)"
rejects "not a Mach-O file" "$T/main.c"
rejects "not a Mach-O file" "$T/missing"
rejects "usage"

# --release, for what ships: the SDK stamp is the minimum and nothing newer, and the linker is the pinned one.
LINKER=$(<Scripts/linker-version.txt)
stamp() { # <sdk> <ld version, or - for none> <out> <in>
  local tool=(); [[ "$2" == - ]] || tool=(-tool ld "$2")
  vtool -set-build-version macos "$MIN_MACOS" "$1" ${tool[@]+"${tool[@]}"} -replace -output "$3" "$4" 2>/dev/null
}
# vtool edits linked binaries only, so both slices are linked here.
stamp "$SDK_STAMP" "$LINKER" "$T/pinned-arm64" "$T/good-arm64"
stamp "$SDK_STAMP" "$LINKER" "$T/pinned-x86_64" "$T/good-x86_64"
stamp "$SDK_STAMP" "$LINKER" "$T/pinned" "$T/good"
stamp 27.0 "$LINKER" "$T/newsdk-arm64" "$T/good-arm64"
stamp 27.0 "$LINKER" "$T/newsdk" "$T/good"
stamp 27.0 "$LINKER" "$T/newsdk-x86_64" "$T/good-x86_64"
stamp "$SDK_STAMP" 1267.0 "$T/oldld-arm64" "$T/good-arm64"
stamp "$SDK_STAMP" 1267.0 "$T/oldld" "$T/good"
stamp "$SDK_STAMP" 1267.0 "$T/oldld-x86_64" "$T/good-x86_64"
stamp "$SDK_STAMP" - "$T/nold" "$T/good"
vtool -show-build "$T/pinned" | grep -q "version $LINKER\$" || fail "the fixture does not name the pinned linker"

accepts --release "$T/pinned"
rejects "sdk 27.0 (x86_64), not $SDK_STAMP" --release "$T/newsdk"
rejects "linked by ld 1267.0 (x86_64), not $LINKER" --release "$T/oldld"
rejects "linked by ld (none named) (x86_64), not $LINKER" --release "$T/nold"
rejects "sdk 27.0 (x86_64), not $SDK_STAMP" --release "$T/pinned" "$T/newsdk"
rejects "sdk 27.0 (x86_64), not $SDK_STAMP" --release "$(two pinned-arm64 newsdk-x86_64)"
rejects "linked by ld 1267.0 (x86_64), not $LINKER" --release "$(two pinned-arm64 oldld-x86_64)"
rejects "linked by ld 1267.0 (arm64), not $LINKER" --release "$(two oldld-arm64 pinned-x86_64)"
rejects "built for arm64, not arm64 and x86_64" --release "$T/pinned-arm64"
rejects "usage" --release
# What the package manager builds, its SDK the minimum, is refused until stamp-sdk.sh has stamped it,
# which keeps the minimum and the linker.
stamp "$MIN_MACOS" "$LINKER" "$T/unstamped" "$T/good"
rejects "sdk $MIN_MACOS (x86_64), older than $SDK_STAMP" "$T/unstamped"
Scripts/stamp-sdk.sh "$T/unstamped"
accepts --release "$T/unstamped"
# Without --release neither is asked for: a debug build may come from another Xcode.
accepts "$T/newsdk" "$T/oldld" "$T/nold"
exit 0
