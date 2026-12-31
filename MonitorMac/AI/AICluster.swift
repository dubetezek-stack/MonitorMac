import Foundation
import Network

/// Junta a memória dos Macs para rodar um modelo de IA. O motor de cada Mac só aceita conexões dele mesmo;
/// quem leva os dados de um Mac ao outro é a conexão cifrada das Tarefas.
@MainActor
final class AICluster: ObservableObject {
    enum State: Equatable { case off, starting(String), on, failed(String) }
    struct Part: Identifiable, Equatable { let id: String; let name: String; let bytes: Int64; var route: TaskRoute.Kind? }
    static let shared = AICluster(peers: .shared, gate: .shared)
    static let margin: Int64 = 1_300_000_000

    let peers: TaskPeers
    let apiFile: URL
    @Published private(set) var state = State.off
    @Published private(set) var parts: [Part] = []
    @Published private(set) var model: AIModel?
    @Published private(set) var memory: [String: Int64] = [:] // memória que cada Mac do cluster pode dar à IA
    @Published private(set) var rooms: [String: Int64] = [:] // quanto está livre agora
    /// Memória escolhida à mão, por Mac. Quem não está aqui fica no automático.
    @Published private(set) var limits: [String: Int64] { didSet { if apiFile == AIFiles.api { UserDefaults.standard.set(limits.mapValues { Int($0) }, forKey: "MonitorMac.AILimits") } } }
    static let least: Int64 = 2_000_000_000
    @Published private(set) var problems: [String: String] = [:]
    @Published private(set) var sent: Int64 = 0
    @Published private(set) var rosters: [String: [String: String]] = [:] // quem está no cluster de cada Mac
    /// Ritmo da resposta que está saindo ou da última
    @Published var pace: ChatPace?
    @Published var context: Int { didSet { if apiFile == AIFiles.api { UserDefaults.standard.set(context, forKey: "MonitorMac.AIContext") } } }
    @Published var useAll: Bool { didSet { if apiFile == AIFiles.api { UserDefaults.standard.set(useAll, forKey: "MonitorMac.AIUseAll") } } }
    private(set) var port: UInt16 = 0
    private(set) var lastLog: [String] = []
    var engineLog: [String] { server?.log ?? lastLog }
    private(set) var key = ""
    let dialer: TaskQueue
    private var server: EngineProcess?
    private var leases: [String: TaskLink] = [:]
    private var listeners: [NWListener] = []
    private var job: Task<Void, Never>?
    private var run = UUID()
    private let traffic = Traffic()
    private var awake: NSObjectProtocol?

    init(peers: TaskPeers, gate: LaneGate, api: URL = AIFiles.api) {
        self.peers = peers; apiFile = api
        dialer = TaskQueue(job: TaskJob(name: "IA", spec: TaskSpec(), output: "", workers: [], items: []), peers: peers, gate: gate, base: peers.folder)
        let c = UserDefaults.standard.integer(forKey: "MonitorMac.AIContext"); context = c > 0 ? c : 16384; useAll = UserDefaults.standard.bool(forKey: "MonitorMac.AIUseAll")
        limits = api == AIFiles.api ? (UserDefaults.standard.dictionary(forKey: "MonitorMac.AILimits") as? [String: Int] ?? [:]).mapValues { Int64($0) } : [:]
    }

    var isOn: Bool { state == .on }
    var isBusy: Bool { if case .starting = state { return true }; return state == .on }

    // MARK: - Memória de cada Mac

    /// O máximo que o Mac aguenta, sem olhar a escolha da pessoa.
    func ceiling(_ id: String) -> Int64? { id == TaskQueue.localID ? AIFiles.gpuBytes : memory[id] }
    /// O máximo que a IA pode usar nele, já com a escolha da pessoa.
    func most(_ id: String) -> Int64? { ceiling(id).map { top in limits[id].map { min(top, $0) } ?? top } }
    /// `nil` volta ao automático.
    func limit(_ id: String, _ bytes: Int64?) { let v = bytes.map { max(Self.least, min(ceiling(id) ?? $0, $0)) }; if limits[id] != v { limits[id] = v } }

    // MARK: - Quem entra

    func refresh() { if isBusy { return }; for p in peers.list where p.outboundSecret != nil && !p.isPhone { Task { await ask(p.id) } } }

    private func ask(_ id: String) async {
        do {
            let i = try await dialer.info(id); peers.remember(id, macs: i.macs); if rosters[id] != i.members { rosters[id] = i.members }
            guard let g = i.gpuBytes, let v = i.engine else { memory[id] = nil; problems[id] = "Precisa atualizar o MonitorMac lá"; return }
            guard v == AIFiles.engineVersion else { memory[id] = nil; problems[id] = "Versão diferente do MonitorMac lá"; return }
            memory[id] = g; rooms[id] = min(g, i.room ?? g); problems[id] = nil
        } catch { memory[id] = nil; problems[id] = error.localizedDescription }
    }

    /// Como está outro Mac agora, com espera curta e sem mexer no cluster.
    func look(_ id: String) async -> WorkerInfo? {
        await withTaskGroup(of: WorkerInfo?.self) { g in
            g.addTask { try? await self.dialer.info(id) }; g.addTask { try? await Task.sleep(for: .seconds(7)); return nil }
            let r = await g.next() ?? nil; g.cancelAll(); return r
        }
    }

    /// Memória que o modelo pede: ele mesmo mais o espaço da conversa.
    static func need(_ m: AIModel, context: Int) -> Int64 { need(bytes: m.bytes, onDisk: m.arch.hasPrefix("qwen4"), context: context) }
    /// No Qwen4, cerca de um terço é uma tabela que fica no disco.
    static func need(bytes: Int64, onDisk: Bool, context: Int) -> Int64 { Int64(Double(bytes) * (onDisk ? 0.72 : 1.04)) + Int64(context) * 70_000 }

    /// Os Macs necessários. Se cabe em um, um basta, porque sozinho é mais rápido.
    static func choose(need: Int64, mine: Int64, others: [(id: String, bytes: Int64)], all: Bool) -> [String]? {
        var have = mine - margin, picked: [String] = []
        for o in others.sorted(by: { ($0.bytes, $1.id) > ($1.bytes, $0.id) }) where all || have < need { have += o.bytes - margin; picked.append(o.id) }
        return have >= need ? picked : nil
    }

    // MARK: - Ligar e desligar

    func start(_ m: AIModel, with ids: [String]) {
        stop(); let me = UUID(); run = me; awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled, .latencyCritical], reason: "Cluster de IA"); model = m; state = .starting("Falando com os Macs"); sent = 0; traffic.reset()
        job = Task {
            do {
                // Pergunta a todos ao mesmo tempo; quem estiver dormindo recebe o sinal de acordar e uma espera.
                let t0 = Date(); var missing = ids
                repeat {
                    if missing != ids || Date().timeIntervalSince(t0) > 1 { state = .starting("Acordando \(missing.compactMap { id in peers.list.first { $0.id == id }?.name }.joined(separator: " e "))"); try await Task.sleep(for: .seconds(2)) }
                    await withTaskGroup(of: Void.self) { g in for id in missing { g.addTask { await self.ask(id) } } }
                    guard run == me else { return }
                    missing = missing.filter { id in memory[id] == nil && !(problems[id] ?? "").contains("MonitorMac lá") && peers.list.contains { $0.id == id && $0.macs != nil } }
                } while !missing.isEmpty && Date().timeIntervalSince(t0) < 45
                guard run == me else { return }
                let here = TaskQueue.localID, others = ids.compactMap { id in most(id).map { (id: id, bytes: $0) } }, need = Self.need(m, context: context), mine = most(here) ?? 0, free = limits[here] == nil ? AIFiles.room() : mine
                // Quem tem valor escolhido à mão entra com ele. Nos outros, primeiro com o que está livre agora; se faltar, conta com o máximo de todos e o macOS abre espaço.
                let easy = Self.choose(need: need, mine: free, others: others.map { ($0.id, limits[$0.id] == nil ? rooms[$0.id] ?? $0.bytes : $0.bytes) }, all: useAll)
                guard let use = easy ?? Self.choose(need: need, mine: mine, others: others, all: true) else {
                    throw TaskError(.refused, "\(m.name) pede \(Formatters.gb(need)) e os Macs disponíveis somam \(Formatters.gb(others.reduce(mine - Self.margin) { $0 + $1.bytes - Self.margin })). \(limits[here] != nil || others.contains { limits[$0.id] != nil } ? "Aumente a memória em IA Config, escolha um modelo menor" : "Escolha um modelo menor") ou adicione outro Mac.")
                }
                var rpc: [String] = []; parts = [Part(id: TaskQueue.localID, name: peers.myName, bytes: easy == nil ? mine : free)]
                for id in use {
                    let name = peers.list.first { $0.id == id }?.name ?? "Mac"
                    state = .starting("Preparando \(name)")
                    let link: TaskLink
                    do { (link, _) = try await dialer.dial(id, .init("ia", from: peers.myID)) } catch { throw TaskError(.lost, "\(name): \(error.localizedDescription)") }
                    guard run == me else { link.close(); return }
                    leases[id] = link; link.conn.receive(minimumIncompleteLength: 1, maximumLength: 1) { [weak self] _, _, _, _ in Task { @MainActor in self?.lost(id, name, me) } }
                    rpc.append("127.0.0.1:\(try await door(id))"); parts.append(Part(id: id, name: name, bytes: (easy == nil || limits[id] != nil ? most(id) : rooms[id]) ?? 0, route: dialer.via[id]))
                }
                guard run == me else { return }
                try await launch(m, rpc, me)
            } catch { if run == me { fail(error.localizedDescription) } }
        }
    }

    func stop() { run = UUID(); job?.cancel(); job = nil; clear(); state = .off }

    private func fail(_ why: String) { run = UUID(); clear(); state = .failed(why) }

    private func clear() {
        if let a = awake { ProcessInfo.processInfo.endActivity(a); awake = nil }
        if let l = server?.log { lastLog = l }; server?.stop(); server = nil; listeners.forEach { $0.cancel() }; listeners = []; leases.values.forEach { $0.close() }; leases = [:]; parts = []; port = 0; pace = nil
        try? FileManager.default.removeItem(at: apiFile)
    }

    private func lost(_ id: String, _ name: String, _ who: UUID) {
        guard run == who, leases[id] != nil, let m = model else { return }
        let rest = parts.map(\.id).filter { $0 != id && $0 != TaskQueue.localID }
        // Volta sozinho com os que ficaram, depois que a memória de todos for liberada.
        let me = UUID(); run = me; clear(); state = .starting("\(name) saiu. Refazendo o cluster sem ele")
        job = Task { try? await Task.sleep(for: .seconds(4)); if run == me { start(m, with: rest) } }
    }

    /// Porta neste Mac que leva, por dentro da conexão cifrada, até o motor do outro.
    private func door(_ id: String) async throws -> UInt16 {
        let params = TaskPipe.local(); params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let l = try NWListener(using: params), dialer = dialer, me = peers.myID, traffic = traffic
        l.newConnectionHandler = { c in
            c.start(queue: TaskLink.queue)
            Task { @MainActor in
                do { let (link, _) = try await dialer.dial(id, .init("tunel", from: me)); await TaskPipe.join(c, link.conn) { traffic.add($0) } } catch { c.cancel() }
            }
        }
        listeners.append(l)
        return try await withCheckedThrowingContinuation { k in
            var pending: CheckedContinuation<UInt16, Error>? = k
            l.stateUpdateHandler = { [l] s in
                switch s { case .ready: pending?.resume(returning: l.port?.rawValue ?? 0); pending = nil; case .failed(let e): pending?.resume(throwing: e); pending = nil; case .cancelled: pending?.resume(throwing: TaskError(.cancelled, "Cancelado")); pending = nil; default: break }
            }
            l.start(queue: TaskLink.queue)
        }
    }

    private func launch(_ m: AIModel, _ rpc: [String], _ me: UUID) async throws {
        AIFiles.make(AIFiles.folder)
        if key.isEmpty { key = (0..<32).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined() }
        let keyFile = FileManager.default.temporaryDirectory.appendingPathComponent("macclusteria-\(me.uuidString)"); try key.write(to: keyFile, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keyFile.path); defer { try? FileManager.default.removeItem(at: keyFile) }
        let p = AIFiles.isOpen(18765) ? AIFiles.freePort() : 18765
        var args = ["-m", m.file.path, "--host", "127.0.0.1", "--port", "\(p)", "--api-key-file", keyFile.path, "--cors-origins", "localhost", "--no-ui", "--offline", "-a", m.name, "-c", "\(context)", "-np", "2", "--kv-unified", "-ngl", "all", "--jinja"]
        if !rpc.isEmpty { args += ["--rpc", rpc.joined(separator: ","), "-ts", (parts.dropFirst() + parts.prefix(1)).map { "\(max(1, ($0.bytes - Self.margin) / 1_000_000))" }.joined(separator: ",")] } // na ordem do motor: os outros Macs e depois este
        if m.arch.hasPrefix("qwen4") { args += ["--load-mode", "mmap", "--lazy-mode", "on", "-ot", "per_layer_token_embd=CPU"] } // a tabela grande fica no disco e é lida aos poucos
        let e = EngineProcess(); server = e
        e.onExit = { [weak self] asked, why in Task { @MainActor in if !asked, self?.run == me { self?.fail(Self.explain(why)) } } }
        try e.start("llama-server", args, read: [m.file.deletingLastPathComponent()])
        let t0 = Date()
        while run == me {
            try await Task.sleep(for: .milliseconds(500)); sent = traffic.value
            state = .starting(rpc.isEmpty ? "Abrindo o modelo" : sent < 50_000_000 ? "Conferindo o que cada Mac já tem guardado" : "Distribuindo o modelo: \(Formatters.gb(sent)) enviados")
            var r = URLRequest(url: URL(string: "http://127.0.0.1:\(p)/health")!, timeoutInterval: 3); r.cachePolicy = .reloadIgnoringLocalCacheData
            if let (_, res) = try? await URLSession.shared.data(for: r), (res as? HTTPURLResponse)?.statusCode == 200 { break }
            if Date().timeIntervalSince(t0) > 1200 { throw TaskError(.lost, "O modelo demorou demais para abrir") }
        }
        guard run == me else { return }
        port = p; state = .on
        let info: [String: Any] = ["url": "http://127.0.0.1:\(p)/v1", "key": key, "model": m.name, "context": context, "macs": parts.map(\.name), "quick": Self.quick(m.arch)]
        if let d = try? JSONSerialization.data(withJSONObject: info) { FileManager.default.createFile(atPath: apiFile.path, contents: d, attributes: [.posixPermissions: 0o600]) }
    }

    /// Como pedir resposta direta, sem pensar antes.
    static func quick(_ arch: String) -> [String: Any] { arch.hasPrefix("qwen4") ? ["enable_thinking": false, "reasoning_effort": "off"] : arch.hasPrefix("gpt-oss") ? ["reasoning_effort": "low"] : ["enable_thinking": false] }

    private static func explain(_ s: String) -> String {
        let l = s.lowercased()
        if l.contains("memory") || l.contains("alloc") { return "Faltou memória. Feche programas pesados, diminua a conversa máxima ou use um modelo menor." }
        if l.contains("unknown model architecture") { return "O motor de IA ainda não conhece este tipo de modelo." }
        return "O motor de IA parou. \(s)"
    }
}

final class Traffic: @unchecked Sendable {
    private let lock = NSLock(); private var n: Int64 = 0
    var value: Int64 { lock.withLock { n } }
    func add(_ k: Int) { lock.withLock { n += Int64(k) } }
    func reset() { lock.withLock { n = 0 } }
}

/// Lado de quem empresta memória.
@MainActor
final class AIHelper {
    private var engine: EngineProcess?
    private var port: UInt16 = 0
    private(set) var owner: String?

    func open(for peer: String) async throws -> EngineProcess {
        guard owner == nil else { throw TaskError(.refused, "já está em outro cluster de IA") }
        owner = peer
        do {
            AIFiles.make(AIFiles.cache)
            // Guarda pedaços do modelo para ligar mais rápido da próxima vez, sem encher o disco.
            let free = (try? AIFiles.cache.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? 0
            let used = await Task.detached { AIFiles.size(AIFiles.cache) }.value
            if used > 30_000_000_000 || free < 25_000_000_000 { try? FileManager.default.removeItem(at: AIFiles.cache); AIFiles.make(AIFiles.cache) }
            let e = EngineProcess(), p = AIFiles.freePort(); engine = e; port = p
            try e.start("ggml-rpc-server", ["-H", "127.0.0.1", "-p", "\(p)"] + (free > 25_000_000_000 ? ["-c"] : []), write: [AIFiles.cache], env: ["LLAMA_CACHE": AIFiles.cache.path, "GGML_RPC_NO_RDMA": "1"])
            for _ in 0..<60 { try await Task.sleep(for: .milliseconds(250)); if !e.running { throw TaskError(.worker, "O motor de IA não abriu: \(e.why)") }; if e.log.contains(where: { $0.contains("transport") }) { return e } }
            throw TaskError(.worker, "O motor de IA demorou para abrir")
        } catch { close(); throw error }
    }
    func close() { engine?.stop(); engine = nil; port = 0; owner = nil }

    func pipe(_ link: TaskLink, from peer: String) async throws {
        guard owner == peer, port > 0 else { throw TaskError(.refused, "O cluster de IA não está ligado aqui") }
        let c = NWConnection(host: "127.0.0.1", port: .init(rawValue: port)!, using: TaskPipe.local()), l = TaskLink(c); try await l.open(timeout: 5)
        try await link.send(json: TaskWire.Reply()); await TaskPipe.join(link.conn, c)
    }
}
