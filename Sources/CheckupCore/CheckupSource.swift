// SPDX-License-Identifier: MIT
// Checkup's system calls, all of them here. No root, no child process, nothing that raises a prompt. An
// assertion's own name is never read: it can be private.
import Darwin
import Foundation
import IOKit.pwr_mgt
import ProcessCore

public struct Usage: Equatable, Sendable {
    public var cpuMs: Double
    public var footprint, written: UInt64
    public init(cpuMs: Double = 0, footprint: UInt64 = 0, written: UInt64 = 0) { (self.cpuMs, self.footprint, self.written) = (cpuMs, footprint, written) }
}

/// A TCP socket that listens. Local means bound to a loopback address.
public struct Listener: Equatable, Sendable {
    public var port: UInt16
    public var isLocal: Bool
    public init(_ port: UInt16, isLocal: Bool = true) { (self.port, self.isLocal) = (port, isLocal) }
}

/// One power assertion, without its name.
public struct Hold: Equatable, Sendable {
    public var pid: Int32
    public var process: String
    public var onBehalf: Int32?
    public var type: String
    public var level: Int
    public var since: Date
    public init(pid: Int32, process: String = "", onBehalf: Int32? = nil, type: String = "PreventUserIdleSystemSleep", level: Int = 255, since: Date) {
        (self.pid, self.process, self.onBehalf, self.type, self.level, self.since) = (pid, process, onBehalf, type, level, since)
    }
}

public protocol CheckupSource {
    func table() -> [ProcessRecord]
    func path(_ pid: Int32) -> String
    func workingDirectory(_ pid: Int32) -> String?
    func usage(_ pid: Int32) -> Usage?
    func listeners(_ pid: Int32) -> [Listener]
    func holds() -> [Hold]
}

public struct SystemCheckup: CheckupSource {
    private let processes = SystemProcesses()
    private let msPerTick: Double = {
        var t = mach_timebase_info(); mach_timebase_info(&t)
        return Double(t.numer) / Double(t.denom) / 1e6
    }()
    public init() {}

    public func table() -> [ProcessRecord] { processes.table() }
    public func path(_ pid: Int32) -> String { processes.path(pid) }
    public func workingDirectory(_ pid: Int32) -> String? { processes.workingDirectory(pid) }

    public func usage(_ pid: Int32) -> Usage? {
        var r = rusage_info_v4()
        let failed = withUnsafeMutablePointer(to: &r) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        guard failed == 0 else { return nil }
        return Usage(cpuMs: Double(r.ri_user_time + r.ri_system_time) * msPerTick, footprint: r.ri_phys_footprint, written: r.ri_diskio_byteswritten)
    }

    public func listeners(_ pid: Int32) -> [Listener] {
        let stride = MemoryLayout<proc_fdinfo>.stride
        let size = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard size > 0 else { return [] }
        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: min(Int(size) / stride, 4096))
        let got = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &fds, Int32(fds.count * stride))
        guard got > 0 else { return [] }
        var found: [Listener] = []
        let size32 = Int32(MemoryLayout<socket_fdinfo>.size)
        for fd in fds.prefix(Int(got) / stride) where fd.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) {
            var s = socket_fdinfo()
            guard proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDSOCKETINFO, &s, size32) == size32, s.psi.soi_kind == Int32(SOCKINFO_TCP),
                  s.psi.soi_proto.pri_tcp.tcpsi_state == TSI_S_LISTEN else { continue }
            let ini = s.psi.soi_proto.pri_tcp.tcpsi_ini
            let port = UInt16(truncatingIfNeeded: ini.insi_lport).byteSwapped
            let isLocal: Bool
            if ini.insi_vflag == UInt8(INI_IPV4) {
                isLocal = UInt32(bigEndian: ini.insi_laddr.ina_46.i46a_addr4.s_addr) >> 24 == 127
            } else {
                var address = ini.insi_laddr.ina_6
                // ::1, or 127.x.x.x written as ::ffff:127.x.x.x.
                isLocal = withUnsafeBytes(of: &address) {
                    $0.prefix(10).allSatisfy { $0 == 0 } && ($0[10...].elementsEqual([0, 0, 0, 0, 0, 1]) || $0[10...12].elementsEqual([255, 255, 127]))
                }
            }
            found.append(Listener(port, isLocal: isLocal))
        }
        return found
    }

    public func holds() -> [Hold] {
        var out: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&out) == kIOReturnSuccess, let all = out?.takeRetainedValue() as NSDictionary? else { return [] }
        return all.flatMap { key, value -> [Hold] in
            guard let pid = (key as? NSNumber)?.int32Value, let list = value as? [NSDictionary] else { return [] }
            return list.compactMap { a in
                guard let type = (a["AssertionTrueType"] ?? a["AssertType"]) as? String else { return nil }
                return Hold(pid: pid, process: a["Process Name"] as? String ?? "", onBehalf: (a["AssertionOnBehalfOfPID"] as? NSNumber)?.int32Value,
                            type: type, level: (a["AssertLevel"] as? NSNumber)?.intValue ?? 0, since: a["AssertStartWhen"] as? Date ?? Date())
            }
        }
    }
}
