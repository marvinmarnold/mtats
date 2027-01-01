#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# What a crawler and a missing path get from the site: robots.txt, the sitemap it names and our own 404
# page, and what keeps the draft page out of search. Reads the sources, so it needs no site build.
set -euo pipefail
cd "$(dirname "$0")/../.."
fail() { echo "  $*" >&2; exit 1; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT

check() ( # in the copy; prints the first rule that is broken
  cd "$T/site"
  broken() { echo "$*"; exit 1; }

  [[ "$(grep -ci '^sitemap:' public/robots.txt)" == 1 ]] || broken "robots.txt: needs exactly one Sitemap line"
  grep -qx 'Sitemap: https://mtats\.app/sitemap\.xml' public/robots.txt || broken "robots.txt: names another sitemap"
  ! grep -qiE '^[[:space:]]*disallow:[[:space:]]*[^[:space:]#]' public/robots.txt || broken "robots.txt: disallows a path"

  locs=$(/usr/bin/python3 - public/sitemap.xml 2>/dev/null <<'PY'
import sys, xml.etree.ElementTree as tree
for loc in tree.parse(sys.argv[1]).iter('{http://www.sitemaps.org/schemas/sitemap/0.9}loc'):
    print(loc.text.strip())
PY
  ) || broken "sitemap.xml: cannot be read"
  [[ -n "$locs" ]] || broken "sitemap.xml: lists no page"
  while read -r loc; do
    [[ "$loc" == https://mtats.app/* ]] || broken "sitemap.xml: $loc is not on https://mtats.app/"
    path=${loc#https://mtats.app/}; page=src/pages/${path:-index}.astro
    [[ -f "$page" ]] || broken "sitemap.xml: $loc has no page source ($page)"
    ! grep -qi noindex "$page" || broken "sitemap.xml: $loc is a noindex page"
  done <<<"$locs"

  # A picture the home page names by its path is a file the site serves.
  srcs=$(grep -oE 'src="/[^/"][^"]*"' src/pages/index.astro | cut -d'"' -f2) || broken 'index.astro: no src="/..." to check'
  while read -r src; do
    [[ -f "public$src" ]] || broken "index.astro: $src is not under public/"
  done <<<"$srcs"

  # The picture of the app's own list, which both pages name. While it is not made yet it is listed as
  # pending; once the file is there the entry has to be emptied, so that losing the file later fails.
  pending=${PICTURE_PENDING-}
  grep -qF '<Clip name="2-who-is-doing-what"' src/pages/index.astro || broken "index.astro: does not show the clip of the list"
  grep -qF 'src="/screens/agents.png"' src/pages/agents.astro || broken "agents.astro: does not show /screens/agents.png"
  if [[ -n "$pending" ]]; then
    [[ ! -f "public$pending" ]] || broken "$pending is there now: empty the pending entry in this test"
  else
    [[ -f public/screens/agents.png ]] || broken "/screens/agents.png is not under public/"
  fi

  page=src/pages/404.astro
  [[ -f "$page" ]] || broken "404.astro: missing"
  grep -q '<meta name="robots" content="[^"]*noindex' "$page" || broken "404.astro: not marked noindex"
  # The page and the style sheet it shares with the home page. A link may also start with "//".
  other=$({ grep -ohiE "(https?:)?//[a-z0-9][^][:space:]\"'\`<>)]*" "$page" src/styles/site.css || true; } |
    { grep -vE '^https://(mtats\.app|github\.com/marvinmarnold/mtats)(/|$)' || true; })
  [[ -z "$other" ]] || broken "404.astro: names another host: $other"

  ! grep -rqiF www.mtats.app src public || broken "www.mtats.app has no DNS record"

  # The draft page: kept out of search, labelled, and linked from the README and, for the format that has shipped,
  # from one line of the home page.
  page=src/pages/agents-format.astro
  [[ -f "$page" ]] || broken "agents-format.astro: missing"
  grep -q '<meta name="robots" content="noindex"' "$page" || broken "agents-format.astro: not marked noindex"
  grep -q 'in development' "$page" || broken 'agents-format.astro: does not say "in development"'
  grep -q '>In development<' "$page" || broken "agents-format.astro: has no visible label"
  ! grep -qi agents-format public/sitemap.xml public/robots.txt || broken "sitemap.xml or robots.txt: names the draft page"
  ! { grep -rhE "agents-format" --exclude=agents-format.astro src | sed 's,href="/agents-format#limits-h",,'; } |
    grep -qE "/agents-format|href=[\"'{\`]+(\./)?agents-format" || broken "a page or a component other than the draft links to the draft page"
  links=$({ grep -oF 'https://mtats.app/agents-format' ../README.md || true; } | wc -l)
  [[ $links -eq 1 ]] || broken "README.md: needs the link to the draft page exactly once"
)
copy() { rm -rf "$T/site"; mkdir "$T/site"; cp -R site/src site/public "$T/site/"; cp README.md "$T/"; }
copy; OUT=$(check) || fail "$OUT"

rejected() { # <the words expected>
  local out; out=$(check) && fail "should not pass: $1"
  [[ "$out" == *"$1"* ]] || fail "expected '$1', got: $out"
}
# Each rule notices the edit that breaks it.
while IFS='|' read -r file edit words; do
  copy; sed -E "$edit" "site/$file" >"$T/site/$file"
  cmp -s "site/$file" "$T/site/$file" && fail "the edit '$edit' changes nothing in $file"
  rejected "$words"
done <<'EDITS'
public/robots.txt|/^Sitemap:/d|exactly one Sitemap line
public/robots.txt|s,^Allow:.*,Sitemap: https://mtats.app/more.xml,|exactly one Sitemap line
public/robots.txt|s,sitemap\.xml,sitemap-index.xml,|names another sitemap
public/robots.txt|s,^Allow:.*,Disallow: /agents,|disallows a path
public/sitemap.xml|s,</urlset>,,|cannot be read
public/sitemap.xml|/<loc>/d|lists no page
public/sitemap.xml|s,<loc>https:,<loc>http:,|is not on https://mtats.app/
public/sitemap.xml|s,mtats\.app/<,mtats.app/nowhere<,|has no page source
public/sitemap.xml|s,mtats\.app/<,mtats.app/404<,|is a noindex page
src/pages/index.astro|s,<head>,<head><meta name="robots" content="noindex" />,|is a noindex page
src/pages/index.astro|s,src="/,src="./,|no src="/..." to check
src/pages/404.astro|/name="robots"/d|not marked noindex
src/pages/404.astro|s,<head>,<head><link rel="stylesheet" href="https://fonts.example/css" />,|names another host
src/pages/404.astro|s,<head>,<head><script src="//cdn.example/x.js"></script>,|names another host
src/pages/404.astro|s,github\.com/marvinmarnold/mtats,github.com/someone/else,|names another host
src/styles/site.css|s,^:root,@import url(https://fonts.example/css); :root,|names another host
src/pages/index.astro|s,https://mtats\.app/,https://www.mtats.app/,|www.mtats.app
public/sitemap.xml|s,<urlset,<!-- www.mtats.app --><urlset,|www.mtats.app
src/pages/agents-format.astro|/name="robots"/d|agents-format.astro: not marked noindex
src/pages/agents-format.astro|s,in development,ready,g|does not say "in development"
src/pages/agents-format.astro|s,>In development<,>Ready<,|has no visible label
public/sitemap.xml|s,<urlset,<!-- agents-format --><urlset,|names the draft page
public/robots.txt|s,^Allow:.*,# agents-format,|names the draft page
src/pages/index.astro|s,</footer>,<a href="/agents-format">Format</a></footer>,|links to the draft page
src/pages/404.astro|s,href="/",href="agents-format",|links to the draft page
src/components/StageBar.astro|s,<svg,<a href="/agents-format"></a><svg,|links to the draft page
EDITS
copy; rm -f "$T/site/public/screens/agents.png"; PICTURE_PENDING='' rejected "/screens/agents.png is not under public/"
copy; mkdir -p "$T/site/public/screens"; : >"$T/site/public/screens/agents.png"
PICTURE_PENDING=/screens/agents.png rejected "empty the pending entry"
copy; sed 's,/screens/agents\.png,/screens/gone.png,g' site/src/pages/agents.astro >"$T/site/src/pages/agents.astro"
rejected "agents.astro: does not show"
copy; sed 's,2-who-is-doing-what,gone,g' site/src/pages/index.astro >"$T/site/src/pages/index.astro"
rejected "index.astro: does not show"
copy; rm "$T/site/src/pages/404.astro"; rejected "404.astro: missing"
copy; rm "$T/site/public/favicon.svg"; rejected "index.astro: /favicon.svg is not under public/"
copy; rm "$T/site/src/pages/agents-format.astro"; rejected "agents-format.astro: missing"
copy; sed 's,https://mtats\.app/agents-format,https://mtats.app/,' README.md >"$T/README.md"; rejected "README.md: needs the link"
copy; echo 'https://mtats.app/agents-format' >>"$T/README.md"; rejected "README.md: needs the link"
exit 0
