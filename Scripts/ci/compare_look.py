#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Compares what two builds of mtats showed in the same journey (compare-look.sh). No third-party modules.

  compare_look.py compare <base dir> <head dir> [<base's expected file> <head's expected file>]
  compare_look.py items <windows.json>                  name, x, y, w, h of each menu bar item, left to right
  compare_look.py ready panel|settings <ax.json> <ax.json before it>   fails unless open, filled and unchanged
  compare_look.py checked <ax.json> <label>             the state of the first checkbox or segment named so, or "none"

A step is one file in <dir>/steps: <id>.json (what `menubar items` printed), <id>.note (plain facts) or <id>.fail
(no result). The id's prefix says what is read from the json: panel or settings. Accessibility gives a status item
no text on any macOS, so the items are known by their windows' names, which macOS 15 and 26 give and 27 does not.
"""
import difflib, json, os, re, sys

FOOTER = ["Settings…", "Quit"]
APP_HEADINGS = ("Busiest apps, in percent of one core", "Apps using the most memory")
APP_NOTE = "Your own apps only. System processes are not listed."
WAITING = ("Looking for busy apps…", "Waiting for data…")
# What may differ between two runs of the same build. Only these: labels, order, counts, buttons and enabled or
# disabled states are never masked. Settings holds no reading, so only its version line is masked.
MASKS = [
    ("severity", r", needs attention|(?<=expanded), (?:warning|critical)|(?<=collapsed), (?:warning|critical)", ""),
    ("rate and its unit", r"\d[\d.,]*\s*[KMGT]?B/s", "N U/s"),
    ("bytes and their unit", r"(?:\d[\d.,]*|Zero)\s*(?:bytes|[KMGT]B)\b", "N U"),
    ("duration and its unit", r"\d+ d \d+ h\b|\d+ h \d+ min\b|\b\d+ (?:min|s)\b|\b\d+ seconds?\b|\b\d+ minutes?\b", "N T"),
    ("digits", r"\d+(?:[.,:]\d+)*", "N"),
    ("padding", r"\s+", " "),
]
KEEP = re.compile(r"^Core \d+$")  # a bar's name, not a reading
WORDS = ("Thermal state", "Memory pressure")  # the value after these follows from a reading
VERSION = re.compile(r"^Version \S+ \(\d+\)$")
# Fixed steps that both sides must have, whatever the items are.
REQUIRED = ["items", "settings", "settings-agents", "settings-general", "settings-back", "disk-on", "battery-on", "graph-on", "compact-on", "panel-compact", "compact-off",
            "items-before-restart", "settings-before-restart", "quit-first", "items-after-restart",
            "settings-after-restart", "quit"]
SURVIVE = [("settings-before-restart", "settings-after-restart"), ("items-before-restart", "items-after-restart")]


def walk(node):
    yield node
    for child in node.get("children", []):
        yield from walk(child)


def texts(node):
    return [n[k] for n in walk(node) for k in ("title", "value", "description") if n.get(k)]


def window(ax, kind):
    """The content of the open panel, or of the Settings window."""
    for p in ax.get("panels", []):
        content = p.get("content", {})
        seen = texts(content)
        panel = all(t in seen for t in FOOTER)
        if (kind == "panel" and panel) or (kind == "settings" and not panel and "mtats Settings" in seen):
            return content
    return None


def items(windows):
    """(name, frame) of each item of the app on screen, left to right: status level windows named mtats.*."""
    found = [(w["name"], w["frame"]) for w in windows
             if w["layer"] == 25 and w["onScreen"] and w["frame"]["y"] < 5 and w["name"].startswith("mtats.")]
    return [(n.replace("mtats.widget.", "").replace("mtats.", ""), f) for n, f in sorted(found, key=lambda x: x[1]["x"])]


def mask(text, settings):
    if settings:
        return "Version N (N)" if VERSION.match(text) else text
    if KEEP.match(text):
        return text
    for _, pattern, to in MASKS:
        text = re.sub(pattern, to, text)
    return text.strip()


def lines(node, settings=False, depth=0):
    if node.get("role") in ("AXScrollBar", "AXValueIndicator"):
        return []
    fields = ["%s=%s" % (k[0], mask(node[k], settings)) for k in ("title", "value", "description") if node.get(k)]
    if "state" in node:
        fields.append("state=%d" % node["state"])
    if node.get("enabled") is False:
        fields.append("disabled")
    out = ["  " * depth + " ".join([node.get("role", "?")] + fields)]
    for child in node.get("children", []):
        out += lines(child, settings, depth + 1)
    return out


def readings(found):
    """App names and their rows become one line, and so does what Checkup found; a word that follows from a reading is masked."""
    out, apps, word, checkup = [], False, False, False
    for line in found:
        checkup = checkup and not line.endswith("d=" + FOOTER[0])
        if checkup:
            continue
        if apps:
            if APP_NOTE not in line:
                continue
            apps = False
        elif word and "v=" in line:
            line, word = re.sub(r"\bv=.*?(?= d=| state=\d| disabled$|$)", "v=<word>", line, count=1), False
        out.append(line)
        if any(h in line for h in APP_HEADINGS):
            out.append("<app rows>")
            apps = True
        if line.endswith(" d=Checkup"):  # always the last section (BarLayout.opened)
            out.append("<what it found>")
            checkup = True
        word = word or any(line.endswith("v=" + w) for w in WORDS)
    return out


def text_of(step, path):
    """What a step's file says, as lines; None when it holds no result."""
    if path.endswith(".note"):
        return open(path).read().splitlines()
    ax = json.load(open(path))
    kind = "settings" if step.startswith(("settings", "disk", "battery", "graph", "compact")) else "panel"
    content = window(ax, kind)
    if content is None:
        return None
    return lines(content, True) if kind == "settings" else readings(lines(content))


def read(directory):
    """id -> (lines or None, why there is no result)."""
    out, steps = {}, os.path.join(directory, "steps")
    for file in sorted(os.listdir(steps) if os.path.isdir(steps) else []):
        step, ext = os.path.splitext(file)
        path = os.path.join(steps, file)
        if ext == ".fail":
            out[step] = (None, open(path).read().strip())
        elif ext in (".json", ".note") and out.get(step, (0, ""))[0] is not None:
            found = text_of(step, path)
            out[step] = (found, "" if found else "what was expected is not there")
    return out


def announced(path):
    out = set()
    for line in open(path) if path and os.path.exists(path) else []:
        step = line.split("#", 1)[0].strip()
        if step:
            if not line.partition("#")[2].strip():
                sys.exit("compare_look: no reason after # for %s" % step)
            out.add(line.strip())
    return out


def compare(base, head, expected):
    """(report lines, errors)."""
    a, b = read(base), read(head)
    new = {line.split("#", 1)[0].strip() for line in expected}
    report, errors, equal = [], [], 0
    for side, steps in (("base", a), ("head", b)):
        errors += ["%s: NO RESULT on %s: %s" % (s, side, why) for s, (found, why) in steps.items() if found is None]
        errors += ["%s: NO RESULT on %s: the step did not run" % (s, side) for s in REQUIRED if s not in steps]
        for before, after in SURVIVE:
            one, two = steps.get(before, (None, ""))[0], steps.get(after, (None, ""))[0]
            if one and two and one != two:
                errors.append("%s: on %s the settings did not survive the restart" % (after, side))
                report += list(difflib.unified_diff(one, two, "%s %s" % (side, before), "%s %s" % (side, after), lineterm=""))
    differed = set()
    for step in sorted(set(a) | set(b)):
        one, two = a.get(step, (None, ""))[0], b.get(step, (None, ""))[0]
        if step in a and step in b and (one is None or two is None):
            continue  # already an error
        if one == two:
            equal += 1
            continue
        differed.add(step)
        if step in new:
            report.append("%s: differs, as announced" % step)
            continue
        errors.append("%s: differs" % step if step in a and step in b else "%s: only on %s" % (step, "base" if step in a else "head"))
        report += list(difflib.unified_diff(one or [], two or [], "base " + step, "head " + step, lineterm=""))
    errors += ["%s: announced as a change, and did not differ" % s for s in sorted(new - differed)]
    report.append("%d steps equal, %d differ, %d errors" % (equal, len(differed), len(errors)))
    return report, errors


def main(argv):
    if len(argv) in (3, 5) and argv[0] == "compare":
        expected = announced(argv[4]) - announced(argv[3]) if len(argv) == 5 else set()
        report, errors = compare(argv[1], argv[2], expected)
        print("\n".join(report + ["ERROR " + e for e in errors] + ["RESULT: " + ("red" if errors else "equal")]))
        sys.exit(1 if errors else 0)
    elif len(argv) == 2 and argv[0] == "items":
        for name, frame in items(json.load(open(argv[1]))):
            print("\t".join([name] + ["%g" % frame[k] for k in "xywh"]))
    elif len(argv) == 4 and argv[0] == "ready":
        now, before = (window(json.load(open(p)), argv[1]) for p in (argv[2], argv[3]))
        if now is None or before is None:
            sys.exit("no %s" % argv[1])
        if any(t in WAITING for t in texts(now)):
            sys.exit("still waiting for figures")
        same = lambda c: lines(c, True) if argv[1] == "settings" else readings(lines(c))
        if same(now) != same(before):
            sys.exit("still changing")
    elif len(argv) == 3 and argv[0] == "checked":
        content = window(json.load(open(argv[1])), "settings") or {}
        print(next((n.get("state", "none") for n in walk(content)
                    if n.get("role") in ("AXCheckBox", "AXRadioButton") and argv[2] in (n.get("title"), n.get("description"))), "none"))
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main(sys.argv[1:])
