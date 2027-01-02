// SPDX-License-Identifier: MIT
import MTatsPluginKit
import XCTest
@testable import NetworkCore

final class NetworkGoldenTests: XCTestCase {
    func test_everyCaseShowsWhatItsFileSays() throws {
        try checkGolden("network", atLeast: 9, inputKeys: [
            "sample", "sample.names", "sample.interfaces", "sample.interfaces.name", "sample.interfaces.before",
            "sample.interfaces.after", "sample.interfaces.before.rx_bytes", "sample.interfaces.before.tx_bytes",
            "sample.interfaces.after.rx_bytes", "sample.interfaces.after.tx_bytes", "sample.seconds",
            "sample.local_address", "sample.lookup", "sample.public_address",
        ], show: show)
    }

    /// What the widget hands over for one case.
    private func show(_ file: [String: Any]) throws -> Reading {
        let input: [String: Any] = try entry(file, "input")
        let sample: [String: Any]? = try optional(input, "sample")
        guard let sample else {
            return NetworkWidget.reading(previous: nil, current: [:], seconds: 0, localAddress: nil, publicIP: nil, lookup: false, names: [:])
        }
        let interfaces: [[String: Any]] = try entry(sample, "interfaces")
        return NetworkWidget.reading(previous: try counters(interfaces, "before"), current: try counters(interfaces, "after"),
                                     seconds: try entry(sample, "seconds"), localAddress: try optional(sample, "local_address"),
                                     publicIP: try optional(sample, "public_address"), lookup: try entry(sample, "lookup"),
                                     names: try entry(sample, "names"))
    }

    private func counters(_ interfaces: [[String: Any]], _ key: String) throws -> Counters {
        try interfaces.reduce(into: [:]) { found, interface in
            let bytes: [String: Any]? = try optional(interface, key)
            guard let bytes else { return }
            found[try entry(interface, "name")] = (try entry(bytes, "rx_bytes"), try entry(bytes, "tx_bytes"))
        }
    }
}
