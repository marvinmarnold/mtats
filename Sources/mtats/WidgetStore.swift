// SPDX-License-Identifier: MIT
import AppKit
import MTatsPluginKit
import Observation

/// What the menu bar draws of a reading.
struct LabelContent: Equatable {
    var lines: [Line] = []; var severity = Severity.normal
    /// For VoiceOver alone: a bar with an on-track figure, in words.
    var spoken = ""
    var runsOut = false // the week's percent
    var look = BarLook.text
    /// What a bar or a graph draws, oldest first, in steps coarse enough that a resting load is not drawn again.
    var loads: [Double] = []
}

/// One widget and what it last handed over. Views read it; only the store writes it. Label and rows are compared
/// here before they are assigned, so that an equal value notifies nobody on every toolchain.
@Observable final class WidgetState {
    let widget: MTatsWidget
    fileprivate(set) var label = LabelContent()
    fileprivate(set) var rows: [Row] = []
    /// The history as an open panel shows it; empty while it is closed.
    fileprivate(set) var graph: [Sample] = []
    @ObservationIgnored fileprivate(set) var history = History()
    @ObservationIgnored fileprivate(set) var held: (reading: Reading, arrived: Date)?
    @ObservationIgnored fileprivate var isOn = false
    /// The intervals of the ticks since the last call.
    @ObservationIgnored fileprivate var waited: TimeInterval = 0
    fileprivate init(_ widget: MTatsWidget) { self.widget = widget }
}

/// Every widget, and the app's one sampling clock. All of it runs on the main thread: the clock is on the main run loop and the notices are delivered on the main queue.
final class WidgetStore {
    private(set) var states: [WidgetState] = []
    /// Hears of every reading an open panel takes, with the point it added to the history: a helper is fed them.
    var onShown: (PanelState) -> Void = { _ in }
    private(set) var tickCount = 0
    private(set) var timer: Timer?
    private var displayAsleep = false
    /// The widgets an open panel shows; none while it is closed.
    private var inPanel: Set<String> = []
    private let settings: SettingsStore
    private let printsTicks: Bool
    private let lowPower: () -> Bool
    private let now: () -> Date

    init(settings: SettingsStore, printsTicks: Bool = false,
         lowPower: @escaping () -> Bool = { ProcessInfo.processInfo.isLowPowerModeEnabled },
         now: @escaping () -> Date = Date.init) {
        (self.settings, self.printsTicks, self.lowPower, self.now) = (settings, printsTicks, lowPower, now)
        let workspace = NSWorkspace.shared.notificationCenter
        // nil leaves the display's state as it is. The system posts the power state on a global queue.
        for (center, name, asleep) in [(workspace, NSWorkspace.screensDidSleepNotification, true),
                                       (workspace, NSWorkspace.screensDidWakeNotification, false),
                                       (.default, .NSProcessInfoPowerStateDidChange, Bool?.none)] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                if let asleep { self?.displayAsleep = asleep }
                self?.setClock()
            }
        }
        // A finished reading that a widget posts on the main thread, outside a call of `sample` (ADR-0013).
        NotificationCenter.default.addObserver(forName: Notification.Name("com.mtats.landed"), object: nil, queue: .main) { [weak self] note in
            guard let self, let reading = note.userInfo?["reading"] as? Reading,
                  let state = states.first(where: { $0.widget === note.object as AnyObject? }), state.isOn else { return }
            take(reading, of: state, at: now(), isTick: false)
        }
    }

    func add(_ widget: MTatsWidget) -> WidgetState {
        let state = WidgetState(widget)
        states.append(state)
        settingsChanged()
        return state
    }

    /// A widget that is switched on is called at once; that call is not a tick.
    func settingsChanged() {
        var switchedOn = false
        for state in states {
            let wasOn = state.isOn
            state.isOn = settings.isEnabled(widgetID: state.widget.id)
            if state.isOn, !wasOn, state.widget.cadence != .pushed { call(state, .tick); switchedOn = true }
            relabel(state) // the look may have changed
        }
        setClock()
        if switchedOn { soon(0.5) }
    }

    /// An opened panel shows the rows held, then what one call to each widget brings; a closed one is written no more.
    func panel(isOpen: Bool, only: Set<String>? = nil) {
        inPanel = isOpen ? only ?? Set(states.map(\.widget.id)) : []
        for state in states { state.graph = state.isOn && inPanel.contains(state.widget.id) ? state.history.samples : [] }
        for state in states where state.isOn && inPanel.contains(state.widget.id) {
            if let rows = state.held?.reading.rows, rows != state.rows { state.rows = rows }
            call(state, .panelOpened)
        }
        if isOpen { soon(0.7) }
    }

    func tick() {
        guard let interval = timer?.timeInterval else { return }
        for state in states where state.isOn && state.widget.cadence != .pushed {
            state.waited += interval
            if state.widget.cadence == .fast || state.waited >= 60 { call(state, .tick) }
        }
        tickCount += 1
        if printsTicks { print("MTATS_TICKS: \(tickCount)") }
    }

    private func call(_ state: WidgetState, _ reason: SampleContext.Reason) {
        state.waited = 0
        let isShown = inPanel.contains(state.widget.id)
        let context = SampleContext(reason: reason, now: now(), lowPower: lowPower(),
                                    lookupAllowed: settings.publicIPLookupEnabled, panelOpen: isShown)
        guard let reading = state.widget.sample(context) else { return }
        take(reading, of: state, at: context.now, isTick: reason == .tick)
    }

    /// A reading from a call or from a landing. Only a tick adds to the history.
    private func take(_ reading: Reading, of state: WidgetState, at date: Date, isTick: Bool) {
        let isShown = inPanel.contains(state.widget.id)
        state.held = (reading, date)
        if isTick, let load = reading.load {
            state.history.append(load, at: date)
            if isShown { state.graph = state.history.samples }
        }
        relabel(state)
        if isShown, reading.rows != state.rows { state.rows = reading.rows }
        if isShown { onShown(PanelState(id: state.widget.id, reading: reading, points: isTick ? reading.load.map { [Sample(time: date, value: $0)] } ?? [] : [])) }
    }

    /// For a helper's `show`.
    func held(_ state: WidgetState) -> PanelState { PanelState(id: state.widget.id, reading: state.held?.reading, points: state.history.samples) }

    /// In the helper: what the app measured is drawn and nothing is sampled.
    func feed(_ sent: PanelState, fresh: Bool) {
        guard let state = states.first(where: { $0.widget.id == sent.id }) else { return }
        if fresh { state.history = History() }
        sent.points.forEach { state.history.append($0.value, at: $0.time) }
        if let reading = sent.reading { (state.held, state.rows) = ((reading, now()), reading.rows) }
        state.graph = state.history.samples
        relabel(state)
    }

    /// A widget without a load stays text, whatever is chosen.
    private func relabel(_ state: WidgetState) {
        guard let reading = state.held?.reading else { return }
        var label = LabelContent(lines: reading.lines, severity: reading.severity)
        if let row = reading.rows.first(where: { $0.fraction != nil && PanelLayout.mark($0.value) != nil }) {
            label.spoken = row.label + " " + row.value.replacingOccurrences(of: ", runs short", with: ", may run out before it resets")
            label.runsOut = row.value.contains(", runs short")
        }
        let look = settings.look(widgetID: state.widget.id)
        if look != .text, reading.load != nil {
            label.look = look
            label.loads = state.history.samples.suffix(look == .bar ? 1 : 24).map { ($0.value * 32).rounded() / 32 }
        }
        if label != state.label { state.label = label }
    }

    func hasLoad(_ id: String) -> Bool { states.contains { $0.widget.id == id && $0.held?.reading.load != nil } }

    private func soon(_ seconds: TimeInterval) { timer?.fireDate = Date(timeIntervalSinceNow: seconds) }

    /// The timer exists only with something to sample on a display that is awake, at 5 s in Low Power Mode.
    private func setClock() {
        let sampled = !displayAsleep && states.contains { $0.isOn && $0.widget.cadence != .pushed }
        let interval = sampled ? (lowPower() ? 5 : settings.refreshInterval) : nil
        guard interval != timer?.timeInterval else { return }
        timer?.invalidate()
        timer = nil
        guard let interval else { return }
        let clock = Timer(timeInterval: interval, repeats: true) { [weak self] _ in self?.tick() }
        clock.tolerance = interval / 10
        RunLoop.main.add(clock, forMode: .common)
        timer = clock
    }
}
