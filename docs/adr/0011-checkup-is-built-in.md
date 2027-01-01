# Checkup is a built-in panel section

It answers what no monitor shows together: what keeps the Mac awake, which program listens on which port, what has run for days, what wrote most to the disk and what macOS is busy with.

- Built in and on by default, in a bundle of its own with a line count of its own (`Scripts/line-ceiling-checkup.txt`).
- A section of the panel with no menu bar item; it gets one, its symbol, only when it is the only widget that is on.
- Nothing is read while the panel is closed. An open panel is scanned on a queue of its own, without root, a child process, a permission prompt, a link or a button (row 20 of `docs/budgets.md`).
- Only the own user's programs are listed. Other users' processes are looked at where they hold a power assertion.
- Never read: command lines, environments, the name of a power assertion, what a socket carries. Nothing is stored or sent.
- The microphone, the connection and heat are left out until each can be read without a prompt or an outbound request.
