# SPDX-License-Identifier: MIT
"""Checks the feed and the latest.json that the release steps made, before anything is uploaded.

Usage: check-rehearsed-feed.py <published appcast.xml> <artifact dir> <version> <build> <channel>
Called by rehearse-release.sh. Prints latest.json; exits 1 with the reason when something is off.
"""
import datetime
import hashlib
import json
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


published_path, out, version, build, channel = sys.argv[1:]
build = int(build)
published, feed = read_feed(published_path), read_feed(f"{out}/appcast.xml")
check(published, f"{published_path} has no items, so there is nothing to compare with")

# Every published item is still there, unchanged, unless the feed tool made room for a newer one.
for old_build, old in published.items():
    if old_build in feed:
        check(feed[old_build] == old, f"published item {old['version']} was changed")
        continue
    newer = [b for b, item in feed.items() if b > old_build and item["group"] == old["group"]]
    check(len(newer) >= KEPT, f"published item {old['version']} is gone from the feed")
    print(f"note: {old['version']} left the feed; {len(newer)} newer items of its group remain")
check(set(feed) - set(published) == {build},
      f"expected build {build} as the only new item, found {sorted(set(feed) - set(published))}")
check(build > max(published), f"build {build} is not newer than published build {max(published)}")

new, name = feed[build], f"mtats-{version}.dmg"
url = f"https://mtats.app/releases/{name}"
with open(f"{out}/{name}", "rb") as f:
    dmg = f.read()
check(new["version"] == version, f"the new item says version {new['version']}, not {version}")
check(new["url"] == url, f"the new item downloads from {new['url']}, not {url}")
check(new["length"] == str(len(dmg)), f"the new item says {new['length']} bytes, the DMG has {len(dmg)}")
check(new["signature"], "the new item is not signed")
check(f"mtats {version}</h2>" in new["notes"], "the new item does not carry the release notes")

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
print(f"check-rehearsed-feed: OK, {version} (build {build}) added to {len(published)} published items")
