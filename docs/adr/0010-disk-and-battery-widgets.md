# Disk and Battery are built-in widgets, off until switched on

Disk and Battery were on the "Not building" list. They are in now because 0.4.0 aims at the basics of iStat Menus, and these two are the basic readings mtats lacked. Sensors and fan control stay out.

- Both are off by default, so no update changes anybody's menu bar. Settings switches them on.
- Disk shows the start-up volume's free space in the bar (the figure Finder shows, purgeable space included), not the rates: it keeps one width. Space is asked off the main thread once in 60 s and when a panel opens (ADR-0008); a network volume is never touched. Rates show only in the panel, so the counters are read on the shared tick only while it is open (row 4 of `docs/budgets.md`, row 5 for space).
- Battery listens for the system's power source events and reads only after one, or when a panel opens. It stays a fast widget so that a change shows at the next tick; a tick with no event does nothing (row 5). The plugin contract has no push call, and we did not add one.
- A Mac with no battery gets no Battery widget: no item, no section, no switch.
- The cycle count is the one figure read from an undocumented registry key. Without it there is no row.
