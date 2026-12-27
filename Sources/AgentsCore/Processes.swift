// SPDX-License-Identifier: MIT
// The process table, by public calls only. Reads no command line and no environment of any process.
import Darwin
import Foundation

public struct ProcessRecord: Sendable {
    public let pid, ppid: Int32
    /// Birth time in microseconds since 1970. With the pid it names a process for good: a pid is reused.
    public let start: Int64
    public let uid: UInt32
    public let name: String
    public var key: String { "\(pid)-\(start)" }
    public init(pid: Int32, ppid: Int32, start: Int64, uid: UInt32 = 0, name: String = "") {
        (self.pid, self.ppid, self.start, self.uid, self.name) = (pid, ppid, start, uid, name)
    }
}

public struct ProcessUsage: Sendable {
    /// Its own CPU time, and what the kernel added to it for the children it has waited for.
    public var ownMs, childMs: Double
    public var footprint: UInt64
    public init(ownMs: Double, childMs: Double = 0, footprint: UInt64 = 0) { (self.ownMs, self.childMs, self.footprint) = (ownMs, childMs, footprint) }
}

public protocol ProcessSource {
    func table() -> [ProcessRecord]
    func usage(_ pid: Int32) -> ProcessUsage?
    func path(_ pid: Int32) -> String
    func workingDirectory(_ pid: Int32) -> String?
}

public struct SystemProcesses: ProcessSource {
    private let msPerTick: Double = {
        var t = mach_timebase_info(); mach_timebase_info(&t)
        return Double(t.numer) / Double(t.denom) / 1e6
    }()
    public init() {}

    public func table() -> [ProcessRecord] {
        var mib = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0 else { return [] }
        size += 64 * MemoryLayout<kinfo_proc>.stride // processes born between the two calls
        var buffer = [kinfo_proc](repeating: kinfo_proc(), count: size / MemoryLayout<kinfo_proc>.stride)
        size = buffer.count * MemoryLayout<kinfo_proc>.stride // what was allocated, rounded down from what was asked
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else { return [] }
        return buffer.prefix(size / MemoryLayout<kinfo_proc>.stride).map { k in
            var comm = k.kp_proc.p_comm
            let name = withUnsafeBytes(of: &comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            let t = k.kp_proc.p_un.__p_starttime
            return ProcessRecord(pid: k.kp_proc.p_pid, ppid: k.kp_eproc.e_ppid, start: Int64(t.tv_sec) * 1_000_000 + Int64(t.tv_usec),
                                 uid: k.kp_eproc.e_ucred.cr_uid, name: name)
        }
    }

    public func usage(_ pid: Int32) -> ProcessUsage? {
        var r = rusage_info_v4()
        let failed = withUnsafeMutablePointer(to: &r) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        guard failed == 0 else { return nil }
        return ProcessUsage(ownMs: Double(r.ri_user_time + r.ri_system_time) * msPerTick,
                            childMs: Double(r.ri_child_user_time + r.ri_child_system_time) * msPerTick, footprint: r.ri_phys_footprint)
    }

    public func path(_ pid: Int32) -> String {
        var b = [CChar](repeating: 0, count: 4096)
        let n = proc_pidpath(pid, &b, 4096)
        return n > 0 ? String(decoding: b.prefix(Int(n)).map { UInt8(bitPattern: $0) }, as: UTF8.self) : ""
    }

    public func workingDirectory(_ pid: Int32) -> String? {
        var v = proc_vnodepathinfo()
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &v, Int32(MemoryLayout<proc_vnodepathinfo>.size)) > 0 else { return nil }
        return withUnsafeBytes(of: &v.pvi_cdir.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }
}
