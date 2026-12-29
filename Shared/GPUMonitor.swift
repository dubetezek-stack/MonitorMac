import Foundation
import IOKit
import Metal

struct GPUSample: Sendable {
    let name: String
    let coreCount: Int
    let metalLabel: String
    let devicePercent: Double
    let rendererPercent: Double
    let tilerPercent: Double
    let memoryUsedBytes: UInt64
    let memoryAllocBytes: UInt64
}

final class GPUMonitor {
    private let cachedName: String
    private let cachedCoreCount: Int
    private let cachedMetalLabel: String

    init() {
        let info = Self.readStaticInfo()
        self.cachedName = info.name
        self.cachedCoreCount = info.coreCount
        self.cachedMetalLabel = info.metalLabel
    }

    private static func readStaticInfo() -> (name: String, coreCount: Int, metalLabel: String) {
        var name = "Apple GPU"
        var coreCount = 0

        if let device = MTLCreateSystemDefaultDevice() {
            name = device.name
        }

        var iter: io_iterator_t = 0
        if IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iter) == KERN_SUCCESS {
            defer { IOObjectRelease(iter) }
            var service = IOIteratorNext(iter)
            while service != 0 {
                defer { IOObjectRelease(service) }
                if let propsRef = IORegistryEntryCreateCFProperty(service, "gpu-core-count" as CFString, kCFAllocatorDefault, 0) {
                    if let num = propsRef.takeRetainedValue() as? NSNumber {
                        coreCount = max(coreCount, num.intValue)
                    }
                }
                if let modelRef = IORegistryEntryCreateCFProperty(service, "model" as CFString, kCFAllocatorDefault, 0) {
                    if let modelStr = modelRef.takeRetainedValue() as? String, !modelStr.isEmpty {
                        name = modelStr
                    }
                }
                service = IOIteratorNext(iter)
            }
        }

        let metalLabel = detectMetalLabel()
        return (name, coreCount, metalLabel)
    }

    private static func detectMetalLabel() -> String {
        let osVersion = ProcessInfo.processInfo.operatingSystemVersion
        if osVersion.majorVersion >= 26 {
            return "Metal 4"
        }
        if let device = MTLCreateSystemDefaultDevice(), device.supportsFamily(.metal3) {
            return "Metal 3"
        }
        return "Metal"
    }

    private static func numberValue(_ dict: [String: Any], key: String) -> Double {
        if let num = dict[key] as? NSNumber {
            return num.doubleValue
        }
        return 0
    }

    private static func uint64Value(_ dict: [String: Any], key: String) -> UInt64 {
        if let num = dict[key] as? NSNumber {
            return num.uint64Value
        }
        return 0
    }

    func sample() -> GPUSample {
        var devicePct: Double = 0
        var rendererPct: Double = 0
        var tilerPct: Double = 0
        var memInUse: UInt64 = 0
        var memAlloc: UInt64 = 0

        var iter: io_iterator_t = 0
        if IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iter) == KERN_SUCCESS {
            defer { IOObjectRelease(iter) }
            var service = IOIteratorNext(iter)
            while service != 0 {
                defer { IOObjectRelease(service) }
                if let statsRef = IORegistryEntryCreateCFProperty(service, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0),
                   let stats = statsRef.takeRetainedValue() as? [String: Any] {
                    let dev = Self.numberValue(stats, key: "Device Utilization %")
                    let ren = Self.numberValue(stats, key: "Renderer Utilization %")
                    let til = Self.numberValue(stats, key: "Tiler Utilization %")
                    let inUse = Self.uint64Value(stats, key: "In use system memory")
                    let alloc = Self.uint64Value(stats, key: "Alloc system memory")

                    devicePct = max(devicePct, dev)
                    rendererPct = max(rendererPct, ren)
                    tilerPct = max(tilerPct, til)
                    memInUse = max(memInUse, inUse)
                    memAlloc = max(memAlloc, alloc)
                }
                service = IOIteratorNext(iter)
            }
        }

        return GPUSample(
            name: cachedName,
            coreCount: cachedCoreCount,
            metalLabel: cachedMetalLabel,
            devicePercent: min(max(devicePct, 0), 100),
            rendererPercent: min(max(rendererPct, 0), 100),
            tilerPercent: min(max(tilerPct, 0), 100),
            memoryUsedBytes: memInUse,
            memoryAllocBytes: memAlloc
        )
    }
}
