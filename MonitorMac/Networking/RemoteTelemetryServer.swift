import Foundation
import Network
import Darwin

@MainActor
final class RemoteTelemetryServer: ObservableObject {
    static let shared = RemoteTelemetryServer()
    static let bonjourType = "_monitormac._tcp"
    static let defaultPort: UInt16 = 48721

    private enum DefaultsKey {
        static let enabled = "MonitorMac.RemoteEnabled"
        static let port = "MonitorMac.RemotePort"
        static let requirePIN = "MonitorMac.RemoteRequirePIN"
        static let pinCode = "MonitorMac.RemotePIN"
    }

    @Published var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: DefaultsKey.enabled)
            if isEnabled {
                startListener()
            } else {
                stopListener()
            }
        }
    }

    @Published var port: UInt16 {
        didSet {
            UserDefaults.standard.set(Int(port), forKey: DefaultsKey.port)
            if isEnabled {
                stopListener()
                startListener()
            }
        }
    }

    @Published var requirePIN: Bool {
        didSet {
            UserDefaults.standard.set(requirePIN, forKey: DefaultsKey.requirePIN)
            if isEnabled {
                stopListener()
                startListener()
            }
        }
    }

    @Published var pinCode: String {
        didSet {
            UserDefaults.standard.set(pinCode, forKey: DefaultsKey.pinCode)
        }
    }

    @Published private(set) var isRunning = false
    @Published private(set) var localIPAddress: String = "127.0.0.1"
    @Published private(set) var lastError: String?
    @Published private(set) var recentClientsCount: Int = 0

    let hostDisplayName: String
    private weak var store: SystemMonitorStore?
    private var listener: NWListener?
    private let serverQueue = DispatchQueue(label: "com.monitormac.remote.server", qos: .userInitiated)
    private var recentClientTimestamps: [String: Date] = [:]
    private let clientTimeLock = NSLock()
    nonisolated(unsafe) private var lastClientUptime: TimeInterval = 0
    nonisolated(unsafe) var isServerRunningFlag = false

    nonisolated var hasActiveClients: Bool {
        clientTimeLock.lock()
        let last = lastClientUptime
        clientTimeLock.unlock()
        guard last > 0 else { return false }
        return (ProcessInfo.processInfo.systemUptime - last) < 15.0
    }

    private init() {
        self.hostDisplayName = Host.current().localizedName ?? ProcessInfo.processInfo.hostName
        let savedPort = UserDefaults.standard.integer(forKey: DefaultsKey.port)
        self.port = (savedPort >= 1024 && savedPort <= 65535) ? UInt16(savedPort) : Self.defaultPort
        self.requirePIN = UserDefaults.standard.bool(forKey: DefaultsKey.requirePIN)
        if let savedPIN = UserDefaults.standard.string(forKey: DefaultsKey.pinCode), savedPIN.count == 6 {
            self.pinCode = savedPIN
        } else {
            let newPIN = Self.generatePIN()
            UserDefaults.standard.set(newPIN, forKey: DefaultsKey.pinCode)
            self.pinCode = newPIN
        }
        self.isEnabled = UserDefaults.standard.bool(forKey: DefaultsKey.enabled)
        self.localIPAddress = Self.readLocalIPv4()
    }

    func configure(store: SystemMonitorStore) {
        self.store = store
        self.localIPAddress = Self.readLocalIPv4()
        if isEnabled {
            startListener()
        }
    }

    func regeneratePIN() {
        pinCode = Self.generatePIN()
    }

    func refreshIP() {
        localIPAddress = Self.readLocalIPv4()
    }

    private static func generatePIN() -> String {
        String(format: "%06d", Int.random(in: 0...999999))
    }

    static func readLocalIPv4() -> String {
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPtr) == 0, let first = ifaddrPtr else {
            return "127.0.0.1"
        }
        defer { freeifaddrs(ifaddrPtr) }

        var preferred: String?
        var fallback: String?
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let current = ptr {
            let ifa = current.pointee
            let name = String(cString: ifa.ifa_name)
            let flags = Int32(ifa.ifa_flags)
            let isUp = (flags & IFF_UP) != 0 && (flags & IFF_RUNNING) != 0 && (flags & IFF_LOOPBACK) == 0
            if isUp, let addr = ifa.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) {
                var hostBuf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &hostBuf, socklen_t(hostBuf.count), nil, 0, NI_NUMERICHOST) == 0 {
                    let ip = String(cString: hostBuf)
                    if name == "en0" {
                        preferred = ip
                    } else if name.hasPrefix("en") && fallback == nil {
                        fallback = ip
                    }
                }
            }
            ptr = ifa.ifa_next
        }
        return preferred ?? fallback ?? "127.0.0.1"
    }

    private func startListener() {
        stopListener()
        lastError = nil
        localIPAddress = Self.readLocalIPv4()

        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            lastError = "Porta inválida: \(port)"
            return
        }

        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            let listener = try NWListener(using: params, on: nwPort)

            let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.6.0"
            let chip = store?.snapshot?.chipName ?? "Apple Silicon"
            var txt = NWTXTRecord()
            txt["host"] = hostDisplayName
            txt["chip"] = chip
            txt["ver"] = appVersion
            txt["pin"] = requirePIN ? "1" : "0"
            txt["ip"] = localIPAddress
            txt["port"] = "\(port)"
            txt["kind"] = "mac"

            listener.service = NWListener.Service(
                name: hostDisplayName,
                type: Self.bonjourType,
                txtRecord: txt
            )

            listener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    switch state {
                    case .ready:
                        self.isRunning = true
                        self.isServerRunningFlag = true
                        self.lastError = nil
                    case .failed(let err):
                        self.isRunning = false
                        self.isServerRunningFlag = false
                        self.lastError = err.localizedDescription
                    case .cancelled:
                        self.isRunning = false
                        self.isServerRunningFlag = false
                    default:
                        break
                    }
                }
            }

            listener.newConnectionHandler = { [weak self] conn in
                self?.handleConnection(conn)
            }

            self.listener = listener
            listener.start(queue: serverQueue)
        } catch {
            lastError = error.localizedDescription
            isRunning = false
        }
    }

    func stopListener() {
        listener?.cancel()
        listener = nil
        isRunning = false
        isServerRunningFlag = false
    }

    nonisolated private func handleConnection(_ conn: NWConnection) {
        conn.start(queue: serverQueue)
        conn.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, _, error in
            guard let self else {
                conn.cancel()
                return
            }
            if error != nil || data == nil {
                conn.cancel()
                return
            }
            guard let requestText = String(data: data!, encoding: .utf8) else {
                conn.cancel()
                return
            }

            let lines = requestText.components(separatedBy: "\r\n")
            guard let requestLine = lines.first else {
                conn.cancel()
                return
            }
            let parts = requestLine.split(separator: " ")
            guard parts.count >= 2 else {
                conn.cancel()
                return
            }
            let method = String(parts[0])
            let rawPath = String(parts[1])

            if method == "OPTIONS" {
                self.sendHTTP(conn: conn, status: "204 No Content", body: Data())
                return
            }

            var headers: [String: String] = [:]
            for line in lines.dropFirst() {
                if line.isEmpty { break }
                if let idx = line.firstIndex(of: ":") {
                    let key = line[..<idx].trimmingCharacters(in: .whitespaces).lowercased()
                    let val = line[line.index(after: idx)...].trimmingCharacters(in: .whitespaces)
                    headers[key] = val
                }
            }

            let urlComp = URLComponents(string: "http://local\(rawPath)")
            let path = urlComp?.path ?? rawPath
            let queryPIN = urlComp?.queryItems?.first(where: { $0.name == "pin" })?.value
            let providedPIN = headers["x-monitormac-pin"] ?? queryPIN ?? ""

            let remoteIP = "\(conn.endpoint)"

            Task { @MainActor [weak self] in
                guard let self else {
                    conn.cancel()
                    return
                }

                // Track active LAN clients (last 15s)
                let now = Date()
                self.clientTimeLock.lock()
                self.lastClientUptime = ProcessInfo.processInfo.systemUptime
                self.clientTimeLock.unlock()
                self.recentClientTimestamps[remoteIP] = now
                self.recentClientTimestamps = self.recentClientTimestamps.filter { now.timeIntervalSince($0.value) < 15 }
                self.recentClientsCount = self.recentClientTimestamps.count

                if path == "/api/v1/info" {
                    let snap = self.store?.snapshot
                    let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.6.0"
                    let info = RemoteHostInfo(
                        protocolVersion: 1,
                        hostName: self.hostDisplayName,
                        chipName: snap?.chipName ?? "Apple Silicon",
                        osVersion: snap?.osVersion ?? ProcessInfo.processInfo.operatingSystemVersionString,
                        appVersion: appVersion,
                        cpuCores: snap?.cpuCores.count ?? ProcessInfo.processInfo.processorCount,
                        gpuCores: snap?.gpuCoreCount ?? 0,
                        memoryGB: Double(snap?.memoryTotalBytes ?? ProcessInfo.processInfo.physicalMemory) / 1_073_741_824.0,
                        pinRequired: self.requirePIN,
                        deviceKind: "mac"
                    )
                    let data = (try? JSONEncoder().encode(info)) ?? Data()
                    self.sendHTTP(conn: conn, status: "200 OK", body: data)
                    return
                }

                if path == "/api/v1/telemetry" {
                    if self.requirePIN && providedPIN != self.pinCode {
                        let errData = Data("{\"error\":\"PIN inválido ou ausente\"}".utf8)
                        self.sendHTTP(conn: conn, status: "401 Unauthorized", body: errData)
                        return
                    }
                    guard let packet = self.store?.currentRemotePacket() else {
                        let errData = Data("{\"error\":\"Telemetria ainda carregando\"}".utf8)
                        self.sendHTTP(conn: conn, status: "503 Service Unavailable", body: errData)
                        return
                    }
                    let encoder = JSONEncoder()
                    encoder.dateEncodingStrategy = .iso8601
                    let body = (try? encoder.encode(packet)) ?? Data()
                    self.sendHTTP(conn: conn, status: "200 OK", body: body)
                    return
                }

                let notFound = Data("{\"error\":\"Endpoint não encontrado\"}".utf8)
                self.sendHTTP(conn: conn, status: "404 Not Found", body: notFound)
            }
        }
    }

    nonisolated private func sendHTTP(conn: NWConnection, status: String, body: Data) {
        let headerLines = [
            "HTTP/1.1 \(status)",
            "Content-Type: application/json; charset=utf-8",
            "Access-Control-Allow-Origin: *",
            "Access-Control-Allow-Headers: X-MonitorMac-PIN, Content-Type",
            "Access-Control-Allow-Methods: GET, OPTIONS",
            "Cache-Control: no-store",
            "Content-Length: \(body.count)",
            "Connection: close"
        ]
        var responseData = Data((headerLines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
        responseData.append(body)
        conn.send(content: responseData, isComplete: true, completion: .contentProcessed { [weak self] _ in
            guard let self else {
                conn.cancel()
                return
            }
            self.serverQueue.asyncAfter(deadline: .now() + 0.15) {
                conn.cancel()
            }
        })
    }

    private func startForSelfTest(port: UInt16, store: SystemMonitorStore) {
        stopListener()
        self.store = store
        self.localIPAddress = Self.readLocalIPv4()
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return }
        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            let listener = try NWListener(using: params, on: nwPort)
            listener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    switch state {
                    case .ready:
                        self.isRunning = true
                        self.isServerRunningFlag = true
                        self.lastError = nil
                    case .failed(let err):
                        self.isRunning = false
                        self.isServerRunningFlag = false
                        self.lastError = err.localizedDescription
                    case .cancelled:
                        self.isRunning = false
                        self.isServerRunningFlag = false
                    default:
                        break
                    }
                }
            }
            listener.newConnectionHandler = { [weak self] conn in
                self?.handleConnection(conn)
            }
            self.listener = listener
            listener.start(queue: serverQueue)
        } catch {
            self.lastError = error.localizedDescription
        }
    }

    static func runSelfTestAndExit() -> Never {
        let testPort: UInt16 = 48799
        let store = SystemMonitorStore()
        store.start()

        let server = RemoteTelemetryServer.shared
        let prevPIN = server.requirePIN
        // Disable PIN check strictly in memory for self-test
        server.startForSelfTest(port: testPort, store: store)

        let deadline = Date().addingTimeInterval(3.5)
        while Date() < deadline && (!server.isRunning || store.currentRemotePacket() == nil) {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }

        var passed = false
        var testOutput = ""
        let sem = DispatchSemaphore(value: 0)
        let running = server.isRunning
        let errStr = server.lastError ?? "none"
        let hasPacket = store.currentRemotePacket() != nil

        Task.detached {
            do {
                guard running else {
                    throw NSError(domain: "SelfTest", code: 0, userInfo: [NSLocalizedDescriptionKey: "Listener not ready (lastError=\(errStr), hasPacket=\(hasPacket))"])
                }
                let infoURL = URL(string: "http://127.0.0.1:\(testPort)/api/v1/info")!
                let (infoData, infoResp) = try await URLSession.shared.data(from: infoURL)
                guard let infoHTTP = infoResp as? HTTPURLResponse, infoHTTP.statusCode == 200 else {
                    throw NSError(domain: "SelfTest", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid /info HTTP status"])
                }
                let info = try JSONDecoder().decode(RemoteHostInfo.self, from: infoData)

                var telReq = URLRequest(url: URL(string: "http://127.0.0.1:\(testPort)/api/v1/telemetry")!)
                if prevPIN {
                    let pin = await MainActor.run { server.pinCode }
                    telReq.setValue(pin, forHTTPHeaderField: "X-MonitorMac-PIN")
                }
                let (telData, telResp) = try await URLSession.shared.data(for: telReq)
                guard let telHTTP = telResp as? HTTPURLResponse, telHTTP.statusCode == 200 else {
                    throw NSError(domain: "SelfTest", code: 2, userInfo: [NSLocalizedDescriptionKey: "Invalid /telemetry HTTP status"])
                }
                let decoder = JSONDecoder()
                decoder.dateDecodingStrategy = .iso8601
                let packet = try decoder.decode(RemoteTelemetryPacket.self, from: telData)

                testOutput = """
                REMOTE SELF-TEST: PASS
                  /api/v1/info -> host="\(info.hostName)" chip="\(info.chipName)" ver=\(info.appVersion) cores=\(info.cpuCores) gpuCores=\(info.gpuCores)
                  /api/v1/telemetry -> cpu=\(Int(packet.snapshot.cpuTotalPercent.rounded()))% cores=\(packet.snapshot.cpuCores.count) gpu=\(Int(packet.snapshot.gpuDevicePercent.rounded()))% memPressure=\(Int((packet.snapshot.memoryPressurePercent ?? 0).rounded()))% procs=\(packet.processes.count) bytes=\(telData.count)
                """
                passed = true
            } catch {
                testOutput = "REMOTE SELF-TEST: FAIL — \(error.localizedDescription)"
            }
            sem.signal()
        }

        while sem.wait(timeout: .now()) == .timedOut {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }

        server.stopListener()
        print(testOutput)
        exit(passed ? 0 : 1)
    }
}
