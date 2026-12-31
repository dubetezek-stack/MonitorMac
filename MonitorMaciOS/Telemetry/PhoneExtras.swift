import SwiftUI
import AVFAudio
import CoreTelephony
import Network

/// O que mais o iOS deixa um app saber sobre o aparelho, sem pedir nenhuma permissão.
@MainActor
final class PhoneExtras: ObservableObject {
    static let shared = PhoneExtras()
    struct Row: Identifiable, Equatable { let icon: String, name: String, value: String; var on = false; var id: String { name } }
    @Published private(set) var rows: [Row] = []
    private var path: NWPath?
    private var monitor: NWPathMonitor?
    private var loop: Task<Void, Never>?
    private let phone = CTTelephonyNetworkInfo()

    func start() {
        guard loop == nil else { return }
        let m = NWPathMonitor(); monitor = m; m.pathUpdateHandler = { [weak self] p in Task { @MainActor [weak self] in self?.path = p; self?.read() } }; m.start(queue: .global(qos: .utility))
        loop = Task { [weak self] in while !Task.isCancelled { self?.read(); try? await Task.sleep(for: .seconds(2)) } }
    }
    func stop() { loop?.cancel(); loop = nil; monitor?.cancel(); monitor = nil }

    /// Tipo da rede do celular: 5G, 4G…
    private var cell: String? {
        guard let t = phone.serviceCurrentRadioAccessTechnology?.values.first else { return nil }
        if #available(iOS 14.1, *), t == CTRadioAccessTechnologyNR || t == CTRadioAccessTechnologyNRNSA { return "5G" }
        return t == CTRadioAccessTechnologyLTE ? "4G" : [CTRadioAccessTechnologyEdge, CTRadioAccessTechnologyGPRS].contains(t) ? "2G" : "3G"
    }
    /// Uma VPN aparece como uma rede a mais no roteamento do sistema.
    private var vpn: Bool {
        guard let s = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any], let k = (s["__SCOPED__"] as? [String: Any])?.keys else { return false }
        return k.contains { n in ["tap", "tun", "ppp", "ipsec"].contains { n.hasPrefix($0) } || n.hasPrefix("utun") }
    }
    private func read() {
        let a = AVAudioSession.sharedInstance(), s = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?.screen, net = path
        let kind = net?.status != .satisfied ? "Sem internet" : net?.usesInterfaceType(.wifi) == true ? "Wi-Fi" : net?.usesInterfaceType(.wiredEthernet) == true ? "Cabo" : net?.usesInterfaceType(.cellular) == true ? cell ?? "Celular" : "Conectado"
        let out = a.currentRoute.outputs.first, name = out.map { $0.portType == .builtInSpeaker || $0.portType == .builtInReceiver ? "Alto-falante" : $0.portName } ?? "Alto-falante"
        var r = [Row(icon: kind == "Wi-Fi" ? "wifi" : kind == "Sem internet" ? "wifi.slash" : "antenna.radiowaves.left.and.right", name: "Internet", value: kind + (net?.isConstrained == true ? ", dados reduzidos" : ""), on: net?.status == .satisfied),
                 Row(icon: "lock.shield", name: "VPN", value: vpn ? "Ligada" : "Desligada", on: vpn),
                 Row(icon: out.map { [.bluetoothA2DP, .bluetoothLE, .bluetoothHFP, .headphones].contains($0.portType) } == true ? "headphones" : "hifispeaker", name: "Som sai por", value: name),
                 Row(icon: "speaker.wave.2", name: "Volume", value: "\(Int((a.outputVolume * 100).rounded()))%"),
                 Row(icon: "music.note", name: "Som de outro app", value: a.isOtherAudioPlaying ? "Tocando agora" : "Nenhum", on: a.isOtherAudioPlaying)]
        if let s { r += [Row(icon: "sun.max", name: "Brilho", value: "\(Int((s.brightness * 100).rounded()))%"), Row(icon: "record.circle", name: "Tela gravada ou espelhada", value: s.isCaptured ? "Sim" : "Não", on: s.isCaptured)] }
        if r != rows { rows = r }
    }
}

/// Os apps abertos neste iPhone. Quem lê é um Mac autorizado que tenha o Xcode e este iPhone pareado.
@MainActor
final class PhoneApps: ObservableObject {
    static let shared = PhoneApps()
    @Published private(set) var list: [PhoneApp] = []
    @Published private(set) var icons: [String: UIImage] = [:]
    @Published private(set) var from: String?
    @Published private(set) var date: Date?
    @Published private(set) var why: String?
    @Published private(set) var loading = false
    private var good: String?, asked: Set<String> = [], fetching = false
    private let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("icones", isDirectory: true)
    private var me: String { "\(LocaliPhoneHardware.current.modelIdentifier)|\(UIDevice.current.systemVersion)" }

    func refresh() async {
        if Demo.on { return }; guard !loading else { return }; loading = true; defer { loading = false }
        let remote = RemoteAI.shared, all = TaskPeers.shared.list.filter { $0.outboundSecret != nil && !$0.isPhone }; guard !all.isEmpty else { why = "Autorize um Mac na aba Macs para ver os apps abertos."; return }
        var said: [String] = []
        for p in all.sorted(by: { ($0.id == good ? 0 : 1) < ($1.id == good ? 0 : 1) }) {
            guard !remote.routes(p.id).isEmpty else { continue }
            do { let r = try await remote.call(p.id, "apps", job: me, timeout: 45); list = (r.apps ?? []).filter { $0.id != Bundle.main.bundleIdentifier }; good = p.id; from = p.name; date = Date(); why = nil; Task { await fetch() }; return }
            catch { let e = error.localizedDescription; said.append(e == "Pedido desconhecido" || e.contains("não está ajudando") ? "Atualize o MonitorMac em \(Look.short(p.name))." : "\(Look.short(p.name)): \(e)") }
        }
        if list.isEmpty { why = said.isEmpty ? "Nenhum Mac autorizado está na rede agora." : said.joined(separator: "\n") }
    }
    /// Os ícones chegam aos poucos e ficam guardados.
    private func fetch() async {
        guard !fetching, let good else { return }; fetching = true; defer { fetching = false }; try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for a in list where icons[a.id] == nil && !asked.contains(a.id) {
            let f = folder.appendingPathComponent(a.id + ".png"); if let i = UIImage(contentsOfFile: f.path) { icons[a.id] = i; continue }
            asked.insert(a.id); if let d = try? await RemoteAI.shared.call(good, "icone", job: me, command: a.id, timeout: 30).image, let i = UIImage(data: d) { icons[a.id] = i; try? d.write(to: f) }
        }
    }
    #if DEBUG
    func demo(_ l: [PhoneApp]) { list = l; from = "MacBook Pro"; date = Date() }
    #endif
}
