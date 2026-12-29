// SPDX-License-Identifier: MIT
import Foundation
import MTatsPluginKit

public final class BatteryWidget: MTatsWidget {
    public let id = "battery"
    public let displayName = "Battery"
    public let icon: String? = "battery.100percent"
    private let read: () -> Battery?
    private let watch: (@escaping () -> Void) -> Any?
    private var watcher: Any?
    private var changed = true

    /// No widget, so no item, no section and no switch, on a Mac with no battery.
    public static func ifPresent() -> [MTatsWidget] { PowerSources.read() == nil ? [] : [BatteryWidget()] }

    convenience init() { self.init(read: PowerSources.read, watch: { PowerWatch(changed: $0) }) }
    init(read: @escaping () -> Battery?, watch: @escaping (@escaping () -> Void) -> Any?) { (self.read, self.watch) = (read, watch) }

    /// A tick reads nothing unless macOS has announced a change since the last reading.
    public func sample(_ context: SampleContext) -> Reading? {
        if watcher == nil { watcher = watch { [weak self] in self?.changed = true } }
        guard changed || context.reason == .panelOpened, let battery = read() else { return nil }
        changed = false
        return Self.reading(battery)
    }

    static func duration(_ minutes: Int) -> String {
        minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h \(minutes % 60) min"
    }

    static func reading(_ battery: Battery) -> Reading {
        let state = battery.isCharging ? "Charging" : battery.isCharged ? "Charged" : battery.onAdapter ? "Not charging" : "On battery"
        var rows = [Row("Charge", "\(battery.percent)%"), Row("State", state)]
        if battery.isCharging || !battery.onAdapter {
            rows.append(Row(battery.isCharging ? "Time to full" : "Time left", battery.minutes.map(duration) ?? "Calculating…"))
        }
        if let health = battery.health { rows.append(Row("Health", health)) }
        if let cycles = battery.cycles { rows.append(Row("Cycles", "\(cycles)")) }
        rows.append(Row("Power adapter", !battery.onAdapter ? "Not connected" : battery.adapterWatts.map { "\($0) W" } ?? "Connected"))
        let severity: Severity = battery.onAdapter ? .normal : battery.percent <= 10 ? .critical : battery.percent <= 20 ? .warning : .normal
        return Reading(lines: [Line("\(battery.percent)%")], severity: severity, rows: rows)
    }
}
