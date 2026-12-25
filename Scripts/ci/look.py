#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Reads what menubar.swift and screencapture saved, for look.sh. No third-party modules.

  look.py items <windows.json> <ax.json> <pid>            one line per status item: label, x, y, w, h, source (tab separated)
  look.py panel <ax.json>                                 the app's open panels, or "nothing"
  look.py answer <timeline.txt>                           what a click did to the panel that was open before it
  look.py drawn <items.tsv> <bar w> <bar h> <with.bmp> <without.bmp> ...   markdown table and one verdict line

"Drawn" is decided from pictures alone: the app's own word, and the window list's, only say where to look.
An item counts when its place shows marks on a background while the app runs, and those marks are in none of
the pictures without the app (one from before it started, one from after it quit).
"""
import json, struct, sys

STATUS_LAYER = 25   # kCGStatusWindowLevel
STEP = 40           # luma steps (of 255) that make a pixel a mark rather than background
MIN_INK = 0.015     # share of an item's pixels that must be new marks; its thinnest item, the gear, has about 0.05


def texts(node):
    """Every text in an accessibility tree, in reading order."""
    out = [node[k] for k in ("title", "value", "description") if node.get(k)]
    for child in node.get("children", []):
        out += texts(child)
    return out


def items(windows, ax, pid):
    """From the window list where the system gives each item a window; else from accessibility."""
    found = []
    for w in windows:
        f = w["frame"]
        if w["layer"] == STATUS_LAYER and w["onScreen"] and f["y"] < 5 and f["h"] < 60 and (
                w["name"].startswith("mtats.") or w["pid"] == pid):
            found.append((w["name"] or "(no name)", f, "window of %s" % w["owner"]))
    if not found:
        for i, item in enumerate(ax.get("items", [])):
            if "frame" in item:
                label = item.get("identifier") or item.get("title") or item.get("description") or "item %d" % (i + 1)
                found.append((label, item["frame"], "accessibility"))
    return sorted(found, key=lambda x: x[1]["x"])


def panel(ax):
    """The app's open windows, front to back: the first texts of each, and where it is."""
    out = []
    for p in ax.get("panels", []):
        f, seen = p["frame"], texts(p.get("content", {}))
        out.append("%s (%d x %d at %d, %d)" % (" / ".join(seen[:2]) or "no text read", f["w"], f["h"], f["x"], f["y"]))
    return "; ".join(out) or "nothing"


def answer(lines):
    """From `menubar click`: "<ms>: none" or "<ms>: <window> <opacity>, ..." after each change, and the release.
    A panel can close and open again between two looks, so "still open" does not say that it never closed."""
    states = [line.split(": ", 1)[1] for line in lines[1:] if not line.endswith("released")]
    if not states:
        return "not seen"
    if states[-1] == "none":
        return "closed"
    return "closed and opened again" if "none" in states else "still open"


def bitmap(path):
    """(width, height, luma(x, y)) of an uncompressed 24 or 32 bit BMP, as sips writes it."""
    data = open(path, "rb").read()
    offset = struct.unpack_from("<I", data, 10)[0]
    width, height, _, bits = struct.unpack_from("<iiHH", data, 18)
    if data[:2] != b"BM" or bits not in (24, 32):
        sys.exit("look: %s is not a 24 or 32 bit BMP" % path)
    step, rows = bits // 8, abs(height)
    stride = (width * step + 3) // 4 * 4

    def luma(x, y):
        at = offset + (y if height < 0 else rows - 1 - y) * stride + x * step
        return (data[at] + 6 * data[at + 1] + 3 * data[at + 2]) // 10
    return width, rows, luma


def new_ink(now, without, rect):
    """Share of the rectangle's pixels that are marks now and look different in every picture without the app."""
    width, height, luma = now
    x0, y0, x1, y1 = rect
    if x0 < 0 or y0 < 0 or x1 > width or y1 > height or x1 - x0 < 6 or y1 - y0 < 6:
        return None
    points = [(x, y) for y in range(y0, y1) for x in range(x0, x1)]
    values = [luma(x, y) for x, y in points]
    background = sorted(values)[len(values) // 2]
    marks = [p for p, v in zip(points, values)
             if abs(v - background) > STEP and all(abs(v - other[2](*p)) > STEP for other in without)]
    return len(marks) / len(points)


def drawn(found, bar_w, bar_h, now_path, without_paths):
    now, without = bitmap(now_path), [bitmap(p) for p in without_paths]
    if any(other[:2] != now[:2] for other in without):
        sys.exit("look: the pictures differ in size")
    scale = now[0] / bar_w
    lines, count = ["| Item | Place (points) | Found by | The app's marks in the picture | Drawn |", "|---|---|---|---|---|"], 0
    for label, x, y, w, h, source in found:
        rect = [round(v * scale) for v in (x, max(y, 0), x + w, min(y + h, bar_h))]
        ink = new_ink(now, without, rect)
        ok = ink is not None and ink >= MIN_INK
        count += ok
        lines.append("| %s | x %.0f, y %.0f, %.0f x %.0f | %s | %s | %s |" % (
            label, x, y, w, h, source, "outside the menu bar" if ink is None else "%.1f%%" % (100 * ink), "yes" if ok else "no"))
    verdict = "no item found" if not found else "%d of %d items drawn" % (count, len(found))
    return "\n".join(lines) + "\n\nDrawn: " + verdict


def read_items(path):
    rows = [line.rstrip("\n").split("\t") for line in open(path) if line.strip()]
    return [(r[0], *map(float, r[1:5]), r[5]) for r in rows]


def main(argv):
    if len(argv) == 2 and argv[0] == "panel":
        print(panel(json.load(open(argv[1]))))
    elif len(argv) == 2 and argv[0] == "answer":
        print(answer(open(argv[1]).read().splitlines()))
    elif len(argv) == 4 and argv[0] == "items":
        for label, f, source in items(json.load(open(argv[1])), json.load(open(argv[2])), int(argv[3])):
            print("\t".join([label] + ["%g" % f[k] for k in "xywh"] + [source]))
    elif len(argv) >= 6 and argv[0] == "drawn":
        print(drawn(read_items(argv[1]), float(argv[2]), float(argv[3]), argv[4], argv[5:]))
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main(sys.argv[1:])
