#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Usage: check-feed.sh [--old-beta] <appcast.xml> <version>
# The last check of a feed that is about to be published, with <version> as its newest release.
# The one feed (appcast.xml): every prerelease item carries <sparkle:channel>beta</sparkle:channel>,
# and no other item carries a channel. An item without the tag is offered to every stable install, and
# a published item cannot be taken back.
# The old beta feed (--old-beta) is read by installs that know no channels, so its newest item carries
# none. Its older prerelease items are untagged by design, and nothing is asked of them.
# Both: the newest item is <version> and is signed. The feed tool publishes an unsigned item, with only
# a warning, when the signing key is not the app's, and every installed copy refuses it.
set -euo pipefail
exec /usr/bin/python3 - "$@" <<'PY'
import sys
import xml.etree.ElementTree as ET

SPARKLE = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
args = sys.argv[1:]
old_beta = args[:1] == ["--old-beta"]
if old_beta:
    args = args[1:]
if len(args) != 2:
    sys.exit("usage: check-feed.sh [--old-beta] <appcast.xml> <version>")
path, version = args


def fail(message):
    sys.exit(f"check-feed: {path}: {message}")


try:
    items = list(ET.parse(path).getroot().iter("item"))
except (OSError, ET.ParseError) as error:
    fail(f"does not parse: {error}")
if not items:
    fail("has no items")

builds = []
for item in items:
    enclosure = item.find("enclosure")
    if enclosure is None:
        fail("an item has no enclosure")
    short = item.findtext(SPARKLE + "shortVersionString") or enclosure.get(SPARKLE + "shortVersionString")
    build = item.findtext(SPARKLE + "version") or enclosure.get(SPARKLE + "version")
    if not short or not (build or "").strip().isdigit():
        fail(f"an item has no version or no build number: {short or item.findtext('title')}")
    builds.append((int(build), short, item, enclosure))
    if old_beta:
        continue
    channels = [channel.text for channel in item.findall(SPARKLE + "channel")]
    # Any of the three names it: a prerelease must not pass because one of them lost the suffix.
    names = (short, item.findtext("title") or "", enclosure.get("url") or "")
    if any("-rc." in name for name in names):
        if channels != ["beta"]:
            fail(f"prerelease {short} is not tagged beta (channel: {channels}); stable installs would be offered it")
    elif channels:
        fail(f"{short} is not a prerelease and carries the channel {channels}; stable installs would never see it")

top = max(build for build, *_ in builds)
newest = [entry for entry in builds if entry[0] == top]
if len(newest) != 1:
    fail(f"build {top} is listed {len(newest)} times")
_, short, item, enclosure = newest[0]
if short != version:
    fail(f"the newest item is {short} (build {top}), not {version}")
if not enclosure.get(SPARKLE + "edSignature"):
    fail(f"the newest item, {short}, is not signed")
if old_beta and item.findall(SPARKLE + "channel"):
    fail(f"the newest item, {short}, carries a channel, so installs of the old feed would skip it")
kind = "old beta feed" if old_beta else "feed"
print(f"check-feed: {kind} OK, {version} is the newest of {len(builds)} items")
PY
