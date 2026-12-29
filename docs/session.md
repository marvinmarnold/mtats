# Checking mtats on a real Mac

Some things can only be seen on a real Mac by the person who uses it: whether the items appear, whether clicks and
keys open the panel, and what mtats costs while nothing else happens. One script asks and measures. **Run it when you
are asked to**, not before: each session is for one build.

**Before you start:** mtats is in Applications, started from Finder, with beta updates on. For session B, also clear
the top right corner of the screen: the script takes pictures of mtats there.

**Paste one line into Terminal.** For session B, change the last letter to `b`.

```
curl -fsSLo /tmp/mtats-session.sh https://raw.githubusercontent.com/marvinmarnold/mtats/main/Scripts/session.sh && bash /tmp/mtats-session.sh a
```

**What you are asked.** Every question takes one key: `y` yes, `n` no, `s` skip. A skip is always fine.

- First, whether it may record the screen: see below.
- Whether the items are there, and whether clicks and keys open and close the panel, in both layouts, also with a long click.
- A only: the Menu Bar pane, a notch, a mirrored display and the upgrade from 0.2.0.
- Once, you switch mtats off in System Settings, Menu Bar, and on again.
- A only, optional: is one more tool signed in on this Mac? With `y`, that tool looks up its own limits.
- B only: your coding agent's limits in the panel, a file from a virtual machine, the pictures, and a comparison if
  another monitor is already installed.

**The look before a stable release.** The same line with `look` instead of `a`. First update mtats to the newest release
candidate (the "Update available" row in its panel or in Settings). The script then asks GitHub for the newest release,
and four questions: are the items in the menu bar (or does opening mtats again show Settings with the help row), does a
click open the panel, does a second click close it, does a click elsewhere close it. A no is asked once more. It quits and
restarts nothing.

**How long.** A: about 10 minutes of questions, then 5 minutes hands off. B: 20 minutes, of which the last 8 are hands
off. Walk away for that part; at the end one last question may wait for you.

**What it does to your Mac.** It installs nothing, stores no setting, sends nothing and never asks for a password. It
says each of these before it does it: it quits and starts mtats a few times and leaves it as it was, also after
Control-C; it opens System Settings, and closes it unless it was open before; and, only with your `y`, it records the
whole screen twice, for 3 seconds at the start and about a minute near the end. Those films stay in a temporary folder on
your Mac and are deleted at once. macOS may also ask to let Terminal use the Desktop folder and record the screen.

**Where the answers go.** `mtats-session-a-<date>.txt` (or `-b-`) on your Desktop, with the pictures of session B next
to it. The file holds the Mac's model, the macOS version, your answers, the measurements and short excerpts of the
system log about mtats, but no name, serial number or network address. It stays there until you say otherwise: if a
folder shared with a virtual machine is found, the last question names it and asks whether to copy the answers there.
With `n` or `s`, or after Control-C, nothing is copied.
