import Foundation
import Darwin

struct CPUSample: Sendable {
    let chipName: String
    let osVersion: String
    let totalPercent: Double
    let cores: [CoreMetric]
    let tier0Name: String
    let tier1Name: String
    let tier0Count: Int
    let tier1Count: Int
    let uptimeSeconds: TimeInterval
    let loadAverage1: Double
    let loadAverage5: Double
    let loadAverage15: Double
}

final class CPUMonitor {
    struct Topology {
        let chipName: String
        let osVersion: String
        let totalCores: Int
        let tier0Name: String
        let tier1Name: String
        let tier0Count: Int
        let tier1Count: Int
        let tier0Prefix: String
        let tier1Prefix: String
    }

    let topology: Topology
    private var prevTicks: [(user: UInt64, system: UInt64, idle: UInt64, nice: UInt64)] = []
    private let lock = NSLock()

    init() {
        self.topology = Self.readTopology()
    }

    static func sysctlString(_ name: String) -> String? {
        var size: size_t = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buf = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buf, &size, nil, 0) == 0 else { return nil }
        return String(cString: buf).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func sysctlInt(_ name: String) -> Int? {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
        return Int(value)
    }

    private static func readTopology() -> Topology {
        let chip = sysctlString("machdep.cpu.brand_string") ?? "Apple Silicon"
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let osStr = "macOS \(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
        let total = max(sysctlInt("hw.logicalcpu") ?? sysctlInt("hw.ncpu") ?? ProcessInfo.processInfo.processorCount, 1)

        let rawT0Name = sysctlString("hw.perflevel0.name") ?? "Performance"
        let rawT0Count = sysctlInt("hw.perflevel0.logicalcpu") ?? 0
        let rawT1Name = sysctlString("hw.perflevel1.name") ?? ""
        let rawT1Count = sysctlInt("hw.perflevel1.logicalcpu") ?? 0

        if rawT0Count > 0 && rawT1Count > 0 && (rawT0Count + rawT1Count == total) {
            let p0 = String(rawT0Name.prefix(1)).uppercased()
            var p1 = String(rawT1Name.prefix(1)).uppercased()
            if p1 == p0 { p1 = "E" }
            return Topology(
                chipName: chip,
                osVersion: osStr,
                totalCores: total,
                tier0Name: rawT0Name,
                tier1Name: rawT1Name,
                tier0Count: rawT0Count,
                tier1Count: rawT1Count,
                tier0Prefix: p0,
                tier1Prefix: p1
            )
        } else {
            return Topology(
                chipName: chip,
                osVersion: osStr,
                totalCores: total,
                tier0Name: rawT0Name.isEmpty ? "Núcleos" : rawT0Name,
                tier1Name: "",
                tier0Count: total,
                tier1Count: 0,
                tier0Prefix: "C",
                tier1Prefix: ""
            )
        }
    }

    private static func readUptime() -> TimeInterval {
        var boottime = timeval()
        var size = MemoryLayout<timeval>.size
        var mib: [Int32] = [CTL_KERN, KERN_BOOTTIME]
        if sysctl(&mib, 2, &boottime, &size, nil, 0) == 0 && boottime.tv_sec > 0 {
            let now = Date().timeIntervalSince1970
            let boot = Double(boottime.tv_sec) + Double(boottime.tv_usec) / 1_000_000.0
            return max(now - boot, 0)
        }
        return ProcessInfo.processInfo.systemUptime
    }

    private static func readLoadAverage() -> (Double, Double, Double) {
        var avgs = [Double](repeating: 0, count: 3)
        let res = getloadavg(&avgs, 3)
        if res == 3 {
            return (avgs[0], avgs[1], avgs[2])
        }
        return (0, 0, 0)
    }

    func sample() -> CPUSample {
        lock.lock()
        defer { lock.unlock() }

        var numCPUs: natural_t = 0
        var cpuInfo: processor_info_array_t?
        var numCPUInfo: mach_msg_type_number_t = 0

        let kr = host_processor_info(
            mach_host_self(),
            PROCESSOR_CPU_LOAD_INFO,
            &numCPUs,
            &cpuInfo,
            &numCPUInfo
        )

        var currentTicks: [(user: UInt64, system: UInt64, idle: UInt64, nice: UInt64)] = []
        if kr == KERN_SUCCESS, let info = cpuInfo {
            defer {
                let size = vm_size_t(numCPUInfo) * vm_size_t(MemoryLayout<integer_t>.stride)
                vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), size)
            }
            let count = Int(numCPUs)
            currentTicks.reserveCapacity(count)
            for i in 0..<count {
                let base = Int(CPU_STATE_MAX) * i
                let user = UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_USER)]))
                let sys = UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_SYSTEM)]))
                let idle = UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_IDLE)]))
                let nice = UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_NICE)]))
                currentTicks.append((user, sys, idle, nice))
            }
        }

        var rawUsage = [Double](repeating: 0, count: currentTicks.count)
        var totalUsedDelta: UInt64 = 0
        var totalAllDelta: UInt64 = 0

        if prevTicks.count == currentTicks.count && !currentTicks.isEmpty {
            for i in 0..<currentTicks.count {
                let cur = currentTicks[i]
                let prev = prevTicks[i]
                let dUser = cur.user >= prev.user ? cur.user - prev.user : cur.user
                let dSys = cur.system >= prev.system ? cur.system - prev.system : cur.system
                let dIdle = cur.idle >= prev.idle ? cur.idle - prev.idle : cur.idle
                let dNice = cur.nice >= prev.nice ? cur.nice - prev.nice : cur.nice
                let used = dUser + dSys + dNice
                let total = used + dIdle
                if total > 0 {
                    rawUsage[i] = min(max(Double(used) / Double(total) * 100.0, 0), 100)
                    totalUsedDelta += used
                    totalAllDelta += total
                }
            }
        }

        prevTicks = currentTicks

        let totalPercent: Double = totalAllDelta > 0
            ? min(max(Double(totalUsedDelta) / Double(totalAllDelta) * 100.0, 0), 100)
            : 0

        // On Apple Silicon (verified on M5 Pro via IODeviceTree cluster-type),
        // host_processor_info lists lower-tier cores (perflevel1) first and
        // highest-tier cores (perflevel0) last.
        var cores: [CoreMetric] = []
        cores.reserveCapacity(rawUsage.count)

        if topology.tier1Count > 0 && rawUsage.count == topology.tier0Count + topology.tier1Count {
            // Tier 0 (highest, e.g. Super) sits at raw indices tier1Count ..< total
            for localIdx in 0..<topology.tier0Count {
                let rawIdx = topology.tier1Count + localIdx
                let short = "\(topology.tier0Prefix)\(localIdx)"
                cores.append(CoreMetric(
                    rawIndex: rawIdx,
                    tierIndex: 0,
                    localIndex: localIdx,
                    label: "Núcleo \(short)",
                    shortLabel: short,
                    usagePercent: rawUsage[rawIdx]
                ))
            }
            // Tier 1 (second, e.g. Performance) sits at raw indices 0 ..< tier1Count
            for localIdx in 0..<topology.tier1Count {
                let rawIdx = localIdx
                let short = "\(topology.tier1Prefix)\(localIdx)"
                cores.append(CoreMetric(
                    rawIndex: rawIdx,
                    tierIndex: 1,
                    localIndex: localIdx,
                    label: "Núcleo \(short)",
                    shortLabel: short,
                    usagePercent: rawUsage[rawIdx]
                ))
            }
        } else {
            for i in 0..<rawUsage.count {
                let short = "\(topology.tier0Prefix)\(i)"
                cores.append(CoreMetric(
                    rawIndex: i,
                    tierIndex: 0,
                    localIndex: i,
                    label: "Núcleo \(short)",
                    shortLabel: short,
                    usagePercent: rawUsage[i]
                ))
            }
        }

        let load = Self.readLoadAverage()
        return CPUSample(
            chipName: topology.chipName,
            osVersion: topology.osVersion,
            totalPercent: totalPercent,
            cores: cores,
            tier0Name: topology.tier0Name,
            tier1Name: topology.tier1Name,
            tier0Count: topology.tier0Count,
            tier1Count: topology.tier1Count,
            uptimeSeconds: Self.readUptime(),
            loadAverage1: load.0,
            loadAverage5: load.1,
            loadAverage15: load.2
        )
    }
}
