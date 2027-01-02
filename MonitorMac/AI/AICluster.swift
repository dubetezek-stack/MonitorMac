import Foundation
import Network
import CryptoKit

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
    private var omlx: [String: String] = [:] // versão do oMLX dividido em cada Mac; vazio quando falta instalar
    private var kept: [String: Set<String>] = [:], disks: [String: Int64] = [:] // modelos MLX e espaço livre em disco de cada Mac
    private var backs: [Task<Void, Never>] = []
    @Published private(set) var sent: Int64 = 0
    /// Memória do modelo em cada Mac ligado
    @Published private(set) var loads: [String: Int64] = [:]
    private var doors: [String: String] = [:]
    @Published private(set) var rosters: [String: [String: String]] = [:] // quem está no cluster de cada Mac
    /// Ritmo da resposta que está saindo ou da última
    @Published var pace: ChatPace?
    @Published var context: Int { didSet { if apiFile == AIFiles.api { UserDefaults.standard.set(context, forKey: "MonitorMac.AIContext") } } }
    @Published var useAll: Bool { didSet { if apiFile == AIFiles.api { UserDefaults.standard.set(useAll, forKey: "MonitorMac.AIUseAll") } } }
    /// Minutos sem uso até soltar a memória de todos os Macs. 0: nunca.
    @Published var rest: Int { didSet { if apiFile == AIFiles.api { UserDefaults.standard.set(rest, forKey: "MonitorMac.AIRest") } } }
    /// O modelo que descansa: não ocupa memória e volta sozinho na próxima mensagem.
    @Published private(set) var resting: AIModel?
    private var used = Date()
    /// Está voltando do descanso.
    private(set) var lately = false
    private var ending: Task<Void, Never>? // desligando com calma
    private var bare = Set<String>(), guessing = false // modelos que não abriram com o rascunho, e se o de agora usa um
    private var idler: Task<Void, Never>?
    /// Alguém ainda vai usar, mesmo sem resposta saindo: conversa por voz, autorização esperando na tela.
    var holds: () -> Bool = { false }
    var minute = 60.0 // só os testes encurtam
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
        let c = UserDefaults.standard.integer(forKey: "MonitorMac.AIContext"); context = c > 0 ? c : 16384; useAll = UserDefaults.standard.bool(forKey: "MonitorMac.AIUseAll"); rest = UserDefaults.standard.object(forKey: "MonitorMac.AIRest") as? Int ?? 10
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
            omlx[id] = i.omlx; kept[id] = Set(i.mlx ?? []); disks[id] = i.freeBytes; memory[id] = g; rooms[id] = min(g, i.room ?? g); problems[id] = nil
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
    static func need(_ m: AIModel, context: Int) -> Int64 { m.motor == .meta ? need(meta: m.bytes, talk: m.talk, context: context) : m.mlx ? need(mlx: m.bytes, talk: m.talk, context: context) : need(bytes: m.bytes, onDisk: m.arch.hasPrefix("qwen4"), talk: m.talk, context: context) + (m.mtp && m.arch.hasPrefix("qwen4") ? 600_000_000 : 0) } // o MTP guarda uma conversa dele (medido)
    /// No Qwen4, cerca de um terço é uma tabela que fica no disco.
    static func need(bytes: Int64, onDisk: Bool, talk: AITalk, context: Int) -> Int64 { Int64(Double(bytes) * (onDisk ? 0.66 : 1.04)) + talk.bytes(context) }

    /// Dividido pelo oMLX: a parte que fica no disco não conta, e cada um dos dois Macs tem o seu motor.
    static func need(split m: AIModel, context: Int) -> Int64 { Int64(Double(m.bytes - m.aside) * 1.02) + 1_600_000_000 + m.talk.bytes(context) }

    /// O motor da Meta ocupa 1,65 GB além do modelo, já com o rascunho e os cálculos (medido no Muse 1.5 com uma conversa).
    static func need(meta bytes: Int64, talk: AITalk, context: Int) -> Int64 { bytes + 1_650_000_000 + talk.bytes(context) }
    /// Folga na memória da GPU. No da Meta a conta é a medida inteira, sem nada por fora, e a folga pode ser menor.
    static func margin(_ m: AIMotor) -> Int64 { m == .meta ? 600_000_000 : margin }

    /// O oMLX ocupa uns 700 MB dele mesmo (medido: 9B com conversa longa, 8,0 GB).
    static func need(mlx bytes: Int64, talk: AITalk, context: Int) -> Int64 { Int64(Double(bytes) * 1.04) + 700_000_000 + talk.bytes(context) }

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

    /// Só este Mac, quando o motor não divide.
    private func solo(_ m: AIModel, _ need: Int64) -> (need: Int64, use: [(id: String, bytes: Int64)])? {
        guard alone(m) else { return nil }; let here = TaskQueue.localID; return (need, [(here, most(here) ?? 0)])
    }

    /// O mesmo, para um modelo: quem entra e quanto ele pede. No oMLX são no máximo dois Macs.
    func pick(_ m: AIModel, _ ids: [String]) -> (need: Int64, use: [(id: String, bytes: Int64)])? {
        let n = Self.need(m, context: context) + (draft(m, ids)?.need ?? 0); guard m.mlx else { return m.splits ? pick(n, ids).map { (n, $0) } : solo(m, n) }
        let here = TaskQueue.localID, mine = most(here) ?? 0; if alone(m), !(useAll && m.splits && ids.contains { omlx[$0] != nil && most($0) != nil }) { return (n, [(here, mine)]) }
        guard m.splits else { return nil }
        let both = Self.need(split: m, context: context), me = Seat(id: here, bytes: mine, fixed: limits[here] != nil)
        let others = ids.filter { omlx[$0] != nil }.compactMap { id in most(id).map { Seat(id: id, bytes: $0, free: min($0, rooms[id] ?? $0), wired: fastest(id) == .thunderbolt, fixed: limits[id] != nil) } }
        let has = Set(ids.filter { kept[$0]?.contains(m.name) == true })
        return Self.partner(others.filter { $0.room + me.room >= both }, has: has, tight: Set(ids.filter { !has.contains($0) && (disks[$0] ?? .max) < m.bytes + 15_000_000_000 })).map { (both, Self.share(both, [me, $0])) }
    }

    /// O rascunho do modelo, se couber sem chamar mais um Mac: um Mac a mais atrasa mais do que o rascunho adianta.
    func draft(_ m: AIModel, _ ids: [String]) -> AIDraft? {
        guard let d = m.draft, m.motor == .llama, !bare.contains(m.id), let without = pick(Self.need(m, context: context), ids)?.count, pick(Self.need(m, context: context) + d.need, ids)?.count == without else { return nil }; return d
    }

    /// Opções do motor para adivinhar as próximas palavras. Medido no Qwen4 35B em dois Macs (M5 Pro e M4): 50 palavras por segundo em código e 42 em texto, contra 31 sem. Com 3 por vez cai para 48, e com o arquivo à parte do Muse 1.5, 4 é o melhor número.
    static func guess(_ m: AIModel, _ d: AIDraft?, split: Bool) -> [String] {
        if m.mtp, m.arch.hasPrefix("qwen4") { return ["--spec-type", "draft-mtp", "--spec-draft-n-max", "2"] }
        return d.map { ["-md", $0.file.path, "--spec-type", $0.kind, "--spec-draft-n-max", "4"] + (split ? ["-devd", "MTL0"] : []) } ?? [] // dividido, o rascunho fica todo neste Mac
    }

    /// O segundo Mac do oMLX: um com espaço para a cópia, depois o Thunderbolt, depois quem já tem o modelo e, por fim, mais memória livre.
    static func partner(_ all: [Seat], has: Set<String>, tight: Set<String>) -> Seat? {
        func rank(_ s: Seat) -> Int { (tight.contains(s.id) ? 0 : 4) + (s.wired ? 2 : 0) + (has.contains(s.id) ? 1 : 0) }
        return all.max { (rank($0), $0.free, $0.bytes, $1.id) < (rank($1), $1.free, $1.bytes, $0.id) }
    }

    /// Quanto do modelo vai para cada Mac, na mesma proporção usada para ligar.
    static func split(_ need: Int64, _ parts: [(id: String, bytes: Int64)]) -> [String: Int64] {
        let w = parts.map { Double(max(1, $0.bytes - margin)) }, sum = w.reduce(0, +)
        return Dictionary(zip(parts.map(\.id), w.map { Int64(Double(need) * $0 / sum) }), uniquingKeysWith: +)
    }
    /// Previsão, antes de ligar.
    func plan(_ m: AIModel, _ ids: [String]) -> [String: Int64]? { pick(m, ids).map { Self.split($0.need, $0.use) } }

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
    func alone(_ m: AIModel) -> Bool { Self.need(m, context: context) <= (most(TaskQueue.localID) ?? 0) - Self.margin(m.motor) }
    /// Onde o modelo roda do jeito que está escolhido agora, e quanto vai para cada Mac. `no`: falta memória, ou o formato não divide.
    enum Place: String { case here = "este", cluster, no = "nao" }
    func place(_ m: AIModel) -> (place: Place, shares: [(id: String, bytes: Int64)]) {
        let here = TaskQueue.localID, ids = chosen, one = alone(m), plan = one && !useAll ? [here: Self.need(m, context: context)] : plan(m, ids)
        let waiting = ids.contains { memory[$0] == nil } // Mac dormindo ou ainda sem resposta: não dá para dizer que não cabe
        return (one ? .here : m.splits && (plan != nil || waiting) ? .cluster : .no, ([here] + ids).compactMap { id in plan?[id].map { (id, $0) } })
    }
    /// Liga com os Macs marcados. Se cabe só neste, nem acorda os outros.
    func power(_ m: AIModel) { start(m, with: alone(m) && !useAll ? [] : chosen) }

    /// `again`: refazendo sozinho. Espera menos por quem não responde.
    func start(_ m: AIModel, with asked: [String], again: Bool = false) {
        let ids = !m.splits || m.mlx && alone(m) && !useAll ? [] : asked
        let back = again && lately; stop(); lately = back; wanted = ids; if !again { drops = [:] }; dialer.forgive(); let me = UUID(); run = me; awake = StayAwake("Cluster de IA", urgent: true); model = m; state = .starting(m.home == nil ? "Falando com os Macs" : "Preparando a cópia do modelo"); sent = 0; traffic.reset()
        job = Task {
            do {
                await ending?.value; ending = nil; guard run == me else { return } // os Macs do modelo anterior ainda estão soltando a memória
                var m = m
                if m.home != nil {
                    let id = m.id; m = try await AILibrary.shared.bring(m) { if self.run == me { self.state = .starting($0) } }; guard run == me else { return }
                    model = m; state = .starting("Falando com os Macs"); if apiFile == AIFiles.api, UserDefaults.standard.string(forKey: "MonitorMac.AIModel") == id { UserDefaults.standard.set(m.id, forKey: "MonitorMac.AIModel") }
                }
                if !again, apiFile == AIFiles.api { AIModels.shared.use(m); AILibrary.touch(m) }
                // Pergunta a todos ao mesmo tempo; quem estiver dormindo recebe o sinal de acordar e uma espera.
                let t0 = Date(); var missing = ids
                repeat {
                    if missing != ids || Date().timeIntervalSince(t0) > 1 { state = .starting("Acordando \(missing.compactMap { id in peers.list.first { $0.id == id }?.name }.joined(separator: " e "))"); try await Task.sleep(for: .seconds(2)) }
                    await withTaskGroup(of: Void.self) { g in for id in missing { g.addTask { await self.ask(id) } } }
                    guard run == me else { return }
                    missing = missing.filter { id in memory[id] == nil && !(problems[id] ?? "").contains("MonitorMac lá") && peers.list.contains { $0.id == id && $0.macs != nil } }
                } while !missing.isEmpty && Date().timeIntervalSince(t0) < (again ? 20 : 45)
                guard run == me else { return }
                let here = TaskQueue.localID, others = ids.compactMap { id in most(id).map { (id: id, bytes: $0) } }, mine = most(here) ?? 0
                let small = draft(m, ids); guard let (need, use) = pick(m, ids) else {
                    let need = m.mlx && m.splits ? Self.need(split: m, context: context) : Self.need(m, context: context)
                    if m.mlx, m.splits { throw TaskError(.refused, "\(m.name) pede \(Formatters.gb(need)) divididos em dois Macs, e \(others.isEmpty ? "não há outro Mac disponível" : "nenhum dos disponíveis completa o que falta neste"). Aumente a memória em IA Config, diminua a conversa, ou use a versão GGUF, que aceita mais Macs.") }
                    if m.motor == .meta { throw TaskError(.refused, "\(m.name) pede \(Formatters.gb(need)) e este Mac pode dar \(Formatters.gb(max(0, mine - Self.margin(.meta)))). O motor da Meta roda em um Mac só. Escolha uma conversa mais curta, ou a versão GGUF do Muse, que dá para dividir entre os Macs.") }
                    if m.mlx { throw TaskError(.refused, "\(m.name) pede \(Formatters.gb(need)) e este Mac pode dar \(Formatters.gb(max(0, mine - Self.margin))). Este modelo MLX roda em um Mac só. Escolha um menor, uma conversa mais curta, ou a versão GGUF, que dá para dividir entre os Macs.") }
                    throw TaskError(.refused, "\(m.name) pede \(Formatters.gb(need)) e os Macs disponíveis somam \(Formatters.gb(others.reduce(mine - Self.margin) { $0 + $1.bytes - Self.margin })). \(limits[here] != nil || others.contains { limits[$0.id] != nil } ? "Aumente a memória em IA Config, escolha um modelo menor" : "Escolha um modelo menor") ou adicione outro Mac.")
                }
                if m.mlx, use.count == 2 { try await launch(two: m, use, need, me); return }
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
                switch m.motor { case .mlx: try await launch(mlx: m, me); case .meta: try await launch(meta: m, me); case .llama: try await launch(m, rpc, small, me) }
            } catch { if run == me { fail(error.localizedDescription) } }
        }
    }

    /// Ao fechar o app: segura uns instantes, com os outros Macs ainda ligados, para o motor guardar as conversas.
    func quit() {
        if isOn, model?.motor == .llama, let e = server { e.stop(); let t = Date(); while e.running, Date().timeIntervalSince(t) < 4 { usleep(50_000) } }
        stop()
    }
    func stop() { run = UUID(); job?.cancel(); job = nil; clear(calm: isOn); resting = nil; lately = false; state = .off }

    // MARK: - Descanso

    /// Solta a memória de todos os Macs.
    func doze() { guard isOn, let m = model else { return }; stop(); resting = m }
    /// Volta do descanso.
    @discardableResult func wake() -> Bool { guard let m = resting, !isBusy else { return false }; power(m); lately = true; return true }
    /// Alguém acabou de usar.
    func touch() { used = Date() }
    /// Quanto falta para descansar, em segundos.
    var left: Double? { isOn && rest > 0 ? max(0, Double(rest) * minute - Date().timeIntervalSince(used)) : nil }

    /// Olha de tempos em tempos se chegou pedido novo, venha do app, do editor ou de outro aparelho.
    private func idle(_ me: UUID) async {
        used = Date(); var last: String?
        while run == me, !Task.isCancelled {
            try? await Task.sleep(for: .seconds(min(15, minute / 4))); guard run == me, !Task.isCancelled else { return }
            let p = await pulse(); guard run == me else { return }
            if p.busy || p.mark != last || holds() { last = p.mark; used = Date() }
            if let left, left <= 0 { doze(); return }
        }
    }

    private func fail(_ why: String) { run = UUID(); clear(); lately = false; state = .failed(why) }

    /// `calm`: ninguém caiu, foi só um desligar. As conexões esperam o motor guardar as conversas no disco, até 5 s.
    private func clear(calm: Bool = false) {
        watcher?.cancel(); watcher = nil; idler?.cancel(); idler = nil
        awake?.end(); awake = nil; backs.forEach { $0.cancel() }; backs = []
        if let l = server?.log { lastLog = l }
        let engine = server, doorsOpen = listeners, links = Array(leases.values), wait = calm && !links.isEmpty && model?.motor == .llama; server = nil; listeners = []; leases = [:]
        func shut() { doorsOpen.forEach { $0.cancel() }; links.forEach { $0.close() } }
        if wait, let engine { engine.stop(); ending = Task { for _ in 0..<50 where engine.running { try? await Task.sleep(for: .milliseconds(100)) }; engine.stop(now: true); shut() } } else {
            engine?.stop(now: !links.isEmpty); shut()
            if let engine, model?.motor == .meta { ending = Task { for _ in 0..<60 where engine.running { try? await Task.sleep(for: .milliseconds(100)) } } } // ele leva até 3 s para soltar os 18 GB, e o próximo modelo espera
        }
        parts = []; loads = [:]; port = 0; pace = nil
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
        if guessing, !isOn { bare.insert(m.id); return redo(m, wanted, "Abrindo de outro jeito") } // não abriu com o rascunho: tenta sem ele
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

    func isAnswering() async -> Bool { await pulse().busy }
    /// O motor está respondendo? E uma marca que muda a cada pedido, para não perder os que começam e acabam entre duas olhadas.
    private func pulse() async -> (busy: Bool, mark: String) {
        let motor = model?.motor ?? .llama, path = motor == .llama ? "slots" : motor == .meta || parts.count > 1 ? "ocupado" : "api/status"
        var r = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/\(path)")!, timeoutInterval: 3); r.setValue("Bearer " + key, forHTTPHeaderField: "Authorization"); r.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (d, _) = try? await URLSession.shared.data(for: r) else { return (true, "") }; return Self.pulse((try? JSONSerialization.jsonObject(with: d)) as Any)
    }
    static func pulse(_ o: Any) -> (busy: Bool, mark: String) {
        if let l = o as? [[String: Any]] { return (l.contains { $0["is_processing"] as? Bool == true }, l.map { "\($0["id_task"] as? Int ?? -1)" }.joined(separator: ",")) }
        if let m = o as? [String: Any], let n = (m["ocupado"] ?? m["active_requests"]) as? Int { return (n > 0, "\((m["pedidos"] ?? m["total_requests"]) as? Int ?? 0)") }
        return (true, "") // sem resposta, não mexe
    }

    /// Porta neste Mac que leva, por dentro da conexão cifrada, até o motor do outro.
    private func door(_ id: String, _ job: String? = nil) async throws -> UInt16 {
        let params = TaskPipe.local(); params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let l = try NWListener(using: params), dialer = dialer, me = peers.myID, traffic = traffic
        l.newConnectionHandler = { c in
            c.start(queue: TaskLink.queue)
            Task { @MainActor in
                do { var q = TaskWire.Request("tunel", from: me); q.job = job; let (link, _) = try await dialer.dial(id, q); await TaskPipe.join(c, link.conn) { traffic.add($0) } } catch { c.cancel() }
            }
        }
        listeners.append(l)
        return try await l.ready()
    }

    /// O caminho de volta: quando o motor do outro Mac chama, a conversa chega na porta `to` daqui. Fica sempre uma conexão de reserva.
    private func back(_ id: String, _ job: String, to port: UInt16, _ who: UUID) {
        let dialer = dialer, me = peers.myID, traffic = traffic
        backs.append(Task {
            while run == who, !Task.isCancelled {
                do {
                    var q = TaskWire.Request("tunel", from: me); q.job = job; let (link, _) = try await dialer.dial(id, q)
                    await withTaskCancellationHandler { _ = try? await link.receive(1, timeout: 30 * 86400) } onCancel: { link.close() }
                    Task.detached { do { let c = try await TaskPipe.reach(port); await TaskPipe.join(c, link.conn) { traffic.add($0) } } catch { link.close() } }
                } catch { try? await Task.sleep(for: .seconds(1)) }
            }
        })
    }

    /// Modelo MLX em dois Macs. O outro instala o motor e recebe o modelo na primeira vez.
    private func launch(two m: AIModel, _ use: [(id: String, bytes: Int64)], _ need: Int64, _ me: UUID) async throws {
        let id = use[1].id, name = peers.list.first { $0.id == id }?.name ?? "Mac", here = TaskQueue.localID, dir = m.file.deletingLastPathComponent(), mine = most(here) ?? 0, his = most(id) ?? 0
        guard OMLX.installed else { throw TaskError(.worker, "Falta instalar o motor oMLX, que abre modelos MLX. O botão fica em IA Config, em Motores.") }
        state = .starting("Preparando o oMLX"); try await Task.detached { try MLXPart.prepare() }.value
        func call(_ q: TaskWire.Request) async throws -> (TaskLink, TaskWire.Reply) { do { return try await dialer.dial(id, q) } catch { throw TaskError(.lost, "\(name): \(error.localizedDescription)") } }
        if omlx[id] != MLXPart.version {
            guard omlx[id] != nil else { throw TaskError(.refused, "\(name) não pode usar o oMLX: precisa do macOS 15 e da mesma versão do MonitorMac") }
            state = .starting("Instalando o oMLX em \(name)"); var (link, r) = try await call(.init("motor", from: peers.myID)); defer { link.close() }
            while let p = r.progress { guard run == me else { return }; state = .starting("\(r.stage ?? "Instalando o oMLX") em \(name): \(Int(p * 100))%"); r = try await link.receive(TaskWire.Reply.self, timeout: 300) }
            guard r.ok else { throw TaskError(.worker, "\(name): \(r.error ?? "o oMLX não instalou")") }; omlx[id] = MLXPart.version
        }
        guard run == me else { return }; state = .starting("Conferindo o modelo nos dois Macs")
        var join = MLXJoin(model: m.name, files: try await Task.detached { try MLXPart.files(dir) }.value); join.most = his
        var q = TaskWire.Request("modelo", from: peers.myID); q.mlx = join; try await give(join, dir, try await call(q), name, me); guard run == me else { return }
        state = .starting("Dividindo as camadas")
        let s = try await MLXPart.split(dir, context: context, here: mine, other: his, want: use[0].bytes); guard run == me else { return }
        guard let plan = s.plano, let mark = s.marca, let bytes = s.bytes, bytes.count == 2 else { throw TaskError(.refused, "\(m.name) não cabe dividido entre este Mac e \(name). Aumente a memória em IA Config, diminua a conversa ou escolha um modelo menor.") }
        join.plan = plan; join.mark = mark; join.mtp = s.mtp == true; join.token = (0..<24).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
        parts = [Part(id: here, name: peers.myName, bytes: bytes[0]), Part(id: id, name: name, bytes: bytes[1])]; loads = [here: bytes[0], id: bytes[1]]
        state = .starting("Preparando \(name)"); q = .init("ia", from: peers.myID); q.mlx = join; let (link, _) = try await call(q)
        guard run == me else { link.close(); return }
        leases[id] = link; parts[1].route = dialer.via[id]; link.conn.receive(minimumIncompleteLength: 1, maximumLength: 1) { [weak self] _, _, _, _ in Task { @MainActor in self?.lost(id, name, me) } }
        let ring = AIFiles.freePort(), talk = AIFiles.freePort(), next = try await door(id, "anel"); back(id, "volta-anel", to: ring, me); back(id, "volta-fala", to: talk, me)
        if key.isEmpty { key = (0..<32).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined() }
        let p = AIFiles.isOpen(18765) ? AIFiles.freePort() : 18765, e = EngineProcess(), t0 = Date(); server = e; state = .starting("Abrindo o modelo nos dois Macs")
        e.onExit = { [weak self] asked, why in Task { @MainActor in if !asked, self?.run == me { self?.crashed(m, why) } } }
        try MLXPart.start(e, join, dir: dir, rank: 0, ring: ring, next: next, talk: talk, most: mine, api: (p, key, context)); watcher = Task { await self.follow(m, me) }
        var freed = false
        while run == me {
            try await Task.sleep(for: .milliseconds(200)); sent = traffic.value
            if !freed, MLXPart.isLoaded(e) { try MLXPart.release(join); freed = true }
            var r = URLRequest(url: URL(string: "http://127.0.0.1:\(p)/health")!, timeoutInterval: 3); r.cachePolicy = .reloadIgnoringLocalCacheData
            if freed, let (_, res) = try? await URLSession.shared.data(for: r), (res as? HTTPURLResponse)?.statusCode == 200 { break }
            if Date().timeIntervalSince(t0) > 300 { throw TaskError(.lost, "O modelo demorou demais para abrir") }
        }
        guard run == me else { return }; publish(m, p)
    }

    /// Manda ao outro Mac os arquivos do modelo que ele ainda não tem.
    private func give(_ join: MLXJoin, _ dir: URL, _ first: (TaskLink, TaskWire.Reply), _ name: String, _ me: UUID) async throws {
        let (link, r) = first; defer { link.close() }; if r.have == true { return }
        let missing = Set((r.text ?? "").split(separator: "\n").map(String.init)), list = join.files.filter { missing.contains($0.name) }, total = list.reduce(Int64(0)) { $0 + $1.size }, t0 = Date(); var done: Int64 = 0, shown = Date.distantPast
        for f in list {
            let u = dir.appendingPathComponent(f.name), h = try FileHandle(forReadingFrom: u); defer { try? h.close() }; var sha = SHA256(), left = f.size
            while left > 0 {
                guard run == me else { throw TaskError(.cancelled, "Cancelado") }
                guard let d = try await Task.detached(operation: { try h.read(upToCount: Int(min(left, 1_048_576))) }).value, !d.isEmpty else { throw TaskError(.refused, "O modelo mudou durante a cópia") }
                sha.update(data: d); try await link.send(d); left -= Int64(d.count); done += Int64(d.count)
                if Date().timeIntervalSince(shown) > 0.5 { shown = Date(); let v = Double(done) / max(0.5, Date().timeIntervalSince(t0)); state = .starting("Copiando o modelo para \(name), só na primeira vez: \(Formatters.gb(done)) de \(Formatters.gb(total))" + (Date().timeIntervalSince(t0) > 2 ? ", faltam \(Self.time(Double(total - done) / v))" : "")) }
            }
            try await link.send(json: TaskWire.Reply(text: sha.finalize().hex)) // só agora a assinatura é conhecida
            let a = try await link.receive(TaskWire.Reply.self, timeout: 120); guard a.ok else { throw TaskError(.refused, "\(name): \(a.error ?? "a cópia falhou")") }
        }
    }
    private static func time(_ s: Double) -> String { s < 90 ? "\(Int(max(1, s))) s" : "\(Int((s / 60).rounded(.up))) min" }

    private func launch(_ m: AIModel, _ rpc: [String], _ d: AIDraft?, _ me: UUID) async throws {
        AIFiles.make(AIFiles.folder)
        if key.isEmpty { key = (0..<32).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined() }
        let keyFile = FileManager.default.temporaryDirectory.appendingPathComponent("macclusteria-\(me.uuidString)"); try key.write(to: keyFile, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keyFile.path); defer { try? FileManager.default.removeItem(at: keyFile) }
        let p = AIFiles.isOpen(18765) ? AIFiles.freePort() : 18765
        var args = ["-m", m.file.path, "--host", "127.0.0.1", "--port", "\(p)", "--api-key-file", keyFile.path, "--cors-origins", "localhost", "--no-ui", "--offline", "-a", m.name, "-c", "\(context)", "-np", "2", "--kv-unified", "-ngl", "all", "--jinja", "-lv", "4"] // 4: o registro diz a memória usada em cada Mac
        let guess = bare.contains(m.id) ? [] : Self.guess(m, d, split: !rpc.isEmpty), here = TaskQueue.localID; args += guess; guessing = !guess.isEmpty
        if !rpc.isEmpty { args += ["--rpc", rpc.joined(separator: ","), "-ts", (parts.dropFirst() + parts.prefix(1)).map { "\(max(1, ($0.bytes - Self.margin - ($0.id == here ? d?.need ?? 0 : 0)) / 1_000_000))" }.joined(separator: ",")] } // na ordem do motor: os outros Macs e depois este
        // Conversas já lidas: o motor guardaria até 8 GB na memória. Fica o bastante para uma conversa cheia, e o resto vai para o disco, de onde volta mesmo depois de desligar (medido no Qwen4 em dois Macs: 0,8 s em vez de 6,5 s).
        let told = apiFile == AIFiles.api ? AIFiles.told : apiFile.deletingLastPathComponent().appendingPathComponent("lidas", isDirectory: true); AIFiles.make(told); try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: told.path)
        let free = (try? told.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? 0, disk = AIFiles.toldRoom(free: free)
        args += ["--cache-ram", "\(min(4096, max(2048, m.talk.bytes(context) / 900_000)))"] + (disk > 0 ? ["--cache-disk", told.path, "--cache-disk-max-size", "\(disk)"] : [])
        if m.arch.hasPrefix("qwen4") { args += ["--load-mode", "mmap", "--lazy-mode", "on", "-ot", "per_layer_token_embd=CPU"] } else if !rpc.isEmpty { args += ["--load-mode", "dio"] } // a tabela grande fica no disco e é lida aos poucos. Nos outros, ler direto do disco enche melhor o Thunderbolt (medido: 14 em vez de 8,7 Gb/s)
        let e = EngineProcess(); server = e
        e.onExit = { [weak self] asked, why in Task { @MainActor in if !asked, self?.run == me { self?.crashed(m, why) } } }
        try e.start("llama-server", args, read: [m.file.deletingLastPathComponent()] + (d.map { [$0.file.deletingLastPathComponent()] } ?? []), write: disk > 0 ? [told] : [])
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
        let real = Self.loads(e.log, doors: doors, here: here); if real.count == parts.count { loads = real }
        publish(m, p)
    }

    /// Abre o oMLX, que já fica no ar sem modelo, e pede para ele carregar o escolhido.
    private func launch(mlx m: AIModel, _ me: UUID) async throws {
        guard OMLX.installed else { throw TaskError(.worker, "Falta instalar o motor oMLX, que abre modelos MLX. O botão fica em IA Config, em Motores.") }
        if key.isEmpty { key = (0..<32).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined() }
        let p = AIFiles.isOpen(18765) ? AIFiles.freePort() : 18765, s = try OMLX.setup(m, context: context, most: most(TaskQueue.localID) ?? 0, port: p, key: key), e = EngineProcess(), t0 = Date(); server = e; state = .starting("Abrindo o oMLX")
        e.onExit = { [weak self] asked, why in Task { @MainActor in if !asked, self?.run == me { self?.crashed(m, why) } } }
        try e.start("Python/cpython-3.11/bin/python3", s.args, read: s.read, write: [OMLX.desk], env: s.env, engine: OMLX.engine)
        func call(_ path: String, _ method: String, _ wait: Double) async throws -> (Data, Int) {
            var r = URLRequest(url: URL(string: "http://127.0.0.1:\(p)\(path)")!, timeoutInterval: wait); r.httpMethod = method; r.cachePolicy = .reloadIgnoringLocalCacheData; r.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
            let (d, res) = try await URLSession.shared.data(for: r); return (d, (res as? HTTPURLResponse)?.statusCode ?? 0)
        }
        while run == me { if let r = try? await call("/health", "GET", 3), r.1 == 200 { break }; if Date().timeIntervalSince(t0) > 120 { throw TaskError(.lost, "O oMLX demorou demais para abrir") }; try await Task.sleep(for: .milliseconds(300)) }
        guard run == me else { return }; state = .starting("Abrindo o modelo no oMLX. A primeira vez demora mais")
        let (d, code) = try await call("/v1/models/" + (m.name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? m.name) + "/load", "POST", 600)
        guard run == me else { return }
        guard code == 200 else { let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]; throw TaskError(.worker, Self.explain((o?["error"] as? [String: Any])?["message"] as? String ?? o?["detail"] as? String ?? "O oMLX respondeu \(code)")) }
        if e.memory > m.bytes / 2 { loads = [TaskQueue.localID: max(e.memory, Self.need(m, context: 0))] }
        publish(m, p)
    }

    /// Abre o motor da Meta já com o modelo. Ele só responde depois de carregar tudo.
    private func launch(meta m: AIModel, _ me: UUID) async throws {
        guard MetaMotor.installed else { throw TaskError(.worker, "Falta instalar o motor da Meta, que abre o Muse no formato .pte. O botão fica em IA Config, em Motores.") }
        if key.isEmpty { key = (0..<32).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined() }
        let p = AIFiles.isOpen(18765) ? AIFiles.freePort() : 18765, talks = Self.need(m, context: context * 2) + 400_000_000 <= (most(TaskQueue.localID) ?? 0) - Self.margin ? 2 : 1 // com memória sobrando, a do app e a do editor ficam prontas ao mesmo tempo
        let s = MetaMotor.setup(m, context: context, talks: talks, port: p, key: key), e = EngineProcess(), t0 = Date(); server = e; state = .starting("Abrindo o modelo no motor da Meta")
        e.onExit = { [weak self] asked, why in Task { @MainActor in if !asked, self?.run == me { self?.crashed(m, why) } } }
        try e.start(MetaMotor.python, s.args, read: s.read, write: [MetaMotor.desk], env: s.env, engine: MetaMotor.engine)
        while run == me {
            var r = URLRequest(url: URL(string: "http://127.0.0.1:\(p)/health")!, timeoutInterval: 3); r.cachePolicy = .reloadIgnoringLocalCacheData
            if let (_, res) = try? await URLSession.shared.data(for: r), (res as? HTTPURLResponse)?.statusCode == 200 { break }
            if Date().timeIntervalSince(t0) > 300 { throw TaskError(.lost, "O modelo demorou demais para abrir") }; try await Task.sleep(for: .milliseconds(300))
        }
        guard run == me else { return }; publish(m, p)
    }

    /// No ar: guarda o endereço e a chave para a extensão do editor.
    private func publish(_ m: AIModel, _ p: UInt16) {
        port = p; state = .on; lately = false; idler = Task { await self.idle(run) }
        var info: [String: Any] = ["url": "http://127.0.0.1:\(p)/v1", "key": key, "model": m.name, "context": context, "macs": parts.map(\.name), "quick": Self.quick(m.arch)]
        switch m.motor { case .mlx: info["motor"] = "omlx"; info["formato"] = OMLX.format(m); case .meta: info["motor"] = "meta"; info["formato"] = MetaMotor.format; case .llama: break }
        if let d = try? JSONSerialization.data(withJSONObject: info) { FileManager.default.createFile(atPath: apiFile.path, contents: d, attributes: [.posixPermissions: 0o600]) }
    }

    /// Como pedir resposta direta, sem pensar antes. O gpt-oss e o Muse não têm essa opção: pensam o mínimo (sem pedir nada, o Muse pensa o máximo).
    static func quick(_ arch: String) -> [String: Any] { arch.hasPrefix("qwen4") ? ["enable_thinking": false, "reasoning_effort": "off"] : arch.hasPrefix("gpt-oss") || arch.hasPrefix("muse") ? ["reasoning_effort": "low"] : ["enable_thinking": false] }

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
    func close() { engine?.stop(now: ring != nil); engine = nil; port = 0; ring?.close(); ring = nil; talk?.close(); talk = nil; owner = nil }

    // MARK: Modelo MLX dividido

    private var ring: BackDoor?, talk: BackDoor?

    func open(for peer: String, mlx q: MLXJoin) async throws -> EngineProcess {
        guard owner == nil else { throw TaskError(.refused, "já está em outro cluster de IA") }
        guard q.isSafe, !q.plan.isEmpty, !q.mark.isEmpty, !q.token.isEmpty else { throw TaskError(.refused, "Pedido inválido") }
        owner = peer
        do {
            guard MLXPart.installed else { throw TaskError(.worker, "Falta instalar o motor oMLX") }
            guard let dir = await Self.model(q) else { throw TaskError(.worker, "O modelo não está neste Mac") }
            let a = BackDoor(), b = BackDoor(), e = EngineProcess(), p = AIFiles.freePort(); ring = a; talk = b; engine = e; port = p; try await a.open(); try await b.open()
            try MLXPart.start(e, q, dir: dir, rank: 1, ring: p, next: a.port, talk: b.port, most: min(AIFiles.gpuBytes, q.most))
            Task { for _ in 0..<1500 where engine === e && e.running { if MLXPart.isLoaded(e) { try? MLXPart.release(q); return }; try? await Task.sleep(for: .milliseconds(200)) } }
            return e
        } catch { close(); throw error }
    }

    private static func model(_ q: MLXJoin) async -> URL? { let places = AIModels.shared.places; return await Task.detached { MLXPart.find(q, AIModels.look(places)) }.value }

    /// Recebe do outro Mac os arquivos do modelo que faltam aqui.
    func take(_ q: MLXJoin, _ link: TaskLink) async throws {
        if await Self.model(q) != nil { try await link.send(json: TaskWire.Reply(have: true)); return }
        let dir = MLXPart.inbox(q.model), missing = q.files.filter { !MLXPart.matches(dir, $0) }, size = missing.reduce(Int64(0)) { $0 + $1.size }; AIFiles.make(AIFiles.models); AIFiles.make(dir)
        let free = (try? dir.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? 0
        guard free > size + 15_000_000_000 else { throw TaskError(.worker, "Falta espaço em disco: precisa de \(Formatters.gb(size + 15_000_000_000)) livres") }
        try await link.send(json: TaskWire.Reply(have: false, text: missing.map(\.name).joined(separator: "\n")))
        for f in missing {
            let end = dir.appendingPathComponent(f.name), part = end.appendingPathExtension("parte"); defer { try? FileManager.default.removeItem(at: part) }
            let sha = try await link.receiveFile(to: part, size: f.size), said = try await link.receive(TaskWire.Reply.self).text
            guard sha == said, f.sha == nil || f.sha == sha else { throw TaskError(.refused, "O modelo chegou com erro") }
            try? FileManager.default.removeItem(at: end); try FileManager.default.moveItem(at: part, to: end); try await link.send(json: TaskWire.Reply())
        }
        AIModels.shared.scan()
    }

    func pipe(_ link: TaskLink, from peer: String, _ job: String?) async throws {
        if let back = job == "volta-anel" ? ring : job == "volta-fala" ? talk : nil, owner == peer {
            try await link.send(json: TaskWire.Reply()); let id = UUID(); link.conn.stateUpdateHandler = { s in switch s { case .cancelled, .failed: Task { @MainActor in back.leave(id) }; default: break } }
            guard let c = await back.next(id) else { return }; try await link.send(Data([1])); await TaskPipe.join(link.conn, c); return
        }
        guard owner == peer, port > 0 else { throw TaskError(.refused, "O cluster de IA não está ligado aqui") }
        let c = try await TaskPipe.reach(port, seconds: job == "anel" ? 60 : 0)
        try await link.send(json: TaskWire.Reply()); await TaskPipe.join(link.conn, c)
    }
}
