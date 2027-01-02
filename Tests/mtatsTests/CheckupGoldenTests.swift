// SPDX-License-Identifier: MIT
import MTatsPluginKit
import ProcessCore
import XCTest
@testable import CheckupCore

private let time = Date(timeIntervalSince1970: 2_000_000_000)
private let me: UInt32 = 501
private let home = "/Users/x"
/// The root process behind each line about system work.
private let systemWork = ["Time Machine is at work": "backupd", "macOS is working on an update": "softwareupdated"]

/// A Mac as one case describes it.
private struct Described: CheckupSource {
    var records: [ProcessRecord] = []
    var paths: [Int32: String] = [:], folders: [Int32: String] = [:]
    var used: [Int32: Usage] = [:]
    var sockets: [Int32: [Listener]] = [:]
    var held: [Hold] = []

    func table() -> [ProcessRecord] { records }
    func path(_ pid: Int32) -> String { paths[pid] ?? "" }
    func workingDirectory(_ pid: Int32) -> String? { folders[pid] }
    func usage(_ pid: Int32) -> Usage? { used[pid] }
    func listeners(_ pid: Int32) -> [Listener] { sockets[pid] ?? [] }
    func holds() -> [Hold] { held }
}

final class CheckupGoldenTests: XCTestCase {
    func test_everyCaseShowsWhatItsFileSays() throws {
        try checkGolden("checkup", atLeast: 6, inputKeys: [
            "holds", "holds.program", "holds.seconds", "background", "processes", "processes.program", "processes.tool",
            "processes.age_seconds", "processes.written", "processes.folder", "processes.ports", "processes.ports.port",
            "processes.ports.local",
        ], show: show)
    }

    /// The rows the rules make of one case.
    private func show(_ file: [String: Any]) throws -> Reading {
        let input: [String: Any] = try entry(file, "input")
        var mac = Described()

        let holds: [[String: Any]] = try entry(input, "holds")
        for (index, hold) in holds.enumerated() {
            let seconds: Double = try entry(hold, "seconds")
            mac.held.append(Hold(pid: Int32(9000 + index), process: try entry(hold, "program"), since: time - seconds))
        }
        let background: [String] = try entry(input, "background")
        for (index, words) in background.enumerated() {
            let pid = Int32(8000 + index), name = try XCTUnwrap(systemWork[words], "no process stands for \(words)")
            mac.records.append(ProcessRecord(pid: pid, ppid: 1, start: 0, uid: 0, name: name))
            mac.paths[pid] = "/usr/libexec/" + name
            // A type that does not count as keeping the Mac awake.
            mac.held.append(Hold(pid: pid, process: name, type: "BackgroundTask", since: time))
        }
        let processes: [[String: Any]] = try entry(input, "processes")
        for (index, process) in processes.enumerated() {
            let pid = Int32(100 + index)
            let program: String = try entry(process, "program")
            let isTool: Bool = try entry(process, "tool")
            let age: Double = try entry(process, "age_seconds")
            let folder: String? = try optional(process, "folder")
            let ports: [[String: Any]] = try entry(process, "ports")
            let born = Int64((time.timeIntervalSince1970 - age) * 1e6)
            mac.records.append(ProcessRecord(pid: pid, ppid: 1, start: born, uid: me, name: program))
            mac.paths[pid] = isTool ? "/opt/homebrew/bin/\(program)" : "/Applications/\(program).app/Contents/MacOS/\(program)"
            mac.folders[pid] = folder.map { "\(home)/code/\($0)" }
            mac.used[pid] = Usage(written: try entry(process, "written"))
            mac.sockets[pid] = try ports.map { Listener(try entry($0, "port"), isLocal: try entry($0, "local")) }
        }

        var names: [String: String] = [:]
        let scan = Checkup.scan(mac, names: &names, user: me, now: time)
        return Reading(lines: [], rows: Checkup.rows(from: nil, to: scan, home: home))
    }
}
