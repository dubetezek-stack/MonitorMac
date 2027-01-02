import Foundation
import Combine
import WidgetKit

enum RemoteConnectionState: Equatable {
    case local
    case connecting
    case connected
    case unauthorized
    case disconnected(String)
}

@MainActor
final class SystemMonitorStore: ObservableObject {
    static let historyLength = 60

    let remoteTarget: RemoteHostTarget?
    var isRemote: Bool { remoteTarget != nil }

    // Batch-published per tick via single objectWillChange.send() to slash SwiftUI diff overhead
    private(set) var snapshot: TelemetrySnapshot?
    private(set) var thermalDetail: ThermalSnapshot = ThermalSnapshot()
    private(set) var diskDetail: DiskSample?
    private(set) var netDetail: NetworkSample?
    private(set) var processes: [ProcessMetric] = []
    private(set) var disks: [DiskUnit] = []
    private(set) var networks: [NetUnit] = []
    /// Histórico por disco e por rede: entrada (leitura, download) e saída (gravação, upload)
    private(set) var unitHistory: [String: (a: [Double], b: [Double])] = [:]
    @Published private(set) var remoteState: RemoteConnectionState = .local
    @Published private(set) var remoteLatencyMs: Int?
    @Published private(set) var remoteAppVersion: String?
    @Published private(set) var remoteDeviceKind: String?
    @Published private(set) var remoteDeviceModel: String?

    // Ring buffers (60 points)
    private(set) var cpuTotalHistory: [Double] = Array(repeating: 0, count: historyLength)
    private(set) var cpuCoreHistory: [[Double]] = []
    private(set) var gpuDeviceHistory: [Double] = Array(repeating: 0, count: historyLength)
    private(set) var gpuRendererHistory: [Double] = Array(repeating: 0, count: historyLength)
    private(set) var gpuTilerHistory: [Double] = Array(repeating: 0, count: historyLength)
    private(set) var gpuMemoryHistory: [Double] = Array(repeating: 0, count: historyLength)
    private(set) var memoryHistory: [Double] = Array(repeating: 0, count: historyLength)
    private(set) var memoryPressureHistory: [MemoryPressurePoint] = Array(
        repeating: MemoryPressurePoint(percent: 0, level: 1),
        count: historyLength
    )
    private(set) var cpuTempHistory: [Double] = Array(repeating: 0, count: historyLength)
    private(set) var gpuTempHistory: [Double] = Array(repeating: 0, count: historyLength)
    private(set) var cpuPowerHistory: [Double] = Array(repeating: 0, count: historyLength)
    private(set) var gpuPowerHistory: [Double] = Array(repeating: 0, count: historyLength)
    private(set) var systemPowerHistory: [Double] = Array(repeating: 0, count: historyLength)
    private(set) var diskReadHistory: [Double] = Array(repeating: 0, count: historyLength)
    private(set) var diskWriteHistory: [Double] = Array(repeating: 0, count: historyLength)
    private(set) var netDownHistory: [Double] = Array(repeating: 0, count: historyLength)
    private(set) var netUpHistory: [Double] = Array(repeating: 0, count: historyLength)
    private(set) var fanRPMHistory: [[Double]] = []

    @Published var refreshInterval: TimeInterval = 1.0 {
        didSet {
            if hasStarted {
                restartTimer()
            }
        }
    }

    // Local monitors
    private let cpuMonitor = CPUMonitor()
    private let gpuMonitor = GPUMonitor()
    private let memoryMonitor = MemoryMonitor()
    private let thermalMonitor = ThermalMonitor()
    private let powerClockMonitor = PowerClockMonitor()
    private let diskMonitor = DiskMonitor()
    private let networkMonitor = NetworkMonitor()
    private let diskInventory = DiskInventory()
    private let netInventory = NetInventory()
    nonisolated(unsafe) private var cachedDisks: [DiskUnit] = []
    nonisolated(unsafe) private var cachedNets: [NetUnit] = []
    private let processMonitor = ProcessMonitor()

    private let hostName: String
    private let samplingQueue = DispatchQueue(label: "com.monitormac.sampling", qos: .userInitiated)
    private var timer: DispatchSourceTimer?
    private var remoteTask: Task<Void, Never>?
    private var didFetchRemoteInfo = false
    private var lastSharedSaveTime: TimeInterval = 0
    private var lastWidgetReloadTime: TimeInterval = 0
    private var hasStarted = false

    // Thread-safe cached packet & adaptive polling state
    private let packetLock = NSLock()
    nonisolated(unsafe) private var latestPacket: RemoteTelemetryPacket?
    private let stateFlagsLock = NSLock()
    nonisolated(unsafe) private var mainWindowVisibleFlag = true
    nonisolated(unsafe) private var processesVisibleFlag = false
    nonisolated(unsafe) private var fanControlEnabledFlag = false
    nonisolated(unsafe) private var lastProcSampleUptime: TimeInterval = 0
    nonisolated(unsafe) private var lastDiskNetSampleUptime: TimeInterval = 0
    nonisolated(unsafe) private var lastPowerClockSampleUptime: TimeInterval = 0
    nonisolated(unsafe) private var cachedProcSnap = ProcessSnapshot(totalProcesses: 0, totalThreads: 0, processes: [])
    nonisolated(unsafe) private var cachedDiskSample = DiskSample(readBytesPerSec: 0, writeBytesPerSec: 0, readIOPS: 0, writeIOPS: 0, totalBytes: 0, freeBytes: 0, usedBytes: 0, totalReadBytes: 0, totalWriteBytes: 0)
    nonisolated(unsafe) private var cachedNetSample = NetworkSample(downBytesPerSec: 0, upBytesPerSec: 0, sessionDownBytes: 0, sessionUpBytes: 0, interfaceName: "—", displayName: "Rede", ipv4Address: "—")
    nonisolated(unsafe) private var cachedPowerClock = PowerClockSample()

    /// Alguém está vendo alguma janela do app? Coberta por outra, minimizada ou em outra mesa, ela não precisa ser redesenhada a cada segundo.
    private(set) var seen = true
    func setSeen(_ on: Bool) {
        guard !isRemote, seen != on else { return }; seen = on; setMainWindowVisible(on); if on { objectWillChange.send() }
    }

    func setMainWindowVisible(_ visible: Bool) {
        stateFlagsLock.lock()
        mainWindowVisibleFlag = visible
        stateFlagsLock.unlock()
    }

    func setProcessesSectionVisible(_ visible: Bool) {
        stateFlagsLock.lock()
        let becameVisible = visible && !processesVisibleFlag
        processesVisibleFlag = visible
        if becameVisible {
            lastProcSampleUptime = 0
        }
        stateFlagsLock.unlock()
    }

    init(remoteTarget: RemoteHostTarget? = nil) {
        self.remoteTarget = remoteTarget
        self.hostName = Host.current().localizedName ?? ProcessInfo.processInfo.hostName
        if let remoteTarget {
            self.remoteState = .connecting
            self.remoteAppVersion = remoteTarget.appVersion
            self.remoteDeviceKind = remoteTarget.deviceKind
            self.remoteDeviceModel = remoteTarget.deviceModel
            self.cpuCoreHistory = []
        } else {
            self.remoteState = .local
            let coreCount = cpuMonitor.topology.totalCores
            self.cpuCoreHistory = Array(repeating: Array(repeating: 0, count: Self.historyLength), count: coreCount)
        }
    }

    func start() {
        guard !hasStarted else { return }
        hasStarted = true
        if isRemote {
            pollRemoteOnce()
        } else {
            samplingQueue.async { [weak self] in
                self?.sampleOnce()
            }
        }
        restartTimer()
    }

    func stop() {
        timer?.cancel()
        timer = nil
        remoteTask?.cancel()
        remoteTask = nil
        hasStarted = false
    }

    private func restartTimer() {
        timer?.cancel()
        let interval = max(refreshInterval, 0.25)
        if isRemote {
            let t = DispatchSource.makeTimerSource(queue: .main)
            t.schedule(deadline: .now() + interval, repeating: interval, leeway: .milliseconds(80))
            t.setEventHandler { [weak self] in
                self?.pollRemoteOnce()
            }
            t.resume()
            timer = t
        } else {
            let t = DispatchSource.makeTimerSource(queue: samplingQueue)
            t.schedule(deadline: .now() + interval, repeating: interval, leeway: .milliseconds(50))
            t.setEventHandler { [weak self] in
                self?.sampleOnce()
            }
            t.resume()
            timer = t
        }
    }

    private func appendHistory(_ array: inout [Double], value: Double) {
        array.append(value)
        if array.count > Self.historyLength {
            array.removeFirst(array.count - Self.historyLength)
        }
    }

    // MARK: - Remote polling
    private func pollRemoteOnce() {
        guard let target = remoteTarget else { return }
        if remoteAppVersion == nil && !didFetchRemoteInfo {
            fetchRemoteInfoIfNeeded(target: target)
        }
        if remoteTask != nil { return }

        remoteTask = Task { [weak self] in
            defer {
                Task { @MainActor [weak self] in
                    self?.remoteTask = nil
                }
            }
            let start = Date()
            var components = URLComponents()
            components.scheme = "http"
            components.host = target.host
            components.port = target.port
            components.path = "/api/v1/telemetry"
            guard let url = components.url else {
                await MainActor.run {
                    self?.remoteState = .disconnected("Endereço inválido")
                }
                return
            }

            var req = URLRequest(url: url, timeoutInterval: 4.0)
            req.cachePolicy = .reloadIgnoringLocalCacheData
            if let pin = target.pin, !pin.isEmpty {
                req.setValue(pin, forHTTPHeaderField: "X-MonitorMac-PIN")
            }

            do {
                let (data, response) = try await URLSession.shared.data(for: req)
                let latency = Int(max(Date().timeIntervalSince(start) * 1000.0, 1))
                guard let http = response as? HTTPURLResponse else {
                    await MainActor.run {
                        self?.remoteState = .disconnected("Resposta inválida")
                    }
                    return
                }
                if http.statusCode == 401 {
                    await MainActor.run {
                        self?.remoteState = .unauthorized
                    }
                    return
                }
                guard http.statusCode == 200 else {
                    await MainActor.run {
                        self?.remoteState = .disconnected("HTTP \(http.statusCode)")
                    }
                    return
                }

                let decoder = JSONDecoder()
                decoder.dateDecodingStrategy = .iso8601
                let packet = try decoder.decode(RemoteTelemetryPacket.self, from: data)

                await MainActor.run {
                    guard let self else { return }
                    self.applyRemotePacket(packet, latencyMs: latency)
                }
            } catch {
                await MainActor.run {
                    self?.remoteState = .disconnected(error.localizedDescription)
                }
            }
        }
    }

    private func fetchRemoteInfoIfNeeded(target: RemoteHostTarget) {
        didFetchRemoteInfo = true
        Task { [weak self] in
            var components = URLComponents()
            components.scheme = "http"
            components.host = target.host
            components.port = target.port
            components.path = "/api/v1/info"
            guard let url = components.url else { return }

            var req = URLRequest(url: url, timeoutInterval: 4.0)
            req.cachePolicy = .reloadIgnoringLocalCacheData
            if let pin = target.pin, !pin.isEmpty {
                req.setValue(pin, forHTTPHeaderField: "X-MonitorMac-PIN")
            }

            guard let (data, response) = try? await URLSession.shared.data(for: req),
                  let http = response as? HTTPURLResponse,
                  http.statusCode == 200,
                  let info = try? JSONDecoder().decode(RemoteHostInfo.self, from: data),
                  !info.appVersion.isEmpty else {
                return
            }

            await MainActor.run { [weak self] in
                guard let self else { return }
                self.remoteAppVersion = info.appVersion
                if let kind = info.deviceKind, !kind.isEmpty {
                    self.remoteDeviceKind = kind
                }
                if let model = info.deviceModel, !model.isEmpty {
                    self.remoteDeviceModel = model
                }
            }
        }
    }

    private func applyRemotePacket(_ packet: RemoteTelemetryPacket, latencyMs: Int) {
        self.objectWillChange.send()
        self.remoteState = .connected
        self.remoteLatencyMs = latencyMs
        if let v = packet.appVersion, !v.isEmpty {
            self.remoteAppVersion = v
        }
        if let kind = packet.snapshot.deviceKind, !kind.isEmpty {
            self.remoteDeviceKind = kind
        }
        if let model = packet.snapshot.deviceModel, !model.isEmpty {
            self.remoteDeviceModel = model
        }
        self.snapshot = packet.snapshot
        self.thermalDetail = ThermalSnapshot(
            cpuTempC: packet.snapshot.cpuTempC,
            cpuPeakTempC: packet.snapshot.cpuPeakTempC,
            gpuTempC: packet.snapshot.gpuTempC,
            gpuPeakTempC: packet.snapshot.gpuPeakTempC,
            socTempC: packet.snapshot.socTempC,
            ssdTempC: packet.snapshot.ssdTempC,
            batteryTempC: packet.snapshot.batteryTempC,
            chassisTempC: packet.snapshot.chassisTempC,
            systemPowerW: packet.snapshot.systemPowerW,
            smcCpuPowerW: packet.snapshot.cpuPowerW,
            fans: packet.snapshot.fans,
            thermalStateLevel: packet.snapshot.thermalStateLevel,
            source: packet.thermalSource
        )
        if let d = packet.diskDetail {
            self.diskDetail = DiskSample(
                readBytesPerSec: d.readBytesPerSec,
                writeBytesPerSec: d.writeBytesPerSec,
                readIOPS: d.readIOPS,
                writeIOPS: d.writeIOPS,
                totalBytes: d.totalBytes,
                freeBytes: d.freeBytes,
                usedBytes: d.usedBytes,
                totalReadBytes: d.totalReadBytes,
                totalWriteBytes: d.totalWriteBytes
            )
        }
        if let n = packet.netDetail {
            self.netDetail = NetworkSample(
                downBytesPerSec: n.downBytesPerSec,
                upBytesPerSec: n.upBytesPerSec,
                sessionDownBytes: n.sessionDownBytes,
                sessionUpBytes: n.sessionUpBytes,
                interfaceName: n.interfaceName,
                displayName: n.displayName,
                ipv4Address: n.ipv4Address
            )
        }
        self.processes = packet.processes.map {
            ProcessMetric(
                id: $0.id,
                name: $0.name,
                path: $0.path,
                cpuPercent: $0.cpuPercent,
                memoryBytes: $0.memoryBytes,
                threads: $0.threads
            )
        }

        apply(packet.disks ?? [], packet.networks ?? [])
        let h = packet.history
        self.cpuTotalHistory = h.cpuTotal
        self.cpuCoreHistory = h.cpuCores
        self.gpuDeviceHistory = h.gpuDevice
        self.gpuRendererHistory = h.gpuRenderer
        self.gpuTilerHistory = h.gpuTiler
        self.gpuMemoryHistory = h.gpuMemory
        self.memoryHistory = h.memory
        if let mp = h.memoryPressure {
            self.memoryPressureHistory = mp
        }
        if let remoteFans = h.fanRPM, !remoteFans.isEmpty {
            self.fanRPMHistory = remoteFans
        } else if !packet.snapshot.fans.isEmpty {
            if self.fanRPMHistory.count != packet.snapshot.fans.count {
                self.fanRPMHistory = Array(repeating: Array(repeating: 0, count: Self.historyLength), count: packet.snapshot.fans.count)
            }
            for (idx, fan) in packet.snapshot.fans.enumerated() {
                self.appendHistory(&self.fanRPMHistory[idx], value: fan.rpm)
            }
        }
        self.cpuTempHistory = h.cpuTemp
        self.gpuTempHistory = h.gpuTemp
        self.cpuPowerHistory = h.cpuPower
        self.gpuPowerHistory = h.gpuPower
        self.systemPowerHistory = h.systemPower
        self.diskReadHistory = h.diskRead
        self.diskWriteHistory = h.diskWrite
        self.netDownHistory = h.netDown
        self.netUpHistory = h.netUp
    }

    private func apply(_ d: [DiskUnit], _ n: [NetUnit]) {
        disks = d; networks = n; let ids = Set(d.map(\.id) + n.map(\.id))
        for k in unitHistory.keys where !ids.contains(k) { unitHistory[k] = nil }
        let zero = [Double](repeating: 0, count: Self.historyLength)
        func push(_ id: String, _ a: Double, _ b: Double) { var h = unitHistory[id] ?? (zero, zero); h.a.removeFirst(); h.a.append(a); h.b.removeFirst(); h.b.append(b); unitHistory[id] = h }
        for x in d { push(x.id, x.readBytesPerSec / 1_048_576, x.writeBytesPerSec / 1_048_576) }
        for x in n { push(x.id, x.downBytesPerSec * 8 / 1e6, x.upBytesPerSec * 8 / 1e6) }
    }

    // MARK: - Local sampling
    nonisolated private func sampleOnce() {
        let nowUptime = ProcessInfo.processInfo.systemUptime
        stateFlagsLock.lock()
        let uiVisible = mainWindowVisibleFlag
        let procVisible = processesVisibleFlag
        let fanCtrlActive = fanControlEnabledFlag
        let prevProcT = lastProcSampleUptime
        let prevIOT = lastDiskNetSampleUptime
        let prevPCT = lastPowerClockSampleUptime
        stateFlagsLock.unlock()

        let remoteActive = RemoteTelemetryServer.shared.hasActiveClients
        let serverRunning = RemoteTelemetryServer.shared.isServerRunningFlag

        let cpu = cpuMonitor.sample()
        let gpu = gpuMonitor.sample()
        let mem = memoryMonitor.sample()
        let thermal = thermalMonitor.sample()

        // Adaptive polling for heavier monitors (massive CPU savings when idle or widget-only)
        let pcInterval: TimeInterval = (uiVisible || remoteActive || fanCtrlActive) ? 0 : 4.0
        let pc: PowerClockSample
        if prevPCT == 0 || (nowUptime - prevPCT) >= pcInterval {
            pc = powerClockMonitor.sample()
            cachedPowerClock = pc
            stateFlagsLock.lock()
            lastPowerClockSampleUptime = nowUptime
            stateFlagsLock.unlock()
        } else {
            pc = cachedPowerClock
        }

        let ioInterval: TimeInterval = (uiVisible || remoteActive) ? 0 : 4.0
        let disk: DiskSample
        let net: NetworkSample
        if prevIOT == 0 || (nowUptime - prevIOT) >= ioInterval {
            disk = diskMonitor.sample()
            net = networkMonitor.sample()
            cachedDisks = diskInventory.sample()
            cachedNets = netInventory.sample()
            cachedDiskSample = disk
            cachedNetSample = net
            stateFlagsLock.lock()
            lastDiskNetSampleUptime = nowUptime
            stateFlagsLock.unlock()
        } else {
            disk = cachedDiskSample
            net = cachedNetSample
        }

        let disks = cachedDisks, nets = cachedNets
        let procInterval: TimeInterval
        if procVisible {
            procInterval = 0
        } else if remoteActive {
            procInterval = 2.0
        } else if uiVisible {
            procInterval = 5.0
        } else {
            procInterval = 999_999
        }
        let procSnap: ProcessSnapshot
        if prevProcT == 0 || (nowUptime - prevProcT) >= procInterval {
            procSnap = processMonitor.sample(limit: 200)
            cachedProcSnap = procSnap
            stateFlagsLock.lock()
            lastProcSampleUptime = nowUptime
            stateFlagsLock.unlock()
        } else {
            procSnap = cachedProcSnap
        }

        let cpuPowerW = pc.cpuPowerW ?? thermal.smcCpuPowerW
        let gpuPowerW = pc.gpuPowerW
        let sysPowerW = thermal.systemPowerW
        let powerSourceLabel: String = {
            if pc.cpuPowerW != nil && pc.gpuPowerW != nil { return "IOReport + SMC" }
            if pc.gpuPowerW != nil && thermal.smcCpuPowerW != nil { return "IOReport (GPU) + AppleSMC (CPU/Sistema)" }
            if thermal.systemPowerW != nil { return "AppleSMC" }
            return "Indisponível"
        }()

        let snap = TelemetrySnapshot(
            timestamp: Date(),
            chipName: cpu.chipName,
            osVersion: cpu.osVersion,
            hostName: hostName,
            deviceKind: "mac",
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
            cpuClockMHz: pc.cpuOverallClockMHz,
            cpuTier0ClockMHz: pc.cpuTier0ClockMHz,
            cpuTier0MaxClockMHz: pc.cpuTier0MaxMHz,
            cpuTier1ClockMHz: pc.cpuTier1ClockMHz,
            cpuTier1MaxClockMHz: pc.cpuTier1MaxMHz,
            gpuName: gpu.name,
            gpuCoreCount: gpu.coreCount,
            gpuMetalLabel: gpu.metalLabel,
            gpuDevicePercent: gpu.devicePercent,
            gpuRendererPercent: gpu.rendererPercent,
            gpuTilerPercent: gpu.tilerPercent,
            gpuMemoryUsedBytes: gpu.memoryUsedBytes,
            gpuMemoryAllocBytes: gpu.memoryAllocBytes,
            gpuClockMHz: pc.gpuClockMHz,
            gpuMaxClockMHz: pc.gpuMaxMHz,
            cpuPowerW: cpuPowerW,
            gpuPowerW: gpuPowerW,
            systemPowerW: sysPowerW,
            powerSource: powerSourceLabel,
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
            memoryPressurePercent: mem.pressurePercent,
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
            fanControlMode: nil,
            fanTargetRPM: nil,
            diskReadBytesPerSec: disk.readBytesPerSec,
            diskWriteBytesPerSec: disk.writeBytesPerSec,
            diskTotalBytes: disk.totalBytes,
            diskFreeBytes: disk.freeBytes,
            netDownBytesPerSec: net.downBytesPerSec,
            netUpBytesPerSec: net.upBytesPerSec,
            netInterfaceName: net.displayName
        ).with(.read())

        let now = ProcessInfo.processInfo.systemUptime
        Task { @MainActor [weak self] in
            guard let self else { return }
            let fc = FanControlManager.shared
            self.stateFlagsLock.lock()
            self.fanControlEnabledFlag = fc.isEnabled
            self.stateFlagsLock.unlock()
            fc.evaluate(snapshot: snap)
            var enrichedSnap = snap
            if fc.isEnabled && fc.mode != .auto {
                enrichedSnap.fanControlMode = fc.mode.title
                enrichedSnap.fanTargetRPM = fc.computedTargetRPM
            }

            // Single SwiftUI notification for the entire tick instead of 22+ separate @Published updates
            if self.seen { self.objectWillChange.send() }
            self.snapshot = enrichedSnap
            MenuBarText.shared.show(enrichedSnap)
            DockIconManager.shared.update(snapshot: enrichedSnap)
            self.thermalDetail = thermal
            self.diskDetail = disk
            self.netDetail = net
            self.processes = procSnap.processes
            self.apply(disks, nets)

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
            self.memoryPressureHistory.append(MemoryPressurePoint(percent: mem.pressurePercent, level: mem.pressureLevel))
            if self.memoryPressureHistory.count > Self.historyLength {
                self.memoryPressureHistory.removeFirst(self.memoryPressureHistory.count - Self.historyLength)
            }

            if let cTemp = snap.cpuTempC {
                self.appendHistory(&self.cpuTempHistory, value: cTemp)
            }
            if let gTemp = snap.gpuTempC {
                self.appendHistory(&self.gpuTempHistory, value: gTemp)
            }
            if let cw = snap.cpuPowerW {
                self.appendHistory(&self.cpuPowerHistory, value: cw)
            }
            if let gw = snap.gpuPowerW {
                self.appendHistory(&self.gpuPowerHistory, value: gw)
            }
            if let sw = snap.systemPowerW {
                self.appendHistory(&self.systemPowerHistory, value: sw)
            }

            self.appendHistory(&self.diskReadHistory, value: snap.diskReadBytesPerSec / 1_048_576.0)
            self.appendHistory(&self.diskWriteHistory, value: snap.diskWriteBytesPerSec / 1_048_576.0)
            self.appendHistory(&self.netDownHistory, value: snap.netDownBytesPerSec * 8.0 / 1_000_000.0)
            self.appendHistory(&self.netUpHistory, value: snap.netUpBytesPerSec * 8.0 / 1_000_000.0)
            if !snap.fans.isEmpty {
                if self.fanRPMHistory.count != snap.fans.count {
                    self.fanRPMHistory = Array(repeating: Array(repeating: 0, count: Self.historyLength), count: snap.fans.count)
                }
                for (idx, fan) in snap.fans.enumerated() {
                    self.appendHistory(&self.fanRPMHistory[idx], value: fan.rpm)
                }
            }

            // Only build remote JSON packet when remote server is actually running
            if serverRunning || self.currentRemotePacket() == nil {
                let remotePacket = RemoteTelemetryPacket(
                    protocolVersion: 1,
                    appVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
                    snapshot: enrichedSnap,
                    diskDetail: RemoteDiskDetail(
                        readBytesPerSec: disk.readBytesPerSec,
                        writeBytesPerSec: disk.writeBytesPerSec,
                        readIOPS: disk.readIOPS,
                        writeIOPS: disk.writeIOPS,
                        totalBytes: disk.totalBytes,
                        freeBytes: disk.freeBytes,
                        usedBytes: disk.usedBytes,
                        totalReadBytes: disk.totalReadBytes,
                        totalWriteBytes: disk.totalWriteBytes
                    ),
                    netDetail: RemoteNetworkDetail(
                        downBytesPerSec: net.downBytesPerSec,
                        upBytesPerSec: net.upBytesPerSec,
                        sessionDownBytes: net.sessionDownBytes,
                        sessionUpBytes: net.sessionUpBytes,
                        interfaceName: net.interfaceName,
                        displayName: net.displayName,
                        ipv4Address: net.ipv4Address
                    ),
                    thermalSource: thermal.source,
                    processes: Array(procSnap.processes.prefix(100)).map {
                        RemoteProcessMetric(
                            id: $0.id,
                            name: $0.name,
                            path: $0.path,
                            cpuPercent: $0.cpuPercent,
                            memoryBytes: $0.memoryBytes,
                            threads: $0.threads
                        )
                    },
                    history: RemoteHistoryBundle(
                        cpuTotal: self.cpuTotalHistory,
                        cpuCores: self.cpuCoreHistory,
                        gpuDevice: self.gpuDeviceHistory,
                        gpuRenderer: self.gpuRendererHistory,
                        gpuTiler: self.gpuTilerHistory,
                        gpuMemory: self.gpuMemoryHistory,
                        memory: self.memoryHistory,
                        memoryPressure: self.memoryPressureHistory,
                        cpuTemp: self.cpuTempHistory,
                        gpuTemp: self.gpuTempHistory,
                        cpuPower: self.cpuPowerHistory,
                        gpuPower: self.gpuPowerHistory,
                        systemPower: self.systemPowerHistory,
                        diskRead: self.diskReadHistory,
                        diskWrite: self.diskWriteHistory,
                        netDown: self.netDownHistory,
                        netUp: self.netUpHistory,
                        fanRPM: self.fanRPMHistory
                    ),
                    disks: disks,
                    networks: nets
                )
                self.packetLock.lock()
                self.latestPacket = remotePacket
                self.packetLock.unlock()
            }

            if now - self.lastSharedSaveTime >= 2.0 {
                self.lastSharedSaveTime = now
                self.samplingQueue.async {
                    SharedTelemetryStore.save(snap)
                }
            }
            if now - self.lastWidgetReloadTime >= 30.0 {
                self.lastWidgetReloadTime = now
                WidgetCenter.shared.reloadTimelines(ofKind: "MonitorMacWidget")
            }
        }
    }

    nonisolated func currentRemotePacket() -> RemoteTelemetryPacket? {
        packetLock.lock()
        defer { packetLock.unlock() }
        return latestPacket
    }

    func forceRefreshWidget() {
        guard !isRemote else { return }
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
        guard !isRemote else { return false }
        return ProcessMonitor.terminate(pid: pid)
    }

    static func dumpTelemetryAndExit() -> Never {
        let cpu = CPUMonitor()
        let gpu = GPUMonitor()
        let mem = MemoryMonitor()
        let thermal = ThermalMonitor()
        let powerClock = PowerClockMonitor()
        let disk = DiskMonitor()
        let net = NetworkMonitor()
        let proc = ProcessMonitor()

        // Prime delta monitors
        _ = cpu.sample()
        _ = powerClock.sample()
        _ = disk.sample()
        _ = net.sample()
        _ = proc.sample(limit: 10)

        Thread.sleep(forTimeInterval: 0.7)

        let c = cpu.sample()
        let g = gpu.sample()
        let m = mem.sample()
        let t = thermal.sample()
        let pc = powerClock.sample()
        let d = disk.sample()
        let n = net.sample()
        let p = proc.sample(limit: 10)

        let snap = TelemetrySnapshot(
            timestamp: Date(),
            chipName: c.chipName,
            osVersion: c.osVersion,
            hostName: Host.current().localizedName ?? ProcessInfo.processInfo.hostName,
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
            cpuClockMHz: pc.cpuOverallClockMHz,
            cpuTier0ClockMHz: pc.cpuTier0ClockMHz,
            cpuTier0MaxClockMHz: pc.cpuTier0MaxMHz,
            cpuTier1ClockMHz: pc.cpuTier1ClockMHz,
            cpuTier1MaxClockMHz: pc.cpuTier1MaxMHz,
            gpuName: g.name,
            gpuCoreCount: g.coreCount,
            gpuMetalLabel: g.metalLabel,
            gpuDevicePercent: g.devicePercent,
            gpuRendererPercent: g.rendererPercent,
            gpuTilerPercent: g.tilerPercent,
            gpuMemoryUsedBytes: g.memoryUsedBytes,
            gpuMemoryAllocBytes: g.memoryAllocBytes,
            gpuClockMHz: pc.gpuClockMHz,
            gpuMaxClockMHz: pc.gpuMaxMHz,
            cpuPowerW: pc.cpuPowerW ?? t.smcCpuPowerW,
            gpuPowerW: pc.gpuPowerW,
            systemPowerW: t.systemPowerW,
            powerSource: "IOReport + AppleSMC",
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
            memoryPressurePercent: m.pressurePercent,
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
        ).with(.read())

        SharedTelemetryStore.save(snap)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(snap), let json = String(data: data, encoding: .utf8) {
            print(json)
        }
        print("--- THERMAL SOURCE: \(t.source) ---")
        print(String(format: "--- CLOCKS: CPU Tier0=%.0f MHz (max %.0f) | Tier1=%.0f MHz (max %.0f) | GPU=%.0f MHz (max %.0f) ---",
                     pc.cpuTier0ClockMHz ?? 0, pc.cpuTier0MaxMHz ?? 0,
                     pc.cpuTier1ClockMHz ?? 0, pc.cpuTier1MaxMHz ?? 0,
                     pc.gpuClockMHz ?? 0, pc.gpuMaxMHz ?? 0))
        print(String(format: "--- POWER: CPU=%.2f W | GPU=%.2f W | System=%.2f W ---",
                     (pc.cpuPowerW ?? t.smcCpuPowerW) ?? 0,
                     pc.gpuPowerW ?? 0,
                     t.systemPowerW ?? 0))
        print("--- SHARED FILE: \(SharedTelemetryStore.fileURL.path) ---")
        exit(0)
    }
}
