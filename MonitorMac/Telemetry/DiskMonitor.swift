import Foundation
import IOKit

struct DiskSample: Sendable {
    let readBytesPerSec: Double
    let writeBytesPerSec: Double
    let readIOPS: Double
    let writeIOPS: Double
    let totalBytes: UInt64
    let freeBytes: UInt64
    let usedBytes: UInt64
    let totalReadBytes: UInt64
    let totalWriteBytes: UInt64
}

final class DiskMonitor {
    private let lock = NSLock()
    private var prevReadBytes: UInt64?
    private var prevWriteBytes: UInt64?
    private var prevReadOps: UInt64?
    private var prevWriteOps: UInt64?
    private var prevTime: TimeInterval?

    private static func readTotals() -> (readB: UInt64, writeB: UInt64, readOps: UInt64, writeOps: UInt64) {
        var totalReadB: UInt64 = 0
        var totalWriteB: UInt64 = 0
        var totalReadOps: UInt64 = 0
        var totalWriteOps: UInt64 = 0

        var iter: io_iterator_t = 0
        if IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"), &iter) == KERN_SUCCESS {
            defer { IOObjectRelease(iter) }
            var service = IOIteratorNext(iter)
            while service != 0 {
                defer { IOObjectRelease(service) }
                if let statsRef = IORegistryEntryCreateCFProperty(service, "Statistics" as CFString, kCFAllocatorDefault, 0),
                   let stats = statsRef.takeRetainedValue() as? [String: Any] {
                    if let rb = stats["Bytes (Read)"] as? NSNumber { totalReadB &+= rb.uint64Value }
                    if let wb = stats["Bytes (Write)"] as? NSNumber { totalWriteB &+= wb.uint64Value }
                    if let ro = stats["Operations (Read)"] as? NSNumber { totalReadOps &+= ro.uint64Value }
                    if let wo = stats["Operations (Write)"] as? NSNumber { totalWriteOps &+= wo.uint64Value }
                }
                service = IOIteratorNext(iter)
            }
        }
        return (totalReadB, totalWriteB, totalReadOps, totalWriteOps)
    }

    private static func readCapacity() -> (total: UInt64, free: UInt64) {
        let rootURL = URL(fileURLWithPath: "/")
        if let vals = try? rootURL.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]) {
            let total = UInt64(max(vals.volumeTotalCapacity ?? 0, 0))
            let availImportant = vals.volumeAvailableCapacityForImportantUsage
            let availStandard = vals.volumeAvailableCapacity.map { Int64($0) }
            let free = UInt64(max(availImportant ?? availStandard ?? 0, 0))
            return (total, min(free, total))
        }
        return (0, 0)
    }

    func sample() -> DiskSample {
        lock.lock()
        defer { lock.unlock() }

        let now = ProcessInfo.processInfo.systemUptime
        let cur = Self.readTotals()
        let cap = Self.readCapacity()

        var readBPS: Double = 0
        var writeBPS: Double = 0
        var readIOPS: Double = 0
        var writeIOPS: Double = 0

        if let pTime = prevTime, let pRB = prevReadBytes, let pWB = prevWriteBytes,
           let pRO = prevReadOps, let pWO = prevWriteOps {
            let dt = max(now - pTime, 0.05)
            readBPS = cur.readB >= pRB ? Double(cur.readB - pRB) / dt : 0
            writeBPS = cur.writeB >= pWB ? Double(cur.writeB - pWB) / dt : 0
            readIOPS = cur.readOps >= pRO ? Double(cur.readOps - pRO) / dt : 0
            writeIOPS = cur.writeOps >= pWO ? Double(cur.writeOps - pWO) / dt : 0
        }

        prevTime = now
        prevReadBytes = cur.readB
        prevWriteBytes = cur.writeB
        prevReadOps = cur.readOps
        prevWriteOps = cur.writeOps

        return DiskSample(
            readBytesPerSec: readBPS,
            writeBytesPerSec: writeBPS,
            readIOPS: readIOPS,
            writeIOPS: writeIOPS,
            totalBytes: cap.total,
            freeBytes: cap.free,
            usedBytes: cap.total > cap.free ? cap.total - cap.free : 0,
            totalReadBytes: cur.readB,
            totalWriteBytes: cur.writeB
        )
    }
}
