#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Reads what menubar.swift and screencapture saved, for look.sh. No third-party modules.

  look.py items <windows.json> <ax.json> <pid>            one line per status item: label, x, y, w, h, source (tab separated)
  look.py panel <ax.json>                                 the app's open panels, or "nothing"
  look.py answer <timeline.txt>                           what a click did to the panel that was open before it
  look.py check open <ax.json> <widget name>...           fails unless one panel holds one of these widgets alone (Checkup may stand below it), with a row, and the footer
  look.py check closed <ax.json>                          fails unless nothing is open
  look.py check settings <ax.json>                        fails unless the Settings window is open and no panel is
  look.py find <ax.json> <text>                           the middle of the first element that reads <text>: x y
  look.py window <windows.json> <owner> <name>            fails unless such a window is on screen
  look.py drawn <items.tsv> <ax.json> <bar w> <bar h> <with.bmp> <without.bmp> ...   markdown table and one verdict line

"Drawn" is decided from pictures alone: the app's own word, and the window list's, only say where to look.
An item counts when its place shows marks on a background while the app runs, and those marks are in none of
the pictures without the app (one from before it started, one from after it quit). The share only proves some
marks; their first and last column show whether the item is whole.
"""
import json, struct, sys

STATUS_LAYER = 25   # kCGStatusWindowLevel
STEP = 40           # luma steps (of 255) that make a pixel a mark rather than background
MIN_INK = 0.015     # share of an item's pixels that must be new marks; its thinnest item, the gear, has about 0.04


def texts(node):
    """Every text in an accessibility tree, in reading order."""
    out = [node[k] for k in ("title", "value", "description") if node.get(k)]
    for child in node.get("children", []):
        out += texts(child)
    return out


def items(windows, ax, pid):
    """The items' windows on screen (macOS 26), and each item of the app's own list that none of them covers: on 27
    that is all of them, on 26 one that the system does not show."""
    found = []
    for w in windows:
        f = w["frame"]
        if w["layer"] == STATUS_LAYER and w["onScreen"] and f["y"] < 5 and f["h"] < 60 and (
                w["name"].startswith("mtats.") or w["pid"] == pid):
            found.append((w["name"] or "(no name)", f, "window of %s" % w["owner"]))
    shown = [f for _, f, _ in found]
    for i, item in enumerate(ax.get("items", [])):
        f = item.get("frame")
        if f and not any(s["x"] <= f["x"] + f["w"] / 2 <= s["x"] + s["w"] for s in shown):
            label = item.get("identifier") or item.get("title") or item.get("description") or "item %d" % (i + 1)
            found.append((label, f, "accessibility, no window" if shown else "accessibility"))
    return sorted(found, key=lambda x: x[1]["x"])


def panel(ax):
    """The app's open windows, front to back: the first texts of each, and where it is."""
    out = []
    for p in ax.get("panels", []):
        f, seen = p["frame"], texts(p.get("content", {}))
        out.append("%s (%d x %d at %d, %d)" % (" / ".join(seen[:2]) or "no text read", f["w"], f["h"], f["x"], f["y"]))
    return "; ".join(out) or "nothing"


FOOTER = ["Settings…", "Check for Updates…", "Quit"]


def misses(ax, state, widgets):
    """What keeps the app's open windows from being the wanted state: nothing open, or the panel of the pressed widget."""
    if "panels" not in ax:
        return ["the app's windows were not read"]
    if state == "closed":
        return ["open: " + panel(ax)] if ax["panels"] else []
    seen = [texts(p.get("content", {})) for p in ax["panels"]]
    if state == "settings":
        panels = any(all(b in t for b in FOOTER) for t in seen)
        return [] if not panels and any("Refresh every" in t for t in seen) else ["not Settings alone; open: " + panel(ax)]
    shown = next((t for t in seen if all(b in t for b in FOOTER)), None)
    if shown is None:
        return ["no panel with the footer %s; open: %s" % (", ".join(FOOTER), panel(ax))]
    edges = set(widgets) | set(FOOTER)
    widgets = [name for name in widgets if name in shown]
    if widgets != ["Checkup"] and len([w for w in widgets if w != "Checkup"]) != 1:  # a press shows what was pressed; Checkup has no item and stands below one
        return ["not one widget alone: " + (", ".join(widgets) or "none")]
    # a widget's rows are the texts between its name and the next name or the footer
    return ["no %s with a row" % name for name in widgets
            if name not in shown or shown.index(name) + 1 >= len(shown) or shown[shown.index(name) + 1] in edges]


def find(node, text):
    """The first element below `node` that reads `text`, as its frame."""
    if text in (node.get("title"), node.get("value"), node.get("description")) and "frame" in node:
        return node["frame"]
    return next((f for f in (find(c, text) for c in node.get("children", [])) if f), None)


def answer(lines):
    """From `menubar click`: where it clicked, then "<when>: none" or "<when>: <window> <opacity>, ..." before the
    press and after each change, and the release. A panel can close and open again between two looks, so
    "still open" does not say that it never closed."""
    states = [line.split(": ", 1)[1] for line in lines[1:] if not line.endswith("released")]
    if not states:
        return "not seen"
    if states[0] == "none":
        return "nothing was open before it"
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
    """The rectangle's pixels that are marks now and look different in every picture without the app: their share,
    and their first and last column."""
    width, height, luma = now
    x0, y0, x1, y1 = rect
    if x0 < 0 or y0 < 0 or x1 > width or y1 > height or x1 - x0 < 6 or y1 - y0 < 6:
        return None
    points = [(x, y) for y in range(y0, y1) for x in range(x0, x1)]
    values = [luma(x, y) for x, y in points]
    background = sorted(values)[len(values) // 2]
    marks = [p for p, v in zip(points, values)
             if abs(v - background) > STEP and all(abs(v - other[2](*p)) > STEP for other in without)]
    columns = [x for x, _ in marks]
    return len(marks) / len(points), min(columns, default=None), max(columns, default=None)


def drawn(found, ax, bar_w, bar_h, now_path, without_paths):
    now, without = bitmap(now_path), [bitmap(p) for p in without_paths]
    if any(other[:2] != now[:2] for other in without):
        sys.exit("look: the pictures differ in size")
    scale = now[0] / bar_w
    lines, count = ["| Item | Place (points) | Found by | The app's marks in the picture | Drawn |", "|---|---|---|---|---|"], 0
    for label, x, y, w, h, source in found:
        rect = [round(v * scale) for v in (x, max(y, 0), x + w, min(y + h, bar_h))]
        ink = new_ink(now, without, rect)
        ok = ink is not None and ink[0] >= MIN_INK
        count += ok
        marks = "outside the menu bar" if ink is None else "%.1f%%" % (100 * ink[0])
        if ink and ink[0]:
            marks += ", x %g to %g" % (ink[1] / scale, ink[2] / scale)
        lines.append("| %s | x %.0f, y %.0f, %.0f x %.0f | %s | %s | %s |" % (
            label, x, y, w, h, source, marks, "yes" if ok else "no"))
    verdict = "no item found" if not found else "%d of %d items drawn" % (count, len(found))
    if ax.get("error") or "items" not in ax:
        own = "NOT A PASS: the app's own list was not read"
    else:  # an item under another one's window is in no row above: only the app's own count shows it
        all_drawn = 0 < count == len(found) == len(ax["items"])
        own = "%sthe app itself lists %d" % ("" if all_drawn else "NOT A PASS: ", len(ax["items"]))
    return "\n".join(lines) + "\n\nDrawn: %s; %s" % (verdict, own)


def read_items(path):
    rows = [line.rstrip("\n").split("\t") for line in open(path) if line.strip()]
    return [(r[0], *map(float, r[1:5]), r[5]) for r in rows]


def main(argv):
    if len(argv) == 2 and argv[0] == "panel":
        print(panel(json.load(open(argv[1]))))
    elif len(argv) >= 3 and argv[:2] in (["check", "open"], ["check", "closed"], ["check", "settings"]):
        found = misses(json.load(open(argv[2])), argv[1], argv[3:])
        if found:
            sys.exit("MISS: " + "; ".join(found))
        print("ok")
    elif len(argv) == 3 and argv[0] == "find":
        ax = json.load(open(argv[1]))
        nodes = [p.get("content", {}) for p in ax.get("panels", [])] + ax.get("items", [])
        f = next((f for f in (find(n, argv[2]) for n in nodes) if f), None)
        if not f:
            sys.exit("MISS: nothing reads %s" % argv[2])
        print("%d %d" % (f["x"] + f["w"] / 2, f["y"] + f["h"] / 2))
    elif len(argv) == 4 and argv[0] == "window":
        if not any(w["onScreen"] and w["owner"] == argv[2] and w["name"] == argv[3] for w in json.load(open(argv[1]))):
            sys.exit("MISS: no window %s of %s" % (argv[3], argv[2]))
    elif len(argv) == 2 and argv[0] == "answer":
        print(answer(open(argv[1]).read().splitlines()))
    elif len(argv) == 4 and argv[0] == "items":
        for label, f, source in items(json.load(open(argv[1])), json.load(open(argv[2])), int(argv[3])):
            print("\t".join([label] + ["%g" % f[k] for k in "xywh"] + [source]))
    elif len(argv) >= 7 and argv[0] == "drawn":
        print(drawn(read_items(argv[1]), json.load(open(argv[2])), float(argv[3]), float(argv[4]), argv[5], argv[6:]))
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main(sys.argv[1:])
