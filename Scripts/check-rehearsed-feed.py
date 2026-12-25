# SPDX-License-Identifier: MIT
"""Checks the feed and the latest.json that the release steps made, before anything is uploaded.

Usage: check-rehearsed-feed.py <published appcast.xml> <artifact dir> <version> <build> <channel>
                               [<published beta/appcast.xml>]
The last argument is given for the one version that also writes the old beta feed. Without it the
artifact must not contain that feed. Which items carry a channel is check-feed.sh's rule, not checked
here. Called by rehearse-release.sh. Prints latest.json; exits 1 with the reason when something is off.
"""
import datetime
import hashlib
import json
import os
import sys
import xml.etree.ElementTree as ET

SPARKLE = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
# generate_appcast keeps the newest three items of each group of equal requirements and channel.
KEPT = 3
GROUP = ("minimumUpdateVersion", "minimumSystemVersion", "maximumSystemVersion",
         "minimumAutoupdateVersion", "hardwareRequirements", "channel")


def check(ok, message):
    if not ok:
        sys.exit(f"check-rehearsed-feed: {message}")


def read_feed(path):
    try:
        root = ET.parse(path).getroot()
    except (OSError, ET.ParseError) as error:
        sys.exit(f"check-rehearsed-feed: {path} does not parse: {error}")
    items = {}
    for item in root.iter("item"):
        enclosure = item.find("enclosure")
        check(enclosure is not None, f"{path}: an item has no enclosure")
        build = int(item.findtext(SPARKLE + "version", "0"))
        check(build not in items, f"{path}: build {build} is listed twice")
        items[build] = {
            "version": item.findtext(SPARKLE + "shortVersionString"),
            "url": enclosure.get("url"),
            "length": enclosure.get("length"),
            "signature": enclosure.get(SPARKLE + "edSignature"),
            "notes": item.findtext("description") or "",
            "group": tuple(item.findtext(SPARKLE + name) for name in GROUP),
        }
    return items


def left_for_newer(old_build, old, feed):
    """Whether the feed tool may have let go of this published item."""
    newer = [b for b, item in feed.items() if b > old_build and item["group"] == old["group"]]
    if len(newer) >= KEPT:
        return True
    # Of a channel's items it keeps only the newest once an item without a channel, otherwise of the
    # same group, is newer than that one.
    if old["group"][-1] is None or not newer:
        return False
    default = old["group"][:-1] + (None,)
    return any(b > max(newer) and item["group"] == default for b, item in feed.items())


def check_feed(published_path, feed_path):
    """The published items are still there, and this release is the only new item. Returns it."""
    published, feed = read_feed(published_path), read_feed(feed_path)
    check(published, f"{published_path} has no items, so there is nothing to compare with")

    # Every published item is still there, unchanged, unless the feed tool made room for a newer one.
    for old_build, old in published.items():
        if old_build in feed:
            check(feed[old_build] == old, f"published item {old['version']} was changed")
            continue
        check(left_for_newer(old_build, old, feed), f"published item {old['version']} is gone from the feed")
        print(f"note: {old['version']} left the feed; newer items of its group remain")
    check(set(feed) - set(published) == {build},
          f"expected build {build} as the only new item, found {sorted(set(feed) - set(published))}")
    check(build > max(published), f"build {build} is not newer than published build {max(published)}")

    new = feed[build]
    check(new["version"] == version, f"the new item says version {new['version']}, not {version}")
    check(new["url"] == url, f"the new item downloads from {new['url']}, not {url}")
    check(new["length"] == str(len(dmg)), f"the new item says {new['length']} bytes, the DMG has {len(dmg)}")
    check(new["signature"], "the new item is not signed")
    check(f"mtats {version}</h2>" in new["notes"], "the new item does not carry the release notes")
    print(f"check-rehearsed-feed: OK, {version} (build {build}) added to {len(published)} published items")
    return new


published_path, out, version, build, channel, *old_beta = sys.argv[1:]
build = int(build)
name = f"mtats-{version}.dmg"
url = f"https://mtats.app/releases/{name}"
with open(f"{out}/{name}", "rb") as f:
    dmg = f.read()
new = check_feed(published_path, f"{out}/appcast.xml")
if old_beta:
    check_feed(old_beta[0], f"{out}/beta/appcast.xml")
else:
    check(not os.path.exists(f"{out}/beta/appcast.xml"), f"{version} must not write the old beta feed")

with open(f"{out}/latest.json", encoding="utf-8") as f:
    text = f.read()
print(text)
latest = json.loads(text)
expected = {
    "version": version, "build": build, "channel": channel, "url": url, "sizeBytes": len(dmg),
    "sha256": hashlib.sha256(dmg).hexdigest(),
    "minimumSystemVersion": new["group"][GROUP.index("minimumSystemVersion")],
}
for key, value in expected.items():
    check(latest.get(key) == value, f"latest.json: {key} is {latest.get(key)!r}, not {value!r}")
try:
    datetime.datetime.fromisoformat(latest.get("publishedAt") or "")
except ValueError as error:
    check(False, f"latest.json: publishedAt: {error}")
