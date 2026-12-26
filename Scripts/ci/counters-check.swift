// SPDX-License-Identifier: MIT
// Holds the app's own read of the interface counters (Sources/NetworkCore/Interfaces.swift, compiled with this file)
// against netstat, which the system entitles to the true counts. Loopback, which the app leaves out, is read by the
// same code with its flag cleared, so that a test can move more than 4 GiB over it. See counters-check.sh.
import Darwin
import Foundation

@main
struct CountersCheck {
    static func netstat() -> Counters {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/netstat")
        process.arguments = ["-ibn"]
        process.standardOutput = pipe
        try! process.run()
        let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return text.split(separator: "\n").reduce(into: [:]) { found, line in
            let columns = line.split(separator: " ")
            guard columns.count >= 10, columns[2].hasPrefix("<Link"), let received = UInt64(columns[columns.count - 5]),
                  let sent = UInt64(columns[columns.count - 2]) else { return }
            found[String(columns[0]).replacingOccurrences(of: "*", with: "")] = (received, sent)
        }
    }

    /// The names that the walk of getifaddrs, which the app used before, counted.
    static func linkNames() -> Set<String> {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return [] }
        defer { freeifaddrs(list) }
        return Set(sequence(first: first, next: { $0.pointee.ifa_next }).filter {
            $0.pointee.ifa_addr?.pointee.sa_family == UInt8(AF_LINK) && Int32($0.pointee.ifa_flags) & IFF_LOOPBACK == 0
                && $0.pointee.ifa_data != nil
        }.map { String(cString: $0.pointee.ifa_name) })
    }

    static func main() {
        var failures: [String] = []
        let walked = Set(Interfaces.read().counters.keys)
        if walked != linkNames() { failures.append("interfaces read \(walked.sorted()), by getifaddrs \(linkNames().sorted())") }
        let before = netstat()
        let mine = Interfaces.counters(in: Interfaces.records().map { record in
            var all = record
            all[20] &= ~UInt8(IFF_LOOPBACK) // the low byte of ifmd_flags
            return all
        })
        let after = netstat()
        let busiest = before.filter { $0.key != "lo0" }.max { $0.value.received < $1.value.received }?.key ?? ""
        for name in ["lo0", busiest] {
            guard let low = before[name], let read = mine[name], let high = after[name] else {
                failures.append("\(name): not read by both")
                continue
            }
            print("\(name): netstat \(low.received) \(low.sent), the app's read \(read.received) \(read.sent), netstat \(high.received) \(high.sent)")
            if !(low.received...high.received).contains(read.received) || !(low.sent...high.sent).contains(read.sent) {
                failures.append("\(name): the app's read is not between netstat's two: cut or rounded")
            }
        }
        if (mine["lo0"]?.received ?? 0) <= UInt64(UInt32.max) { failures.append("lo0 did not pass 4 GiB, so nothing shows that it is not cut") }
        failures.forEach { print("FAIL: \($0)") }
        if failures.isEmpty { print("PASS") }
        exit(failures.isEmpty ? 0 : 1)
    }
}
