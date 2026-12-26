# mtats

A native macOS menu bar system monitor, built around a real dynamic plugin system so that every widget — built-in or third-party — loads the same way.

## Language

**Host**:
The `mtats.app` process. Owns the status bar items, discovers and loads Plugins, schedules polling, and renders each Widget a Plugin exposes.
_Avoid_: App, main app, core

**Plugin**:
A loadable unit of code (an on-disk `.bundle`) that the Host loads at runtime via its principal class. A Plugin's only job is to expose one or more Widgets.
_Avoid_: Module, extension, widget (a Plugin is the code unit; a Widget is what it exposes — see below)

**Built-in plugin**:
A Plugin shipped inside the Host's own app bundle and signed with the same Team ID as the Host. The 4 v1 capabilities (CPU, Memory, GPU, Network) are Built-in plugins, loaded through the exact same mechanism as Third-party plugins.
_Avoid_: Core widget, native widget

**Third-party plugin**:
A Plugin installed by the user into the Host's user-writable plugins directory, potentially signed by a different Team ID (or unsigned). Loading one requires the Host to disable library validation, which is a real trust boundary, not just a code path.
_Avoid_: External plugin, add-on

**Widget**:
A single monitoring capability a Plugin exposes to the Host. It hands over a Reading when the Host calls it (`sample`), and the Host draws its menu bar label and dropdown; it schedules nothing (ADR-0006). Widgets not yet converted still run their own timers and draw their own views (`LegacyWidget`). One Plugin may expose more than one Widget architecturally, though every v1 Plugin exposes exactly one. The Swift protocol is named `MTatsWidget`, not `Widget` — `import SwiftUI` already declares a public `Widget` protocol (WidgetKit), which collides the instant a concrete widget needs both SwiftUI and this protocol (ADR-0005 addendum). The domain term stays "Widget"; only the Swift identifier differs.
_Avoid_: Plugin (see above), sensor, monitor

**Reading**:
The one plain value a Widget hands the Host: the menu bar lines, a severity, the dropdown's rows and the raw load. It crosses the Plugin↔Host seam.
_Avoid_: Snapshot (that stays inside a Widget)

**Cadence**:
How often the Host's clock calls a Widget: fast (every tick), slow (once in 60 s of ticks) or pushed (never).

**Store**:
The Host's one holder of every Widget and of the one sampling clock. It publishes what changed of each Reading.
_Avoid_: Scheduler, poller

**Snapshot**:
An immutable measurement inside a Widget (e.g. a CPUSnapshot carrying per-core and total usage). Internal to each concrete Widget's own implementation — the Host never sees a Snapshot type, only the Reading (or, for a Widget not yet converted, its views). See ADR-0005 and ADR-0006.
_Avoid_: metric (fine as a general term for "the thing being measured")

**MetricsSource**:
The internal-only counterpart to a Widget not yet converted that does the actual sensor reading and produces a stream of Snapshots on a cadence. Never crosses the Plugin↔Host seam; exists so a Widget's presentation logic can be tested with canned Snapshots instead of real hardware. See ADR-0005.
_Avoid_: Poller, provider, sensor (sensor is fine informally, but the type name is MetricsSource)
