# Checking mtats on a real Mac

Some things can only be seen on a real Mac by the person who uses it: whether the items appear, whether clicks and
keys open the panel, and what mtats costs while nothing else happens. One script asks and measures.

**Before you start:** mtats is in Applications, started from Finder, with the beta box ticked in its settings. For
session B, also clear the top right corner of the screen: the script takes pictures of mtats there.

**Paste one line into Terminal.** Session A is for the first build made with the macOS 27 SDK, session B for the 1.0
candidate; for B, change the last letter to `b`.

```
curl -fsSLo /tmp/mtats-session.sh https://raw.githubusercontent.com/marvinmarnold/mtats/main/Scripts/session.sh && bash /tmp/mtats-session.sh a
```

**What you are asked.** Every question takes one key: `y` yes, `n` no, `s` skip. A skip is always fine.

- Is mtats switched on under System Settings, Menu Bar?
- Are the items there, and does a click open the panel, a second click close it, a click elsewhere close it?
- The same with the keyboard, and in the compact layout.
- Once, you switch mtats off in System Settings and on again.
- A only, optional: is one more tool signed in on this Mac? With `y`, that tool looks up its own limits.
- B only: your coding agent's limits in the panel, a file from a virtual machine, the pictures, and a comparison if
  another monitor is already installed.

macOS may ask to let Terminal use the Desktop folder and record the screen. Without the second, one measurement and
the pictures are left out.

**How long.** A: about 10 minutes of questions, then 5 minutes hands off. B: 20 minutes, of which the last 8 are hands
off. The hands-off part is last: walk away, it finishes by itself.

**What it does to your Mac.** It installs nothing, stores no setting, sends nothing and never asks for a password. It
quits and starts mtats a few times and leaves it as it was, also after Control-C.

**Where the answers go.** `mtats-session-a-<date>.txt` (or `-b-`) on your Desktop, with the pictures of session B next
to it. The file holds the Mac's model and macOS version, but no name, serial number or network address. If this Mac
shares a folder with a virtual machine, a copy goes there and is picked up from there: you send nothing. If the script
cannot find that folder, its last line asks you to drag the files into it.
