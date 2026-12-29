# SPDX-License-Identifier: MIT
"""Usage: make-layout.py <mounted volume> <out DS_Store>

Writes the Finder window of the DMG: its size, the two icon places and the background picture. Run by
make-window.sh when the design changes, never by a build: the result is committed.
"""
import sys
from pathlib import Path

from ds_store import DSStore
from mac_alias import Alias

volume, out = Path(sys.argv[1]), sys.argv[2]

picture = Alias.for_file(str(volume / ".background" / "background.tiff"))
# Without this the record holds the path of the disk image on the machine that made it.
picture.volume.disk_image_alias = None

with DSStore.open(out, "w+") as store:
    store["."]["vSrn"] = ("long", 1)
    store["."]["bwsp"] = {
        "WindowBounds": "{{200, 160}, {640, 428}}",  # the picture plus the title bar
        "ShowToolbar": False,
        "ShowSidebar": False,
        "ShowStatusBar": False,
        "ShowPathbar": False,
        "ShowTabView": False,
        "ContainerShowSidebar": False,
    }
    store["."]["icvp"] = {
        "viewOptionsVersion": 1,
        "arrangeBy": "none",
        "iconSize": 128.0,
        "textSize": 13.0,
        "gridSpacing": 100.0,
        "gridOffsetX": 0.0,
        "gridOffsetY": 0.0,
        "labelOnBottom": True,
        "showItemInfo": False,
        "showIconPreview": True,
        "backgroundType": 2,
        "backgroundImageAlias": picture.to_bytes(),
        "backgroundColorRed": 1.0,
        "backgroundColorGreen": 1.0,
        "backgroundColorBlue": 1.0,
    }
    store["mtats.app"]["Iloc"] = (160, 190)
    store["Applications"]["Iloc"] = (480, 190)
