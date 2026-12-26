// SPDX-License-Identifier: MIT
import Foundation
import MTatsPluginKit

public final class NetworkWidget: MTatsWidget {
    public let id = "network"
    public let displayName = "Network"
    public let icon: String? = "network"
    private let read: () -> (localAddress: String?, counters: Counters)
    private let names: () -> [String: String]
    private let publicIP: PublicIP
    private var previous: (counters: Counters, at: Date)?
    /// Read at the first call and when a panel opens, never on a tick: they are shown only in a panel.
    private var shownNames: [String: String]?

    public convenience init() { self.init(read: Interfaces.read, names: Interfaces.systemNames) }
    init(read: @escaping () -> (localAddress: String?, counters: Counters), names: @escaping () -> [String: String],
         fetch: @escaping PublicIP.Fetch = { PublicIP.ask($0, answer: $1) }) {
        (self.read, self.names, publicIP) = (read, names, PublicIP(fetch: fetch))
    }

    /// An opened panel may ask for the public IP, and leaves the baseline alone.
    public func sample(_ context: SampleContext) -> Reading? {
        if context.reason == .panelOpened || shownNames == nil { shownNames = names() }
        publicIP.update(context)
        guard context.reason == .tick else { return nil }
        let current = read()
        defer { previous = (current.counters, context.now) }
        return Self.reading(previous: previous?.counters, current: current.counters,
                            seconds: previous.map { context.now.timeIntervalSince($0.at) } ?? 0,
                            localAddress: current.localAddress, publicIP: publicIP.address,
                            lookup: context.lookupAllowed, names: shownNames ?? [:])
    }

    /// Every interface counts toward the total; only one that System Settings names has a row.
    static func reading(previous: Counters?, current: Counters, seconds: TimeInterval, localAddress: String?,
                        publicIP: String?, lookup: Bool, names: [String: String]) -> Reading {
        func lines(_ down: Double, _ up: Double) -> [Line] {
            [Line(RateFormat.string(down), icon: "mtats.down"), Line(RateFormat.string(up), icon: "mtats.up")]
        }
        guard let previous else { return Reading(lines: lines(0, 0), rows: [Row("", "Waiting for data…")]) }
        let rates = Interfaces.rates(previous: previous, current: current, seconds: seconds)
        let down = rates.values.reduce(0) { $0 + $1.down }, up = rates.values.reduce(0) { $0 + $1.up }
        let interfaces = rates.keys.sorted().compactMap { name in
            names[name].map { Row($0, RateFormat.string(rates[name]!.down + rates[name]!.up)) }
        }
        return Reading(lines: lines(down, up),
                       rows: [Row("Download", RateFormat.string(down)), Row("Upload", RateFormat.string(up)),
                              Row("Local IP", localAddress ?? "unavailable"),
                              Row("Public IP", lookup ? publicIP ?? "unavailable" : "lookup off")] + interfaces)
    }
}
