import Foundation
import Combine
import WidgetKit

@MainActor
final class SystemMonitorStore: ObservableObject {
    static let historyLength = 60

    @Published private(set) var snapshot: TelemetrySnapshot?
    @Published private(set) var thermalDetail: ThermalSnapshot = ThermalSnapshot()
    @Published private(set) var diskDetail: DiskSample?
    @Published private(set) var netDetail: NetworkSample?
    @Published private(set) var processes: [ProcessMetric] = []

    // Ring buffers (60 points)
    @Published private(set) var cpuTotalHistory: [Double] = Array(repeating: 0, count: historyLength)
    @Published private(set) var cpuCoreHistory: [[Double]] = []
    @Published private(set) var gpuDeviceHistory: [Double] = Array(repeating: 0, count: historyLength)
    @Published private(set) var gpuRendererHistory: [Double] = Array(repeating: 0, count: historyLength)
    @Published private(set) var gpuTilerHistory: [Double] = Array(repeating: 0, count: historyLength)
    @Published private(set) var gpuMemoryHistory: [Double] = Array(repeating: 0, count: historyLength)
    @Published private(set) var memoryHistory: [Double] = Array(repeating: 0, count: historyLength)
    @Published private(set) var cpuTempHistory: [Double] = Array(repeating: 0, count: historyLength)
    @Published private(set) var gpuTempHistory: [Double] = Array(repeating: 0, count: historyLength)
    @Published private(set) var diskReadHistory: [Double] = Array(repeating: 0, count: historyLength)
    @Published private(set) var diskWriteHistory: [Double] = Array(repeating: 0, count: historyLength)
    @Published private(set) var netDownHistory: [Double] = Array(repeating: 0, count: historyLength)
    @Published private(set) var netUpHistory: [Double] = Array(repeating: 0, count: historyLength)

    @Published var refreshInterval: TimeInterval = 1.0 {
        didSet {
            restartTimer()
        }
    }

    private let cpuMonitor = CPUMonitor()
    private let gpuMonitor = GPUMonitor()
    private let memoryMonitor = MemoryMonitor()
    private let thermalMonitor = ThermalMonitor()
    private let diskMonitor = DiskMonitor()
    private let networkMonitor = NetworkMonitor()
    private let processMonitor = ProcessMonitor()

    private let samplingQueue = DispatchQueue(label: "com.monitormac.sampling", qos: .userInitiated)
    private var timer: DispatchSourceTimer?
    private var lastSharedSaveTime: TimeInterval = 0
    private var lastWidgetReloadTime: TimeInterval = 0
    private var hasStarted = false

    init() {
        let coreCount = cpuMonitor.topology.totalCores
        self.cpuCoreHistory = Array(repeating: Array(repeating: 0, count: Self.historyLength), count: coreCount)
    }

    func start() {
        guard !hasStarted else { return }
        hasStarted = true
        // Prime delta monitors immediately
        samplingQueue.async { [weak self] in
            self?.sampleOnce()
        }
        restartTimer()
    }

    func stop() {
        timer?.cancel()
        timer = nil
        hasStarted = false
    }

    private func restartTimer() {
        timer?.cancel()
        let t = DispatchSource.makeTimerSource(queue: samplingQueue)
        let interval = max(refreshInterval, 0.25)
        t.schedule(deadline: .now() + interval, repeating: interval, leeway: .milliseconds(50))
        t.setEventHandler { [weak self] in
            self?.sampleOnce()
        }
        t.resume()
        timer = t
    }

    private func appendHistory(_ array: inout [Double], value: Double) {
        array.append(value)
        if array.count > Self.historyLength {
            array.removeFirst(array.count - Self.historyLength)
        }
    }

    nonisolated private func sampleOnce() {
        let cpu = cpuMonitor.sample()
        let gpu = gpuMonitor.sample()
        let mem = memoryMonitor.sample()
        let thermal = thermalMonitor.sample()
        let disk = diskMonitor.sample()
        let net = networkMonitor.sample()
        let procSnap = processMonitor.sample(limit: 200)

        let snap = TelemetrySnapshot(
            timestamp: Date(),
            chipName: cpu.chipName,
            osVersion: cpu.osVersion,
            cpuTotalPercent: cpu.totalPercent,
            cpuCores: cpu.cores,
            cpuTier0Name: cpu.tier0Name,
            cpuTier1Name: cpu.tier1Name,
            cpuTier0Count: cpu.tier0Count,
            cpuTier1Count: cpu.tier1Count,
            uptimeSeconds: cpu.uptimeSeconds,
            loadAverage1: cpu.loadAverage1,
            loadAverage5: cpu.loadAverage5,
            loadAverage15: cpu.loadAverage15,
            processCount: procSnap.totalProcesses,
            threadCount: procSnap.totalThreads,
            gpuName: gpu.name,
            gpuCoreCount: gpu.coreCount,
            gpuMetalLabel: gpu.metalLabel,
            gpuDevicePercent: gpu.devicePercent,
            gpuRendererPercent: gpu.rendererPercent,
            gpuTilerPercent: gpu.tilerPercent,
            gpuMemoryUsedBytes: gpu.memoryUsedBytes,
            gpuMemoryAllocBytes: gpu.memoryAllocBytes,
            memoryTotalBytes: mem.totalBytes,
            memoryUsedBytes: mem.usedBytes,
            memoryAppBytes: mem.appBytes,
            memoryWiredBytes: mem.wiredBytes,
            memoryCompressedBytes: mem.compressedBytes,
            memoryCachedBytes: mem.cachedBytes,
            memoryFreeBytes: mem.freeBytes,
            swapUsedBytes: mem.swapUsedBytes,
            swapTotalBytes: mem.swapTotalBytes,
            memoryPressureLevel: mem.pressureLevel,
            cpuTempC: thermal.cpuTempC,
            cpuPeakTempC: thermal.cpuPeakTempC,
            gpuTempC: thermal.gpuTempC,
            gpuPeakTempC: thermal.gpuPeakTempC,
            socTempC: thermal.socTempC,
            ssdTempC: thermal.ssdTempC,
            batteryTempC: thermal.batteryTempC,
            chassisTempC: thermal.chassisTempC,
            fans: thermal.fans,
            thermalStateLevel: thermal.thermalStateLevel,
            diskReadBytesPerSec: disk.readBytesPerSec,
            diskWriteBytesPerSec: disk.writeBytesPerSec,
            diskTotalBytes: disk.totalBytes,
            diskFreeBytes: disk.freeBytes,
            netDownBytesPerSec: net.downBytesPerSec,
            netUpBytesPerSec: net.upBytesPerSec,
            netInterfaceName: net.displayName
        )

        let now = ProcessInfo.processInfo.systemUptime
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.snapshot = snap
            self.thermalDetail = thermal
            self.diskDetail = disk
            self.netDetail = net
            self.processes = procSnap.processes

            self.appendHistory(&self.cpuTotalHistory, value: snap.cpuTotalPercent)
            if self.cpuCoreHistory.count != snap.cpuCores.count {
                self.cpuCoreHistory = Array(repeating: Array(repeating: 0, count: Self.historyLength), count: snap.cpuCores.count)
            }
            for (idx, core) in snap.cpuCores.enumerated() {
                self.appendHistory(&self.cpuCoreHistory[idx], value: core.usagePercent)
            }

            self.appendHistory(&self.gpuDeviceHistory, value: snap.gpuDevicePercent)
            self.appendHistory(&self.gpuRendererHistory, value: snap.gpuRendererPercent)
            self.appendHistory(&self.gpuTilerHistory, value: snap.gpuTilerPercent)
            let gpuMemGB = Double(snap.gpuMemoryUsedBytes) / 1_073_741_824.0
            self.appendHistory(&self.gpuMemoryHistory, value: gpuMemGB)
            self.appendHistory(&self.memoryHistory, value: snap.memoryUsedPercent)

            if let cTemp = snap.cpuTempC {
                self.appendHistory(&self.cpuTempHistory, value: cTemp)
            }
            if let gTemp = snap.gpuTempC {
                self.appendHistory(&self.gpuTempHistory, value: gTemp)
            }

            self.appendHistory(&self.diskReadHistory, value: snap.diskReadBytesPerSec / 1_048_576.0)
            self.appendHistory(&self.diskWriteHistory, value: snap.diskWriteBytesPerSec / 1_048_576.0)
            self.appendHistory(&self.netDownHistory, value: snap.netDownBytesPerSec * 8.0 / 1_000_000.0)
            self.appendHistory(&self.netUpHistory, value: snap.netUpBytesPerSec * 8.0 / 1_000_000.0)

            if now - self.lastSharedSaveTime >= 2.0 {
                self.lastSharedSaveTime = now
                samplingQueue.async {
                    SharedTelemetryStore.save(snap)
                }
            }
            if now - self.lastWidgetReloadTime >= 30.0 {
                self.lastWidgetReloadTime = now
                WidgetCenter.shared.reloadTimelines(ofKind: "MonitorMacWidget")
            }
        }
    }

    func forceRefreshWidget() {
        if let snap = snapshot {
            samplingQueue.async {
                SharedTelemetryStore.save(snap)
                WidgetCenter.shared.reloadTimelines(ofKind: "MonitorMacWidget")
            }
        } else {
            WidgetCenter.shared.reloadTimelines(ofKind: "MonitorMacWidget")
        }
    }

    func terminateProcess(pid: Int32) -> Bool {
        ProcessMonitor.terminate(pid: pid)
    }

    static func dumpTelemetryAndExit() -> Never {
        let cpu = CPUMonitor()
        let gpu = GPUMonitor()
        let mem = MemoryMonitor()
        let thermal = ThermalMonitor()
        let disk = DiskMonitor()
        let net = NetworkMonitor()
        let proc = ProcessMonitor()

        // Prime delta monitors
        _ = cpu.sample()
        _ = disk.sample()
        _ = net.sample()
        _ = proc.sample(limit: 10)

        Thread.sleep(forTimeInterval: 0.7)

        let c = cpu.sample()
        let g = gpu.sample()
        let m = mem.sample()
        let t = thermal.sample()
        let d = disk.sample()
        let n = net.sample()
        let p = proc.sample(limit: 10)

        let snap = TelemetrySnapshot(
            timestamp: Date(),
            chipName: c.chipName,
            osVersion: c.osVersion,
            cpuTotalPercent: c.totalPercent,
            cpuCores: c.cores,
            cpuTier0Name: c.tier0Name,
            cpuTier1Name: c.tier1Name,
            cpuTier0Count: c.tier0Count,
            cpuTier1Count: c.tier1Count,
            uptimeSeconds: c.uptimeSeconds,
            loadAverage1: c.loadAverage1,
            loadAverage5: c.loadAverage5,
            loadAverage15: c.loadAverage15,
            processCount: p.totalProcesses,
            threadCount: p.totalThreads,
            gpuName: g.name,
            gpuCoreCount: g.coreCount,
            gpuMetalLabel: g.metalLabel,
            gpuDevicePercent: g.devicePercent,
            gpuRendererPercent: g.rendererPercent,
            gpuTilerPercent: g.tilerPercent,
            gpuMemoryUsedBytes: g.memoryUsedBytes,
            gpuMemoryAllocBytes: g.memoryAllocBytes,
            memoryTotalBytes: m.totalBytes,
            memoryUsedBytes: m.usedBytes,
            memoryAppBytes: m.appBytes,
            memoryWiredBytes: m.wiredBytes,
            memoryCompressedBytes: m.compressedBytes,
            memoryCachedBytes: m.cachedBytes,
            memoryFreeBytes: m.freeBytes,
            swapUsedBytes: m.swapUsedBytes,
            swapTotalBytes: m.swapTotalBytes,
            memoryPressureLevel: m.pressureLevel,
            cpuTempC: t.cpuTempC,
            cpuPeakTempC: t.cpuPeakTempC,
            gpuTempC: t.gpuTempC,
            gpuPeakTempC: t.gpuPeakTempC,
            socTempC: t.socTempC,
            ssdTempC: t.ssdTempC,
            batteryTempC: t.batteryTempC,
            chassisTempC: t.chassisTempC,
            fans: t.fans,
            thermalStateLevel: t.thermalStateLevel,
            diskReadBytesPerSec: d.readBytesPerSec,
            diskWriteBytesPerSec: d.writeBytesPerSec,
            diskTotalBytes: d.totalBytes,
            diskFreeBytes: d.freeBytes,
            netDownBytesPerSec: n.downBytesPerSec,
            netUpBytesPerSec: n.upBytesPerSec,
            netInterfaceName: n.displayName
        )

        SharedTelemetryStore.save(snap)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(snap), let json = String(data: data, encoding: .utf8) {
            print(json)
        }
        print("--- THERMAL SOURCE: \(t.source) ---")
        print("--- TOP PROCESSES ---")
        for item in p.processes.prefix(5) {
            print(String(format: "  [%d] %@  CPU: %.1f%%  RAM: %.1f MB  Threads: %d", item.id, item.name, item.cpuPercent, Double(item.memoryBytes) / 1_048_576.0, item.threads))
        }
        print("--- SHARED FILE: \(SharedTelemetryStore.fileURL.path) ---")
        exit(0)
    }
}
