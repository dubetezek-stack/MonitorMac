import Foundation
import Darwin

struct MemorySample: Sendable {
    let totalBytes: UInt64
    let usedBytes: UInt64
    let appBytes: UInt64
    let wiredBytes: UInt64
    let compressedBytes: UInt64
    let cachedBytes: UInt64
    let freeBytes: UInt64
    let swapUsedBytes: UInt64
    let swapTotalBytes: UInt64
    let pressureLevel: Int // 1 = normal, 2 = warn, 4 = critical
    let pressurePercent: Double // 0...100 from 100 - kern.memorystatus_level
}

final class MemoryMonitor {
    private let totalBytes: UInt64
    private let pageSize: UInt64

    init() {
        self.totalBytes = ProcessInfo.processInfo.physicalMemory
        var ps: vm_size_t = 0
        if host_page_size(mach_host_self(), &ps) == KERN_SUCCESS && ps > 0 {
            self.pageSize = UInt64(ps)
        } else {
            self.pageSize = 16384
        }
    }

    func sample() -> MemorySample {
        var vmStats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)

        let kr = withUnsafeMutablePointer(to: &vmStats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, intPtr, &count)
            }
        }

        var appBytes: UInt64 = 0
        var wiredBytes: UInt64 = 0
        var compressedBytes: UInt64 = 0
        var cachedBytes: UInt64 = 0

        if kr == KERN_SUCCESS {
            let internalPages = UInt64(vmStats.internal_page_count)
            let purgeablePages = UInt64(vmStats.purgeable_count)
            let appPages = internalPages >= purgeablePages ? internalPages - purgeablePages : 0
            appBytes = appPages * pageSize
            wiredBytes = UInt64(vmStats.wire_count) * pageSize
            compressedBytes = UInt64(vmStats.compressor_page_count) * pageSize
            cachedBytes = (UInt64(vmStats.external_page_count) + purgeablePages) * pageSize
        }

        let usedBytes = min(appBytes + wiredBytes + compressedBytes, totalBytes)
        let accounted = usedBytes + cachedBytes
        let freeBytes = totalBytes > accounted ? totalBytes - accounted : 0

        // Swap usage
        var swap = xsw_usage()
        var swapSize = MemoryLayout<xsw_usage>.size
        var swapUsed: UInt64 = 0
        var swapTotal: UInt64 = 0
        if sysctlbyname("vm.swapusage", &swap, &swapSize, nil, 0) == 0 {
            swapUsed = swap.xsu_used
            swapTotal = swap.xsu_total
        }

        // Memory pressure level (1=normal, 2=warn, 4=critical)
        var pressure: Int32 = 1
        var pSize = MemoryLayout<Int32>.size
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &pressure, &pSize, nil, 0) != 0 {
            pressure = 1
        }

        // Kernel free memory percentage (0..100, matches `memory_pressure -Q` & Activity Monitor)
        var freeLevel: Int32 = -1
        var flSize = MemoryLayout<Int32>.size
        let pressurePercent: Double
        if sysctlbyname("kern.memorystatus_level", &freeLevel, &flSize, nil, 0) == 0 && freeLevel >= 0 && freeLevel <= 100 {
            pressurePercent = min(max(Double(100 - freeLevel), 0), 100)
        } else {
            pressurePercent = totalBytes > 0 ? min(max(Double(usedBytes) / Double(totalBytes) * 100.0, 0), 100) : 0
        }

        return MemorySample(
            totalBytes: totalBytes,
            usedBytes: usedBytes,
            appBytes: appBytes,
            wiredBytes: wiredBytes,
            compressedBytes: compressedBytes,
            cachedBytes: cachedBytes,
            freeBytes: freeBytes,
            swapUsedBytes: swapUsed,
            swapTotalBytes: swapTotal,
            pressureLevel: Int(pressure),
            pressurePercent: pressurePercent
        )
    }
}
