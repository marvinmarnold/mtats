# Results show when they land

An opened panel and a new launch waited for the clock: work that had finished stayed unseen until the next tick, and figures that need a first measurement (the busiest apps, the network rate) came a whole interval late.

This replaces ADR-0008 and keeps its rules. Local work may start from any call, a tick included, under its row in `docs/budgets.md`, and never without a call, so a widget that is off and a display that is asleep cost nothing. `mayFetch` still governs the network, which narrows the first paragraph of ADR-0006 as before. A widget still schedules nothing.

Three rules are added: two to the host, one to the opener of agent links.

1. **Landing.** A widget whose own work has finished may post its finished `Reading`, and the host shows it at once, with the panel closed too. It posts the notification `com.mtats.landed` on the main thread, with itself as `object` and the reading as `userInfo["reading"]`. The object must be the very instance the host holds. A landing adds nothing to the history, which only a tick does, and one from a widget that is off is dropped. Only the agents widget posts now.
2. **Early tick.** Opening the panel sets the time of the next tick to 0.7 s from then, and switching a widget on (launch too, but not a pushed widget) to 0.5 s. The host sets the time, it does not add a tick: the later ones follow from the new one. With no timer there is nothing to set.
3. **AppleScript in a child.** The opener of `mtats://agent` links does its work on its own queue, off the main thread, and runs each script with `/usr/bin/osascript`, one at a time. `NSAppleScript` is listed by Apple as for the main thread only, so a background queue for it is ruled out. The main thread does only what must be there (the question to the person, opening an app) and never waits for that queue. The child is ended after 60 s, as the first permission question of macOS waits for the person; each Apple event keeps its limit of 10 s. Should a signed build lose the Automation permission this way, this rule is reverted alone.

No public type or symbol of the kit changes, so the plugin API version stays at 3 (ADR-0004). A landing is honoured only from the release that carries this. A third-party plugin that only posts shows nothing in an older host, so it must also keep returning its reading from `sample`, or wait for API version 4.

A plugin runs in the app's process and can post for another widget. That gives it no power it lacks (ADR-0009).

Rejected:

- Calling `sample` again at a landing. The watcher of the busiest apps starts a new measurement on every call, so it would loop, and CPU would get a figure over a very short interval.
- A landing hook in the protocol or in `SampleContext`, a new cadence, or an async `sample`: each changes the seam for one widget, and every plugin would have to be rebuilt.
