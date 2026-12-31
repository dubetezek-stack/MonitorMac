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
    /// Memória do modelo em cada Mac ligado
    @Published private(set) var loads: [String: Int64] = [:]
    private var doors: [String: String] = [:]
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
    private var awake: StayAwake?
    private var wanted: [String] = [] // os Macs pedidos ao ligar, para refazer com todos eles
    private var watcher: Task<Void, Never>?
    /// Quando cada Mac caiu ("" é o motor). Quem cai demais fica de fora ou não troca mais de caminho.
    private var drops: [String: [Date]] = [:]
    private func fell(_ id: String, within s: Double) -> Int { (drops[id] ?? []).filter { Date().timeIntervalSince($0) < s }.count }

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
    static func need(_ m: AIModel, context: Int) -> Int64 { need(bytes: m.bytes, onDisk: m.arch.hasPrefix("qwen4"), talk: m.talk, context: context) }
    /// No Qwen4, cerca de um terço é uma tabela que fica no disco.
    static func need(bytes: Int64, onDisk: Bool, talk: AITalk, context: Int) -> Int64 { Int64(Double(bytes) * (onDisk ? 0.66 : 1.04)) + talk.bytes(context) }

    /// Um Mac do cluster na hora de dividir. `bytes`: o máximo dele. `free`: o que está livre agora. `wired`: está no Thunderbolt. `fixed`: a pessoa escolheu o valor.
    struct Seat: Equatable { var id: String, bytes: Int64, free: Int64 = 0, wired = true, fixed = false; var room: Int64 { max(0, bytes - AICluster.margin) } }

    /// Os Macs necessários, sempre o mínimo: cada Mac espera o anterior, então um a mais deixa a resposta mais lenta (medido no Qwen4 35B: 30 palavras por segundo com 2 Macs, 15 com 3).
    /// Com o mesmo número, prefere quem está no Thunderbolt e com mais memória livre.
    static func choose(need: Int64, mine: Int64, others: [Seat], all: Bool) -> [String]? {
        let big = others.sorted { ($0.bytes, $1.id) > ($1.bytes, $0.id) }, best = others.sorted { ($0.wired ? 1 : 0, $0.free, $0.bytes, $1.id) > ($1.wired ? 1 : 0, $1.free, $1.bytes, $0.id) }
        for k in (all ? others.count : 0)...others.count {
            for list in [best, big] where list.prefix(k).reduce(mine - margin, { $0 + $1.room }) >= need { return list.prefix(k).map(\.id) }
        }
        return nil
    }

    /// Quanto cada um dá, com a folga. O Mac de mais memória, que é o mais forte, recebe primeiro: até 80% do que aguenta e três quartos do modelo, ou mais se os outros não derem conta. O resto é dividido entre os outros.
    static func share(_ need: Int64, _ seats: [Seat]) -> [(id: String, bytes: Int64)] {
        guard seats.count > 1, let top = seats.indices.max(by: { (seats[$0].bytes, $1) < (seats[$1].bytes, $0) }) else { return seats.map { ($0.id, $0.bytes) } }
        let rest = seats.indices.filter { $0 != top }.reduce(Int64(0)) { $0 + seats[$1].room }, lead = seats[top]
        let first = min(lead.room, max(need - rest, min(lead.fixed ? lead.room : lead.room / 5 * 4, need / 4 * 3)))
        return seats.indices.map { i in (seats[i].id, margin + (i == top ? first : Int64(Double(need - first) * Double(seats[i].room) / Double(max(1, rest))))) }
    }

    /// Os Macs que entram e quanto cada um dá, este primeiro. Conta com o máximo de cada um: o macOS abre espaço, e isso custa menos que chamar mais um Mac.
    func pick(_ need: Int64, _ ids: [String]) -> [(id: String, bytes: Int64)]? {
        let here = TaskQueue.localID, me = Seat(id: here, bytes: most(here) ?? 0, fixed: limits[here] != nil)
        let others = ids.compactMap { id in most(id).map { Seat(id: id, bytes: $0, free: min($0, rooms[id] ?? $0), wired: fastest(id) == .thunderbolt, fixed: limits[id] != nil) } }
        return Self.choose(need: need, mine: me.bytes, others: others, all: useAll).map { use in Self.share(need, [me] + use.compactMap { id in others.first { $0.id == id } }) }
    }

    /// Quanto do modelo vai para cada Mac, na mesma proporção usada para ligar.
    static func split(_ need: Int64, _ parts: [(id: String, bytes: Int64)]) -> [String: Int64] {
        let w = parts.map { Double(max(1, $0.bytes - margin)) }, sum = w.reduce(0, +)
        return Dictionary(zip(parts.map(\.id), w.map { Int64(Double(need) * $0 / sum) }), uniquingKeysWith: +)
    }
    /// Previsão, antes de ligar.
    func plan(_ m: AIModel, _ ids: [String]) -> [String: Int64]? { let n = Self.need(m, context: context); return pick(n, ids).map { Self.split(n, $0) } }

    /// Memória que o motor pegou de verdade em cada Mac, lida do registro dele. O que fica no disco não entra.
    static func loads(_ log: [String], doors: [String: String], here: String) -> [String: Int64] {
        var out: [String: Double] = [:], last: [String: Double] = [:]
        for l in log {
            guard let m = l.firstMatch(of: /(\w+)(?:\[[^\]]*:(\d+)\])? +(\w+) buffer size = +([\d.]+) MiB/), let v = Double(m.4), !m.1.contains("CPU_Mapped") else { continue }
            let id = m.2.map { doors[String($0)] ?? here } ?? here
            if m.3 == "compute" { last["\(id)|\(m.1)"] = v } else { out[id, default: 0] += v } // o de cálculo é refeito e repetido no registro
        }
        for (k, v) in last { out[String(k.split(separator: "|")[0]), default: 0] += v }
        return out.mapValues { Int64($0 * 1_048_576) }
    }

    // MARK: - Ligar e desligar

    /// Todos os Macs autorizados, ou só os marcados em IA Config.
    var chosen: [String] {
        let marked = Set((UserDefaults.standard.string(forKey: ClusterPicks.aiKey) ?? "").split(separator: ",").map(String.init)), known = peers.list.filter { $0.outboundSecret != nil && !$0.isPhone }.map(\.id), use = known.filter(marked.contains)
        return use.isEmpty && !marked.contains(Self.onlyHere) ? known : use
    }
    /// Marca de quem escolheu usar só este Mac. Lista vazia quer dizer que ninguém escolheu ainda.
    static let onlyHere = "este"
    /// Automático usa o mínimo de Macs; `all` usa todos os marcados. Com um modelo ligado, liga de novo do jeito novo.
    func gather(all: Bool, _ ids: [String]? = nil, restart: Bool = true) {
        let before = (useAll, chosen)
        if let ids { UserDefaults.standard.set(ids.isEmpty ? Self.onlyHere : ids.sorted().joined(separator: ","), forKey: ClusterPicks.aiKey) }
        if useAll != all { useAll = all } else { objectWillChange.send() }
        if restart, isBusy, let m = model, before != (useAll, chosen) { power(m) }
    }
    func alone(_ m: AIModel) -> Bool { Self.need(m, context: context) <= (most(TaskQueue.localID) ?? 0) - Self.margin }
    /// Liga com os Macs marcados. Se cabe só neste, nem acorda os outros.
    func power(_ m: AIModel) { start(m, with: alone(m) && !useAll ? [] : chosen) }

    /// `again`: refazendo sozinho. Espera menos por quem não responde.
    func start(_ m: AIModel, with ids: [String], again: Bool = false) {
        stop(); wanted = ids; if !again { drops = [:] }; dialer.forgive(); let me = UUID(); run = me; awake = StayAwake("Cluster de IA", urgent: true); model = m; state = .starting("Falando com os Macs"); sent = 0; traffic.reset()
        job = Task {
            do {
                // Pergunta a todos ao mesmo tempo; quem estiver dormindo recebe o sinal de acordar e uma espera.
                let t0 = Date(); var missing = ids
                repeat {
                    if missing != ids || Date().timeIntervalSince(t0) > 1 { state = .starting("Acordando \(missing.compactMap { id in peers.list.first { $0.id == id }?.name }.joined(separator: " e "))"); try await Task.sleep(for: .seconds(2)) }
                    await withTaskGroup(of: Void.self) { g in for id in missing { g.addTask { await self.ask(id) } } }
                    guard run == me else { return }
                    missing = missing.filter { id in memory[id] == nil && !(problems[id] ?? "").contains("MonitorMac lá") && peers.list.contains { $0.id == id && $0.macs != nil } }
                } while !missing.isEmpty && Date().timeIntervalSince(t0) < (again ? 20 : 45)
                guard run == me else { return }
                let here = TaskQueue.localID, others = ids.compactMap { id in most(id).map { (id: id, bytes: $0) } }, need = Self.need(m, context: context), mine = most(here) ?? 0
                guard let use = pick(need, ids) else {
                    throw TaskError(.refused, "\(m.name) pede \(Formatters.gb(need)) e os Macs disponíveis somam \(Formatters.gb(others.reduce(mine - Self.margin) { $0 + $1.bytes - Self.margin })). \(limits[here] != nil || others.contains { limits[$0.id] != nil } ? "Aumente a memória em IA Config, escolha um modelo menor" : "Escolha um modelo menor") ou adicione outro Mac.")
                }
                var rpc: [String] = []; parts = [Part(id: here, name: peers.myName, bytes: use[0].bytes)]; doors = [:]
                for (id, bytes) in use.dropFirst() {
                    let name = peers.list.first { $0.id == id }?.name ?? "Mac"
                    state = .starting("Preparando \(name)")
                    let link: TaskLink
                    do { (link, _) = try await dialer.dial(id, .init("ia", from: peers.myID)) } catch { throw TaskError(.lost, "\(name): \(error.localizedDescription)") }
                    guard run == me else { link.close(); return }
                    leases[id] = link; link.conn.receive(minimumIncompleteLength: 1, maximumLength: 1) { [weak self] _, _, _, _ in Task { @MainActor in self?.lost(id, name, me) } }
                    let p = try await door(id); doors["\(p)"] = id; rpc.append("127.0.0.1:\(p)"); parts.append(Part(id: id, name: name, bytes: bytes, route: dialer.via[id]))
                }
                guard run == me else { return }
                if parts.count > 1 { watcher = Task { await self.follow(m, me) } }
                loads = Self.split(need, parts.map { ($0.id, $0.bytes) }) // previsão até o motor dizer
                try await launch(m, rpc, me)
            } catch { if run == me { fail(error.localizedDescription) } }
        }
    }

    func stop() { run = UUID(); job?.cancel(); job = nil; clear(); state = .off }

    private func fail(_ why: String) { run = UUID(); clear(); state = .failed(why) }

    private func clear() {
        watcher?.cancel(); watcher = nil
        awake?.end(); awake = nil
        if let l = server?.log { lastLog = l }; server?.stop(now: !leases.isEmpty); server = nil; listeners.forEach { $0.cancel() }; listeners = []; leases.values.forEach { $0.close() }; leases = [:]; parts = []; loads = [:]; port = 0; pace = nil
        try? FileManager.default.removeItem(at: apiFile)
    }

    private func lost(_ id: String, _ name: String, _ who: UUID) {
        guard run == who, leases[id] != nil, let m = model else { return }
        drops[id, default: []].append(Date()); let out = fell(id, within: 300) > 3, ids = out ? wanted.filter { $0 != id } : wanted
        redo(m, ids, out ? "\(name) caiu várias vezes. Refazendo o cluster sem ele" : "A conexão com \(name) caiu. Refazendo o cluster", cable: parts.contains { $0.route == .thunderbolt } && !out ? id : nil)
    }

    /// Solta a memória de todos e liga de novo. `cable`: dá alguns segundos para o Thunderbolt deste Mac voltar, porque refazer pelo Wi-Fi demora bem mais.
    private func redo(_ m: AIModel, _ ids: [String], _ text: String, cable: String? = nil) {
        let me = UUID(); run = me; clear(); state = .starting(text)
        job = Task {
            let t0 = Date()
            repeat { try? await Task.sleep(for: .seconds(4)); await TaskBrowser.shared.refresh() } while run == me && !Task.isCancelled && Date().timeIntervalSince(t0) < 14 && cable.map { fastest($0) != .thunderbolt } ?? false
            if run == me { start(m, with: ids, again: true) }
        }
    }

    /// O motor parou sem ninguém pedir. Com outros Macs, quase sempre foi a conexão, que ele percebe antes do app.
    private func crashed(_ m: AIModel, _ why: String) {
        let text = Self.explain(why); drops["", default: []].append(Date())
        guard parts.count > 1, text.hasPrefix("O motor de IA parou"), fell("", within: 300) <= 3 else { return fail(text) }
        redo(m, wanted, "A conexão entre os Macs falhou. Refazendo o cluster", cable: parts.first { $0.route == .thunderbolt }?.id)
    }

    private func fastest(_ id: String) -> TaskRoute.Kind? { dialer.routes(id).first?.kind }
    /// Vale refazer o cluster para usar este caminho? Só para Thunderbolt, ou para cabo quando está no Wi-Fi.
    static func better(_ new: TaskRoute.Kind?, than old: TaskRoute.Kind?) -> Bool { guard let new, let old else { return false }; return new.rawValue < old.rawValue && new != .wifi }

    /// Enquanto o modelo está ligado: se um caminho mais rápido voltar, muda para ele assim que ninguém estiver esperando resposta.
    private func follow(_ m: AIModel, _ me: UUID) async {
        var firm = 0, quiet = 0
        while run == me, !Task.isCancelled {
            try? await Task.sleep(for: .seconds(4)); guard run == me, !Task.isCancelled else { return }
            await TaskBrowser.shared.refresh(); let busy = isOn ? await isAnswering() : false; guard run == me else { return }
            quiet = busy ? 0 : quiet + 1
            guard let slow = parts.first(where: { Self.better(fastest($0.id), than: $0.route) && fell($0.id, within: 600) < 3 }), let new = fastest(slow.id) else { firm = 0; continue }
            firm += 1; guard firm >= 2, quiet >= 2 || !isOn else { continue }
            dialer.forgive(); guard (try? await dialer.info(slow.id)) != nil, dialer.via[slow.id] == new else { firm = 0; continue } // anunciado não basta: tem que responder por ele
            guard run == me, !Task.isCancelled else { return }
            redo(m, wanted, "\(new.name) com \(slow.name) voltou. Mudando para ele"); return
        }
    }

    private func isAnswering() async -> Bool {
        var r = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/slots")!, timeoutInterval: 3); r.setValue("Bearer " + key, forHTTPHeaderField: "Authorization"); r.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (d, _) = try? await URLSession.shared.data(for: r), let l = (try? JSONSerialization.jsonObject(with: d)) as? [[String: Any]] else { return true } // sem resposta, não mexe
        return l.contains { $0["is_processing"] as? Bool == true }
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
        var args = ["-m", m.file.path, "--host", "127.0.0.1", "--port", "\(p)", "--api-key-file", keyFile.path, "--cors-origins", "localhost", "--no-ui", "--offline", "-a", m.name, "-c", "\(context)", "-np", "2", "--kv-unified", "-ngl", "all", "--jinja", "-lv", "4"] // 4: o registro diz a memória usada em cada Mac
        if !rpc.isEmpty { args += ["--rpc", rpc.joined(separator: ","), "-ts", (parts.dropFirst() + parts.prefix(1)).map { "\(max(1, ($0.bytes - Self.margin) / 1_000_000))" }.joined(separator: ",")] } // na ordem do motor: os outros Macs e depois este
        if m.arch.hasPrefix("qwen4") { args += ["--load-mode", "mmap", "--lazy-mode", "on", "-ot", "per_layer_token_embd=CPU"] } else if !rpc.isEmpty { args += ["--load-mode", "dio"] } // a tabela grande fica no disco e é lida aos poucos. Nos outros, ler direto do disco enche melhor o Thunderbolt (medido: 14 em vez de 8,7 Gb/s)
        let e = EngineProcess(); server = e
        e.onExit = { [weak self] asked, why in Task { @MainActor in if !asked, self?.run == me { self?.crashed(m, why) } } }
        try e.start("llama-server", args, read: [m.file.deletingLastPathComponent()])
        let t0 = Date(); var seen: [(Date, Int64)] = []
        while run == me {
            try await Task.sleep(for: .milliseconds(500)); sent = traffic.value; seen = seen.suffix(5) + [(Date(), sent)]
            let bits = Double(sent - seen[0].1) * 8 / max(0.5, seen.last!.0.timeIntervalSince(seen[0].0))
            state = .starting(rpc.isEmpty ? "Abrindo o modelo" : sent < 50_000_000 ? "Preparando o modelo para os Macs" : "Distribuindo o modelo: \(Formatters.gb(sent)) enviados" + (bits > 1e8 ? String(format: " a %.1f Gb/s", locale: Locale(identifier: "pt_BR"), bits / 1e9) : ""))
            var r = URLRequest(url: URL(string: "http://127.0.0.1:\(p)/health")!, timeoutInterval: 3); r.cachePolicy = .reloadIgnoringLocalCacheData
            if let (_, res) = try? await URLSession.shared.data(for: r), (res as? HTTPURLResponse)?.statusCode == 200 { break }
            if Date().timeIntervalSince(t0) > 1200 { throw TaskError(.lost, "O modelo demorou demais para abrir") }
        }
        guard run == me else { return }
        let real = Self.loads(e.log, doors: doors, here: TaskQueue.localID); if real.count == parts.count { loads = real }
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

    /// `keep`: guardar pedaços do modelo no disco. Vale a pena em rede lenta. Pelo Thunderbolt atrasa, porque o motor calcula uma assinatura de cada pedaço nos dois Macs (medido: 24 s guardando, 15 s já guardado, 6,5 s sem guardar).
    func open(for peer: String, keep: Bool) async throws -> EngineProcess {
        guard owner == nil else { throw TaskError(.refused, "já está em outro cluster de IA") }
        owner = peer
        do {
            AIFiles.make(AIFiles.cache)
            // Guarda pedaços do modelo para ligar mais rápido da próxima vez, sem encher o disco.
            let free = (try? AIFiles.cache.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? 0
            let used = await Task.detached { AIFiles.size(AIFiles.cache) }.value
            if keep, used > 30_000_000_000 || free < 25_000_000_000 { try? FileManager.default.removeItem(at: AIFiles.cache); AIFiles.make(AIFiles.cache) }
            let e = EngineProcess(), p = AIFiles.freePort(); engine = e; port = p
            try e.start("ggml-rpc-server", ["-H", "127.0.0.1", "-p", "\(p)"] + (keep && free > 25_000_000_000 ? ["-c"] : []), write: [AIFiles.cache], env: ["LLAMA_CACHE": AIFiles.cache.path, "GGML_RPC_NO_RDMA": "1"])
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
