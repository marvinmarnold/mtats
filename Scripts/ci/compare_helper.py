#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Records and compares what two builds of mtats-agent showed and wrote (compare-helper.sh). No third-party modules.

  compare_helper.py record <step> <out dir> <home> <bin> <exit> <stdout> <stderr>
  compare_helper.py compare <base dir> <head dir> [<base's expected file> <head's expected file>]

The comparison itself is compare_look.py's: a step is <dir>/steps/<id>.note or .fail.
"""
import json, os, re, sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.dont_write_bytecode = True
import compare_look

# What may differ between two runs of the same build, and why. Both sides run at the same paths, so none is masked.
MASKS = [
    # The helper stamps what it keeps with the clock, and the fixtures' reset times are counted from the start.
    (r"\b(?:1[7-9]|20)\d{8}(?:\.\d+)?\b", "<time>"),
    # The name of a settings backup is the second it was made.
    (r"\.backup-\d{8}-\d{6}", ".backup-<stamp>"),
    # `watch` starts its report with the time of day.
    (r"(?m)^\d{1,2}:\d\d:\d\d(?:\s?[AP]M)?(?=  \d+ sessions)", "<clock>"),
    # What the runner's other processes used while `watch` looked.
    (r"other processes \d+\.\d s CPU", "other processes <n> s CPU"),
    # The fake `claude` names its caller as the one live session, and process numbers are not repeatable.
    (r'"pid": ?\d+', '"pid": <pid>'),
    # Links are signed with a key made at random on first use.
    (r"\?k=[0-9A-Za-z_\-+/=]+", lambda m: "?k=<%d characters>" % (len(m[0]) - 3)),
]
STEPS = [
    "statusline-normal", "statusline-again", "statusline-wrapped", "statusline-empty", "statusline-broken",
    "statusline-missing", "statusline-bad-id", "bar-claude", "bar-narrow", "bar-wrapped", "bar-antigravity",
    "bar-settings", "bar-empty", "bar-broken", "refresh", "bar-after-refresh", "setup-dry", "setup-yes", "setup-again",
    "setup-undo", "setup-undo-again", "setup-wrap", "setup-wrap-again", "setup-wrap-undo", "setup-changed", "setup-changed-undo",
    "setup-broken", "setup-bad-flag", "help", "no-command", "unknown-command", "watch", "receipt-empty", "receipt",
    "term-start", "term-attach", "term-draw", "term-list", "term-go-next", "term-go-number", "term-new",
    "term-quit-refused", "term-quit-forced", "term-quit-gone", "term-unknown", "mod-old-tests",
]


def mask(text):
    for pattern, to in MASKS:
        text = re.sub(pattern, to, text)
    return text


def content(path, rel, binaries):
    """A file of the scratch HOME as lines. Swift writes a JSON object's keys in any order, so the helper's own state
    is read and written again with them sorted; a settings file is what a person reads, so it stays as written."""
    with open(path, "rb") as file:
        data = file.read()
    if "/mtats/bin/" in "/" + rel:
        built = os.path.join(binaries, os.path.basename(path))
        same = os.path.exists(built) and open(built, "rb").read() == data
        return ["<the built file>" if same else "<not the built file>"]
    if rel.endswith("link.key"):
        return ["<a key of %d bytes>" % len(data)]
    text = data.decode("utf-8", "replace")
    if "Library/Application Support/mtats/" in rel:
        try:
            text = "\n".join(json.dumps(json.loads(line), sort_keys=True) for line in text.splitlines())
        except ValueError:
            pass
    return mask(text).split("\n")


def files(home, binaries):
    out = []
    for folder, folders, names in os.walk(home):
        folders.sort()
        if folder == home:
            folders[:] = [f for f in folders if f != "tmp"]
        for name in sorted(names + [f for f in folders if os.path.islink(os.path.join(folder, f))]):
            path = os.path.join(folder, name)
            rel = os.path.relpath(path, home)
            if os.path.islink(path):
                out.append(("== %s -> %s" % (rel, os.readlink(path)), []))
                continue
            title = "== %s (%o)" % (mask(rel), os.stat(path).st_mode & 0o777)
            out.append((title, ["  " + line for line in content(path, rel, binaries)]))
    return [line for title, body in sorted(out) for line in [title] + body]


def record(step, out, home, binaries, code, stdout, stderr):
    lines = ["exit %s" % code]
    for name, path in (("stdout", stdout), ("stderr", stderr)):
        with open(path, "rb") as file:
            text = file.read().decode("utf-8", "replace")
        lines.append("-- %s%s" % (name, "" if not text or text.endswith("\n") else " (no newline at the end)"))
        lines += [line.replace("\x1b", "\\e").replace("\r", "\\r") for line in mask(text).split("\n")]
    lines.append("-- files")
    lines += files(home, binaries)
    with open(os.path.join(out, "steps", step + ".note"), "w") as note:
        note.write("\n".join(lines) + "\n")


def main(argv):
    if len(argv) == 8 and argv[0] == "record":
        record(*argv[1:])
    elif argv[:1] == ["compare"]:
        compare_look.REQUIRED, compare_look.SURVIVE = STEPS, []
        compare_look.main(argv)
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main(sys.argv[1:])
