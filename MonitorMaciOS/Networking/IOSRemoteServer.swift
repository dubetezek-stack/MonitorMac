import Foundation
import Network
import UIKit
import Darwin

@MainActor
final class IOSRemoteServer: ObservableObject {
    static let shared = IOSRemoteServer()
    static let bonjourType = "_monitormac._tcp"
    static let defaultPort: UInt16 = 48721

    private enum DefaultsKey {
        static let enabled = "iPhoneMonitor.RemoteEnabled"
        static let port = "iPhoneMonitor.RemotePort"
        static let requirePIN = "iPhoneMonitor.RemoteRequirePIN"
        static let pinCode = "iPhoneMonitor.RemotePIN"
    }

    @Published var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: DefaultsKey.enabled)
            UIApplication.shared.isIdleTimerDisabled = isEnabled
            if isEnabled {
                LocaliPhoneStore.shared.start()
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

    let deviceDisplayName: String
    private var listener: NWListener?
    private let serverQueue = DispatchQueue(label: "com.monitormac.ios.remote.server", qos: .userInitiated)
    private var recentClientTimestamps: [String: Date] = [:]
    nonisolated(unsafe) var isServerRunningFlag = false

    private init() {
        self.deviceDisplayName = UIDevice.current.name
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

    func restoreIfEnabled() {
        localIPAddress = Self.readLocalIPv4()
        UIApplication.shared.isIdleTimerDisabled = isEnabled
        if isEnabled {
            LocaliPhoneStore.shared.start()
            if !isRunning {
                startListener()
            }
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

            let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.6.1"
            let snap = LocaliPhoneStore.shared.snapshot
            let specs = LocaliPhoneHardware.current
            let kind = UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
            let chip = snap?.cpuModelName ?? specs.cpuModelName
            let model = snap?.modelName ?? specs.modelName

            var txt = NWTXTRecord()
            txt["host"] = deviceDisplayName
            txt["chip"] = chip
            txt["ver"] = appVersion
            txt["pin"] = requirePIN ? "1" : "0"
            txt["ip"] = localIPAddress
            txt["port"] = "\(port)"
            txt["kind"] = kind
            txt["model"] = model

            listener.service = NWListener.Service(
                name: deviceDisplayName,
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
            isServerRunningFlag = false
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

                let now = Date()
                self.recentClientTimestamps[remoteIP] = now
                self.recentClientTimestamps = self.recentClientTimestamps.filter { now.timeIntervalSince($0.value) < 15 }
                self.recentClientsCount = self.recentClientTimestamps.count

                if path == "/api/v1/info" {
                    let info = LocaliPhoneStore.shared.currentHostInfo(port: self.port, pinRequired: self.requirePIN)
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
                    guard let packet = LocaliPhoneStore.shared.currentRemotePacket() else {
                        let errData = Data("{\"error\":\"Telemetria do iPhone ainda carregando\"}".utf8)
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
}
