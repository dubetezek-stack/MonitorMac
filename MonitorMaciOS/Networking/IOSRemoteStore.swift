import Foundation
import Combine

enum IOSConnectionState: Equatable {
    case connecting
    case connected
    case unauthorized
    case disconnected(String)
}

@MainActor
final class IOSRemoteStore: ObservableObject {
    static let historyLength = 60

    @Published var target: IOSMacTarget
    @Published private(set) var snapshot: TelemetrySnapshot?
    @Published private(set) var diskDetail: RemoteDiskDetail?
    @Published private(set) var netDetail: RemoteNetworkDetail?
    @Published private(set) var disks: [DiskUnit] = []
    @Published private(set) var networks: [NetUnit] = []
    @Published private(set) var processes: [RemoteProcessMetric] = []
    @Published private(set) var thermalSource: String = "AppleSMC"
    @Published private(set) var connectionState: IOSConnectionState = .connecting
    @Published private(set) var latencyMs: Int?
    @Published private(set) var remoteAppVersion: String?

    // 60-sample ring buffers
    @Published private(set) var cpuTotalHistory: [Double] = Array(repeating: 0, count: historyLength)
    @Published private(set) var cpuCoreHistory: [[Double]] = []
    @Published private(set) var gpuDeviceHistory: [Double] = Array(repeating: 0, count: historyLength)
    @Published private(set) var gpuRendererHistory: [Double] = Array(repeating: 0, count: historyLength)
    @Published private(set) var gpuTilerHistory: [Double] = Array(repeating: 0, count: historyLength)
    @Published private(set) var gpuMemoryHistory: [Double] = Array(repeating: 0, count: historyLength)
    @Published private(set) var memoryHistory: [Double] = Array(repeating: 0, count: historyLength)
    @Published private(set) var memoryPressureHistory: [MemoryPressurePoint] = Array(
        repeating: MemoryPressurePoint(percent: 0, level: 1),
        count: historyLength
    )
    @Published private(set) var cpuTempHistory: [Double] = Array(repeating: 0, count: historyLength)
    @Published private(set) var gpuTempHistory: [Double] = Array(repeating: 0, count: historyLength)
    @Published private(set) var cpuPowerHistory: [Double] = Array(repeating: 0, count: historyLength)
    @Published private(set) var gpuPowerHistory: [Double] = Array(repeating: 0, count: historyLength)
    @Published private(set) var systemPowerHistory: [Double] = Array(repeating: 0, count: historyLength)
    @Published private(set) var diskReadHistory: [Double] = Array(repeating: 0, count: historyLength)
    @Published private(set) var diskWriteHistory: [Double] = Array(repeating: 0, count: historyLength)
    @Published private(set) var netDownHistory: [Double] = Array(repeating: 0, count: historyLength)
    @Published private(set) var netUpHistory: [Double] = Array(repeating: 0, count: historyLength)
    @Published private(set) var fanRPMHistory: [[Double]] = []

    @Published var refreshInterval: TimeInterval = 1.0 {
        didSet {
            if pollingTask != nil {
                stop()
                start()
            }
        }
    }

    private var pollingTask: Task<Void, Never>?
    private var didFetchInfo = false

    init(target: IOSMacTarget) {
        self.target = target
        self.remoteAppVersion = target.appVersion
    }

    func start() {
        guard pollingTask == nil else { return }
        if snapshot == nil {
            connectionState = .connecting
        }
        pollingTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                await self.pollOnce()
                let sleepNs = UInt64(max(self.refreshInterval, 0.35) * 1_000_000_000)
                try? await Task.sleep(nanoseconds: sleepNs)
            }
        }
    }

    func stop() {
        pollingTask?.cancel()
        pollingTask = nil
    }

    func updatePIN(_ newPIN: String) {
        let trimmed = newPIN.trimmingCharacters(in: .whitespacesAndNewlines)
        target.pin = trimmed.isEmpty ? nil : trimmed
        if !trimmed.isEmpty {
            IOSMacBrowser.shared.savePIN(trimmed, forHostKey: target.hostPortKey)
        }
        connectionState = .connecting
        didFetchInfo = false
        stop()
        start()
    }

    private func pollOnce() async {
        if let d = Demo.snap { snapshot = d; connectionState = .connected; return }
        if remoteAppVersion == nil && !didFetchInfo {
            await fetchInfo()
        }

        let startTime = Date()
        var components = URLComponents()
        components.scheme = "http"
        components.host = target.host
        components.port = target.port
        components.path = "/api/v1/telemetry"
        guard let url = components.url else {
            connectionState = .disconnected("Endereço inválido")
            return
        }

        var req = URLRequest(url: url, timeoutInterval: 4.0)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        if let pin = target.pin, !pin.isEmpty {
            req.setValue(pin, forHTTPHeaderField: "X-MonitorMac-PIN")
        }

        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            let lat = Int(max(Date().timeIntervalSince(startTime) * 1000.0, 1))
            guard let http = response as? HTTPURLResponse else {
                connectionState = .disconnected("Resposta inválida")
                return
            }
            if http.statusCode == 401 {
                connectionState = .unauthorized
                return
            }
            guard http.statusCode == 200 else {
                connectionState = .disconnected("HTTP \(http.statusCode)")
                return
            }

            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let packet = try decoder.decode(RemoteTelemetryPacket.self, from: data)
            applyPacket(packet, latency: lat)
        } catch is CancellationError {
            return
        } catch {
            if (error as NSError).code == NSURLErrorCancelled { return }
            connectionState = .disconnected(error.localizedDescription)
        }
    }

    private func fetchInfo() async {
        didFetchInfo = true
        let res = await IOSMacBrowser.testConnection(host: target.host, port: target.port, pin: target.pin)
        if case .success(let info) = res, !info.appVersion.isEmpty {
            remoteAppVersion = info.appVersion
        }
    }

    private func appendHistory(_ array: inout [Double], value: Double) {
        array.append(value)
        if array.count > Self.historyLength {
            array.removeFirst(array.count - Self.historyLength)
        }
    }

    private func applyPacket(_ packet: RemoteTelemetryPacket, latency: Int) {
        connectionState = .connected
        latencyMs = latency
        if let v = packet.appVersion, !v.isEmpty {
            remoteAppVersion = v
        }
        snapshot = packet.snapshot
        diskDetail = packet.diskDetail
        netDetail = packet.netDetail
        disks = packet.disks ?? []
        networks = packet.networks ?? []
        processes = packet.processes
        thermalSource = packet.thermalSource

        let h = packet.history
        cpuTotalHistory = h.cpuTotal
        cpuCoreHistory = h.cpuCores
        gpuDeviceHistory = h.gpuDevice
        gpuRendererHistory = h.gpuRenderer
        gpuTilerHistory = h.gpuTiler
        gpuMemoryHistory = h.gpuMemory
        memoryHistory = h.memory
        if let mp = h.memoryPressure {
            memoryPressureHistory = mp
        } else {
            let pPct = packet.snapshot.memoryPressurePercent ?? packet.snapshot.memoryUsedPercent
            memoryPressureHistory.append(MemoryPressurePoint(percent: pPct, level: packet.snapshot.memoryPressureLevel))
            if memoryPressureHistory.count > Self.historyLength {
                memoryPressureHistory.removeFirst(memoryPressureHistory.count - Self.historyLength)
            }
        }
        cpuTempHistory = h.cpuTemp
        gpuTempHistory = h.gpuTemp
        cpuPowerHistory = h.cpuPower
        gpuPowerHistory = h.gpuPower
        systemPowerHistory = h.systemPower
        diskReadHistory = h.diskRead
        diskWriteHistory = h.diskWrite
        netDownHistory = h.netDown
        netUpHistory = h.netUp

        if let remoteFans = h.fanRPM, !remoteFans.isEmpty {
            fanRPMHistory = remoteFans
        } else if !packet.snapshot.fans.isEmpty {
            if fanRPMHistory.count != packet.snapshot.fans.count {
                fanRPMHistory = Array(repeating: Array(repeating: 0, count: Self.historyLength), count: packet.snapshot.fans.count)
            }
            for (idx, fan) in packet.snapshot.fans.enumerated() {
                appendHistory(&fanRPMHistory[idx], value: fan.rpm)
            }
        }
    }
}
