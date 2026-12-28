# SPDX-License-Identifier: MIT
"""Usage: check-layout.py <mounted volume> <volume name>

Fails unless the window layout's background is the picture inside this volume. Standard library only.
"""
import plistlib
import struct
import sys
from pathlib import Path

volume, name = Path(sys.argv[1]), sys.argv[2]
store = (volume / ".DS_Store").read_bytes()

# A .DS_Store record: the key "icvp", the type "blob", a length, then here a binary plist.
at = store.find(b"icvpblob")
if at < 0:
    sys.exit("check-layout: no icon view settings in .DS_Store")
(size,) = struct.unpack(">I", store[at + 8 : at + 12])
view = plistlib.loads(store[at + 12 : at + 12 + size])
if view.get("backgroundType") != 2:
    sys.exit("check-layout: the window has no background picture")

# The window's size, and a place for both icons: names are stored in UTF-16 before their record's type.
for name_, record in ((".", b"bwspblob"), ("mtats.app", b"Ilocblob"), ("Applications", b"Ilocblob")):
    if name_.encode("utf-16-be") + record not in store:
        sys.exit(f"check-layout: no {record[:4].decode()} for {name_} in .DS_Store")

# An alias record, version 2: a 150 byte head with the volume name at 10, then tagged fields.
alias = view["backgroundImageAlias"]
tags, at = {}, 150
while at + 4 <= len(alias):
    tag, length = struct.unpack(">hH", alias[at : at + 4])
    if tag < 0:
        break
    tags[tag] = alias[at + 4 : at + 4 + length]
    at += 4 + length + (length & 1)

found = (alias[11 : 11 + alias[10]].decode(), tags.get(18, b"").decode(), tags.get(19, b"").decode())
want = (name, "/.background/background.tiff", f"/Volumes/{name}")
if found != want:
    sys.exit(f"check-layout: the background points at {found}, not {want}")
if not (volume / found[1].lstrip("/")).is_file():
    sys.exit("check-layout: the background picture is not in the image")
