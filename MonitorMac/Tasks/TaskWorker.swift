import Foundation
import IOKit.ps
import IOKit.pwr_mgt
import Network

struct PairPrompt: Identifiable, Equatable {
    let id = UUID()
    let name: String
    let code: String
    let phone: Bool
}

struct HelpingNow: Identifiable, Equatable { let id: UUID; let name: String; let kind: TaskKind; var progress = 0.0 }

/// Lado que atende: faz tarefas para Macs autorizados e aceita comandos do iPhone autorizado.
@MainActor
final class TaskWorker: ObservableObject {
    static let shared = TaskWorker(peers: .shared, gate: .shared)
    private static let helpKey = "MonitorMac.TasksHelp", phoneKey = "MonitorMac.TasksPhone", hiddenKey = "MonitorMac.TasksHidden", readyKey = "MonitorMac.StayReady"

    let peers: TaskPeers
    let gate: LaneGate
    @Published private(set) var helps = false
    @Published private(set) var phone = false
    /// Aparece para os outros Macs e para o iPhone, para poder ser adicionado. Entrar sempre depende de confirmar aqui.
    @Published private(set) var visible = false
    /// Na tomada, não deixa este Mac dormir enquanto ele ajuda o cluster. A tela pode apagar ou mostrar a proteção de tela: a IA continua.
    @Published var ready = UserDefaults.standard.object(forKey: readyKey) as? Bool ?? true { didSet { if remembers { UserDefaults.standard.set(ready, forKey: Self.readyKey) }; keepReady() } }
    @Published private(set) var awake = false
    var plugged: () -> Bool = { IOPSGetProvidingPowerSourceType(IOPSCopyPowerSourcesInfo()?.takeRetainedValue())?.takeUnretainedValue() as String? == kIOPSACPowerValue }
    private var hold: StayAwake?
    private var pulse: Task<Void, Never>?
    private var told: [LocalNet] = []
    let ai = AIHelper()
    @Published private(set) var lending: String?
    /// Trabalhando ou conversando para outro aparelho
    var isBusy: Bool { !working.isEmpty || chats > 0 || pairing || prompt != nil }
    @Published private(set) var prompt: PairPrompt?
    @Published private(set) var working: [HelpingNow] = []
    @Published private(set) var lastError: String?
    var onPrompt: () -> Void = {}
    var state: () -> CenterState = { CenterState(name: "", jobs: []) }
    var command: (String, String) -> Void = { _, _ in }
    var brain: AICluster? // o modelo que este Mac pode oferecer
    var desk: AIControl? // liga e desliga modelos a pedido do iPhone
    var shelf: AILibrary? // os modelos que os outros Macs do cluster podem copiar
    var talks: ChatSync? // as conversas de todos os aparelhos
    var shares: () -> Bool = { AICluster.shares }
    private var chats = 0
    private var offer: AIShare? { shares() ? brain?.share : nil }

    private var pairListener: NWListener?
    private var taskListener: NWListener?
    private var monitor: NWPathMonitor?
    private var decision: CheckedContinuation<Bool, Never>?
    private var pairing = false
    private var runners: [UUID: TaskRunner] = [:]
    private var links: [ObjectIdentifier: TaskLink] = [:]
    private(set) var taskPort: UInt16?
    private var wantedPort: UInt16?
    private(set) var pairPort: UInt16?
    var scenes: URL { peers.folder.appendingPathComponent("cenas-recebidas", isDirectory: true) }

    init(peers: TaskPeers, gate: LaneGate) { self.peers = peers; self.gate = gate }

    func restore() {
        cleanOldScenes()
        set(help: UserDefaults.standard.bool(forKey: Self.helpKey), phone: UserDefaults.standard.bool(forKey: Self.phoneKey), visible: !UserDefaults.standard.bool(forKey: Self.hiddenKey), remember: false)
    }

    func set(help: Bool? = nil, phone p: Bool? = nil, visible v: Bool? = nil, remember: Bool = true) {
        helps = help ?? helps; phone = p ?? phone; visible = v ?? visible
        if remember { UserDefaults.standard.set(helps, forKey: Self.helpKey); UserDefaults.standard.set(phone, forKey: Self.phoneKey); UserDefaults.standard.set(!visible, forKey: Self.hiddenKey) }
        if !helps { stopCurrent() }
        if helps || phone || visible { listen() } else { close() }
        keepReady()
    }

    /// Dormir desliga o Thunderbolt, e isso derruba também a conexão entre os outros Macs do cluster.
    private func keepReady() {
        let on = ready && helps && peers.list.contains { $0.inboundSecret != nil && !$0.isPhone } && plugged()
        if on, hold == nil { hold = StayAwake("Pronto para o cluster de IA") }; if on { StayAwake.wakeFully() }
        if !on, let h = hold { h.end(); hold = nil }
        if awake != on { awake = on }
        if !helps { pulse?.cancel(); pulse = nil } else if pulse == nil {
            pulse = Task { [weak self] in while !Task.isCancelled { try? await Task.sleep(for: .seconds(10)); guard let self, !Task.isCancelled else { return }; self.keepReady(); let n = await Task.detached { LocalNet.all() }.value; if n != self.told { self.told = n; self.advertise() } } } // o macOS nem sempre avisa que o Thunderbolt voltou
        }
    }

    func stopCurrent() { runners.values.forEach { $0.stop() }; ai.close() }

    func revoke(_ id: String) {
        peers.leave(id); if remembers { ClusterPicks.remove(id) }; stopCurrent(); dropLinks()
        if taskListener != nil { listenTasks() }
    }

    func answer(_ ok: Bool) { prompt = nil; decision?.resume(returning: ok); decision = nil }

    private func dropLinks() { links.values.forEach { $0.close() }; links = [:] }

    private func close() {
        pairListener?.cancel(); taskListener?.cancel(); monitor?.cancel(); pairListener = nil; taskListener = nil; monitor = nil; taskPort = nil; pairPort = nil
        answer(false); dropLinks()
    }

    // MARK: - Escuta

    private func listen() {
        lastError = nil
        if monitor == nil {
            let m = NWPathMonitor(); monitor = m
            m.pathUpdateHandler = { [weak self] _ in Task { @MainActor [weak self] in self?.advertise() } } // cabo ligado ou solto: anuncia os endereços novos
            m.start(queue: TaskLink.queue)
        }
        if pairListener == nil { listenPairing() }
        if taskListener == nil { listenTasks() } else { advertise() }
    }

    private func advertise() {
        for (l, type, port) in [(pairListener, TaskWire.pairService, pairPort), (taskListener, TaskWire.taskService, taskPort)] {
            guard let l, let port else { continue }
            var t = NWTXTRecord(); t["id"] = peers.myID; t["name"] = peers.myName; t["help"] = helps ? "1" : "0"; t["phone"] = phone || visible ? "1" : "0"; t["add"] = visible || helps ? "1" : "0"; t["port"] = "\(port)"; let nets = LocalNet.all(); t["ips"] = LocalNet.advertise(nets); t["mbps"] = LocalNet.speeds(nets)
            l.service = .init(name: peers.myID, type: type, txtRecord: t)
        }
    }

    private func open(_ params: NWParameters, port wanted: UInt16? = nil, busy: @escaping @MainActor () -> Void = {}, ready: @escaping @MainActor (UInt16?) -> Void, handler: @escaping @MainActor (NWConnection) -> Void) -> NWListener? {
        do {
            params.allowLocalEndpointReuse = wanted != nil
            let l = try wanted.flatMap { NWEndpoint.Port(rawValue: $0) }.map { try NWListener(using: params, on: $0) } ?? NWListener(using: params)
            l.stateUpdateHandler = { [weak self, weak l] s in
                let port = l?.port?.rawValue
                Task { @MainActor in
                    if case .ready = s { ready(port); self?.advertise() }
                    if case .failed = s, wanted != nil { busy(); return }
                    if case .failed(let e) = s { self?.lastError = Self.explain(e) }
                }
            }
            l.newConnectionHandler = { c in Task { @MainActor in handler(c) } }
            l.start(queue: TaskLink.queue); return l
        } catch { lastError = error.localizedDescription; return nil }
    }

    private func listenPairing() {
        pairListener = open(TaskLink.plain(), ready: { [weak self] in self?.pairPort = $0 }) { [weak self] c in
            guard let self, !self.pairing else { c.cancel(); return }
            self.pairing = true
            Task { await self.pair(TaskLink(c)); self.pairing = false }
        }
    }

    /// A lista de segredos só muda abrindo a escuta de novo. Fica na mesma porta, para quem já conhece o endereço não se perder.
    private func listenTasks(again: Int = 0) {
        let port = again < 12 ? taskPort ?? wantedPort : nil; wantedPort = port
        taskListener?.cancel(); taskListener = nil; taskPort = nil
        let keys = peers.list.compactMap { p in p.inboundSecret.map { (id: p.id, secret: $0) } }
        guard !keys.isEmpty else { return }
        taskListener = open(TaskLink.secure(keys), port: port, busy: { [weak self] in Task { try? await Task.sleep(for: .milliseconds(150)); if let self, self.taskPort == nil, self.taskListener != nil { self.listenTasks(again: again + 1) } } }, ready: { [weak self] in self?.taskPort = $0 }) { [weak self] c in
            guard let self, self.links.count < 64 else { c.cancel(); return }
            let link = TaskLink(c), key = ObjectIdentifier(link); self.links[key] = link
            Task { await self.serve(link); link.close(); self.links[key] = nil }
        }
    }

    private func pair(_ link: TaskLink) async {
        defer { link.close() }
        do {
            try await link.open()
            let r = try await TaskPairing.answer(link, id: peers.myID, name: peers.myName), isPhone = r.role == "fone"
            guard visible || (isPhone ? phone : helps) else { return }
            let ask = PairPrompt(name: r.name, code: r.code, phone: isPhone)
            Task { try? await Task.sleep(for: .seconds(120)); if self.prompt?.id == ask.id { self.answer(false) } }
            let ok = await withCheckedContinuation { decision = $0; prompt = ask; onPrompt() }
            try await link.send(json: TaskPairing.Verdict(ok: ok))
            guard ok, try await link.receive(TaskPairing.Verdict.self, timeout: 120).ok else { return }
            if isPhone { peers.add(id: r.id, name: r.name, secret: r.secret, inbound: true, role: r.role) } else { peers.join(id: r.id, name: r.name, secret: r.secret); if remembers { ClusterPicks.add(r.id) } }
            listenTasks(); if isPhone { set(phone: true, remember: remembers) } else { set(help: true, remember: remembers) }
        } catch { answer(false) }
    }

    /// O teste não mexe nos ajustes de verdade.
    var remembers = true

    static func explain(_ e: NWError) -> String {
        if case .dns(let c) = e, c == -65555 { return "O macOS ainda está lendo uma cópia antiga do MonitorMac. Esvazie a Lixeira, feche e abra o app." }
        if case .dns(let c) = e, c == -65570 { return "Falta permitir a rede local: Ajustes do Sistema → Privacidade e Segurança → Rede Local → MonitorMac." }
        return "Não consegui abrir a conexão: \(e.localizedDescription)"
    }

    // MARK: - Pedidos

    private func info() async -> WorkerInfo {
        let version = await Task.detached { BlenderRunner.locate().flatMap(BlenderRunner.version) }.value
        let free = (try? peers.folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? 0
        return WorkerInfo(name: peers.myName, chip: AppDelegate.shared?.store.snapshot?.chipName ?? "", blender: version, freeBytes: free, slots: gate.slots,
                          macs: LocalNet.all().filter { $0.kind != .thunderbolt }.compactMap(\.mac), system: ProcessInfo.processInfo.operatingSystemVersion.majorVersion, temp: gate.temperature(), gpuBytes: gate.settings.gpu ? AIFiles.gpuBytes : 0, room: AIFiles.room(), engine: AIFiles.engineVersion, omlx: MLXPart.installed ? MLXPart.version : OMLX.installed || OMLX.package != nil ? "" : nil, mlx: AIModels.shared.list.filter { $0.mlx && $0.home == nil }.map(\.name),
                          members: Dictionary(peers.list.filter { !$0.isPhone && $0.outboundSecret != nil }.map { ($0.id, $0.name) }) { a, _ in a }, load: MacTools.load(MacTools.mine))
    }

    private func space(for size: Int64) throws {
        let free = (try? peers.folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? 0
        guard free > size * 2 + 5_000_000_000 else { throw TaskError(.worker, "Pouco espaço em disco em \(peers.myName)") }
    }

    private func sceneFile(_ hash: String?) throws -> URL {
        guard let hash, hash.count == 64, hash.allSatisfy({ $0.isASCII && ($0.isNumber || ("a"..."f").contains($0)) }) else { throw TaskError(.refused, "Cena inválida") }
        return scenes.appendingPathComponent(hash + ".blend")
    }

    private func serve(_ link: TaskLink) async {
        do {
            try await link.open()
            let q = try await link.receive(TaskWire.Request.self, timeout: 15)
            guard let peer = peers.list.first(where: { $0.id == q.from }), let secret = peer.inboundSecret, q.isSigned(by: secret) else { throw TaskError(.worker, "Pedido sem autorização") }
            switch q.op {
            case "estado" where phone && peer.isPhone:
                var s = state(); s.ai = offer; let m = MacTools.mine; s.load = MacTools.load(m); s.temp = m?.cpuTempC; s.chip = m?.chipName; s.battery = .read(); try await link.send(json: TaskWire.Reply(state: s))
            // O chat vale para todo o cluster e para o iPhone, mesmo sem emprestar o Mac para tarefas.
            case "chat-estado" where !peer.isPhone || phone: try await link.send(json: TaskWire.Reply(ai: offer))
            case "chat-relatorio" where !peer.isPhone || phone:
                guard offer != nil, let brain else { throw TaskError(.refused, "Nenhum modelo ligado aqui") }
                try await link.send(json: TaskWire.Reply(text: await brain.report()))
            case "chat" where !peer.isPhone || phone:
                do {
                    guard offer != nil, let brain else { throw TaskError(.refused, "O modelo foi desligado neste Mac") }
                    guard chats < 6 else { throw TaskError(.refused, "Muitas conversas ao mesmo tempo. Tente daqui a pouco.") }
                    chats += 1; defer { chats -= 1 }; try await brain.serve(link)
                } catch { try? await link.send(json: ChatLine(error: error.localizedDescription)) }
            case "conversas" where !peer.isPhone || phone:
                guard let talks else { throw TaskError(.refused, "Pedido desconhecido") }; try await talks.serve(link, from: peer.id) { [weak self] in !peer.isPhone || self?.phone == true }; return
            case "apps" where phone && peer.isPhone: try await link.send(json: TaskWire.Reply(apps: try await PhoneInspector.shared.apps(q.job ?? "")))
            case "icone" where phone && peer.isPhone: try await link.send(json: TaskWire.Reply(image: try await PhoneInspector.shared.icon(q.command ?? "", q.job ?? "")))
            case "modelos" where phone && peer.isPhone, "modelo-ligar" where phone && peer.isPhone, "modelo-desligar" where phone && peer.isPhone:
                guard let desk else { throw TaskError(.refused, "Pedido desconhecido") }
                guard shares() else { throw TaskError(.refused, "Neste Mac, ligue em IA Config a opção de deixar o iPhone conversar com o modelo") }
                if q.op == "modelo-ligar" { try desk.power(tag: q.job ?? "") } else if q.op == "modelo-desligar" { desk.cluster.stop() }
                try await link.send(json: TaskWire.Reply(menu: await desk.menu()))
            // Os modelos de todos os Macs do cluster, para copiar ao ligar.
            case "estante" where !peer.isPhone: try await link.send(json: TaskWire.Reply(shelf: shelf?.offer() ?? []))
            case "pegar" where !peer.isPhone:
                guard let shelf else { throw TaskError(.refused, "Pedido desconhecido") }
                let awake = StayAwake("Mandando um modelo de IA"); defer { awake.end() }; try await shelf.hand(q.job ?? "", link)
            case "comando" where phone && peer.isPhone:
                command(q.job ?? "", q.command ?? ""); try await link.send(json: TaskWire.Reply(state: state()))
            case _ where peer.isPhone || !helps: throw TaskError(.worker, "Este Mac não está ajudando agora")
            case "info": try await link.send(json: TaskWire.Reply(info: await info()))
            case "cena": try await takeScene(q, link)
            case "limpar": try? FileManager.default.removeItem(at: try sceneFile(q.scene)); try await link.send(json: TaskWire.Reply())
            case "fazer": try await work(q, link, peer)
            case "vigia": // fica acordado enquanto a tarefa do outro Mac durar
                try await link.send(json: TaskWire.Reply())
                let a = StayAwake("Ajudando outro Mac"); defer { a.end() }
                _ = try? await link.receive(1, timeout: 7 * 86400)
            case "ia": try await lend(link, peer, near: q.near == true, q.mlx)
            case "tunel": try await ai.pipe(link, from: peer.id, q.job)
            case "motor": try await engine(link)
            case "modelo":
                guard let m = q.mlx, m.isSafe else { throw TaskError(.refused, "Modelo inválido") }
                if let why = gate.refusal(.gpu, remote: true) { throw TaskError(.refused, why) }
                let awake = StayAwake("Recebendo um modelo de IA"); defer { awake.end() }; try await ai.take(m, link)
            case "velocidade":
                guard let n = q.size, (1...4_000_000_000).contains(n) else { throw TaskError(.refused, "Teste inválido") }
                var left = n; while left > 0 { left -= Int64(try await link.receive(Int(min(left, 1_048_576))).count) }
                try await link.send(json: TaskWire.Reply())
            default: throw TaskError(.refused, "Pedido desconhecido")
            }
        } catch {
            let k = (error as? TaskError)?.kind
            try? await link.send(json: TaskWire.Reply(ok: false, error: error.localizedDescription, retry: k != .render, worker: k == .worker))
        }
        try? await Task.sleep(for: .milliseconds(200)) // deixa a última mensagem sair antes de fechar
    }

    /// Empresta a memória da GPU enquanto a conexão durar.
    /// Instala aqui o oMLX, do site oficial, para este Mac entrar em um modelo MLX dividido. Vai contando o andamento.
    private func engine(_ link: TaskLink) async throws {
        if let why = gate.refusal(.gpu, remote: true) { throw TaskError(.refused, why) }
        let o = OMLX.shared; if !OMLX.installed { o.install() }
        while o.isBusy {
            var p = 0.99, s = "Instalando o oMLX"; if case .downloading(let x) = o.stage { p = x; s = "Baixando o oMLX" }
            try await link.send(json: TaskWire.Reply(progress: p, stage: s)); try await Task.sleep(for: .seconds(1))
        }
        if case .failed(let why) = o.stage { throw TaskError(.worker, why) }
        try await Task.detached { try MLXPart.prepare() }.value; try await link.send(json: TaskWire.Reply())
    }

    private func lend(_ link: TaskLink, _ peer: TaskPeer, near: Bool, _ mlx: MLXJoin?) async throws {
        if let why = gate.refusal(.gpu, remote: true) { throw TaskError(.refused, why) }
        let e: EngineProcess; if let mlx { e = try await ai.open(for: peer.id, mlx: mlx) } else { e = try await ai.open(for: peer.id, keep: !near) }; gate.enter(.gpu, e); lending = peer.name
        let awake = StayAwake("Cluster de IA", urgent: true)
        defer { gate.leave(.gpu, e); ai.close(); lending = nil; awake.end() }
        e.onExit = { _, _ in link.close() }
        try await link.send(json: TaskWire.Reply())
        _ = try? await link.receive(1, timeout: 30 * 86400)
    }

    private func takeScene(_ q: TaskWire.Request, _ link: TaskLink) async throws {
        let file = try sceneFile(q.scene)
        if FileManager.default.fileExists(atPath: file.path) {
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
            try await link.send(json: TaskWire.Reply(have: true)); return
        }
        guard let size = q.size, size > 0, size <= 40_000_000_000 else { throw TaskError(.refused, "Tamanho de cena inválido") }
        try space(for: size)
        try FileManager.default.createDirectory(at: scenes, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try await link.send(json: TaskWire.Reply(have: false))
        let part = scenes.appendingPathComponent(UUID().uuidString + ".parte"); defer { try? FileManager.default.removeItem(at: part) }
        guard try await link.receiveFile(to: part, size: size) == q.scene else { throw TaskError(.refused, "A cena chegou com erro") }
        if !FileManager.default.fileExists(atPath: file.path) { try FileManager.default.moveItem(at: part, to: file) }
        try await link.send(json: TaskWire.Reply(have: true))
    }

    private func work(_ q: TaskWire.Request, _ link: TaskLink, _ peer: TaskPeer) async throws {
        guard let spec = q.spec else { throw TaskError(.refused, "Pedido incompleto") }
        let lane = spec.kind.lane
        if let why = gate.refusal(lane, remote: true) { throw TaskError(.refused, why) }
        let r = TaskRunners.make(spec.kind), id = UUID()
        gate.enter(lane, r); runners[id] = r; working.append(HelpingNow(id: id, name: peer.name, kind: spec.kind))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("monitormac-tarefa-\(id.uuidString)", isDirectory: true)
        defer { gate.leave(lane, r); runners[id] = nil; working.removeAll { $0.id == id }; try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let awake = StayAwake("Tarefa de outro Mac"); defer { awake.end() }

        let input: URL
        if spec.kind == .blender {
            input = try sceneFile(q.scene)
            guard FileManager.default.fileExists(atPath: input.path) else { throw TaskError(.refused, "A cena não está neste Mac") }
        } else {
            guard let size = q.size, size > 0, size <= 400_000_000_000, let sha = q.sha, let ext = TaskWire.safeExt(q.ext) else { throw TaskError(.refused, "Arquivo inválido") }
            try space(for: size); input = folder.appendingPathComponent("entrada.\(ext)")
            try await link.send(json: TaskWire.Reply(have: false))
            guard try await link.receiveFile(to: input, size: size) == sha else { throw TaskError(.lost, "O arquivo chegou com erro") }
        }

        let state = StepState()
        // Manda o andamento a cada segundo; se o outro lado sumir, o envio falha e a tarefa para.
        let beat = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1)); if Task.isCancelled { return }
                let s = state.value; if let self, let i = self.working.firstIndex(where: { $0.id == id }) { self.working[i].progress = s.0 }
                do { try await link.send(json: TaskWire.Reply(progress: s.0, stage: self?.gate.hot == true ? "Esfriando" : s.1, temp: self?.gate.temperature())) } catch { r.stop(); return }
            }
        }
        // Quem pediu não manda mais nada: qualquer leitura que termine é cancelamento ou queda.
        link.conn.receive(minimumIncompleteLength: 1, maximumLength: 1) { _, _, _, _ in r.stop() }
        let out: [URL]
        do { out = try await r.run(spec, input: input, work: folder) { state.value = ($0, $1) } } catch { beat.cancel(); await beat.value; throw error }
        beat.cancel(); await beat.value
        try await link.send(json: TaskWire.Reply(progress: 1, outputs: try out.map { .init(ext: $0.pathExtension, size: try TaskLink.size(of: $0), sha: try TaskLink.sha256(of: $0)) }))
        for f in out { try await link.sendFile(f) }
    }

    private func cleanOldScenes() {
        let limit = Date().addingTimeInterval(-7 * 86400)
        for f in (try? FileManager.default.contentsOfDirectory(at: scenes, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
            let d = (try? f.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date()
            if d < limit || f.pathExtension == "parte" { try? FileManager.default.removeItem(at: f) }
        }
    }
}

final class StepState: @unchecked Sendable {
    private let lock = NSLock(); private var v = (0.0, "Começando")
    var value: (Double, String) { get { lock.withLock { v } } set { lock.withLock { v = newValue } } }
}

/// Segura o Mac acordado enquanto há trabalho. Chamado pela rede, o Mac acorda só pela metade (tela apagada, "DarkWake") e volta a dormir em segundos, mesmo com o pedido comum de não dormir.
/// Por isso há também o pedido mais forte, que só vale na tomada, e o despertar completo. Fechar a tampa continua fazendo dormir.
final class StayAwake {
    private var activity: NSObjectProtocol?, strong = IOPMAssertionID(0)
    init(_ reason: String, urgent: Bool = false) {
        activity = ProcessInfo.processInfo.beginActivity(options: urgent ? [.userInitiated, .idleSystemSleepDisabled, .latencyCritical] : [.userInitiated, .idleSystemSleepDisabled], reason: reason)
        IOPMAssertionCreateWithName(kIOPMAssertionTypePreventSystemSleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), reason as CFString, &strong)
        Self.wakeFully()
    }
    func end() { if let a = activity { ProcessInfo.processInfo.endActivity(a); activity = nil }; if strong != 0 { IOPMAssertionRelease(strong); strong = 0 } }
    deinit { end() }

    /// Sem a capacidade de vídeo (bit 2) o Mac está acordado só pela metade.
    static func isHalf(_ capabilities: Int, lidClosed: Bool) -> Bool { capabilities & 2 == 0 && !lidClosed }
    static func wakeFully() {
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain")); guard root != 0 else { return }; defer { IOObjectRelease(root) }
        func read(_ k: String) -> Any? { IORegistryEntryCreateCFProperty(root, k as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() }
        guard let c = read("System Capabilities") as? Int, isHalf(c, lidClosed: read("AppleClamshellState") as? Bool ?? false) else { return }
        var id = IOPMAssertionID(0); IOPMAssertionDeclareUserActivity("Cluster de IA chamou este Mac" as CFString, kIOPMUserActiveLocal, &id)
    }
}
