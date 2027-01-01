#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# check-widget.sh, the check that check-bundle.sh runs on each widget, on tiny bundles: a library that stands
# in for the kit and exports its PluginEntry descriptor, and a widget with one Objective-C class.
set -euo pipefail
cd "$(dirname "$0")/../.."
fail() { echo "  $*" >&2; exit 1; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
MIN_MACOS=$(Scripts/min-macos.sh)
# shellcheck disable=SC2016  # a Swift symbol name, with a literal $
DESCRIPTOR='_$s14MTatsPluginKit0B5EntryMp'

echo "const int descriptor __asm__(\"$DESCRIPTOR\") = 1;" >"$T/kit.c"
echo 'int other(void) { return 1; }' >"$T/other.c"
cat >"$T/widget.m" <<M
__attribute__((objc_root_class)) @interface Main @end
@implementation Main @end
#ifdef OWN_COPY
const int descriptor __asm__("$DESCRIPTOR") = 1;
#else
extern const int descriptor __asm__("$DESCRIPTOR");
#endif
const int *seam(void) { return &descriptor; }
M
link() { # <arch> <output> <install name> <args...>
  clang -target "$1-apple-macosx$MIN_MACOS" -dynamiclib -install_name "$3" -o "$2" "${@:4}"
}
for arch in arm64 x86_64; do
  link "$arch" "$T/kit-$arch" @rpath/libMTatsPluginKit.dylib "$T/kit.c"
  link "$arch" "$T/other-$arch" @rpath/libOther.dylib "$T/other.c"
  link "$arch" "$T/good-$arch" @rpath/libW.dylib "$T/widget.m" -lobjc "$T/kit-$arch"
  link "$arch" "$T/own-$arch" @rpath/libW.dylib "$T/widget.m" -DOWN_COPY -lobjc "$T/kit-$arch"
done
link arm64 "$T/path" @rpath/libW.dylib "$T/widget.m" -lobjc "$T/kit-arm64" -Wl,-rpath,/somewhere
link arm64 "$T/second" @rpath/libW.dylib "$T/widget.m" -lobjc "$T/kit-arm64" "$T/other-arm64"
link arm64 "$T/nokit" @rpath/libW.dylib "$T/widget.m" -lobjc -Wl,-undefined,dynamic_lookup
clang -target "arm64-apple-macosx$MIN_MACOS" -bundle -o "$T/notdylib" "$T/widget.m" -lobjc "$T/kit-arm64"
lipo -create "$T/good-arm64" "$T/good-x86_64" -output "$T/fat"
lipo -create "$T/good-arm64" "$T/own-x86_64" -output "$T/fat-own"

bundle() { # <binary> [<principal class>]: a new bundle around it, its path printed
  local b; b=$(mktemp -d "$T/XXXXXX")/W.bundle
  local d="$b/Contents"; mkdir -p "$d/MacOS"; cp "$T/$1" "$d/MacOS/W"
  /usr/libexec/PlistBuddy -c 'Add :CFBundleExecutable string W' -c "Add :NSPrincipalClass string ${2:-Main}" \
    "$d/Info.plist" >/dev/null
  echo "$b"
}
accepts() { Scripts/check-widget.sh "$(bundle "$@")" || fail "should pass: $*"; }
rejects() { # <expected words> <binary> [<principal class>]
  local out; out=$(Scripts/check-widget.sh "$(bundle "${@:2}")" 2>&1) && fail "should be rejected: $1"
  grep -qF -- "$1" <<<"$out" || fail "expected '$1', got: $out"
}
accepts good-arm64
accepts fat
rejects "is not a dynamic library" notdylib
rejects "has a load path of its own: /somewhere" path
rejects "no other library of ours, got: @rpath/libMTatsPluginKit.dylib"$'\n'"@rpath/libOther.dylib" second
rejects "must name the kit" nokit
rejects "it carries its own copy" own-arm64
rejects "it carries its own copy" fat-own
rejects "has no class Nope" good-arm64 Nope
rejects "has no class Mai," good-arm64 Mai
rejects "is not a Mach-O file" kit.c
exit 0
