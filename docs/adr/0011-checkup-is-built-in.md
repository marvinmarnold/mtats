# Checkup is a built-in panel section

It answers what no monitor shows together: what keeps the Mac awake, which program listens on which port, what has run for days, what wrote most to the disk and what macOS is busy with.

- Built in and on by default, in a bundle of its own with a line count of its own (`Scripts/line-ceiling-checkup.txt`).
- A section of the panel with no menu bar item, below CPU, or below the first widget when CPU is off; it gets one, its symbol, only when it is the only widget that is on.
- Nothing is read while the panel is closed. An open panel is scanned on a queue of its own, without root, a child process, a link or a button, and with no call meant to raise a permission prompt (not yet checked on macOS 15 and 27) (row 20 of `docs/budgets.md`).
- Only the own user's programs are listed, except who keeps the Mac awake and the system work. Other users' processes are looked at only where they hold a power assertion.
- Never read: command lines, environments, the name of a power assertion, what a socket carries. Nothing is stored or sent.
- The microphone and the connection are left out until each can be read without a prompt or an outbound request. Heat is left out because the CPU section already shows `Thermal state`.
