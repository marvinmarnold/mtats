// SPDX-License-Identifier: MIT
import MTatsPluginKit
import ProcessCore
import XCTest
@testable import CheckupCore

private let start = Date(timeIntervalSince1970: 2_000_000_000)
private let me: UInt32 = 501
private let home = "/Users/x"

/// A Mac as the test describes it.
private struct Fake: CheckupSource {
    var records: [ProcessRecord] = []
    var paths: [Int32: String] = [:], folders: [Int32: String] = [:]
    var used: [Int32: Usage] = [:]
    var sockets: [Int32: [Listener]] = [:]
    var held: [Hold] = []

    mutating func add(_ pid: Int32, _ path: String, age: Double = 60, uid: UInt32 = me, name: String? = nil, folder: String? = nil,
                      cpu: Double = 0, memory: UInt64 = 0, written: UInt64 = 0, ports: [Listener] = []) {
        let born = Int64((start.timeIntervalSince1970 - age) * 1e6)
        records.append(ProcessRecord(pid: pid, ppid: 1, start: born, uid: uid, name: name ?? String(path.split(separator: "/").last ?? "")))
        (paths[pid], folders[pid]) = (path, folder)
        used[pid] = Usage(cpuMs: cpu, footprint: memory, written: written)
        sockets[pid] = ports
    }
    func table() -> [ProcessRecord] { records }
    func path(_ pid: Int32) -> String { paths[pid] ?? "" }
    func workingDirectory(_ pid: Int32) -> String? { folders[pid] }
    func usage(_ pid: Int32) -> Usage? { used[pid] }
    func listeners(_ pid: Int32) -> [Listener] { sockets[pid] ?? [] }
    func holds() -> [Hold] { held }

    func scan(at time: Date = start) -> Scan {
        var names: [String: String] = [:]
        return Checkup.scan(self, names: &names, user: me, now: time)
    }
    var rows: [Row] { Checkup.rows(from: nil, to: scan(), home: home) }
    func value(_ label: String) -> String? { rows.first { $0.label == label }?.value }
}

final class CheckupRowsTests: XCTestCase {
    private let node = "/opt/homebrew/bin/node"

    func test_anExec_readsThePathAgain() {
        var mac = Fake(), names: [String: String] = [:]
        mac.add(1, "/bin/sh", ports: [Listener(3000)])
        _ = Checkup.scan(mac, names: &names, user: me, now: start)
        mac.records = []
        mac.add(1, node, ports: [Listener(3000)])
        XCTAssertEqual(Checkup.scan(mac, names: &names, user: me, now: start).processes[1]?.path, node)
    }

    func test_ages() {
        for (seconds, words) in [(59.0, "1 min"), (3599, "59 min"), (3600, "1 h"), (86399, "23 h"), (86400, "1 d")] {
            XCTAssertEqual(Checkup.age(seconds), words)
        }
    }

    func test_owners() {
        let cases: [(String, String, String, Bool)] = [
            (node, "node", "node", true),
            ("/opt/homebrew/bin/python3.12", "python3.12", "python", true),
            ("/x/Python.framework/Versions/3.9/Resources/Python.app/Contents/MacOS/Python", "Python", "python", true),
            ("/Applications/Xcode.app/Contents/Developer/Library/Frameworks/Python.app/Contents/MacOS/Python", "Python", "python", true),
            ("/Applications/Docker.app/Contents/MacOS/com.docker.backend", "com.docker.backe", "Docker", false),
            ("/Applications/Editor.app/Contents/Resources/node", "node", "Editor", false),
            ("", "zsh", "zsh", false),
        ]
        for (path, process, name, isTool) in cases {
            XCTAssertEqual(Checkup.owner(path, process).name, name, path)
            XCTAssertEqual(Checkup.owner(path, process).isTool, isTool, path)
        }
    }

    // MARK: - Kept awake by

    private func hold(_ pid: Int32, _ seconds: Double = 60, process: String = "", onBehalf: Int32? = nil, type: String = "PreventUserIdleSystemSleep",
                      level: Int = 255) -> Hold {
        Hold(pid: pid, process: process, onBehalf: onBehalf, type: type, level: level, since: start - seconds)
    }

    func test_keptAwake_byNobody() {
        var mac = Fake()
        XCTAssertEqual(mac.value("Kept awake by"), "no app")
        mac.add(1, "/System/Library/CoreServices/powerd.bundle/powerd", uid: 0)
        mac.add(2, "/System/Library/PrivateFrameworks/SkyLight.framework/Resources/WindowServer", uid: 88)
        mac.add(3, "/usr/bin/caffeinate")
        mac.held = [hold(1), hold(2), hold(3, level: 0), hold(3, type: "UserIsActive")]
        XCTAssertEqual(mac.value("Kept awake by"), "no app")
    }

    func test_keptAwake_namesWhoItIsFor() {
        var mac = Fake()
        mac.add(1, "/usr/sbin/coreaudiod", uid: 202)
        mac.add(2, "/System/Applications/Music.app/Contents/MacOS/Music")
        mac.held = [hold(1, 600, process: "coreaudiod", onBehalf: 2)]
        XCTAssertEqual(mac.value("Kept awake by"), "Music · 10 min")
        mac.held = [hold(1, 600, process: "coreaudiod", onBehalf: 99)]
        XCTAssertEqual(mac.value("Kept awake by"), "no app")
    }

    func test_keptAwake_oneEntryAName_oldestFirst_atMostTwo() {
        var mac = Fake()
        mac.add(1, "/usr/bin/caffeinate")
        mac.add(2, "/usr/bin/caffeinate")
        mac.held = [hold(1, 60), hold(2, 7200)]
        XCTAssertEqual(mac.value("Kept awake by"), "caffeinate · 2 h")
        mac.held += [hold(50, 600, process: "Music"), hold(51, 30, process: "zoom")]
        XCTAssertEqual(mac.value("Kept awake by"), "caffeinate · 2 h, Music · 10 min and 1 more")
    }

    // The type of the fake has no place for a name, so a private one cannot reach a row: held by what a row may say.
    func test_keptAwake_saysNothingButTheProgram() {
        var mac = Fake()
        mac.add(1, "/usr/bin/caffeinate")
        mac.held = [hold(1)]
        XCTAssertEqual(mac.rows.first, Row("Kept awake by", "caffeinate · 1 min"))
    }

    // MARK: - Background

    private func background(_ name: String, percent: [Double], uid: UInt32 = me, folder: String = "/System/Library/x/") -> String? {
        func mac(_ cpu: (Double) -> Double) -> Fake {
            var mac = Fake()
            for (i, share) in percent.enumerated() { mac.add(Int32(i + 1), folder + name, uid: uid, cpu: cpu(share)) }
            return mac
        }
        let rows = Checkup.rows(from: mac { _ in 0 }.scan(), to: mac { $0 * 50 }.scan(at: start + 5), home: home)
        return rows.first { $0.label == "Background" }?.value
    }

    func test_background_busyProcessesOfTheSystem() {
        let cases = [("mediaanalysisd", "macOS is looking through photos and videos"), ("photoanalysisd", "Photos is going through your library"),
                     ("photolibraryd", "Photos is going through your library"), ("mdworker_shared", "Spotlight is indexing"),
                     ("corespotlightd", "Spotlight is indexing"), ("bird", "iCloud is syncing"), ("cloudd", "iCloud is syncing")]
        for (name, words) in cases {
            XCTAssertEqual(background(name, percent: [50]), words, name)
            XCTAssertNil(background(name, percent: [0.1]), "idle \(name)")
        }
        XCTAssertNil(background("bird", percent: [19]))
        XCTAssertEqual(background("bird", percent: [20]), "iCloud is syncing")
        XCTAssertEqual(background("mdworker_shared", percent: [10, 10]), "Spotlight is indexing")
        XCTAssertNil(background("bird", percent: [50], folder: "/opt/bin/"))
    }

    func test_background_aProcessSeenForTheFirstTime_hasNoFigure() {
        var mac = Fake()
        mac.add(1, "/System/Library/x/bird", cpu: 100_000)
        XCTAssertNil(Checkup.rows(from: Fake().scan(), to: mac.scan(at: start + 5), home: home).first { $0.label == "Background" })
    }

    func test_background_ofRoot_onlyWithAnAssertion() {
        let cases = [("mds_stores", "Spotlight is working on its index"), ("mds", "Spotlight is working on its index"),
                     ("backupd", "Time Machine is at work"), ("softwareupdated", "macOS is working on an update")]
        for (name, words) in cases {
            var mac = Fake()
            mac.add(1, "/System/Library/x/" + name, uid: 0)
            XCTAssertNil(mac.value("Background"), "idle \(name)")
            mac.held = [hold(1, type: "BackgroundTask")]
            XCTAssertEqual(mac.value("Background"), words, name)
        }
    }

    func test_background_atMostTwo_andOneLineAboutSpotlight() {
        func mac(_ cpu: Double) -> Fake {
            var mac = Fake()
            mac.add(1, "/System/x/mdworker_shared", cpu: cpu)
            mac.add(2, "/System/x/bird", cpu: cpu)
            mac.add(3, "/System/x/mds_stores", uid: 0)
            mac.add(4, "/System/x/backupd", uid: 0)
            mac.held = [hold(3), hold(4)]
            return mac
        }
        let rows = Checkup.rows(from: mac(0).scan(), to: mac(5000).scan(at: start + 5), home: home)
        XCTAssertEqual(rows.first { $0.label == "Background" }?.value, "Spotlight is indexing · iCloud is syncing")
        XCTAssertEqual(mac(0).value("Background"), "Spotlight is working on its index · Time Machine is at work")
    }

    // MARK: - Wrote most

    func test_wroteMost() {
        func wrote(_ bytes: [UInt64], path: String = "/Applications/A.app/Contents/MacOS/A") -> String? {
            var mac = Fake()
            for (i, b) in bytes.enumerated() { mac.add(Int32(i + 1), path, age: Double(i + 1) * 86400, written: b) }
            return mac.value("Wrote most")
        }
        XCTAssertNil(wrote([990_000_000]))
        XCTAssertEqual(wrote([1_990_000_000]), "A · over 1 GB in 1 d")
        XCTAssertEqual(wrote([1_290_000_000_000]), "A · over 1.2 TB in 1 d")
        XCTAssertEqual(wrote([600_000_000, 600_000_000]), "A · over 1 GB in 2 d")
        XCTAssertNil(wrote([9_000_000_000], path: "/usr/libexec/x"))
    }

    // MARK: - Ports

    func test_ports_none_andOnlyTemporaryOnes() {
        var mac = Fake()
        XCTAssertEqual(mac.value("Ports"), "none of your programs listens")
        mac.add(1, node, ports: (0..<11).map { Listener(49152 + $0) })
        XCTAssertEqual(mac.value("Ports"), "only 11 temporary ones")
    }

    func test_ports_oneEntryForAPortAndName() {
        var mac = Fake()
        mac.add(1, node, age: 3 * 86400, folder: "/Users/x/code/shop", ports: [Listener(3000), Listener(3000)])
        mac.add(2, node, folder: "/Users/x/code/shop", ports: [Listener(3000)])
        XCTAssertEqual(mac.value(":3000"), "node · shop · 3 d")
        XCTAssertNil(mac.value("and 1 more"))
        mac.sockets[2] = [Listener(3000, isLocal: false)]
        XCTAssertEqual(mac.value(":3000"), "node · shop · 3 d · on the network")
    }

    func test_ports_theSixThatMatter_inPortOrder() {
        var mac = Fake()
        mac.add(1, "/x/old", age: 900_000, ports: [Listener(9000)])
        mac.add(2, "/x/new", ports: [Listener(1000)])
        mac.add(3, "/x/newer", age: 30, ports: [Listener(1001)])
        mac.add(4, "/x/open", ports: [Listener(8000, isLocal: false)])
        mac.add(5, node, ports: [Listener(5173), Listener(3000), Listener(50000)])
        mac.add(6, "/x/mid", age: 600, ports: [Listener(2000), Listener(7000)])
        let rows = mac.rows
        XCTAssertEqual(rows.filter { $0.label.hasPrefix(":") }.map(\.label), [":2000", ":3000", ":5173", ":7000", ":8000", ":9000"])
        XCTAssertEqual(rows.last, Row("and 3 more", ""))
    }

    func test_ports_folderAndSystemPrograms() {
        var mac = Fake()
        mac.add(1, node, folder: "/", ports: [Listener(3000)])
        mac.add(2, node, folder: home, ports: [Listener(3001)])
        mac.add(3, "/Applications/A.app/Contents/MacOS/A", folder: "/Users/x/code/shop", ports: [Listener(3002)])
        mac.add(4, "/System/Library/CoreServices/ControlCenter.app/Contents/MacOS/ControlCenter", ports: [Listener(5000)])
        mac.add(5, node, uid: 0, ports: [Listener(80)])
        XCTAssertEqual(mac.rows.dropFirst(), [Row("", "Ports your programs listen on"), Row(":3000", "node · 1 min"),
                                              Row(":3001", "node · 1 min"), Row(":3002", "A · 1 min")])
    }

    // MARK: - Tools

    private func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .memory) }

    func test_tools_fromADayOn() {
        var mac = Fake()
        mac.add(1, node, age: 86399, memory: 100)
        XCTAssertNil(mac.value("node"))
        mac.add(2, "/opt/bin/ruby", age: 86400, folder: "/Users/x/shop", memory: 2_000_000)
        XCTAssertEqual(mac.value("ruby"), "shop · 1 d · \(size(2_000_000))")
    }

    func test_tools_oneRowAName_largestFirst_atMostFour() {
        var mac = Fake()
        mac.add(1, node, age: 9 * 86400, memory: 1_000_000)
        mac.add(2, node, age: 86400, memory: 1_000_000)
        for (i, name) in ["bun", "deno", "ruby", "php"].enumerated() { mac.add(Int32(i + 3), "/x/" + name, age: 86400, memory: UInt64(10 - i)) }
        let rows = mac.rows
        XCTAssertEqual(mac.value("node"), "2 running · oldest 9 d · \(size(2_000_000))")
        XCTAssertEqual(rows.suffix(5).map(\.label), ["node", "bun", "deno", "ruby", "and 1 more"])
    }

    func test_tools_notTwice() {
        var mac = Fake()
        mac.add(1, node, age: 9 * 86400, ports: [Listener(3000)])
        XCTAssertNotNil(mac.value(":3000"))
        XCTAssertNil(mac.value("node"))
        mac.sockets[1] = [Listener(50000)]
        XCTAssertNotNil(mac.value("node"), "a port that is only counted is no row")
    }

    func test_form_theFirstRow_andTheTwoHeadings() {
        var mac = Fake()
        mac.add(1, node, ports: (0..<9).map { Listener(3000 + $0) })
        for (i, name) in ["bun", "deno", "ruby", "php", "java"].enumerated() { mac.add(Int32(i + 2), "/x/" + name, age: 90000) }
        let rows = mac.rows
        XCTAssertEqual(rows.first?.label, "Kept awake by")
        let headings = rows.indices.filter { rows[$0].label.isEmpty }
        XCTAssertEqual(headings.map { rows[$0].value }, ["Ports your programs listen on", "Tools running for more than a day"])
        for i in headings {
            XCTAssertTrue(i > 0 && rows[i].value.count <= 48 && !rows[i].value.contains { $0.isNumber || ".…".contains($0) })
            XCTAssertFalse(rows[i + 1].label.isEmpty)
        }
    }
}
