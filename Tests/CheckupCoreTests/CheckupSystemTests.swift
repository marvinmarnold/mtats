// SPDX-License-Identifier: MIT
import Darwin
import IOKit.pwr_mgt
import XCTest
@testable import CheckupCore

/// The system's own calls, asked about this process alone.
final class CheckupSystemTests: XCTestCase {
    private let system = SystemCheckup()

    private func listening(_ address: UInt32) -> (fd: Int32, port: UInt16) {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        var a = sockaddr_in()
        a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        a.sin_family = sa_family_t(AF_INET)
        a.sin_addr.s_addr = address.bigEndian
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        withUnsafeMutablePointer(to: &a) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { p in
                XCTAssertEqual(Darwin.bind(fd, p, size), 0)
                XCTAssertEqual(listen(fd, 1), 0)
                XCTAssertEqual(getsockname(fd, p, &size), 0)
            }
        }
        return (fd, UInt16(bigEndian: a.sin_port))
    }

    func test_aListeningSocket_isFoundAndGone() {
        for (address, isLocal) in [(UInt32(0x7f00_0001), true), (0, false)] {
            let (fd, port) = listening(address)
            XCTAssertEqual(system.listeners(getpid()).filter { $0.port == port }, [Listener(port, isLocal: isLocal)])
            close(fd)
            XCTAssertTrue(system.listeners(getpid()).allSatisfy { $0.port != port })
        }
    }

    private func listening6(_ address: in6_addr) -> (fd: Int32, port: UInt16) {
        let fd = socket(AF_INET6, SOCK_STREAM, 0)
        var off: Int32 = 0 // `::` takes IPv4 too
        XCTAssertEqual(setsockopt(fd, IPPROTO_IPV6, IPV6_V6ONLY, &off, socklen_t(MemoryLayout<Int32>.size)), 0)
        var a = sockaddr_in6()
        a.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
        a.sin6_family = sa_family_t(AF_INET6)
        a.sin6_addr = address
        var size = socklen_t(MemoryLayout<sockaddr_in6>.size)
        withUnsafeMutablePointer(to: &a) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { p in
                XCTAssertEqual(Darwin.bind(fd, p, size), 0)
                XCTAssertEqual(listen(fd, 1), 0)
                XCTAssertEqual(getsockname(fd, p, &size), 0)
            }
        }
        return (fd, UInt16(bigEndian: a.sin6_port))
    }

    func test_anIPv6Socket_isLocalOnlyOnTheLoopback() {
        var mapped = in6_addr() // ::ffff:127.0.0.1
        withUnsafeMutableBytes(of: &mapped) { $0.copyBytes(from: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 255, 255, 127, 0, 0, 1]) }
        for (address, isLocal) in [(in6addr_loopback, true), (mapped, true), (in6addr_any, false)] {
            let (fd, port) = listening6(address)
            XCTAssertEqual(system.listeners(getpid()).filter { $0.port == port }, [Listener(port, isLocal: isLocal)])
            close(fd)
        }
    }

    func test_anAssertion_isFoundAndGone() {
        var id = IOPMAssertionID(0)
        let type = "PreventUserIdleSystemSleep"
        XCTAssertEqual(IOPMAssertionCreateWithName(type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), "mtats test" as CFString, &id),
                       kIOReturnSuccess)
        XCTAssertTrue(system.holds().contains { $0.pid == getpid() && $0.type == type && $0.level > 0 })
        XCTAssertEqual(IOPMAssertionRelease(id), kIOReturnSuccess)
        XCTAssertFalse(system.holds().contains { $0.pid == getpid() && $0.type == type })
    }

    func test_ownUsage_andTheTimeOfAWholeScan() throws {
        let usage = try XCTUnwrap(system.usage(getpid()))
        XCTAssertGreaterThan(usage.cpuMs, 0)
        XCTAssertGreaterThan(usage.footprint, 0)
        var names: [String: String] = [:]
        let began = Date()
        _ = Checkup.scan(system, names: &names)
        print("checkup: one first scan took \(Int(Date().timeIntervalSince(began) * 1000)) ms")
    }
}
