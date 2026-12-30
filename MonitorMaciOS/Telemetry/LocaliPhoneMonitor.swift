import Foundation
import UIKit
import Metal
import Darwin

struct LocaliPhoneHardwareSpecs: Sendable {
    let modelIdentifier: String
    let modelName: String
    let cpuModelName: String
    let gpuModelName: String
    let gpuCoreCount: Int
}

enum LocaliPhoneHardware {
    static let current: LocaliPhoneHardwareSpecs = {
        var size = 0
        sysctlbyname("hw.machine", nil, &size, nil, 0)
        var modelID = "iPhone"
        if size > 0 {
            var buf = [CChar](repeating: 0, count: size)
            sysctlbyname("hw.machine", &buf, &size, nil, 0)
            modelID = String(cString: buf)
        }
        return specs(for: modelID, metalName: MTLCreateSystemDefaultDevice()?.name)
    }()

    static func specs(for identifier: String, metalName: String? = nil) -> LocaliPhoneHardwareSpecs {
        let table: [String: (model: String, cpu: String, gpu: String, gpuCores: Int)] = [
            // iPhone 17 / Air
            "iPhone18,1": ("iPhone 17 Pro", "Apple A19 Pro", "Apple A19 Pro GPU", 6),
            "iPhone18,2": ("iPhone 17 Pro Max", "Apple A19 Pro", "Apple A19 Pro GPU", 6),
            "iPhone18,3": ("iPhone 17", "Apple A19", "Apple A19 GPU", 5),
            "iPhone18,4": ("iPhone Air", "Apple A19 Pro", "Apple A19 Pro GPU", 5),
            // iPhone 16
            "iPhone17,1": ("iPhone 16 Pro", "Apple A18 Pro", "Apple A18 Pro GPU", 6),
            "iPhone17,2": ("iPhone 16 Pro Max", "Apple A18 Pro", "Apple A18 Pro GPU", 6),
            "iPhone17,3": ("iPhone 16", "Apple A18", "Apple A18 GPU", 5),
            "iPhone17,4": ("iPhone 16 Plus", "Apple A18", "Apple A18 GPU", 5),
            "iPhone17,5": ("iPhone 16e", "Apple A18", "Apple A18 GPU", 4),
            // iPhone 15
            "iPhone16,1": ("iPhone 15 Pro", "Apple A17 Pro", "Apple A17 Pro GPU", 6),
            "iPhone16,2": ("iPhone 15 Pro Max", "Apple A17 Pro", "Apple A17 Pro GPU", 6),
            "iPhone15,4": ("iPhone 15", "Apple A16 Bionic", "Apple A16 Bionic GPU", 5),
            "iPhone15,5": ("iPhone 15 Plus", "Apple A16 Bionic", "Apple A16 Bionic GPU", 5),
            // iPhone 14
            "iPhone15,2": ("iPhone 14 Pro", "Apple A16 Bionic", "Apple A16 Bionic GPU", 5),
            "iPhone15,3": ("iPhone 14 Pro Max", "Apple A16 Bionic", "Apple A16 Bionic GPU", 5),
            "iPhone14,7": ("iPhone 14", "Apple A15 Bionic", "Apple A15 Bionic GPU", 5),
            "iPhone14,8": ("iPhone 14 Plus", "Apple A15 Bionic", "Apple A15 Bionic GPU", 5),
            // iPhone 13 / SE 3
            "iPhone14,2": ("iPhone 13 Pro", "Apple A15 Bionic", "Apple A15 Bionic GPU", 5),
            "iPhone14,3": ("iPhone 13 Pro Max", "Apple A15 Bionic", "Apple A15 Bionic GPU", 5),
            "iPhone14,4": ("iPhone 13 mini", "Apple A15 Bionic", "Apple A15 Bionic GPU", 4),
            "iPhone14,5": ("iPhone 13", "Apple A15 Bionic", "Apple A15 Bionic GPU", 4),
            "iPhone14,6": ("iPhone SE (3ª ger.)", "Apple A15 Bionic", "Apple A15 Bionic GPU", 4),
        ]
        if let entry = table[identifier] {
            return LocaliPhoneHardwareSpecs(
                modelIdentifier: identifier,
                modelName: entry.model,
                cpuModelName: entry.cpu,
                gpuModelName: entry.gpu,
                gpuCoreCount: entry.gpuCores
            )
        }
        let fallbackGPU = (metalName?.isEmpty == false) ? metalName! : "Apple GPU"
        let fallbackCPU = (metalName?.isEmpty == false)
            ? metalName!.replacingOccurrences(of: " GPU", with: "")
            : "Apple Silicon"
        return LocaliPhoneHardwareSpecs(
            modelIdentifier: identifier,
            modelName: identifier,
            cpuModelName: fallbackCPU,
            gpuModelName: fallbackGPU,
            gpuCoreCount: 0
        )
    }
}

struct LocaliPhoneSnapshot: Sendable {
    let timestamp: Date
    let deviceName: String
    let modelIdentifier: String
    let modelName: String
    let cpuModelName: String
    let deviceKind: String
    let osVersion: String
    let uptimeSeconds: TimeInterval
    let maxFPS: Int

    // CPU
    let cpuTotalPercent: Double
    let cpuCores: [CoreMetric]
    let tier0Name: String
    let tier1Name: String
    let tier0Count: Int
    let tier1Count: Int
    let loadAverage1: Double
    let loadAverage5: Double
    let loadAverage15: Double

    // Memory
    let memoryTotalBytes: UInt64
    let memoryUsedBytes: UInt64
    let memoryAppBytes: UInt64
    let memoryWiredBytes: UInt64
    let memoryCompressedBytes: UInt64
    let memoryCachedBytes: UInt64
    let memoryFreeBytes: UInt64
    let appAvailableBytes: UInt64
    let memoryPressureLevel: Int // 1=normal, 2=warn, 4=critical
    let memoryPressurePercent: Double

    // GPU / Metal
    let gpuName: String
    let gpuCoreCount: Int
    let gpuRecommendedMaxBytes: UInt64
    let gpuAllocatedBytes: UInt64
    let gpuHasUnifiedMemory: Bool

    // Thermal & Battery
    let thermalStateLevel: Int
    let thermalStateLabel: String
    let batteryPercent: Double?
    let batteryStateLabel: String
    let isLowPowerModeEnabled: Bool

    // Storage
    let diskTotalBytes: UInt64
    let diskFreeBytes: UInt64
    let diskUsedBytes: UInt64

    // Network
    let netDownBytesPerSec: Double
    let netUpBytesPerSec: Double
    let sessionDownBytes: UInt64
    let sessionUpBytes: UInt64
    let netInterfaceName: String
    let ipv4Address: String

    var memoryUsedPercent: Double {
        guard memoryTotalBytes > 0 else { return 0 }
        return min(max(Double(memoryUsedBytes) / Double(memoryTotalBytes) * 100.0, 0), 100)
    }

    var diskUsedPercent: Double {
        guard diskTotalBytes > 0 else { return 0 }
        return min(max(Double(diskUsedBytes) / Double(diskTotalBytes) * 100.0, 0), 100)
    }
}

private final class LocaliPhoneMonitor {
    private var prevCoreTicks: [(user: UInt64, system: UInt64, idle: UInt64, nice: UInt64)] = []
    private var prevNetIn: UInt64?
    private var prevNetOut: UInt64?
    private var prevNetTime: TimeInterval?
    private var sessionNetIn: UInt64 = 0
    private var sessionNetOut: UInt64 = 0

    private let totalMemory: UInt64 = ProcessInfo.processInfo.physicalMemory
    private let pageSize: UInt64
    private let perfCount: Int
    private let effCount: Int
    private let modelID: String
    private let hardwareSpecs: LocaliPhoneHardwareSpecs
    private let metalDevice: MTLDevice?

    init() {
        var ps: vm_size_t = 0
        if host_page_size(mach_host_self(), &ps) == KERN_SUCCESS && ps > 0 {
            self.pageSize = UInt64(ps)
        } else {
            self.pageSize = 16384
        }

        let p0 = Self.sysctlInt("hw.perflevel0.physicalcpu")
        let p1 = Self.sysctlInt("hw.perflevel1.physicalcpu")
        let total = ProcessInfo.processInfo.processorCount
        if p0 > 0 && p1 > 0 && (p0 + p1) == total {
            self.perfCount = p0
            self.effCount = p1
        } else {
            self.perfCount = max(1, min(2, total))
            self.effCount = max(0, total - self.perfCount)
        }

        let metal = MTLCreateSystemDefaultDevice()
        self.metalDevice = metal
        let specs = LocaliPhoneHardware.current
        self.modelID = specs.modelIdentifier
        self.hardwareSpecs = specs
    }

    private static func sysctlInt(_ name: String) -> Int {
        var val: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname(name, &val, &size, nil, 0) == 0 ? Int(val) : 0
    }

    @MainActor
    func sample() -> LocaliPhoneSnapshot {
        let device = UIDevice.current
        if !device.isBatteryMonitoringEnabled {
            device.isBatteryMonitoringEnabled = true
        }
        let deviceName = device.name
        let osVer = "iOS \(device.systemVersion)"
        let maxFPS = UIScreen.main.maximumFramesPerSecond

        let batLevel: Double? = device.batteryLevel >= 0 ? Double(device.batteryLevel * 100.0) : nil
        let batState: String = {
            switch device.batteryState {
            case .charging: return "Carregando"
            case .full: return "Carregada"
            case .unplugged: return "Na bateria"
            default: return "—"
            }
        }()

        let cpu = sampleCPU()
        let mem = sampleMemory()
        let disk = sampleDisk()
        let net = sampleNetwork()

        let pi = ProcessInfo.processInfo
        let tState = pi.thermalState.rawValue
        let tLabel: String = {
            switch tState {
            case 0: return "Normal"
            case 1: return "Moderado"
            case 2: return "Alto"
            case 3: return "Crítico"
            default: return "Normal"
            }
        }()

        let gpuName = (hardwareSpecs.gpuModelName.isEmpty == false)
            ? hardwareSpecs.gpuModelName
            : (metalDevice?.name ?? "Apple GPU")
        let recMax = metalDevice.map { UInt64($0.recommendedMaxWorkingSetSize) } ?? 0
        let curAlloc = metalDevice.map { UInt64($0.currentAllocatedSize) } ?? 0
        let unified = metalDevice?.hasUnifiedMemory ?? true
        let kind = device.userInterfaceIdiom == .pad ? "ipad" : "iphone"

        return LocaliPhoneSnapshot(
            timestamp: Date(),
            deviceName: deviceName,
            modelIdentifier: modelID,
            modelName: hardwareSpecs.modelName,
            cpuModelName: hardwareSpecs.cpuModelName,
            deviceKind: kind,
            osVersion: osVer,
            uptimeSeconds: pi.systemUptime,
            maxFPS: maxFPS,
            cpuTotalPercent: cpu.total,
            cpuCores: cpu.cores,
            tier0Name: "Performance",
            tier1Name: "Eficiência",
            tier0Count: perfCount,
            tier1Count: effCount,
            loadAverage1: cpu.l1,
            loadAverage5: cpu.l5,
            loadAverage15: cpu.l15,
            memoryTotalBytes: totalMemory,
            memoryUsedBytes: mem.used,
            memoryAppBytes: mem.app,
            memoryWiredBytes: mem.wired,
            memoryCompressedBytes: mem.compressed,
            memoryCachedBytes: mem.cached,
            memoryFreeBytes: mem.free,
            appAvailableBytes: mem.appAvail,
            memoryPressureLevel: mem.pressureLevel,
            memoryPressurePercent: mem.pressurePercent,
            gpuName: gpuName,
            gpuCoreCount: hardwareSpecs.gpuCoreCount,
            gpuRecommendedMaxBytes: recMax,
            gpuAllocatedBytes: curAlloc,
            gpuHasUnifiedMemory: unified,
            thermalStateLevel: tState,
            thermalStateLabel: tLabel,
            batteryPercent: batLevel,
            batteryStateLabel: batState,
            isLowPowerModeEnabled: pi.isLowPowerModeEnabled,
            diskTotalBytes: disk.total,
            diskFreeBytes: disk.free,
            diskUsedBytes: disk.used,
            netDownBytesPerSec: net.downRate,
            netUpBytesPerSec: net.upRate,
            sessionDownBytes: sessionNetIn,
            sessionUpBytes: sessionNetOut,
            netInterfaceName: net.ifaceName,
            ipv4Address: net.ipv4
        )
    }

    private func sampleCPU() -> (total: Double, cores: [CoreMetric], l1: Double, l5: Double, l15: Double) {
        var numCPUs: natural_t = 0
        var cpuInfoPtr: processor_info_array_t?
        var numCPUInfo: mach_msg_type_number_t = 0

        let kr = host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &numCPUs, &cpuInfoPtr, &numCPUInfo)
        var coreMetrics: [CoreMetric] = []
        var totalPct = 0.0

        if kr == KERN_SUCCESS, let info = cpuInfoPtr {
            defer {
                let bytes = vm_size_t(numCPUInfo) * vm_size_t(MemoryLayout<integer_t>.stride)
                vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), bytes)
            }

            let count = Int(numCPUs)
            var currentTicks: [(user: UInt64, system: UInt64, idle: UInt64, nice: UInt64)] = []
            currentTicks.reserveCapacity(count)

            var pcts: [Double] = []
            pcts.reserveCapacity(count)

            for i in 0..<count {
                let base = i * Int(CPU_STATE_MAX)
                let u = UInt64(bitPattern: Int64(info[base + Int(CPU_STATE_USER)]))
                let s = UInt64(bitPattern: Int64(info[base + Int(CPU_STATE_SYSTEM)]))
                let id = UInt64(bitPattern: Int64(info[base + Int(CPU_STATE_IDLE)]))
                let n = UInt64(bitPattern: Int64(info[base + Int(CPU_STATE_NICE)]))
                currentTicks.append((u, s, id, n))

                if i < prevCoreTicks.count {
                    let prev = prevCoreTicks[i]
                    let du = u >= prev.user ? u - prev.user : 0
                    let ds = s >= prev.system ? s - prev.system : 0
                    let did = id >= prev.idle ? id - prev.idle : 0
                    let dn = n >= prev.nice ? n - prev.nice : 0
                    let busy = du + ds + dn
                    let sum = busy + did
                    pcts.append(sum > 0 ? min(max(Double(busy) / Double(sum) * 100.0, 0), 100) : 0)
                } else {
                    pcts.append(0)
                }
            }
            prevCoreTicks = currentTicks

            if !pcts.isEmpty {
                totalPct = pcts.reduce(0, +) / Double(pcts.count)
            }

            // On Apple Silicon iPhones, lower-tier (E) cores appear first and P cores last
            let split = min(effCount, count)
            for i in 0..<count {
                let isPerf = i >= split
                if isPerf {
                    let localIdx = i - split
                    coreMetrics.append(CoreMetric(
                        rawIndex: i,
                        tierIndex: 0,
                        localIndex: localIdx,
                        label: "Núcleo P\(localIdx)",
                        shortLabel: "P\(localIdx)",
                        usagePercent: pcts[i]
                    ))
                } else {
                    coreMetrics.append(CoreMetric(
                        rawIndex: i,
                        tierIndex: 1,
                        localIndex: i,
                        label: "Núcleo E\(i)",
                        shortLabel: "E\(i)",
                        usagePercent: pcts[i]
                    ))
                }
            }
            coreMetrics.sort {
                if $0.tierIndex != $1.tierIndex { return $0.tierIndex < $1.tierIndex }
                return $0.localIndex < $1.localIndex
            }
        }

        var loads = [Double](repeating: 0, count: 3)
        _ = getloadavg(&loads, 3)
        return (totalPct, coreMetrics, loads[0], loads[1], loads[2])
    }

    private func sampleMemory() -> (
        used: UInt64, app: UInt64, wired: UInt64, compressed: UInt64,
        cached: UInt64, free: UInt64, appAvail: UInt64, pressureLevel: Int, pressurePercent: Double
    ) {
        var vmStats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let kr = withUnsafeMutablePointer(to: &vmStats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, intPtr, &count)
            }
        }

        var appBytes: UInt64 = 0
        var wiredBytes: UInt64 = 0
        var compBytes: UInt64 = 0
        var cachedBytes: UInt64 = 0
        if kr == KERN_SUCCESS {
            let internalPages = UInt64(vmStats.internal_page_count)
            let purgeable = UInt64(vmStats.purgeable_count)
            let appPages = internalPages >= purgeable ? internalPages - purgeable : 0
            appBytes = appPages * pageSize
            wiredBytes = UInt64(vmStats.wire_count) * pageSize
            compBytes = UInt64(vmStats.compressor_page_count) * pageSize
            cachedBytes = (UInt64(vmStats.external_page_count) + purgeable) * pageSize
        }

        let used = min(appBytes + wiredBytes + compBytes, totalMemory)
        let accounted = used + cachedBytes
        let free = totalMemory > accounted ? totalMemory - accounted : 0
        let appAvail = UInt64(os_proc_available_memory())

        let usedRatio = totalMemory > 0 ? Double(used) / Double(totalMemory) : 0
        let pressurePct = min(max(usedRatio * 100.0, 0), 100)
        let level: Int = {
            if appAvail > 0 && appAvail < 350 * 1_048_576 { return 4 }
            if usedRatio >= 0.85 { return 4 }
            if usedRatio >= 0.70 || (appAvail > 0 && appAvail < 900 * 1_048_576) { return 2 }
            return 1
        }()

        return (used, appBytes, wiredBytes, compBytes, cachedBytes, free, appAvail, level, pressurePct)
    }

    private func sampleDisk() -> (total: UInt64, free: UInt64, used: UInt64) {
        let url = URL(fileURLWithPath: NSHomeDirectory())
        let vals = try? url.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey])
        let total = UInt64(vals?.volumeTotalCapacity ?? 0)
        let free = UInt64(max(vals?.volumeAvailableCapacityForImportantUsage ?? 0, 0))
        let used = total > free ? total - free : 0
        return (total, free, used)
    }

    private func sampleNetwork() -> (downRate: Double, upRate: Double, ifaceName: String, ipv4: String) {
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPtr) == 0, let first = ifaddrPtr else {
            return (0, 0, "Wi-Fi", "—")
        }
        defer { freeifaddrs(ifaddrPtr) }

        var totalIn: UInt64 = 0
        var totalOut: UInt64 = 0
        var activeName = "Wi-Fi"
        var ipv4 = "—"

        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let current = ptr {
            let ifa = current.pointee
            let name = String(cString: ifa.ifa_name)
            let flags = Int32(ifa.ifa_flags)
            let isUp = (flags & IFF_UP) != 0 && (flags & IFF_RUNNING) != 0 && (flags & IFF_LOOPBACK) == 0
            if isUp, let addr = ifa.ifa_addr {
                if name.hasPrefix("en") || name.hasPrefix("pdp_ip") {
                    if addr.pointee.sa_family == UInt8(AF_LINK), let data = ifa.ifa_data {
                        let ifData = data.assumingMemoryBound(to: if_data.self).pointee
                        totalIn &+= UInt64(ifData.ifi_ibytes)
                        totalOut &+= UInt64(ifData.ifi_obytes)
                    } else if addr.pointee.sa_family == UInt8(AF_INET) {
                        var buf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                        if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &buf, socklen_t(buf.count), nil, 0, NI_NUMERICHOST) == 0 {
                            let ip = String(cString: buf)
                            if ipv4 == "—" || name == "en0" {
                                ipv4 = ip
                                activeName = name.hasPrefix("pdp_ip") ? "Celular" : "Wi-Fi"
                            }
                        }
                    }
                }
            }
            ptr = ifa.ifa_next
        }

        let now = ProcessInfo.processInfo.systemUptime
        var downRate = 0.0
        var upRate = 0.0
        if let pIn = prevNetIn, let pOut = prevNetOut, let pt = prevNetTime {
            let dt = max(now - pt, 0.2)
            let dIn = totalIn >= pIn ? totalIn - pIn : 0
            let dOut = totalOut >= pOut ? totalOut - pOut : 0
            sessionNetIn &+= dIn
            sessionNetOut &+= dOut
            downRate = Double(dIn) / dt
            upRate = Double(dOut) / dt
        }
        prevNetIn = totalIn
        prevNetOut = totalOut
        prevNetTime = now

        return (downRate, upRate, activeName, ipv4)
    }
}

@MainActor
final class LocaliPhoneStore: ObservableObject {
    static let shared = LocaliPhoneStore()
    static let historyLength = 60

    private(set) var snapshot: LocaliPhoneSnapshot?
    private(set) var cpuTotalHistory: [Double] = Array(repeating: 0, count: historyLength)
    private(set) var cpuCoreHistory: [[Double]] = []
    private(set) var memoryHistory: [Double] = Array(repeating: 0, count: historyLength)
    private(set) var memoryPressureHistory: [MemoryPressurePoint] = Array(
        repeating: MemoryPressurePoint(percent: 0, level: 1),
        count: historyLength
    )
    private(set) var thermalHistory: [Double] = Array(repeating: 20, count: historyLength)
    private(set) var batteryHistory: [Double] = Array(repeating: 0, count: historyLength)
    private(set) var netDownHistory: [Double] = Array(repeating: 0, count: historyLength)
    private(set) var netUpHistory: [Double] = Array(repeating: 0, count: historyLength)

    @Published var refreshInterval: TimeInterval = 1.0 {
        didSet {
            if timerTask != nil {
                stop()
                start()
            }
        }
    }

    private let monitor = LocaliPhoneMonitor()
    private var timerTask: Task<Void, Never>?
    private let packetLock = NSLock()
    nonisolated(unsafe) private var latestPacket: RemoteTelemetryPacket?

    private init() {}

    nonisolated func currentRemotePacket() -> RemoteTelemetryPacket? {
        packetLock.lock()
        defer { packetLock.unlock() }
        return latestPacket
    }

    func currentHostInfo(port: UInt16, pinRequired: Bool) -> RemoteHostInfo {
        let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.6.1"
        let specs = LocaliPhoneHardware.current
        let snap = snapshot
        let kind = snap?.deviceKind ?? (UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone")
        return RemoteHostInfo(
            protocolVersion: 1,
            hostName: snap?.deviceName ?? UIDevice.current.name,
            chipName: snap?.cpuModelName ?? specs.cpuModelName,
            osVersion: snap?.osVersion ?? "iOS \(UIDevice.current.systemVersion)",
            appVersion: appVersion,
            cpuCores: snap?.cpuCores.count ?? ProcessInfo.processInfo.processorCount,
            gpuCores: snap?.gpuCoreCount ?? specs.gpuCoreCount,
            memoryGB: Double(snap?.memoryTotalBytes ?? ProcessInfo.processInfo.physicalMemory) / 1_073_741_824.0,
            pinRequired: pinRequired,
            deviceKind: kind,
            deviceModel: snap?.modelName ?? specs.modelName
        )
    }

    func start() {
        guard timerTask == nil else { return }
        timerTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                self.sampleOnce()
                let ns = UInt64(max(self.refreshInterval, 0.5) * 1_000_000_000)
                try? await Task.sleep(nanoseconds: ns)
            }
        }
    }

    func stop() {
        timerTask?.cancel()
        timerTask = nil
    }

    private func append(_ arr: inout [Double], _ v: Double) {
        arr.append(v)
        if arr.count > Self.historyLength {
            arr.removeFirst(arr.count - Self.historyLength)
        }
    }

    private func sampleOnce() {
        let s = monitor.sample()
        objectWillChange.send()
        snapshot = s

        append(&cpuTotalHistory, s.cpuTotalPercent)
        if cpuCoreHistory.count != s.cpuCores.count {
            cpuCoreHistory = Array(repeating: Array(repeating: 0, count: Self.historyLength), count: s.cpuCores.count)
        }
        for (i, core) in s.cpuCores.enumerated() {
            append(&cpuCoreHistory[i], core.usagePercent)
        }

        append(&memoryHistory, s.memoryUsedPercent)
        memoryPressureHistory.append(MemoryPressurePoint(percent: s.memoryPressurePercent, level: s.memoryPressureLevel))
        if memoryPressureHistory.count > Self.historyLength {
            memoryPressureHistory.removeFirst(memoryPressureHistory.count - Self.historyLength)
        }

        let thermalPct: Double = {
            switch s.thermalStateLevel {
            case 0: return 20
            case 1: return 50
            case 2: return 80
            default: return 100
            }
        }()
        append(&thermalHistory, thermalPct)
        if let bp = s.batteryPercent {
            append(&batteryHistory, bp)
        }
        append(&netDownHistory, s.netDownBytesPerSec * 8.0 / 1_000_000.0)
        append(&netUpHistory, s.netUpBytesPerSec * 8.0 / 1_000_000.0)

        packetLock.lock()
        let needsFirstPacket = (latestPacket == nil)
        packetLock.unlock()

        if IOSRemoteServer.shared.isServerRunningFlag || needsFirstPacket {
            let appVer = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.6.1"
            let telSnap = TelemetrySnapshot(
                timestamp: s.timestamp,
                chipName: s.cpuModelName,
                osVersion: s.osVersion,
                hostName: s.deviceName,
                deviceKind: s.deviceKind,
                deviceModel: s.modelName,
                cpuTotalPercent: s.cpuTotalPercent,
                cpuCores: s.cpuCores,
                cpuTier0Name: s.tier0Name,
                cpuTier1Name: s.tier1Name,
                cpuTier0Count: s.tier0Count,
                cpuTier1Count: s.tier1Count,
                uptimeSeconds: s.uptimeSeconds,
                loadAverage1: s.loadAverage1,
                loadAverage5: s.loadAverage5,
                loadAverage15: s.loadAverage15,
                processCount: 0,
                threadCount: 0,
                gpuName: s.gpuName,
                gpuCoreCount: s.gpuCoreCount,
                gpuMetalLabel: "Metal",
                gpuDevicePercent: 0,
                gpuRendererPercent: 0,
                gpuTilerPercent: 0,
                gpuMemoryUsedBytes: s.gpuAllocatedBytes,
                gpuMemoryAllocBytes: s.gpuRecommendedMaxBytes,
                memoryTotalBytes: s.memoryTotalBytes,
                memoryUsedBytes: s.memoryUsedBytes,
                memoryAppBytes: s.memoryAppBytes,
                memoryWiredBytes: s.memoryWiredBytes,
                memoryCompressedBytes: s.memoryCompressedBytes,
                memoryCachedBytes: s.memoryCachedBytes,
                memoryFreeBytes: s.memoryFreeBytes,
                swapUsedBytes: 0,
                swapTotalBytes: 0,
                memoryPressureLevel: s.memoryPressureLevel,
                memoryPressurePercent: s.memoryPressurePercent,
                cpuTempC: nil,
                cpuPeakTempC: nil,
                gpuTempC: nil,
                gpuPeakTempC: nil,
                socTempC: nil,
                ssdTempC: nil,
                batteryTempC: nil,
                chassisTempC: nil,
                fans: [],
                thermalStateLevel: s.thermalStateLevel,
                batteryPercent: s.batteryPercent,
                batteryStateLabel: s.batteryStateLabel,
                diskReadBytesPerSec: 0,
                diskWriteBytesPerSec: 0,
                diskTotalBytes: s.diskTotalBytes,
                diskFreeBytes: s.diskFreeBytes,
                netDownBytesPerSec: s.netDownBytesPerSec,
                netUpBytesPerSec: s.netUpBytesPerSec,
                netInterfaceName: s.netInterfaceName
            )

            let zeros = Array(repeating: 0.0, count: Self.historyLength)
            let packet = RemoteTelemetryPacket(
                protocolVersion: 1,
                appVersion: appVer,
                snapshot: telSnap,
                diskDetail: RemoteDiskDetail(
                    readBytesPerSec: 0,
                    writeBytesPerSec: 0,
                    readIOPS: 0,
                    writeIOPS: 0,
                    totalBytes: s.diskTotalBytes,
                    freeBytes: s.diskFreeBytes,
                    usedBytes: s.diskUsedBytes,
                    totalReadBytes: 0,
                    totalWriteBytes: 0
                ),
                netDetail: RemoteNetworkDetail(
                    downBytesPerSec: s.netDownBytesPerSec,
                    upBytesPerSec: s.netUpBytesPerSec,
                    sessionDownBytes: s.sessionDownBytes,
                    sessionUpBytes: s.sessionUpBytes,
                    interfaceName: s.netInterfaceName,
                    displayName: s.netInterfaceName,
                    ipv4Address: s.ipv4Address
                ),
                thermalSource: "iOS thermalState (\(s.thermalStateLabel))",
                processes: [],
                history: RemoteHistoryBundle(
                    cpuTotal: cpuTotalHistory,
                    cpuCores: cpuCoreHistory,
                    gpuDevice: zeros,
                    gpuRenderer: zeros,
                    gpuTiler: zeros,
                    gpuMemory: zeros,
                    memory: memoryHistory,
                    memoryPressure: memoryPressureHistory,
                    cpuTemp: zeros,
                    gpuTemp: zeros,
                    cpuPower: zeros,
                    gpuPower: zeros,
                    systemPower: zeros,
                    diskRead: zeros,
                    diskWrite: zeros,
                    netDown: netDownHistory,
                    netUp: netUpHistory,
                    fanRPM: []
                )
            )
            packetLock.lock()
            latestPacket = packet
            packetLock.unlock()
        }
    }
}
