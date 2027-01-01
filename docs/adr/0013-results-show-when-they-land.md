# Results show when they land

An opened panel and a new launch waited for the clock: work that had finished stayed unseen until the next tick, and figures that need a first measurement (the busiest apps, the network rate) came a whole interval late.

This replaces ADR-0008 and keeps its rules. Local work may start from any call, a tick included, under its row in `docs/budgets.md`, and never without a call, so a widget that is off and a display that is asleep cost nothing. `mayFetch` still governs the network, which narrows the first paragraph of ADR-0006 as before. A widget still schedules nothing.

Two rules are added to the host.

1. **Landing.** A widget whose own work has finished may post its finished `Reading`, and the host shows it at once, with the panel closed too. It posts the notification `com.mtats.landed` on the main thread, with itself as `object` and the reading as `userInfo["reading"]`. The object must be the very instance the host holds. A landing adds nothing to the history, which only a tick does, and one from a widget that is off is dropped. Only the agents widget posts now.
2. **Early tick.** Opening the panel sets the time of the next tick to 0.7 s from then, and switching a widget on (launch too, but not a pushed widget) to 0.5 s. The host sets the time, it does not add a tick: the later ones follow from the new one. With no timer there is nothing to set.

No public type or symbol of the kit changes, so the plugin API version stays at 3 (ADR-0004). A landing is honoured only from the release that carries this. A third-party plugin that only posts shows nothing in an older host, so it must also keep returning its reading from `sample`, or wait for API version 4.

A plugin runs in the app's process and can post for another widget. That gives it no power it lacks (ADR-0009).

Rejected:

- Calling `sample` again at a landing. The watcher of the busiest apps starts a new measurement on every call, so it would loop, and CPU would get a figure over a very short interval.
- A landing hook in the protocol or in `SampleContext`, a new cadence, or an async `sample`: each changes the seam for one widget, and every plugin would have to be rebuilt.
