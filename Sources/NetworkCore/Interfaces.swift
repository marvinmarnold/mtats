// SPDX-License-Identifier: MIT
import Darwin
import Foundation
import SystemConfiguration

/// The bytes each interface has received and sent since it came up, by BSD name.
typealias Counters = [String: (received: UInt64, sent: UInt64)]

enum Interfaces {
    static func read() -> (localAddress: String?, counters: Counters) { (localAddress(), counters(in: records())) }

    /// Bytes a second since `previous`. A new interface has no baseline yet, and a counter that went backwards
    /// (an interface that came up again) reads as zero.
    static func rates(previous: Counters, current: Counters, seconds: TimeInterval) -> [String: (down: Double, up: Double)] {
        guard seconds > 0 else { return [:] }
        func rate(_ now: UInt64, _ before: UInt64) -> Double { now >= before ? Double(now - before) / seconds : 0 }
        return Dictionary(uniqueKeysWithValues: current.compactMap { name, now in
            previous[name].map { (name, (rate(now.received, $0.received), rate(now.sent, $0.sent))) }
        })
    }

    /// From one `struct ifmibdata` for each interface; loopback is left out, as local traffic is not network use.
    static func counters(in records: [[UInt8]]) -> Counters {
        records.reduce(into: [:]) { found, record in
            guard record.count >= MemoryLayout<ifmibdata>.size else { return }
            let interface = record.withUnsafeBytes { $0.loadUnaligned(as: ifmibdata.self) }
            guard interface.ifmd_flags & UInt32(IFF_LOOPBACK) == 0 else { return }
            let name = withUnsafeBytes(of: interface.ifmd_name) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            found[name] = (interface.ifmd_data.ifi_ibytes, interface.ifmd_data.ifi_obytes)
        }
    }

    /// `IFMIB_IFDATA` and not the route sysctl's `NET_RT_IFLIST2`: to an app without Apple's entitlement that one,
    /// though its fields are 64-bit, gives the counts cut to 32 bits and rounded down to 1 KiB (measured on 26.6).
    /// An interface that goes away between the list and the read is skipped.
    static func records() -> [[UInt8]] {
        guard let list = if_nameindex() else { return [] }
        defer { if_freenameindex(list) }
        return sequence(first: list) { $0 + 1 }.prefix { $0.pointee.if_index != 0 }.compactMap { entry in
            var name: [Int32] = [CTL_NET, PF_LINK, NETLINK_GENERIC, IFMIB_IFDATA, Int32(entry.pointee.if_index), IFDATA_GENERAL]
            var size = MemoryLayout<ifmibdata>.size
            var record = [UInt8](repeating: 0, count: size)
            return sysctl(&name, u_int(name.count), &record, &size, nil, 0) == 0 ? record : nil
        }
    }

    /// The first IPv4 address of an interface that is up and is not loopback.
    private static func localAddress() -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(list) }
        for entry in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let flags = Int32(entry.pointee.ifa_flags)
            // getifaddrs(3) permits ifa_addr to be NULL, for an interface with no address.
            guard flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0, let address = entry.pointee.ifa_addr,
                  address.pointee.sa_family == UInt8(AF_INET) else { continue }
            var ipv4 = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
            var text = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            inet_ntop(AF_INET, &ipv4, &text, socklen_t(text.count))
            return String(cString: text)
        }
        return nil
    }

    /// The name System Settings shows for each interface that has one.
    static func systemNames() -> [String: String] {
        (SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] ?? []).reduce(into: [:]) { names, interface in
            guard let name = SCNetworkInterfaceGetBSDName(interface) as String? else { return }
            names[name] = SCNetworkInterfaceGetLocalizedDisplayName(interface) as String?
        }
    }
}
