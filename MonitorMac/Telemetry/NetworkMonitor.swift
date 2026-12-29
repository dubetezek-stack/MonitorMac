import Foundation
import Darwin

struct NetworkSample: Sendable {
    let downBytesPerSec: Double
    let upBytesPerSec: Double
    let sessionDownBytes: UInt64
    let sessionUpBytes: UInt64
    let interfaceName: String
    let displayName: String
    let ipv4Address: String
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
                    if let data = ifa.ifa_data {
                        let netData = data.assumingMemoryBound(to: if_data.self).pointee
                        let ib = UInt64(netData.ifi_ibytes)
                        let ob = UInt64(netData.ifi_obytes)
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
