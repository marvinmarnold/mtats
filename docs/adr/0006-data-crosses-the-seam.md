# Data crosses the seam; the host owns the clock and the drawing

A widget hands the Host plain values (`Reading`: the menu bar lines, a severity, the dropdown's rows and the raw load) and the Host draws the label and the dropdown. The Host has one store with one sampling clock, which calls `sample` on each widget; a widget schedules nothing and returns no view. With two views and a timer for each widget, the timer, the label, the dropdown and the number formats existed once per widget, and nothing could stop or slow the sampling in one place.

- `sample` is called on the main thread. A `SampleContext` carries the reason for the call, the time, Low Power Mode and the lookup switch; `mayFetch` is true only for an opened panel, with the switch on, outside Low Power Mode. A tick can never start a request.
- The clock stops while the display sleeps and runs every 5 s in Low Power Mode.
- A change to a public type of the kit is a new plugin API version (ADR-0004). `Reading` is also the file format of widgets written as files.

A widget can no longer draw something of its own; what it needs drawn is added to the kit and the Host, for every widget. We rejected keeping views beside the data as an option: the Host could then neither compare what changed nor give every dropdown the same parts.

Until the other built-in widgets are converted, `LegacyWidget` in the kit keeps the old lifecycle and views for them. It is temporary.
