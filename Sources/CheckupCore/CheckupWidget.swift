// SPDX-License-Identifier: MIT
import Foundation
import MTatsPluginKit

/// A panel section alone. Nothing is read for a closed panel; an open one is scanned on a queue of its own, and
/// the answer is handed over at a later call (ADR-0008, ADR-0011).
public final class CheckupWidget: MTatsWidget {
    public let id = "checkup"
    public let displayName = "Checkup"
    public let icon: String? = "stethoscope"

    /// One scan: its rows, how long it worked, and when it ended.
    typealias Result = (rows: [Row], took: TimeInterval, ended: Date)

    private let scan: (_ opening: Bool) -> Result
    private let start: (@escaping () -> Void) -> Void
    private var pending: Reading?
    private var due = Date.distantPast
    private var turn = 0
    private var busy = false
    private var forget: (() -> Void)?

    public convenience init() {
        let queue = DispatchQueue(label: "com.mtats.checkup", qos: .utility)
        let source = SystemCheckup()
        var names: [String: String] = [:]
        var last: Scan?
        defer { if UserDefaults.standard.integer(forKey: "spike") == 2 { forget = { queue.async { (names, last) = ([:], nil) } } } }
        self.init(scan: { opening in
            func now() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }
            var earlier = opening ? nil : last, waited = 0.0
            let began = now()
            // CPU figures take two scans; the first of an opening has none to compare with.
            if earlier == nil {
                earlier = Checkup.scan(source, names: &names)
                let from = now()
                Thread.sleep(forTimeInterval: 0.5) // on the queue of its own
                waited = now() - from
            }
            let scan = Checkup.scan(source, names: &names)
            last = scan
            let rows = Checkup.rows(from: earlier, to: scan, home: NSHomeDirectory())
            return (rows, now() - began - waited, Date())
        }, start: { job in queue.async(execute: job) })
    }

    init(scan: @escaping (Bool) -> (rows: [Row], took: TimeInterval, ended: Date), start: @escaping (@escaping () -> Void) -> Void) {
        (self.scan, self.start) = (scan, start)
    }

    public func sample(_ context: SampleContext) -> Reading? {
        if context.reason == .panelOpened {
            // A new turn: whatever an earlier opening still brings is thrown away.
            (turn, pending) = (turn + 1, nil)
            begin(opening: true)
            return Reading(lines: [], rows: [Row("", "Checking…")])
        }
        guard context.panelOpen else { forget?(); return nil }
        let reading = pending
        pending = nil
        if !busy, context.now >= due { begin(opening: false) }
        return reading
    }

    private func begin(opening: Bool) {
        busy = true
        let (mine, scan) = (turn, scan)
        start { [weak self] in
            let result = scan(opening)
            Self.onMain {
                guard let self, self.turn == mine else { return }
                self.pending = Reading(lines: [], rows: result.rows)
                // 200 times the work, where that is longer: never above 5 ms of CPU a second.
                (self.busy, self.due) = (false, result.ended + max(5, 200 * result.took))
            }
        }
    }

    private static func onMain(_ work: @escaping () -> Void) {
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
    }
}
