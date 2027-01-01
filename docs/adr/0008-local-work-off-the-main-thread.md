# A widget may start local work off the main thread from any call

Superseded by ADR-0013.

The agents widget reads session state from a command (`claude agents --json`) and from the process table. The command takes about 0.1 s, far too long for the main thread, and the menu bar must show that a session needs the person while no panel is open, so it cannot wait for one to be opened.

The protocol already carries this without a change: `sample` starts the work on a queue of its own, the result comes back to the main queue, and a later call returns it. A widget still schedules nothing: nothing runs without a call, so a widget that is off and a display that is asleep cost nothing. No public type of the kit changes, so the plugin API version stays at 2 (ADR-0004).

This narrows one sentence of ADR-0006. `mayFetch` governs requests over the network, which a tick still never starts. Work that stays on this Mac may start from a tick, under its row in `docs/budgets.md`. We rejected a new cadence or an async `sample`: both change the protocol for one widget, and every plugin would have to be rebuilt.
