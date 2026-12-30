import Foundation
import Network
import UIKit
import Darwin

struct IOSMacTarget: Identifiable, Hashable, Codable, Sendable {
    let id: String
    var displayName: String
    var host: String
    var port: Int
    var chipName: String
    var pinRequired: Bool
    var pin: String?
    var appVersion: String? = nil
    var isManual: Bool = false
    var deviceKind: String? = nil
    var deviceModel: String? = nil

    var hostPortKey: String { "\(host):\(port)" }
}

@MainActor
final class IOSMacBrowser: ObservableObject {
    static let shared = IOSMacBrowser()
    static let bonjourType = "_monitormac._tcp"
    static let defaultPort = 48721

    private enum Keys {
        static let savedMacs = "MonitorMacIOS.SavedMacs"
        static let savedPINs = "MonitorMacIOS.SavedPINs"
    }

    @Published private(set) var discoveredMacs: [IOSMacTarget] = []
    @Published var savedMacs: [IOSMacTarget] = [] {
        didSet { persistSavedMacs() }
    }
    @Published private(set) var isBrowsing = false

    private var browser: NWBrowser?
    private let browserQueue = DispatchQueue(label: "com.monitormac.ios.browser", qos: .utility)
    private var resolvedByEndpoint: [String: IOSMacTarget] = [:]
    private var pinCache: [String: String] = [:]

    private init() {
        if let data = UserDefaults.standard.data(forKey: Keys.savedMacs),
           let decoded = try? JSONDecoder().decode([IOSMacTarget].self, from: data) {
            self.savedMacs = decoded
        }
        if let dict = UserDefaults.standard.dictionary(forKey: Keys.savedPINs) as? [String: String] {
            self.pinCache = dict
        }
    }

    func start() {
        guard browser == nil else { return }
        let params = NWParameters.tcp
        params.includePeerToPeer = true
        let descriptor = NWBrowser.Descriptor.bonjourWithTXTRecord(
            type: Self.bonjourType,
            domain: nil
        )
        let nwBrowser = NWBrowser(for: descriptor, using: params)

        nwBrowser.stateUpdateHandler = { [weak self] state in
            Task { @MainActor [weak self] in
                switch state {
                case .ready: self?.isBrowsing = true
                case .failed, .cancelled: self?.isBrowsing = false
                default: break
                }
            }
        }

        nwBrowser.browseResultsChangedHandler = { [weak self] results, _ in
            self?.handleResults(results)
        }

        self.browser = nwBrowser
        nwBrowser.start(queue: browserQueue)
    }

    func restart() {
        stop()
        resolvedByEndpoint.removeAll()
        discoveredMacs.removeAll()
        start()
    }

    func stop() {
        browser?.cancel()
        browser = nil
        isBrowsing = false
    }

    func addOrUpdateSaved(_ target: IOSMacTarget) {
        if let pin = target.pin, !pin.isEmpty {
            savePIN(pin, forHostKey: target.hostPortKey)
        }
        if let idx = savedMacs.firstIndex(where: { $0.hostPortKey == target.hostPortKey }) {
            savedMacs[idx] = target
        } else {
            savedMacs.append(target)
            savedMacs.sort { $0.displayName < $1.displayName }
        }
    }

    func removeSaved(id: String) {
        savedMacs.removeAll { $0.id == id }
    }

    func savedPIN(forHostKey key: String) -> String? {
        if let p = pinCache[key], !p.isEmpty { return p }
        return nil
    }

    func savePIN(_ pin: String, forHostKey key: String) {
        pinCache[key] = pin
        UserDefaults.standard.set(pinCache, forKey: Keys.savedPINs)
    }

    private func persistSavedMacs() {
        if let data = try? JSONEncoder().encode(savedMacs) {
            UserDefaults.standard.set(data, forKey: Keys.savedMacs)
        }
    }

    nonisolated private func handleResults(_ results: Set<NWBrowser.Result>) {
        var activeKeys: Set<String> = []

        for result in results {
            guard case let .service(name, _, _, _) = result.endpoint else { continue }
            let key = name
            activeKeys.insert(key)

            var chip = "Apple Silicon"
            var pinRequired = false
            var hostName = name
            var txtIP: String?
            var txtPort: Int?
            var appVersion: String?
            var deviceKind: String?
            var deviceModel: String?

            if case let .bonjour(txt) = result.metadata {
                if let c = txt.dictionary["chip"] { chip = c }
                if let h = txt.dictionary["host"] { hostName = h }
                if let p = txt.dictionary["pin"] { pinRequired = (p == "1") }
                if let ip = txt.dictionary["ip"], Self.isValidIPv4(ip) { txtIP = ip }
                if let portStr = txt.dictionary["port"], let parsed = Int(portStr), parsed > 0 { txtPort = parsed }
                if let ver = txt.dictionary["ver"], !ver.isEmpty { appVersion = ver }
                if let kind = txt.dictionary["kind"], !kind.isEmpty { deviceKind = kind }
                if let model = txt.dictionary["model"], !model.isEmpty { deviceModel = model }
            }

            Task { @MainActor [weak self] in
                guard let self else { return }
                // Skip this iPhone's own advertised remote service
                if hostName == UIDevice.current.name && IOSRemoteServer.shared.isRunning {
                    self.resolvedByEndpoint.removeValue(forKey: key)
                    self.discoveredMacs = Array(self.resolvedByEndpoint.values).sorted { $0.displayName < $1.displayName }
                    return
                }
                if let ipv4 = txtIP {
                    let portInt = txtPort ?? Self.defaultPort
                    let hostKey = "\(ipv4):\(portInt)"
                    let target = IOSMacTarget(
                        id: hostKey,
                        displayName: hostName,
                        host: ipv4,
                        port: portInt,
                        chipName: chip,
                        pinRequired: pinRequired,
                        pin: self.savedPIN(forHostKey: hostKey),
                        appVersion: appVersion,
                        isManual: false,
                        deviceKind: deviceKind,
                        deviceModel: deviceModel
                    )
                    self.resolvedByEndpoint[key] = target
                    self.discoveredMacs = Array(self.resolvedByEndpoint.values).sorted { $0.displayName < $1.displayName }
                } else {
                    self.resolveEndpoint(
                        result.endpoint,
                        key: key,
                        displayName: hostName,
                        chip: chip,
                        pinRequired: pinRequired,
                        appVersion: appVersion,
                        deviceKind: deviceKind,
                        deviceModel: deviceModel
                    )
                }
            }
        }

        Task { @MainActor [weak self] in
            guard let self else { return }
            self.resolvedByEndpoint = self.resolvedByEndpoint.filter { activeKeys.contains($0.key) }
            self.discoveredMacs = Array(self.resolvedByEndpoint.values).sorted { $0.displayName < $1.displayName }
        }
    }

    nonisolated private static func isValidIPv4(_ ip: String) -> Bool {
        let trimmed = ip.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "127.0.0.1", !trimmed.contains(":") else { return false }
        var addr = in_addr()
        return trimmed.withCString { inet_pton(AF_INET, $0, &addr) } == 1
    }

    private func resolveEndpoint(
        _ endpoint: NWEndpoint,
        key: String,
        displayName: String,
        chip: String,
        pinRequired: Bool,
        appVersion: String?,
        deviceKind: String?,
        deviceModel: String?
    ) {
        let params = NWParameters.tcp
        if let ipOpts = params.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options {
            ipOpts.version = .v4
        }
        let conn = NWConnection(to: endpoint, using: params)
        conn.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                if let remoteEP = conn.currentPath?.remoteEndpoint,
                   case let .hostPort(host, port) = remoteEP {
                    var hostStr = "\(host)"
                    if let pct = hostStr.firstIndex(of: "%") {
                        hostStr = String(hostStr[..<pct])
                    }
                    if hostStr.lowercased().hasPrefix("fe80:") {
                        conn.cancel()
                        return
                    }
                    let portInt = Int(port.rawValue)
                    let hostKey = "\(hostStr):\(portInt)"
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        let target = IOSMacTarget(
                            id: hostKey,
                            displayName: displayName,
                            host: hostStr,
                            port: portInt,
                            chipName: chip,
                            pinRequired: pinRequired,
                            pin: self.savedPIN(forHostKey: hostKey),
                            appVersion: appVersion,
                            isManual: false,
                            deviceKind: deviceKind,
                            deviceModel: deviceModel
                        )
                        self.resolvedByEndpoint[key] = target
                        self.discoveredMacs = Array(self.resolvedByEndpoint.values).sorted { $0.displayName < $1.displayName }
                    }
                }
                conn.cancel()
            case .failed, .cancelled:
                conn.cancel()
            default:
                break
            }
        }
        conn.start(queue: browserQueue)
    }

    static func testConnection(host: String, port: Int, pin: String?) async -> Result<RemoteHostInfo, Error> {
        var components = URLComponents()
        components.scheme = "http"
        components.host = host.trimmingCharacters(in: .whitespacesAndNewlines)
        components.port = port
        components.path = "/api/v1/info"
        guard let url = components.url else {
            return .failure(NSError(
                domain: "MonitorMacIOS",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "Endereço inválido."]
            ))
        }

        var req = URLRequest(url: url, timeoutInterval: 4.5)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        if let pin, !pin.isEmpty {
            req.setValue(pin, forHTTPHeaderField: "X-MonitorMac-PIN")
        }

        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse else {
                return .failure(NSError(
                    domain: "MonitorMacIOS",
                    code: -2,
                    userInfo: [NSLocalizedDescriptionKey: "Resposta inválida."]
                ))
            }
            if http.statusCode == 401 {
                return .failure(NSError(
                    domain: "MonitorMacIOS",
                    code: 401,
                    userInfo: [NSLocalizedDescriptionKey: "PIN inválido ou obrigatório."]
                ))
            }
            guard http.statusCode == 200 else {
                return .failure(NSError(
                    domain: "MonitorMacIOS",
                    code: http.statusCode,
                    userInfo: [NSLocalizedDescriptionKey: "Erro HTTP \(http.statusCode)."]
                ))
            }
            let info = try JSONDecoder().decode(RemoteHostInfo.self, from: data)
            return .success(info)
        } catch {
            return .failure(error)
        }
    }
}
