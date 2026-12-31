import Foundation
import Network

struct TaskItem: Codable, Identifiable, Equatable {
    enum State: String, Codable { case waiting, running, done, failed }
    let id: Int
    let title: String
    var camera: String?
    var frame: Int?
    /// Arquivo de entrada, nas tarefas de arquivos
    var input: String?
    /// Nome de saída sem extensão
    let stem: String
    /// Tamanho relativo do trabalho
    var weight = 1.0
    var state = State.waiting
    var worker: String?
    var seconds: Double?
    var attempts = 0
    var failedOn: [String] = []
    var error: String?
}

struct TaskJob: Codable, Equatable {
    var id = UUID().uuidString
    var name: String
    var spec: TaskSpec
    var scene: String? // original do Blender
    var packed: String?
    var hash: String?
    var output: String // onde criar a pasta
    var result: String? // a pasta criada
    var blender: String?
    var workers: [String]
    var items: [TaskItem]
    var warnings: [String] = []
}

struct WorkerCard: Identifiable, Equatable {
    let id: String
    var name: String
    var status: String
    var running: [Int: Double] = [:]
    var temp: Double?
    var route: TaskRoute.Kind?
    var slots = 1
    var done = 0
    var seconds = 0.0
    var weight = 0.0
    var started: [Int: Date] = [:]
    var out = false
    var away = false // sem resposta agora
    var blocked = false // não aceita agora: ocupado, esfriando ou reservado
    var failures = 0
    var progress: Double { running.isEmpty ? 0 : running.values.reduce(0, +) / Double(running.count) }
    /// Segundos por unidade de peso, contando as que faz ao mesmo tempo
    var rate: Double? { weight > 0 ? seconds / weight / Double(slots) : nil }
}

/// Conta de quem pega a próxima e de quanto falta.
enum TaskPlan {
    /// Simula: cada Mac livre pega a próxima. `ready` = segundos até ficar livre. Devolve o fim de tudo.
    static func finish(pending: Int, macs: [(pace: Double, ready: Double)]) -> Double? {
        guard !macs.isEmpty else { return nil }
        var free = macs.map(\.ready), end = macs.map(\.ready).max() ?? 0
        for _ in 0..<pending {
            let i = free.indices.min { free[$0] + macs[$0].pace < free[$1] + macs[$1].pace }!
            free[i] += macs[i].pace; end = max(end, free[i])
        }
        return end
    }

    static func hands(pace: Double, slots: Int, busy: [Double]) -> [(pace: Double, ready: Double)] {
        busy.map { (pace, $0) } + Array(repeating: (pace, 0), count: max(0, slots - busy.count))
    }

    /// Um Mac lento não pega as últimas se os outros terminariam tudo antes dele.
    static func worthTaking(pace: Double?, pending: Int, others: [(pace: Double, ready: Double)]) -> Bool {
        guard let pace, let end = finish(pending: pending, macs: others) else { return true }
        return pace <= end
    }
}

/// Um trabalho dividido entre os Macs.
@MainActor
final class TaskQueue: ObservableObject, Identifiable {
    enum Phase: Equatable { case waiting, preparing(String), running, paused, finished, stopped(String) }
    static let localID = "este-mac"

    let peers: TaskPeers
    let gate: LaneGate
    let folder: URL
    nonisolated let id: String
    @Published private(set) var job: TaskJob
    @Published private(set) var phase = Phase.waiting
    @Published private(set) var cards: [WorkerCard] = []
    /// Caminhos até um Mac autorizado; o teste troca por endereços diretos.
    var routes: (String) -> [TaskRoute] = { TaskBrowser.shared.routes($0) }
    var ended: () -> Void = {}

    private var main: Task<Void, Never>?
    private var runners: [Int: TaskRunner] = [:]
    private var preparing: BlenderRunner?
    private var badRoutes: [String: Date] = [:]
    private var lastWake: [String: Date] = [:]
    private(set) var via: [String: TaskRoute.Kind] = [:]
    private var saved: URL { folder.appendingPathComponent("fila.json") }

    init(job: TaskJob, peers: TaskPeers, gate: LaneGate, base: URL) {
        self.job = job; self.peers = peers; self.gate = gate; id = job.id; folder = base.appendingPathComponent(job.id, isDirectory: true)
    }

    convenience init?(saved folder: URL, peers: TaskPeers, gate: LaneGate) {
        guard let d = try? Data(contentsOf: folder.appendingPathComponent("fila.json")), var j = try? JSONDecoder().decode(TaskJob.self, from: d), j.id == folder.lastPathComponent, UUID(uuidString: j.id) != nil else { return nil }
        for i in j.items.indices where j.items[i].state == .running { j.items[i].state = .waiting }
        guard j.items.contains(where: { $0.state == .waiting }) else { return nil }
        self.init(job: j, peers: peers, gate: gate, base: folder.deletingLastPathComponent()); phase = .stopped("O app foi fechado no meio desta tarefa.")
    }

    var isActive: Bool { switch phase { case .preparing, .running, .paused: return true; default: return false } }
    var isOver: Bool { switch phase { case .finished, .stopped: return true; default: return false } }
    func count(_ s: TaskItem.State) -> Int { job.items.filter { $0.state == s }.count }

    /// Segundos até o fim, só depois que algum Mac terminou um pedaço.
    var remaining: Double? {
        guard phase == .running else { return nil }
        let waiting = job.items.filter { $0.state == .waiting }, mean = waiting.isEmpty ? 1 : waiting.map(\.weight).reduce(0, +) / Double(waiting.count)
        return TaskPlan.finish(pending: waiting.count, macs: cards.filter { !$0.out && !$0.away }.flatMap { hands($0, mean) })
    }

    /// Cada "mão" de um Mac: quanto leva em um item de peso médio e quando fica livre. Sem medida ainda, nada.
    private func hands(_ c: WorkerCard, _ mean: Double) -> [(pace: Double, ready: Double)] {
        guard let r = c.rate else { return [] }
        let each = r * Double(c.slots), busy = c.started.map { i, s in max(each * job.items[i].weight * 0.03, each * job.items[i].weight - Date().timeIntervalSince(s)) }
        return TaskPlan.hands(pace: each * mean, slots: c.slots, busy: busy)
    }

    // MARK: - Comandos

    func start() {
        guard !isActive else { return }
        phase = .preparing("Começando")
        main = Task {
            do { try await prepare(); await work() } catch {
                preparing = nil
                phase = .stopped((error as? TaskError)?.kind == .cancelled || Task.isCancelled ? "Você cancelou." : error.localizedDescription); save()
            }
            ended()
        }
    }

    func resume() {
        guard isOver else { return }
        for i in job.items.indices where job.items[i].state != .done { job.items[i].state = .waiting; job.items[i].attempts = 0; job.items[i].failedOn = []; job.items[i].error = nil }
        phase = .waiting
    }

    func setPaused(_ p: Bool) { if phase == .running && p { phase = .paused } else if phase == .paused && !p { phase = .running } }
    func cancel() { preparing?.stop(); runners.values.forEach { $0.stop() }; main?.cancel(); if phase == .waiting { phase = .stopped("Você cancelou.") } }
    func clearFiles() { try? FileManager.default.removeItem(at: folder) }

    private func save() { if let d = try? JSONEncoder().encode(job) { try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]); try? d.write(to: saved, options: .atomic) } }

    /// Sempre uma pasta nova: nunca grava por cima de arquivo pronto.
    static func newFolder(in base: URL, name: String) throws -> URL {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH.mm"
        let stem = "\(name) \(f.string(from: Date()))"
        for n in 1...99 {
            let u = base.appendingPathComponent(n == 1 ? stem : "\(stem) (\(n))", isDirectory: true)
            if !FileManager.default.fileExists(atPath: u.path) { try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true); return u }
        }
        throw TaskError(.render, "Não consegui criar a pasta de saída")
    }

    private static func unique(_ names: [String]) -> [String] {
        var used = Set<String>()
        return names.map { c in
            let safe = String(c.map { "/:\\".contains($0) || $0.isNewline ? "_" : $0 }).trimmingCharacters(in: CharacterSet(charactersIn: ". "))
            let base = safe.isEmpty ? "item" : String(safe.prefix(150)); var n = base, k = 2
            while !used.insert(n.lowercased()).inserted { n = "\(base)_\(k)"; k += 1 }
            return n
        }
    }
    static func items(cameras: [String]) -> [TaskItem] { zip(cameras, unique(cameras)).enumerated().map { TaskItem(id: $0, title: $1.0, camera: $1.0, stem: $1.1) } }
    static func items(frames: ClosedRange<Int>) -> [TaskItem] { frames.enumerated().map { TaskItem(id: $0, title: "Quadro \($1)", frame: $1, stem: String(format: "quadro_%05d", $1)) } }
    static func items(files: [URL]) -> [TaskItem] {
        zip(files, unique(files.map { $0.deletingPathExtension().lastPathComponent })).enumerated().map { i, f in
            TaskItem(id: i, title: f.0.lastPathComponent, input: f.0.path, stem: f.1, weight: max(1, Double((try? TaskLink.size(of: f.0)) ?? 1) / 1_000_000))
        }
    }

    // MARK: - Trabalho

    private func prepare() async throws {
        if job.spec.kind == .blender {
            guard let blender = BlenderRunner.locate(), let version = await Task.detached(operation: { BlenderRunner.version(blender) }).value else { throw TaskError(.render, "O Blender não está instalado neste Mac") }
            job.blender = version
            if job.packed.map({ FileManager.default.fileExists(atPath: $0) }) != true {
                phase = .preparing("Juntando a cena e as texturas em uma cópia"); save()
                let packed = folder.appendingPathComponent("cena.blend"), r = BlenderRunner(); preparing = r
                job.warnings = try await r.pack(URL(fileURLWithPath: job.scene ?? ""), to: packed); preparing = nil
                job.packed = packed.path; job.hash = try await Task.detached { try TaskLink.sha256(of: packed) }.value
            }
        }
        if job.result.map({ FileManager.default.fileExists(atPath: $0) }) != true { job.result = try Self.newFolder(in: URL(fileURLWithPath: job.output), name: job.name).path }
        try Task.checkCancellation()
    }

    var outputFolder: URL? { job.result.map { URL(fileURLWithPath: $0) } }

    private func work() async {
        phase = .running; save()
        let awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Tarefas em vários Macs")
        cards = job.workers.map { id in WorkerCard(id: id, name: id == Self.localID ? "\(peers.myName) (este)" : peers.list.first { $0.id == id }?.name ?? "Mac", status: "Começando") }
        await withTaskGroup(of: Void.self) { g in for id in job.workers { g.addTask { await self.run(id) } } }
        ProcessInfo.processInfo.endActivity(awake)
        for i in job.items.indices where job.items[i].state == .running { job.items[i].state = .waiting }
        save()
        if Task.isCancelled { phase = .stopped("Você cancelou. O que ficou pronto foi mantido.") }
        else if job.items.allSatisfy({ $0.state == .done }) { await tidy(); clearFiles(); phase = .finished }
        else { phase = .stopped("Uma parte não saiu.") }
    }

    private func tidy() async {
        guard let hash = job.hash else { return }
        for id in job.workers where id != Self.localID { var q = TaskWire.Request("limpar", from: peers.myID); q.scene = hash; _ = try? await call(id, q) }
    }

    private func edit(_ id: String, _ f: (inout WorkerCard) -> Void) { if let i = cards.firstIndex(where: { $0.id == id }) { f(&cards[i]) } }
    private func card(_ id: String) -> WorkerCard? { cards.first { $0.id == id } }
    private var unfinished: Bool { job.items.contains { $0.state == .waiting || $0.state == .running } }

    private func next(for id: String) -> Int? {
        guard let me = card(id) else { return nil }
        let waiting = job.items.indices.filter { job.items[$0].state == .waiting }, active = cards.filter { !$0.out }
        // Primeiro as que ninguém tentou, das maiores para as menores. O que falhou aqui vai para outro Mac, se houver.
        let order = waiting.sorted { (job.items[$0].attempts, -job.items[$0].weight, $0) < (job.items[$1].attempts, -job.items[$1].weight, $1) }
        guard let pick = order.first(where: { i in !job.items[i].failedOn.contains(id) || active.allSatisfy { job.items[i].failedOn.contains($0.id) } }) else { return nil }
        let mean = waiting.map { job.items[$0].weight }.reduce(0, +) / Double(waiting.count)
        let others = active.filter { $0.id != id && !$0.away && !$0.blocked && !job.items[pick].failedOn.contains($0.id) }.flatMap { hands($0, mean) }
        return TaskPlan.worthTaking(pace: me.rate.map { $0 * Double(me.slots) * job.items[pick].weight }, pending: waiting.count, others: others) ? pick : nil
    }

    /// Um Mac: confere, manda a cena uma vez e abre tantas mãos quantas ele aguenta.
    private func run(_ id: String) async {
        var guardLink: TaskLink?
        defer { guardLink?.close() }
        if id == Self.localID { let n = min(gate.capacity(job.spec.kind.lane), job.spec.hands); edit(id) { $0.slots = n } }
        while id != Self.localID, !Task.isCancelled, unfinished { // até o Mac responder
            do {
                let i = try await info(id); peers.remember(id, macs: i.macs)
                let n = i.slots[job.spec.kind.lane.rawValue] ?? 0
                guard n > 0 else { throw TaskError(.worker, "\(job.spec.kind.lane.name) reservada para o dono") }
                if job.spec.kind == .blender, !BlenderRunner.sameSeries(i.blender, job.blender) { throw TaskError(.worker, i.blender.map { "Blender \($0) lá e \(job.blender ?? "?") aqui" } ?? "Sem Blender instalado lá") }
                edit(id) { $0.slots = min(n, job.spec.hands); $0.away = false }
                let l = try await connect(id); var q = TaskWire.Request("vigia", from: peers.myID); sign(&q, id); try await l.send(json: q); _ = try check(try await l.receive(TaskWire.Reply.self)); guardLink = l
                break
            } catch { if fail(id, nil, error) { return }; try? await Task.sleep(for: .seconds(8)) }
        }
        let n = card(id)?.slots ?? 1, scene = SceneOnce()
        await withTaskGroup(of: Void.self) { g in for _ in 0..<n { g.addTask { await self.hand(id, scene) } } }
        edit(id) { if !$0.out { $0.status = Task.isCancelled ? "Parado" : "Terminou" } }
    }

    /// Anota a falha. Devolve true se o Mac saiu desta tarefa.
    private func fail(_ id: String, _ i: Int?, _ error: Error) -> Bool {
        let e = error as? TaskError
        if e?.kind == .worker { edit(id) { $0.out = true; $0.status = "Fora desta tarefa: \(error.localizedDescription)" } }
        else if e?.kind == .refused { edit(id) { $0.blocked = true; $0.status = "Esperando: \(error.localizedDescription)" } }
        else if e?.kind == .lost || i == nil { edit(id) { $0.away = true; $0.status = "Sem resposta: \(error.localizedDescription)" } }
        else {
            if let i { job.items[i].attempts += 1; if !job.items[i].failedOn.contains(id) { job.items[i].failedOn.append(id) }; if job.items[i].attempts >= 2 { job.items[i].state = .failed } }
            edit(id) { $0.failures += 1; $0.status = "Falhou"; if $0.failures >= 3 { $0.out = true; $0.status = "Parou: \(error.localizedDescription)" } }
        }
        return card(id)?.out == true
    }

    private func hand(_ id: String, _ scene: SceneOnce) async {
        while !Task.isCancelled, unfinished, card(id)?.out == false {
            if phase == .paused { edit(id) { if $0.running.isEmpty { $0.status = "Pausado" } }; try? await Task.sleep(for: .milliseconds(400)); continue }
            if id == Self.localID, let why = gate.refusal(job.spec.kind.lane, remote: false) { edit(id) { $0.blocked = true; if $0.running.isEmpty { $0.status = "Esperando: \(why)"; $0.temp = gate.temperature() } }; try? await Task.sleep(for: .seconds(1)); continue }
            if id == Self.localID { edit(id) { $0.blocked = false } }
            guard let i = next(for: id) else { edit(id) { if $0.running.isEmpty { $0.status = "Livre" } }; try? await Task.sleep(for: .milliseconds(400)); continue }
            job.items[i].state = .running; job.items[i].worker = card(id)?.name
            edit(id) { $0.running[i] = 0; $0.status = "Preparando" }
            var pause = 0.0
            do {
                if id != Self.localID, job.spec.kind == .blender { try await scene.once { try await self.deliver(id, i) } }
                let t = Date(); edit(id) { $0.started[i] = t; $0.away = false }
                if id == Self.localID { try await here(i) } else { try await there(id, i) }
                let s = Date().timeIntervalSince(t)
                job.items[i].state = .done; job.items[i].seconds = s; job.items[i].error = nil
                edit(id) { $0.done += 1; $0.seconds += s; $0.weight += job.items[i].weight; $0.failures = 0; $0.blocked = false }
            } catch {
                job.items[i].state = .waiting; job.items[i].worker = nil
                if !Task.isCancelled {
                    job.items[i].error = error.localizedDescription
                    let k = (error as? TaskError)?.kind; if k == .refused || k == .lost { await scene.reset() }
                    _ = fail(id, i, error); pause = k == .refused ? 4 : k == .lost ? 8 : 1
                }
            }
            edit(id) { $0.running[i] = nil; $0.started[i] = nil }
            save()
            if pause > 0 { try? await Task.sleep(for: .seconds(pause)) }
        }
    }

    private func spec(_ i: Int) -> TaskSpec { var s = job.spec; s.camera = job.items[i].camera; s.frame = job.items[i].frame; return s }

    private func place(_ files: [URL], _ i: Int) throws {
        guard let out = outputFolder else { throw TaskError(.render, "Sem pasta de saída") }
        for f in files {
            let to = out.appendingPathComponent("\(job.items[i].stem).\(f.pathExtension)")
            try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: f.path)
            try? FileManager.default.removeItem(at: to) // só pode ser resto de uma tentativa desta mesma tarefa
            try FileManager.default.moveItem(at: f, to: to)
        }
    }

    private func here(_ i: Int) async throws {
        let lane = job.spec.kind.lane, r = TaskRunners.make(job.spec.kind)
        gate.enter(lane, r); runners[i] = r; defer { gate.leave(lane, r); runners[i] = nil }
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("monitormac-tarefa-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: work) }
        let state = StepState()
        let tick = Task { [weak self] in while !Task.isCancelled { if let self { let s = state.value; self.edit(Self.localID) { $0.running[i] = s.0; $0.status = self.gate.hot ? "Esfriando" : s.1; $0.temp = self.gate.temperature() } }; try? await Task.sleep(for: .seconds(1)) } }
        defer { tick.cancel() }
        let input = URL(fileURLWithPath: (job.spec.kind == .blender ? job.packed : job.items[i].input) ?? "")
        guard FileManager.default.fileExists(atPath: input.path) else { throw TaskError(.render, "O arquivo original sumiu") }
        try place(try await r.run(spec(i), input: input, work: work) { state.value = ($0, $1) }, i)
    }

    // MARK: - Rede

    private func sign(_ q: inout TaskWire.Request, _ id: String) { if let s = peers.list.first(where: { $0.id == id })?.outboundSecret { q.sign(s) } }

    /// A rede mudou: volta a tentar todos os caminhos já, sem esperar os 30 s.
    func forgive() { badRoutes = [:] }

    /// Tenta do caminho mais rápido para o mais lento. Se um cair, usa o próximo e volta a tentar o rápido depois de 30 s.
    private func connect(_ id: String) async throws -> TaskLink {
        guard let peer = peers.list.first(where: { $0.id == id }), let secret = peer.outboundSecret else { throw TaskError(.worker, "Este Mac não está mais autorizado") }
        let all = routes(id), now = Date()
        var ways = all.filter { badRoutes["\(id)\($0.endpoint)"].map { now > $0 } ?? true }; if ways.isEmpty { ways = all }
        var last: Error = TaskError(.lost, "fora da rede")
        for w in ways {
            let link = TaskLink(NWConnection(to: w.endpoint, using: TaskLink.secure([(peers.myID, secret)])))
            do { try await link.open(timeout: w == ways.last ? 8 : 2.5); edit(id) { $0.route = w.kind }; via[id] = w.kind; badRoutes["\(id)\(w.endpoint)"] = nil; return link } catch { link.close(); last = error; badRoutes["\(id)\(w.endpoint)"] = now.addingTimeInterval(30) }
            try Task.checkCancellation()
        }
        if let m = peer.macs, now.timeIntervalSince(lastWake[id] ?? .distantPast) > 30 { lastWake[id] = now; LocalNet.wake(m, from: LocalNet.all()); last = TaskError(.lost, "acordando o Mac") }
        throw last
    }

    private func check(_ r: TaskWire.Reply) throws -> TaskWire.Reply {
        if !r.ok { throw TaskError(r.worker == true ? .worker : r.retry == true ? .refused : .render, r.error ?? "Falhou") }; return r
    }

    private func call(_ id: String, _ q: TaskWire.Request) async throws -> TaskWire.Reply {
        var q = q; sign(&q, id)
        let link = try await connect(id); defer { link.close() }
        try await link.send(json: q); return try check(try await link.receive(TaskWire.Reply.self))
    }

    /// Conecta, faz o pedido e devolve a conexão ainda aberta.
    func dial(_ id: String, _ q: TaskWire.Request) async throws -> (TaskLink, TaskWire.Reply) {
        var q = q; sign(&q, id); let link = try await connect(id); if q.op == "ia" { q.near = via[id] == .thunderbolt }
        do { try await link.send(json: q); return (link, try check(try await link.receive(TaskWire.Reply.self, timeout: 40))) } catch { link.close(); throw error }
    }

    func info(_ id: String) async throws -> WorkerInfo {
        guard let i = try await call(id, .init("info", from: peers.myID)).info else { throw TaskError(.lost, "Sem resposta") }; return i
    }

    /// Bits por segundo pelo melhor caminho: uma amostra curta e depois o que couber em uns 2 segundos.
    func speed(_ id: String) async throws -> (Double, TaskRoute.Kind?) {
        let first = try await push(id, 30_000_000)
        return (try await push(id, min(4_000_000_000, max(30_000_000, Int64(first / 8 * 2)))), via[id])
    }

    private func push(_ id: String, _ bytes: Int64) async throws -> Double {
        let link = try await connect(id); defer { link.close() }
        var q = TaskWire.Request("velocidade", from: peers.myID); q.size = bytes; sign(&q, id); try await link.send(json: q)
        let block = Data(count: 1_048_576), t = Date(); var left = bytes
        while left > 0 { let n = min(left, Int64(block.count)); try await link.send(n == block.count ? block : Data(count: Int(n))); left -= n; if Date().timeIntervalSince(t) > 20 { throw TaskError(.lost, "Rede muito lenta") } }
        _ = try check(try await link.receive(TaskWire.Reply.self)); return Double(bytes) * 8 / Date().timeIntervalSince(t)
    }

    private func follow(_ id: String, _ i: Int, _ status: String, _ state: StepState) -> Task<Void, Never> {
        Task { [weak self] in while !Task.isCancelled { self?.edit(id) { $0.running[i] = state.value.0; $0.status = status }; try? await Task.sleep(for: .milliseconds(500)) } }
    }

    private func deliver(_ id: String, _ i: Int) async throws {
        guard let packed = job.packed else { throw TaskError(.render, "Sem cena") }
        let file = URL(fileURLWithPath: packed), link = try await connect(id)
        try await withTaskCancellationHandler {
            defer { link.close() }
            var q = TaskWire.Request("cena", from: peers.myID); q.scene = job.hash; q.size = try TaskLink.size(of: file); sign(&q, id); try await link.send(json: q)
            if try check(try await link.receive(TaskWire.Reply.self)).have == true { return }
            let state = StepState(), tick = follow(id, i, "Recebendo a cena", state); defer { tick.cancel() }
            try await link.sendFile(file) { state.value = ($0, "") }
            _ = try check(try await link.receive(TaskWire.Reply.self, timeout: 120))
        } onCancel: { link.close() }
    }

    private func there(_ id: String, _ i: Int) async throws {
        var q = TaskWire.Request("fazer", from: peers.myID); q.spec = spec(i); q.scene = job.hash
        let input = job.items[i].input.map { URL(fileURLWithPath: $0) }
        if let input {
            guard FileManager.default.fileExists(atPath: input.path) else { throw TaskError(.render, "O arquivo original sumiu") }
            q.size = try TaskLink.size(of: input); q.ext = input.pathExtension
            q.sha = try await Task.detached { try TaskLink.sha256(of: input) }.value
        }
        sign(&q, id)
        let link = try await connect(id), request = q
        try await withTaskCancellationHandler {
            defer { link.close() }
            try await link.send(json: request)
            if let input {
                _ = try check(try await link.receive(TaskWire.Reply.self))
                let state = StepState(), tick = follow(id, i, "Enviando o arquivo", state); defer { tick.cancel() }
                try await link.sendFile(input) { state.value = ($0, "") }
            }
            while true {
                let r = try check(try await link.receive(TaskWire.Reply.self, timeout: 90))
                if let outs = r.outputs {
                    guard (1...4).contains(outs.count) else { throw TaskError(.refused, "Resposta inválida") }
                    let tmp = folder.appendingPathComponent("chegando-\(i)", isDirectory: true); try? FileManager.default.removeItem(at: tmp); try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: tmp) }
                    var files: [URL] = []
                    for (n, o) in outs.enumerated() {
                        guard o.size >= 0, o.size < 400_000_000_000, let ext = TaskWire.safeExt(o.ext) else { throw TaskError(.refused, "Resposta inválida") }
                        let f = tmp.appendingPathComponent("\(n).\(ext)")
                        guard try await link.receiveFile(to: f, size: o.size) == o.sha else { throw TaskError(.lost, "O resultado chegou com erro") }
                        files.append(f)
                    }
                    try place(files, i); return
                }
                edit(id) { $0.running[i] = r.progress ?? 0; $0.status = r.stage ?? "Trabalhando"; $0.temp = r.temp }
            }
        } onCancel: { link.close() }
    }
}

/// Garante que a cena vai uma vez só, mesmo com várias mãos.
actor SceneOnce {
    private var task: Task<Void, Error>?
    func once(_ body: @escaping @Sendable () async throws -> Void) async throws {
        if let task { return try await task.value }
        let t = Task { try await body() }; task = t
        do { try await withTaskCancellationHandler { try await t.value } onCancel: { t.cancel() } } catch { task = nil; throw error }
    }
    func reset() { task = nil }
}
