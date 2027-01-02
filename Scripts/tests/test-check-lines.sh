#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# check-lines.sh in a scratch repo: product code stays under the number, a pull request raises the number
# by exactly what it adds, and a stable version has to be within its rung. No version here is ever tagged.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
source "$ROOT/Scripts/tests/lib-product-tree.sh"
fail() { echo "  $*" >&2; exit 1; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/repo/Scripts" && cd "$T/repo" && cp "$ROOT/Scripts/check-lines.sh" Scripts/
git init -q -b main && git config user.email t@t && git config user.name t && git config rerere.enabled false
number() { echo "$1" >Scripts/line-ceiling.txt; }
passes() { # <expected line> [args...]
  local want="$1"; shift
  OUT=$(Scripts/check-lines.sh "$@" 2>&1) || fail "should pass ($*): $OUT"
  grep -qxF -- "$want" <<<"$OUT" || fail "expected '$want', got: $OUT"
}
refuses() { # <expected words> [args...]
  local want="$1"; shift
  OUT=$(Scripts/check-lines.sh "$@" 2>&1) && fail "should fail ($want): $OUT"
  grep -qF -- "$want" <<<"$OUT" || fail "expected '$want', got: $OUT"
}

product_tree 2000; number 2069
passes "product code: 2000 lines, ceiling 2069, room 69"
# Only .swift files and the plists directly in a plugin's folder count.
echo no >Sources/Core1/README.md; mkdir Plugins/W1/deeper; echo no >Plugins/W1/deeper/Info.plist
passes "product code: 2000 lines, ceiling 2069, room 69"
grep -qF 'a raise is not checked' <<<"$OUT" || fail "without origin/main it must say what it does not check: $OUT"
number 9999; passes "product code: 2000 lines, ceiling 9999, room 7999"
# With origin/main, but no number there yet.
rm Scripts/line-ceiling.txt; git add -A; git commit -q -m "no number"; git update-ref refs/remotes/origin/main HEAD
number 9999; passes "product code: 2000 lines, ceiling 9999, room 7999"
number 2069; git add -A; git commit -q -m base; git update-ref refs/remotes/origin/main HEAD

# A pull request that adds 300 lines: the number has to rise by 300, committed or not.
git checkout -q -b feature; seq 300 >Sources/Core2/New.swift
refuses "231 lines too many"
git add -A; git commit -q -m "300 lines"
refuses "231 lines too many"
number 2369; passes "product code: 2300 lines, ceiling 2369, room 69"
number 2319; refuses "the number rises by 250 (2069 to 2319), product code by 300 (2000 to 2300)"
number 2469; refuses "the number rises by 400 (2069 to 2469), product code by 300 (2000 to 2300)"
# main goes on meanwhile: only the pull request's own lines count, before and after merging main.
number 2369; git add -A; git commit -q -m "raise"
git checkout -q main; seq 40 >Sources/Core3/Other.swift; number 2109; git add -A; git commit -q -m other; git update-ref refs/remotes/origin/main HEAD
git checkout -q feature; passes "product code: 2300 lines, ceiling 2369, room 69"
git merge -q main >/dev/null 2>&1 && fail "both sides raised the number, so the merge must stop at it"
number 2369; git add -A; git commit -q -m merged
refuses "the number rises by 260 (2109 to 2369), product code by 300 (2040 to 2340)"
number 2409; passes "product code: 2340 lines, ceiling 2409, room 69"
git commit -q -am "raise again"
# A pull request that adds nothing raises nothing; one that removes code may lower the number.
git checkout -q main; number 2110; refuses "the number rises by 1 (2109 to 2110), product code by 0"
git rm -q Sources/Core3/Other.swift; number 2000; passes "product code: 2000 lines, ceiling 2000, room 0"
number 1999; refuses "1 lines too many"

# It never passes on nothing, or on a number that it cannot read.
for value in '' 2,069 '2069 lines' $'2069\n2070' 02069 -1; do number "$value"; refuses "must hold one whole number"; done
rm Scripts/line-ceiling.txt; refuses "line-ceiling.txt"
number 2069
mv Sources Moved;       refuses "no Swift file under Sources/"; mv Moved Sources
mv Plugins Moved;       refuses "no Swift file under Plugins/"; mv Moved Plugins
mv Package.swift Moved; refuses "no Package.swift"; mv Moved Package.swift
mv Sources/Core[34] "$T"; refuses "only 14 files"; mv "$T"/Core[34] Sources/
passes "product code: 2000 lines, ceiling 2069, room 69"

# The rungs. 2000 lines and the number 2069 are over the rungs of 0.2 and 0.3 and within the later one.
passes "product code: 2000 lines, ceiling 2069, room 69" --release 0.1.999
grep -q rung <<<"$OUT" && fail "there is no rung before 0.2.0: $OUT"
refuses "rung for 0.2: 1900, product code 2000: a stable 0.2.999 needs both" --release 0.2.999
refuses "rung for 0.3: 1608" --release 0.3.999
passes "rung for 0.2: 1900, product code 2000: 100 lines over, this candidate cannot become the stable release as it is" --release 0.2.999-rc.1
passes "rung for 0.4: 3715, product code 2000: within the rung" --release 0.4.999
passes "rung for 9.9: 3500, product code 2000: within the rung" --release 9.9.999
# Within the rung means the code and the number.
rm Sources/Core1/Big*; product_tree 1900
refuses "the number in Scripts/line-ceiling.txt (2069) within the rung" --release 0.2.999
passes "rung for 0.2: 1900, product code 1900: within the rung, but Scripts/line-ceiling.txt still says 2069" --release 0.2.999-rc.1
number 1900
passes "rung for 0.2: 1900, product code 1900: within the rung" --release 0.2.999
passes "rung for 0.2: 1900, product code 1900: within the rung" --release 0.2.999-rc.1
# A candidate is let off its rung and nothing else.
number 1899; refuses "1 lines too many" --release 0.2.999-rc.1
for args in "--release" "--release 0.2" "--release v0.2.999" "--fast"; do
  # shellcheck disable=SC2086  # intentional word splitting
  refuses usage $args
done

# The agents plugin has a number of its own and adds nothing to the app's count.
number 1900
mkdir -p Sources/AgentsCore Plugins/AgentsWidget; seq 700 >Sources/AgentsCore/A.swift; seq 50 >Plugins/AgentsWidget/Info.plist
echo 750 >Scripts/line-ceiling-agents.txt
passes "agents plugin: 750 lines, ceiling 750, room 0"
echo more >>Sources/AgentsCore/A.swift; refuses "1 lines too many for Scripts/line-ceiling-agents.txt"
echo 751 >Scripts/line-ceiling-agents.txt

# And so has Checkup.
mkdir -p Sources/CheckupCore Plugins/CheckupWidget; seq 300 >Sources/CheckupCore/A.swift; seq 9 >Plugins/CheckupWidget/Info.plist
echo 309 >Scripts/line-ceiling-checkup.txt
passes "checkup plugin: 309 lines, ceiling 309, room 0"
passes "product code: 1900 lines, ceiling 1900, room 0"
echo more >>Sources/CheckupCore/A.swift; refuses "1 lines too many for Scripts/line-ceiling-checkup.txt"
echo 310 >Scripts/line-ceiling-checkup.txt

# The helper and the mod have their own numbers too; tests and fixtures do not count.
mkdir -p Tools/helper mods/m/fixtures; seq 40 >Tools/helper/main.swift; seq 20 >mods/m/a.tsx; seq 99 >mods/m/a.test.tsx; seq 99 >mods/m/fixtures/f.ts
echo 40 >Scripts/line-ceiling-helper.txt; echo 20 >Scripts/line-ceiling-mod.txt
passes "helper: 40 lines, ceiling 40, room 0"
passes "mod: 20 lines, ceiling 20, room 0"
echo more >>Tools/helper/main.swift; refuses "Tools is 1 lines too many for Scripts/line-ceiling-helper.txt"
rm Scripts/line-ceiling-helper.txt; refuses "line-ceiling-helper.txt"
exit 0
