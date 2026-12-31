import Foundation
import Darwin
import SystemConfiguration

struct NetworkSample: Sendable {
    let downBytesPerSec: Double
    let upBytesPerSec: Double
    let sessionDownBytes: UInt64
    let sessionUpBytes: UInt64
    let interfaceName: String
    let displayName: String
    let ipv4Address: String
}

/// Redes conectadas agora, cada uma com seu tráfego (contadores de 64 bits do sistema).
final class NetInventory {
    private var last: [String: (UInt64, UInt64)] = [:]
    private var first: [String: (UInt64, UInt64)] = [:]
    private var lastTime: TimeInterval = 0
    private let store = SCDynamicStoreCreate(nil, "MonitorMac" as CFString, nil, nil)

    static func counters() -> [String: (down: UInt64, up: UInt64, bits: UInt64)] {
        var mib = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0], len = 0, out: [String: (UInt64, UInt64, UInt64)] = [:]
        guard sysctl(&mib, 6, nil, &len, nil, 0) == 0 else { return out }
        len += 4096; var buf = [UInt8](repeating: 0, count: len)
        guard sysctl(&mib, 6, &buf, &len, nil, 0) == 0 else { return out }
        buf.withUnsafeBytes { raw in
            var at = 0
            while at + MemoryLayout<if_msghdr>.size <= len {
                let h = raw.loadUnaligned(fromByteOffset: at, as: if_msghdr.self); guard h.ifm_msglen > 0 else { return }
                if Int32(h.ifm_type) == RTM_IFINFO2, at + MemoryLayout<if_msghdr2>.size <= len {
                    let m = raw.loadUnaligned(fromByteOffset: at, as: if_msghdr2.self); var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
                    if if_indextoname(UInt32(m.ifm_index), &name) != nil { out[String(cString: name)] = (m.ifm_data.ifi_ibytes, m.ifm_data.ifi_obytes, m.ifm_data.ifi_baudrate) }
                }
                at += Int(h.ifm_msglen)
            }
        }
        return out
    }

    private static func addresses() -> [String: String] {
        var head: UnsafeMutablePointer<ifaddrs>?, out: [String: String] = [:]; guard getifaddrs(&head) == 0 else { return out }; defer { freeifaddrs(head) }
        for c in sequence(first: head, next: { $0?.pointee.ifa_next }) {
            guard let c = c?.pointee else { break }
            guard c.ifa_flags & UInt32(IFF_UP) != 0, let a = c.ifa_addr, a.pointee.sa_family == UInt8(AF_INET) else { continue }
            var h = [CChar](repeating: 0, count: Int(NI_MAXHOST)); let n = String(cString: c.ifa_name)
            if out[n] == nil, getnameinfo(a, socklen_t(a.pointee.sa_len), &h, socklen_t(h.count), nil, 0, NI_NUMERICHOST) == 0 { out[n] = String(cString: h) }
        }
        return out
    }

    /// A ponte do Thunderbolt conta o que envia em dobro. Quem conta certo são as portas que fazem parte dela.
    static func bridge(_ c: [String: (down: UInt64, up: UInt64, bits: UInt64)], names: [String: String]) -> (down: UInt64, up: UInt64)? {
        let ports = names.filter { $0.key.hasPrefix("en") && $0.value.contains("Thunderbolt") && !$0.value.contains("Ethernet") }.compactMap { c[$0.key] }
        return ports.isEmpty ? nil : ports.reduce((0, 0)) { ($0.0 &+ $1.down, $0.1 &+ $1.up) }
    }

    static func label(_ system: String, _ bsd: String) -> (name: String, kind: String) {
        let l = system.lowercased()
        if l.contains("wi-fi") || l.contains("airport") { return ("Wi-Fi", "wifi") }
        if bsd.hasPrefix("bridge") || l.contains("thunderbolt") { return ("Thunderbolt", "thunderbolt") }
        if l.contains("iphone") || l.contains("ipad") { return (l.contains("ipad") ? "iPad por USB" : "iPhone por USB", "iphone") }
        if bsd.hasPrefix("utun") || bsd.hasPrefix("ppp") || bsd.hasPrefix("ipsec") { return ("VPN", "vpn") }
        if l.contains("usb") { return ("Ethernet por USB", "usb") }
        return ("Ethernet", "cabo")
    }

    func sample() -> [NetUnit] {
        let now = ProcessInfo.processInfo.systemUptime, dt = max(now - lastTime, 0.05), ips = Self.addresses()
        var names: [String: String] = [:], c = Self.counters()
        for i in SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] ?? [] { if let b = SCNetworkInterfaceGetBSDName(i) as String? { names[b] = SCNetworkInterfaceGetLocalizedDisplayName(i) as String? ?? b } }
        if let b = c["bridge0"], let real = Self.bridge(c, names: names) { c["bridge0"] = (real.down, real.up, b.bits) }
        let route = (store.flatMap { SCDynamicStoreCopyValue($0, "State:/Network/Global/IPv4" as CFString) } as? [String: Any])?["PrimaryInterface"] as? String
        var out: [NetUnit] = []
        for (bsd, ip) in ips where names[bsd] != nil || bsd.hasPrefix("bridge0") || bsd.hasPrefix("utun") || bsd.hasPrefix("ppp") || bsd.hasPrefix("ipsec") {
            guard let k = c[bsd] else { continue }
            if let s = store, let link = SCDynamicStoreCopyValue(s, "State:/Network/Interface/\(bsd)/Link" as CFString) as? [String: Any], link["Active"] as? Bool == false { continue }
            let l = Self.label(names[bsd] ?? "", bsd); if first[bsd] == nil { first[bsd] = (k.down, k.up) }
            var u = NetUnit(id: bsd, name: l.name, kind: l.kind, ip: ip, linkMbps: k.bits > 0 && l.kind != "vpn" ? Double(k.bits) / 1e6 : nil)
            if let p = last[bsd] { u.downBytesPerSec = k.down >= p.0 ? Double(k.down - p.0) / dt : 0; u.upBytesPerSec = k.up >= p.1 ? Double(k.up - p.1) / dt : 0 }
            if let f = first[bsd] { u.sessionDownBytes = k.down >= f.0 ? k.down - f.0 : 0; u.sessionUpBytes = k.up >= f.1 ? k.up - f.1 : 0 }
            out.append(u)
        }
        last = c.mapValues { ($0.down, $0.up) }; lastTime = now
        return out.sorted { ($0.id == route ? 0 : 1, $0.id) < ($1.id == route ? 0 : 1, $1.id) }
    }
}

final class NetworkMonitor {
    private let lock = NSLock()
    private var prevInBytes: UInt64?
    private var prevOutBytes: UInt64?
    private var prevTime: TimeInterval?
    private var initialInBytes: UInt64?
    private var initialOutBytes: UInt64?

    private static func readInterfaces() -> (inBytes: UInt64, outBytes: UInt64, primaryIF: String, ipv4: String) {
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPtr) == 0, let first = ifaddrPtr else {
            return (0, 0, "en0", "—")
        }
        defer { freeifaddrs(ifaddrPtr) }

        let counters = NetInventory.counters() // 64 bits; o contador antigo volta a zero a cada 4 GB
        var totalIn: UInt64 = 0
        var totalOut: UInt64 = 0
        var primaryIF = ""
        var ipv4ByIF: [String: String] = [:]
        var bestLinkBytes: UInt64 = 0

        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let current = ptr {
            let ifa = current.pointee
            let name = String(cString: ifa.ifa_name)
            let flags = Int32(ifa.ifa_flags)
            let isUp = (flags & IFF_UP) != 0 && (flags & IFF_RUNNING) != 0 && (flags & IFF_LOOPBACK) == 0

            if isUp, let addr = ifa.ifa_addr {
                if addr.pointee.sa_family == UInt8(AF_LINK) && name.hasPrefix("en") {
                    if let k = counters[name] {
                        let ib = k.down
                        let ob = k.up
                        totalIn &+= ib
                        totalOut &+= ob
                        if ib + ob >= bestLinkBytes {
                            bestLinkBytes = ib + ob
                            primaryIF = name
                        }
                    }
                } else if addr.pointee.sa_family == UInt8(AF_INET) && name.hasPrefix("en") {
                    var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST) == 0 {
                        ipv4ByIF[name] = String(cString: hostname)
                    }
                }
            }
            ptr = ifa.ifa_next
        }

        let resolvedIF = primaryIF.isEmpty ? (ipv4ByIF.keys.sorted().first ?? "en0") : primaryIF
        let ip = ipv4ByIF[resolvedIF] ?? ipv4ByIF.values.first ?? "—"
        return (totalIn, totalOut, resolvedIF, ip)
    }

    func sample() -> NetworkSample {
        lock.lock()
        defer { lock.unlock() }

        let now = ProcessInfo.processInfo.systemUptime
        let cur = Self.readInterfaces()

        if initialInBytes == nil {
            initialInBytes = cur.inBytes
            initialOutBytes = cur.outBytes
        }

        var downBPS: Double = 0
        var upBPS: Double = 0

        if let pTime = prevTime, let pIn = prevInBytes, let pOut = prevOutBytes {
            let dt = max(now - pTime, 0.05)
            downBPS = cur.inBytes >= pIn ? Double(cur.inBytes - pIn) / dt : 0
            upBPS = cur.outBytes >= pOut ? Double(cur.outBytes - pOut) / dt : 0
        }

        prevTime = now
        prevInBytes = cur.inBytes
        prevOutBytes = cur.outBytes

        let sessionDown = cur.inBytes >= (initialInBytes ?? cur.inBytes) ? cur.inBytes - (initialInBytes ?? cur.inBytes) : 0
        let sessionUp = cur.outBytes >= (initialOutBytes ?? cur.outBytes) ? cur.outBytes - (initialOutBytes ?? cur.outBytes) : 0
        let display = cur.primaryIF == "en0" ? "Wi-Fi" : cur.primaryIF.uppercased()

        return NetworkSample(
            downBytesPerSec: downBPS,
            upBytesPerSec: upBPS,
            sessionDownBytes: sessionDown,
            sessionUpBytes: sessionUp,
            interfaceName: cur.primaryIF,
            displayName: display,
            ipv4Address: cur.ipv4
        )
    }
}
