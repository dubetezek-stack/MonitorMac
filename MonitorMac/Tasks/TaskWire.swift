import Foundation
#if os(macOS)
import IOKit.ps
#endif
import Network
import CryptoKit
#if os(macOS)
import SystemConfiguration
#endif

/// Parte do Mac que a tarefa ocupa. Cada uma tem a sua fila.
enum TaskLane: String, Codable, CaseIterable, Sendable {
    case gpu, cpu, media, neural
    var name: String { switch self { case .gpu: return "GPU"; case .cpu: return "CPU"; case .media: return "Chip de vídeo"; case .neural: return "Chip de IA" } }
}

enum TaskKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case blender, video, photos, speech, ai
    var id: String { rawValue }
    var name: String { switch self { case .blender: return "Blender"; case .video: return "Vídeos"; case .photos: return "Fotos"; case .speech: return "Transcrever"; case .ai: return "IA em textos" } }
    var icon: String { switch self { case .blender: return "cube.transparent"; case .video: return "film"; case .photos: return "photo.on.rectangle.angled"; case .speech: return "waveform"; case .ai: return "sparkles" } }
    var lane: TaskLane { switch self { case .blender: return .gpu; case .video: return .media; case .photos: return .cpu; case .speech, .ai: return .neural } }
    /// Plural usado nos contadores
    func units(_ n: Int) -> String {
        switch self { case .blender, .photos: return n == 1 ? "foto" : "fotos"; case .video: return n == 1 ? "vídeo" : "vídeos"; case .speech: return n == 1 ? "gravação" : "gravações"; case .ai: return n == 1 ? "texto" : "textos" }
    }
}

struct TaskSpec: Codable, Equatable, Sendable {
    var kind = TaskKind.blender
    // Blender
    var camera: String?
    var frame: Int?
    var width: Int?
    var samples: Int?
    // Arquivos
    var preset: String?
    var size: Int?
    var quality: Double?
    var language: String?
    var prompt: String?
    /// Quantas ao mesmo tempo em cada Mac. O AVIF já usa vários núcleos por foto: juntar só atrapalha.
    var hands: Int { kind == .photos && preset == "avif" ? 1 : 8 }
}

/// Uso de um Mac agora
struct MacLoad: Codable, Equatable, Sendable { var memTotal: Int64, memUsed: Int64, swap: Int64, pressure: Double?, level: Int, cpu: Double, gpu: Double, diskFree: Int64 }

struct WorkerInfo: Codable, Equatable, Sendable {
    var name: String
    var chip: String
    var blender: String?
    var freeBytes: Int64
    var slots: [String: Int]
    var macs: [String]
    var system: Int
    var temp: Double?
    /// Memória da GPU e versão do motor de IA
    var gpuBytes: Int64?
    var room: Int64? // livres para IA agora
    var engine: String?
    var omlx: String? // motor MLX dividido: a versão, ou vazio quando dá para instalar
    var mlx: [String]? // modelos MLX que já estão neste Mac
    /// Os Macs do cluster de quem responde: identificação e nome, sem chaves
    var members: [String: String]?
    var load: MacLoad?
}

/// O que um Mac pede ao outro para dividir um modelo MLX com ele.
struct MLXJoin: Codable, Sendable {
    struct File: Codable, Equatable, Sendable { var name: String; var size: Int64; var sha: String? } // sha só nos arquivos pequenos
    static let kinds: Set<String> = ["json", "safetensors", "jinja", "txt", "model", "tiktoken"]
    var model: String
    var files: [File]
    var plan = "", mark = "", token = ""
    var most: Int64 = 0 // memória que a pessoa deixou usar no outro Mac
    var mtp = false

    /// O outro Mac confere tudo antes de usar: nada aqui vira caminho ou comando sem passar por isto.
    var isSafe: Bool {
        func only(_ s: String, _ extra: String, _ n: ClosedRange<Int>) -> Bool { n.contains(s.utf8.count) && s.unicodeScalars.allSatisfy { ($0.isASCII && $0.properties.isAlphabetic) || ("0"..."9").contains($0) || extra.unicodeScalars.contains($0) } }
        func plain(_ s: String) -> Bool { only(s, "._- +", 1...150) && !s.hasPrefix(".") && !s.contains("..") }
        return plain(model) && !model.contains("__") && (1...200).contains(files.count) && Set(files.map(\.name)).count == files.count && files.contains { $0.name == "config.json" }
            && files.allSatisfy { f in plain(f.name) && Self.kinds.contains((f.name as NSString).pathExtension) && (1...60_000_000_000).contains(f.size) && f.sha.map { $0.count == 64 && only($0, "", 64...64) } ?? true }
            && only(plan, "+/=_-", 0...400_000) && !plan.hasPrefix("-") && (mark.isEmpty || only(mark, "", 64...64)) && (token.isEmpty || only(token, "", 48...64))
    }
}

/// Um modelo que outro Mac do cluster pode copiar.
struct AIShelf: Codable, Equatable, Sendable {
    struct File: Codable, Equatable, Sendable { var name: String; var size: Int64 }
    var id: String, name: String, bytes: Int64, arch: String, talk: [Int64], aside: Int64, mlx: Bool, size: String
    var pte: Bool? // formato do motor da Meta
    static func tag(_ id: String) -> String { SHA256.hash(data: Data(id.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined() }
    static func plain(_ s: String) -> Bool { (1...150).contains(s.utf8.count) && !s.hasPrefix(".") && !s.contains("..") && s.unicodeScalars.allSatisfy { $0.value >= 32 && $0 != "/" && $0 != "\\" && $0 != ":" } }
}

/// Retrato das tarefas para o iPhone.
struct CenterState: Codable, Equatable, Sendable {
    struct Card: Codable, Equatable, Identifiable, Sendable { var id: String; var name: String; var status: String; var progress: Double; var temp: Double?; var route: String?; var done: Int; var out: Bool }
    struct Job: Codable, Equatable, Identifiable, Sendable { var id: String; var name: String; var kind: TaskKind; var phase: String; var text: String; var done: Int; var failed: Int; var total: Int; var remaining: Double?; var cards: [Card] }
    var name: String
    var jobs: [Job]
    var ai: AIShare? // modelo ligado neste Mac, para o chat do iPhone
    var load: MacLoad?; var temp: Double?; var chip: String?
    var battery: MacBattery? // nulo no Mac de mesa
}

/// Bateria de um Mac portátil.
struct MacBattery: Codable, Equatable, Sendable {
    var percent: Int, plugged: Bool, charging: Bool
    var minutes: Int? // até completar, se carregando; até acabar, se fora da tomada

    var text: String {
        let t = minutes.map { ($0 < 60 ? "\($0) min" : $0 % 60 == 0 ? "\($0 / 60) h" : "\($0 / 60) h \($0 % 60) min").replacingOccurrences(of: " ", with: "\u{00A0}") } // não quebra a linha no meio do tempo
        if charging { return "Carregando" + (t.map { ", \($0) para completar" } ?? "") }
        if plugged { return percent >= 95 ? "Carregada, na tomada" : "Na tomada, sem carregar" }
        return "Fora da tomada" + (t.map { ", cerca de \($0) restantes" } ?? "")
    }
    #if os(macOS)
    static func read() -> MacBattery? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(), let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        return list.lazy.compactMap { from(IOPSGetPowerSourceDescription(info, $0)?.takeUnretainedValue() as? [String: Any] ?? [:]) }.first
    }
    /// Só a bateria interna conta: um no-break também aparece na lista do sistema.
    static func from(_ d: [String: Any]) -> MacBattery? {
        guard d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType, d[kIOPSIsPresentKey] as? Bool != false, let now = d[kIOPSCurrentCapacityKey] as? Int, let top = d[kIOPSMaxCapacityKey] as? Int, top > 0 else { return nil }
        let plugged = d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue, charging = d[kIOPSIsChargingKey] as? Bool == true
        let left = (charging ? d[kIOPSTimeToFullChargeKey] : plugged ? nil : d[kIOPSTimeToEmptyKey]) as? Int // -1: o sistema ainda está calculando
        return MacBattery(percent: min(100, max(0, Int((Double(now) / Double(top) * 100).rounded()))), plugged: plugged, charging: charging, minutes: left.flatMap { $0 > 0 ? $0 : nil })
    }
    #endif
}

extension TelemetrySnapshot {
    /// Bateria de um Mac portátil ou de um iPhone, que só manda o texto do estado. Nula no Mac de mesa e em versões antigas.
    var battery: MacBattery? {
        guard let p = batteryPercent else { return nil }
        let l = batteryStateLabel, charging = batteryCharging ?? (l == "Carregando")
        return MacBattery(percent: Int(p.rounded()), plugged: batteryPlugged ?? (charging || l == "Carregada"), charging: charging, minutes: batteryMinutes)
    }
    func with(_ b: MacBattery?) -> TelemetrySnapshot {
        var s = self; s.batteryPercent = b.map { Double($0.percent) }; s.batteryStateLabel = b?.text; s.batteryPlugged = b?.plugged; s.batteryCharging = b?.charging; s.batteryMinutes = b?.minutes; return s
    }
}

/// App aberto no iPhone, visto pelo Mac.
struct PhoneApp: Codable, Equatable, Identifiable, Sendable { var id: String; var name: String; var version: String?; var pid: Int }

enum TaskWire {
    static let taskService = "_mmtarefa._tcp"
    static let pairService = "_mmparear._tcp"

    struct Request: Codable, Sendable {
        var op: String // info, cena, limpar, fazer, vigia, velocidade, ia, tunel, motor, modelo, estado, comando, chat, chat-estado, chat-relatorio, conversas, apps, icone, modelos, modelo-ligar, modelo-desligar, estante, pegar
        var from: String
        var nonce = UUID().uuidString
        var proof = Data()
        var scene: String?
        var size: Int64?
        var sha: String?
        var ext: String?
        var spec: TaskSpec?
        var job: String?
        var command: String?
        var near: Bool? // ia: a conexão é por Thunderbolt
        var mlx: MLXJoin? // ia e modelo: dividir um modelo MLX

        init(_ op: String, from: String) { self.op = op; self.from = from }
        private var seal: Data { Data("\(op)|\(from)|\(nonce)|\(job ?? "")|\(command ?? "")".utf8) }
        /// Prova de quem está pedindo: um autorizado não consegue se passar por outro.
        mutating func sign(_ secret: Data) { proof = Data(HMAC<SHA256>.authenticationCode(for: seal, using: SymmetricKey(data: secret))) }
        func isSigned(by secret: Data) -> Bool { HMAC<SHA256>.isValidAuthenticationCode(proof, authenticating: seal, using: SymmetricKey(data: secret)) }
    }
    struct Output: Codable, Sendable { var ext: String; var size: Int64; var sha: String }
    struct Reply: Codable, Sendable {
        var ok = true
        var error: String?
        var retry: Bool?
        var worker: Bool?
        var info: WorkerInfo?
        var have: Bool?
        var progress: Double?
        var stage: String?
        var temp: Double?
        var outputs: [Output]?
        var state: CenterState?
        var ai: AIShare?
        var text: String?
        var menu: AIMenu?
        var shelf: [AIShelf]?
        var files: [AIShelf.File]?
        var apps: [PhoneApp]?
        var image: Data?
    }

    static func safeExt(_ s: String?) -> String? {
        guard let s = s?.lowercased(), (1...8).contains(s.count), s.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }; return s
    }
}

// MARK: - Caminhos de rede

struct TaskRoute: Equatable, Sendable {
    enum Kind: Int, Sendable { case thunderbolt, cable, wifi, auto
        var name: String { switch self { case .thunderbolt: return "Thunderbolt"; case .cable: return "Cabo de rede"; case .wifi: return "Wi-Fi"; case .auto: return "Rede" } }
    }
    let endpoint: NWEndpoint
    let kind: Kind
}

/// Endereço deste aparelho em cada rede.
struct LocalNet: Equatable, Sendable {
    let name: String
    let kind: TaskRoute.Kind
    let ip: UInt32
    let mask: UInt32
    let mac: String?
    var linkMbps = 0 // o que a placa informa; 0 quando não informa
    /// Velocidade para comparar caminhos. A do Wi-Fi é só no papel, então vale um número prudente.
    var speed: Int { Self.speed(kind, linkMbps) }
    static func speed(_ k: TaskRoute.Kind, _ mbps: Int) -> Int { k == .thunderbolt ? 10_000 : k == .wifi ? 300 : mbps > 0 ? mbps : 1000 }
    var text: String { "\(ip >> 24).\(ip >> 16 & 255).\(ip >> 8 & 255).\(ip & 255)" }
    var broadcast: UInt32 { ip | ~mask }

    static func parse(_ s: Substring) -> UInt32? {
        let p = s.split(separator: ".", omittingEmptySubsequences: false).compactMap { UInt8($0) }
        return p.count == 4 ? p.reduce(0) { $0 << 8 | UInt32($1) } : nil
    }

    static func all() -> [LocalNet] {
        var kinds: [String: TaskRoute.Kind] = [:]
        #if os(macOS)
        for i in (SCNetworkInterfaceCopyAll() as? [SCNetworkInterface]) ?? [] {
            guard let n = SCNetworkInterfaceGetBSDName(i) as String? else { continue }
            let type = SCNetworkInterfaceGetInterfaceType(i) as String? ?? "", label = SCNetworkInterfaceGetLocalizedDisplayName(i) as String? ?? ""
            kinds[n] = type == kSCNetworkInterfaceTypeIEEE80211 as String ? .wifi : label.contains("Thunderbolt") && !label.contains("Ethernet") ? .thunderbolt : .cable
        }
        #else
        kinds["en0"] = .wifi
        #endif
        var first: UnsafeMutablePointer<ifaddrs>?; guard getifaddrs(&first) == 0 else { return [] }; defer { freeifaddrs(first) }
        var macs: [String: String] = [:], speeds: [String: Int] = [:], found: [(String, UInt32, UInt32)] = []
        var p = first
        while let i = p?.pointee { defer { p = i.ifa_next }
            let n = String(cString: i.ifa_name); guard let a = i.ifa_addr, Int32(i.ifa_flags) & (IFF_UP | IFF_RUNNING) == (IFF_UP | IFF_RUNNING), Int32(i.ifa_flags) & IFF_LOOPBACK == 0 else { continue }
            if a.pointee.sa_family == UInt8(AF_INET), let m = i.ifa_netmask {
                let ip = a.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
                let mask = m.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
                found.append((n, ip, mask))
            }
            #if os(macOS)
            if a.pointee.sa_family == UInt8(AF_LINK) {
                if let d = i.ifa_data { let b = d.assumingMemoryBound(to: if_data.self).pointee.ifi_baudrate; speeds[n] = b >= 4_200_000_000 ? 10_000 : Int(b / 1_000_000) } // o contador só vai até 4,2 Gb/s
                a.withMemoryRebound(to: sockaddr_dl.self, capacity: 1) { d in
                    guard d.pointee.sdl_alen == 6 else { return }
                    let off = MemoryLayout<sockaddr_dl>.offset(of: \.sdl_data)! + Int(d.pointee.sdl_nlen)
                    let raw = UnsafeRawPointer(d).advanced(by: off); macs[n] = (0..<6).map { String(format: "%02x", raw.load(fromByteOffset: $0, as: UInt8.self)) }.joined(separator: ":")
                }
            }
            #endif
        }
        return found.compactMap { n, ip, mask in
            guard ip >> 16 != 0xA9FE else { return nil } // 169.254: porta sem rede de verdade
            guard let k = kinds[n] ?? (n.hasPrefix("bridge0") ? .thunderbolt : n.hasPrefix("en") ? .cable : nil) else { return nil } // VPN e redes virtuais ficam de fora
            return LocalNet(name: n, kind: k, ip: ip, mask: mask, mac: macs[n], linkMbps: speeds[n] ?? 0)
        }
    }

    /// "t10.0.5.1,c10.0.2.45,w10.0.2.81"
    static func advertise(_ nets: [LocalNet]) -> String {
        order(nets).map { (($0.kind == .thunderbolt ? "t" : $0.kind == .wifi ? "w" : "c") + $0.text) }.joined(separator: ",")
    }

    /// Na mesma ordem dos endereços; vai à parte para as versões antigas continuarem entendendo.
    static func speeds(_ nets: [LocalNet]) -> String { order(nets).map { "\($0.speed)" }.joined(separator: ",") }
    private static func order(_ nets: [LocalNet]) -> [LocalNet] { Array(nets.sorted { ($1.speed, $0.kind.rawValue, $0.ip) < ($0.speed, $1.kind.rawValue, $1.ip) }.prefix(6)) }

    /// Só os endereços da mesma rede que este aparelho, do mais rápido para o mais lento.
    static func routes(_ advertised: String, port: UInt16, mine: [LocalNet], speeds: String = "") -> [TaskRoute] {
        guard let port = NWEndpoint.Port(rawValue: port) else { return [] }
        let fast = speeds.split(separator: ",").map { Int($0) ?? 0 }
        return advertised.split(separator: ",").prefix(8).enumerated().compactMap { i, item -> (TaskRoute, Int)? in
            guard let ip = parse(item.dropFirst()) else { return nil }
            let theirs: TaskRoute.Kind = item.first == "t" ? .thunderbolt : item.first == "w" ? .wifi : .cable
            guard let best = mine.filter({ $0.ip & $0.mask == ip & $0.mask && $0.ip != ip }).max(by: { $0.speed < $1.speed }) else { return nil }
            let kind = TaskRoute.Kind(rawValue: max(best.kind.rawValue, theirs.rawValue))!
            // o caminho vale o lado mais lento
            return (TaskRoute(endpoint: .hostPort(host: .init(String(item.dropFirst())), port: port), kind: kind), min(best.speed, i < fast.count && fast[i] > 0 ? fast[i] : speed(theirs, 0)))
        }.sorted { ($1.1, $0.0.kind.rawValue) < ($0.1, $1.0.kind.rawValue) }.map(\.0)
    }

    /// Pacote que acorda um Mac dormindo.
    static func wake(_ macs: [String], from nets: [LocalNet]) {
        for mac in macs.prefix(8) {
            let b = mac.split(separator: ":").compactMap { UInt8($0, radix: 16) }; guard b.count == 6 else { continue }
            let packet = [UInt8](repeating: 255, count: 6) + (0..<16).flatMap { _ in b }
            for n in nets {
                let s = socket(AF_INET, SOCK_DGRAM, 0); guard s >= 0 else { continue }; defer { close(s) }
                var on: Int32 = 1; setsockopt(s, SOL_SOCKET, SO_BROADCAST, &on, 4)
                var me = sockaddr_in(); me.sin_len = 16; me.sin_family = sa_family_t(AF_INET); me.sin_addr.s_addr = n.ip.bigEndian
                _ = withUnsafePointer(to: &me) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(s, $0, 16) } }
                var to = me; to.sin_port = UInt16(9).bigEndian; to.sin_addr.s_addr = n.broadcast.bigEndian
                for _ in 0..<3 { _ = withUnsafePointer(to: &to) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sendto(s, packet, packet.count, 0, $0, 16) } } }
            }
        }
    }
}

struct FoundMac: Identifiable, Equatable {
    let id: String
    var name: String
    var pairEndpoint: NWEndpoint?
    var taskEndpoint: NWEndpoint?
    var helps = false
    var phone = false
    var joins = false
    var addresses = ""
    var speeds = ""
    var port: UInt16 = 0
}

/// Procura na rede os Macs que aceitam ajudar ou ser controlados.
@MainActor
final class TaskBrowser: ObservableObject {
    static let shared = TaskBrowser()
    @Published private(set) var macs: [FoundMac] = []
    @Published private(set) var nets: [LocalNet] = []
    private var browsers: [String: NWBrowser] = [:]
    private var seen: [String: [String: FoundMac]] = [:]
    private var monitor: NWPathMonitor?

    func start() {
        if monitor == nil {
            let m = NWPathMonitor(); monitor = m; nets = LocalNet.all()
            m.pathUpdateHandler = { [weak self] _ in let n = LocalNet.all(); Task { @MainActor [weak self] in if self?.nets != n { self?.nets = n } } }
            m.start(queue: TaskLink.queue)
        }
        for type in [TaskWire.pairService, TaskWire.taskService] where browsers[type] == nil {
            let b = NWBrowser(for: .bonjourWithTXTRecord(type: type, domain: nil), using: .tcp); browsers[type] = b
            b.browseResultsChangedHandler = { [weak self] results, _ in
                var found: [String: FoundMac] = [:]
                for r in results {
                    guard case let .service(id, _, _, _) = r.endpoint, UUID(uuidString: id) != nil else { continue }
                    var m = FoundMac(id: id, name: "Mac")
                    if case let .bonjour(t) = r.metadata {
                        let d = t.dictionary; m.name = TaskPairing.clean(d["name"] ?? "Mac"); m.helps = d["help"] == "1"; m.phone = d["phone"] == "1"; m.joins = d["add"] == "1"; m.addresses = d["ips"] ?? ""; m.speeds = d["mbps"] ?? ""; m.port = UInt16(d["port"] ?? "") ?? 0
                    }
                    if type == TaskWire.pairService { m.pairEndpoint = r.endpoint } else { m.taskEndpoint = r.endpoint }
                    found[id] = m
                }
                Task { @MainActor [weak self] in self?.seen[type] = found; self?.merge() }
            }
            b.stateUpdateHandler = { [weak self] s in if case .failed = s { Task { @MainActor [weak self] in self?.browsers[type]?.cancel(); self?.browsers[type] = nil; try? await Task.sleep(for: .seconds(3)); self?.start() } } }
            b.start(queue: TaskLink.queue)
        }
    }

    func stop() { browsers.values.forEach { $0.cancel() }; browsers = [:]; monitor?.cancel(); monitor = nil }

    private func merge() {
        var all = seen[TaskWire.taskService] ?? [:]
        for (id, p) in seen[TaskWire.pairService] ?? [:] { if all[id] == nil { all[id] = p } else { all[id]?.pairEndpoint = p.pairEndpoint } }
        all[TaskPeers.shared.myID] = nil
        macs = all.values.sorted { $0.name < $1.name }
    }

    func routes(_ id: String) -> [TaskRoute] {
        guard let m = macs.first(where: { $0.id == id }), let e = m.taskEndpoint else { return [] }
        return LocalNet.routes(m.addresses, port: m.port, mine: nets, speeds: m.speeds) + [TaskRoute(endpoint: e, kind: .auto)]
    }
    /// O macOS nem sempre avisa quando o Thunderbolt volta, porque a internet continua no Wi-Fi.
    func refresh() async { let n = await Task.detached { LocalNet.all() }.value; if n != nets { nets = n } }
    func best(_ id: String) -> TaskRoute.Kind? { routes(id).first?.kind }
}
