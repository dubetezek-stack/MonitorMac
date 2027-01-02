import Foundation
import Combine

struct ChatMessage: Codable, Identifiable, Equatable { var id = UUID(); var role: String; var text: String; var thinking: String?; var note: String?; var file: String?; var attached: String?; var steps: [ToolStep]?
    /// O que o modelo lê: a pergunta e o arquivo anexado
    var sent: String { attached.map { "\(text)\n\nArquivo \(file ?? "")\n```\n\($0)\n```" } ?? text }
}
struct Conversation: Codable, Identifiable, Equatable { var id = UUID(); var date = Date(); var messages: [ChatMessage] = []
    /// Aparelho onde a conversa mora: é nele que a resposta sai e que os comandos rodam. Os outros veem e mandam mensagens para lá.
    var home: String?, place: String?
    /// Sobe a cada mudança; entre duas cópias vale a maior.
    var rev: Int?
    var changed: Date?
    var last: Date { changed ?? date }
    var title: String { messages.first.map { String($0.text.prefix(48)).replacingOccurrences(of: "\n", with: " ") } ?? "Conversa nova" }
    func isNewer(than o: Conversation) -> Bool { (rev ?? 0, home ?? "") > (o.rev ?? 0, o.home ?? "") }
}
/// O que está acontecendo agora em uma conversa, para quem a vê de outro aparelho.
struct ChatLive: Codable, Equatable { var conv: UUID; var seq: Double; var message: ChatMessage?; var writing = false; var queued = false; var asking: String?; var status: String?; var pace: ChatPace?
    var far = false // aceita que um comando seja autorizado de outro aparelho
}
/// Um pedido para a conversa de outro aparelho.
struct ChatAct: Codable, Equatable { enum Kind: String, Codable { case send, redo, stop, decide }
    var id = UUID(); var conv: UUID; var kind: Kind; var text: String?; var file: String?; var attached: String?; var think: Bool?; var web: Bool?; var ok: Bool?; var step: String?; var voice: Bool?; var hop = 0
}

/// Velocidade medida pelo motor, só da escrita (sem contar a leitura da pergunta).
struct ChatPace: Codable, Equatable {
    var perSecond: Double, tokens: Int
    private static func n(_ v: Double) -> String { String(format: "%.1f", locale: Locale(identifier: "pt_BR"), v) }
    var short: String { "\(Self.n(perSecond)) tokens/s" }
    var full: String { "\(short), \(tokens) tokens em \(Self.n(Double(tokens) / max(perSecond, 0.01))) s" }
}

/// Conversas com o modelo do cluster, deste aparelho e dos outros. Várias podem responder ao mesmo tempo.
@MainActor
final class ChatStore: ObservableObject {
    #if os(macOS)
    static let shared = ChatStore(cluster: .shared, file: AIFiles.folder.appendingPathComponent("conversas.json"))
    private var watch: AnyCancellable?
    let cluster: AICluster
    private static var testing: Bool { ClusterPicks.testing }
    #else
    static let shared = ChatStore(file: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("MonitorMac/conversas.json"))
    private static let testing = false
    #endif
    let remote: RemoteAI
    /// Trabalho em andamento neste aparelho, por conversa.
    private struct Run { var writing = false, queued = false, think = false, web = false, voice = false, far = false; var asking: String?; var decision: CheckedContinuation<Bool, Never>?; var job: Task<Void, Never>?; var pace: ChatPace?
        #if os(macOS)
        var shell: ShellRun?
        #endif
    }
    @Published private var runs: [UUID: Run] = [:]
    /// O que os outros aparelhos contam das conversas deles
    @Published private(set) var live: [UUID: ChatLive] = [:]
    @Published private(set) var all: [Conversation]
    @Published var current: UUID?
    @Published var think = false
    @Published var useMac: Bool { didSet { if !Self.testing { UserDefaults.standard.set(useMac, forKey: "MonitorMac.AIUseMac") } } }
    /// Modo Full: os comandos da IA rodam neste Mac sem perguntar.
    @Published var full = UserDefaults.standard.bool(forKey: "MonitorMac.AIFull") && !testing { didSet {
        if !Self.testing { UserDefaults.standard.set(full, forKey: "MonitorMac.AIFull") }
        if full { for (c, r) in runs { if let s = r.asking, let x = all.first(where: { $0.id == c })?.messages.last?.steps?.first(where: { $0.id == s }), free(x.command, c) { settle(c, true) } } } // o pedido que já estava na tela
    } }
    /// Pode rodar sem perguntar? O que apaga tudo sempre pergunta; pedido de outro aparelho só com a autorização de longe ligada.
    private func free(_ command: String, _ c: UUID) -> Bool { full && !MacTools.wipes(command) && (runs[c]?.far != true || farShell()) }
    @Published var useWeb: Bool { didSet { if !Self.testing { UserDefaults.standard.set(useWeb, forKey: "MonitorMac.AIUseWeb") } } }
    /// Aviso de um pedido que não chegou ao outro aparelho, e o texto para tentar de novo
    @Published var notice: String?
    @Published var bounced: String?
    private(set) var gone: [String: Date] = [:]
    private let file: URL
    private var goneFile: URL { file.deletingPathExtension().appendingPathExtension("apagadas.json") }
    private var telling: Set<UUID> = []

    var me: String { remote.peers.myID }
    var writing: Bool { current.map { runs[$0]?.writing ?? live[$0]?.writing ?? false } ?? false }
    var queued: Bool { current.map { runs[$0]?.queued ?? live[$0]?.queued ?? false } ?? false }
    /// Comando esperando a pessoa decidir
    var asking: String? { current.flatMap { runs[$0]?.asking ?? live[$0]?.asking } }
    /// O que o outro aparelho está fazendo para responder
    var farStatus: String? { current.flatMap { runs[$0] == nil ? live[$0]?.status : nil } }
    /// O comando que está na tela pode ser autorizado daqui?
    var mayAllow: Bool { conversation.map { isMine($0) || live[$0.id]?.far == true } ?? true }
    /// Nome do outro aparelho, se a conversa aberta mora em um.
    var farPlace: String? { conversation.flatMap { isMine($0) ? nil : $0.place ?? "outro aparelho" } }
    var pace: ChatPace? { current.flatMap { runs[$0]?.pace ?? live[$0]?.pace } }
    /// Alguma conversa deste aparelho está sendo respondida
    var working: Bool { runs.values.contains { $0.writing || $0.queued } }
    func isWriting(_ c: UUID) -> Bool { runs[c]?.writing ?? live[c]?.writing ?? false }
    func isQueued(_ c: UUID) -> Bool { runs[c]?.queued ?? live[c]?.queued ?? false }
    func isAsking(_ c: UUID) -> Bool { (runs[c]?.asking ?? live[c]?.asking) != nil }
    func isMine(_ c: Conversation) -> Bool { c.home == nil || c.home == me }
    /// Fala com os outros aparelhos. `nil`: só este.
    weak var sync: ChatSync?
    /// Autorizar comandos deste Mac de outro aparelho
    var farShell: () -> Bool = { UserDefaults.standard.bool(forKey: "MonitorMac.AIRemoteShell") }
    /// Liga o modelo quando chega mensagem de outro aparelho e nada está ligado.
    var wake: @MainActor () -> Void = {}
    #if os(macOS)
    /// O modelo daqui está em descanso: volta sozinho com a próxima mensagem.
    private var rests: Bool { cluster.resting != nil }
    #else
    private var rests: Bool { false }
    #endif

    #if os(macOS)
    init(cluster: AICluster, file: URL, remote: RemoteAI = .shared) {
        self.cluster = cluster; self.file = file; self.remote = remote; useMac = UserDefaults.standard.object(forKey: "MonitorMac.AIUseMac") as? Bool ?? true; useWeb = UserDefaults.standard.object(forKey: "MonitorMac.AIUseWeb") as? Bool ?? true; all = Self.load(file); adopt()
        watch = cluster.$state.receive(on: DispatchQueue.main).sink { [weak self] s in guard let self else { return }; if s == .on { self.resume() } else { self.runs.filter(\.value.queued).keys.forEach(self.tell) } }
    }
    /// O modelo deste Mac; se estiver desligado, o que outro Mac do cluster já ligou.
    #if DEBUG
    var fake: ChatBrain? // modelo de mentira, para testar sem ocupar memória
    var brain: ChatBrain? { fake ?? (cluster.isOn ? cluster : cluster.isBusy || cluster.resting != nil ? nil : remote.brain()) }
    #else
    var brain: ChatBrain? { cluster.isOn ? cluster : cluster.isBusy || cluster.resting != nil ? nil : remote.brain() }
    #endif
    #else
    init(file: URL, remote: RemoteAI = .shared) { self.file = file; self.remote = remote; useMac = UserDefaults.standard.object(forKey: "MonitorMac.AIUseMac") as? Bool ?? true; useWeb = UserDefaults.standard.object(forKey: "MonitorMac.AIUseWeb") as? Bool ?? true; all = Self.load(file); adopt() }
    var brain: ChatBrain? { remote.brain() }
    #endif
    private static func load(_ f: URL) -> [Conversation] { (try? Data(contentsOf: f)).flatMap { try? JSONDecoder().decode([Conversation].self, from: $0) } ?? [] }
    /// "Qwen4-35B-A3B-UD-Q4_K_M" → "Qwen4 35B A3B"
    static func short(_ n: String) -> String { n.replacingOccurrences(of: #"[-_.](UD|Q\d|IQ\d|BF16|F16|it|Instruct).*$"#, with: "", options: [.regularExpression, .caseInsensitive]).replacingOccurrences(of: "-", with: " ") }
    var conversation: Conversation? { all.first { $0.id == current } }

    /// Conversas de antes desta versão são deste aparelho.
    private func adopt() {
        gone = (try? Data(contentsOf: goneFile)).flatMap { try? JSONDecoder().decode([String: Date].self, from: $0) } ?? [:]
        for i in all.indices where all[i].home == nil { all[i].home = me; all[i].place = remote.peers.myName; all[i].rev = 1 }
    }
    func new() { current = nil }
    /// Apaga em todos os aparelhos.
    func remove(_ id: UUID) { forget([id.uuidString: Date()]); sync?.tellGone() }
    @discardableResult func forget(_ ids: [String: Date]) -> Bool {
        let fresh = ids.filter { gone[$0.key] == nil }; guard !fresh.isEmpty else { return false }; gone.merge(fresh) { a, _ in a }; let old = Date().addingTimeInterval(-90 * 86400); gone = gone.filter { $0.value > old }
        for k in fresh.keys { guard let id = UUID(uuidString: k) else { continue }; halt(id); live[id] = nil; if current == id { current = nil }; all.removeAll { $0.id == id } }
        if let d = try? JSONEncoder().encode(gone) { write(d, goneFile) }; store(); return true
    }
    /// Para a resposta da conversa aberta, more ela aqui ou em outro aparelho.
    func stop() { if let c = conversation { if isMine(c) { halt(c.id) } else if isWriting(c.id) || queued { ask(.init(conv: c.id, kind: .stop)) } } }
    private func halt(_ c: UUID) {
        guard var r = runs[c] else { return }; r.job?.cancel(); r.decision?.resume(returning: false)
        #if os(macOS)
        r.shell?.stop(); r.shell = nil
        #endif
        r.writing = false; r.queued = false; r.asking = nil; r.decision = nil; r.job = nil; runs[c] = r; tell(c)
    }
    private func write(_ d: Data, _ f: URL) { try? FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]); try? d.write(to: f, options: .atomic); try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: f.path) }
    private func store() { if let d = try? JSONEncoder().encode(Array(all.prefix(600))) { write(d, file) } }
    /// Guarda uma mudança feita aqui e conta aos outros.
    private func save(_ c: UUID) {
        guard let i = all.firstIndex(where: { $0.id == c }) else { return }; all[i].rev = (all[i].rev ?? 0) + 1; all[i].changed = Date(); all[i].home = me; all[i].place = remote.peers.myName
        let x = all[i]; order(); store(); sync?.tell(x)
    }
    private func order() { all.sort { $0.last > $1.last } }
    private func edit(_ c: UUID, _ m: UUID, _ f: (inout ChatMessage) -> Void) { if let i = all.firstIndex(where: { $0.id == c }), let j = all[i].messages.firstIndex(where: { $0.id == m }) { f(&all[i].messages[j]); tell(c) } }

    /// As mensagens mais novas que cabem na memória da conversa.
    static func window(_ m: [ChatMessage], context: Int) -> [ChatMessage] {
        var left = context * 2, out: [ChatMessage] = [] // folga para a resposta
        for x in m.reversed() { left -= x.sent.count + (x.steps ?? []).reduce(0) { $0 + $1.args.count + ($1.output?.count ?? 0) }; if left < 0 && !out.isEmpty { break }; out.insert(x, at: 0) }
        while out.first?.role == "assistant" { out.removeFirst() }
        return out
    }

    // MARK: - Outros aparelhos

    /// Chegou uma cópia. Devolve se ela é mais nova que a daqui.
    func take(_ r: Conversation) -> Bool {
        guard r.home != nil, gone[r.id.uuidString] == nil else { return false }
        if let i = all.firstIndex(where: { $0.id == r.id }) {
            let l = all[i]; guard r.isNewer(than: l) else { return false }
            if isMine(l), r.home != me { // continuou em outro aparelho enquanto este estava fora. O que só existe aqui vira outra conversa.
                halt(l.id); let ids = Set(r.messages.map(\.id))
                if l.messages.contains(where: { !ids.contains($0.id) && !($0.role == "assistant" && $0.text.isEmpty) }) { var f = l; f.id = UUID(); f.rev = 1; all.append(f); sync?.tell(f) }
            }
            if l.home != r.home { live[r.id] = nil }
            if let j = all.firstIndex(where: { $0.id == r.id }) { all[j] = r }
        } else { all.append(r) }
        if r.home != me { runs[r.id] = nil }
        order(); store(); return true
    }
    func take(_ x: ChatLive) -> Bool {
        guard let i = all.firstIndex(where: { $0.id == x.conv }), !isMine(all[i]), x.seq > live[x.conv]?.seq ?? 0 else { return false }
        live[x.conv] = x; if let m = x.message { if let j = all[i].messages.firstIndex(where: { $0.id == m.id }) { if all[i].messages[j] != m { all[i].messages[j] = m } } else if x.writing { all[i].messages.append(m) } }
        return true
    }
    /// O aparelho saiu da rede: o que ele fazia deixa de aparecer como em andamento.
    func lost(_ homes: Set<String>) { for c in all where homes.contains(c.home ?? "") && live[c.id] != nil { live[c.id] = nil } }

    /// Conta aos outros o que mudou, no máximo 4 vezes por segundo.
    private func tell(_ c: UUID) {
        guard sync != nil, telling.insert(c).inserted else { return }
        Task { try? await Task.sleep(for: .milliseconds(250)); telling.remove(c); if let x = now(c) { sync?.tell(x) } }
    }
    func now(_ c: UUID) -> ChatLive? {
        guard let r = runs[c], let x = all.first(where: { $0.id == c }), isMine(x) else { return nil }; var status: String?
        #if os(macOS)
        if r.queued { switch cluster.state { case .starting(let s): status = "Ligando o modelo. \(s)"; case .failed(let s): status = s; default: status = "Esperando um modelo" } }
        #endif
        return ChatLive(conv: c, seq: Date().timeIntervalSince1970, message: x.messages.last { $0.role == "assistant" }, writing: r.writing, queued: r.queued, asking: r.asking, status: status, pace: r.pace, far: farShell())
    }
    var busy: [UUID] { runs.filter { $0.value.writing || $0.value.queued }.map(\.key) }

    /// Pedido de outro aparelho para uma conversa daqui.
    func perform(_ a: ChatAct) throws {
        guard let i = all.firstIndex(where: { $0.id == a.conv }), isMine(all[i]) else { throw TaskError(.refused, "Essa conversa não está mais neste aparelho") }
        switch a.kind {
        case .send:
            let t = (a.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines); guard !t.isEmpty else { return }
            guard !busy.contains(a.conv) else { throw TaskError(.refused, "Espere a resposta terminar") }
            #if os(iOS)
            guard brain != nil else { throw TaskError(.refused, "Nenhum Mac está com modelo ligado") } // o iPhone não liga modelo
            #endif
            push(t, a.file, a.attached, to: a.conv, think: a.think ?? false, web: a.web ?? false, voice: a.voice ?? false, far: true)
            if runs[a.conv]?.queued == true { wake() }
        case .redo: guard all[i].messages.last?.role == "assistant", !busy.contains(a.conv), brain != nil || rests else { throw TaskError(.refused, "Não dá para refazer agora") }; again(a.conv, think: a.think ?? false, web: a.web ?? false, far: true)
        case .stop: halt(a.conv)
        case .decide:
            guard let r = runs[a.conv], let s = r.asking, s == a.step else { throw TaskError(.refused, "Esse comando não está mais esperando") }
            if a.ok == true, !farShell() { throw TaskError(.refused, "Autorize em \(remote.peers.myName), ou ligue lá \"Autorizar comandos de outros aparelhos\" em IA Config") }
            settle(a.conv, a.ok == true)
        }
    }
    private func ask(_ a: ChatAct) {
        guard let c = all.first(where: { $0.id == a.conv }), let home = c.home else { return }
        Task { do { guard let sync else { throw TaskError(.lost, "Sem conexão com \(c.place ?? "o outro aparelho")") }; try await sync.ask(a, to: home) } catch { notice = error.localizedDescription; if a.kind == .send { bounced = a.text } } }
    }
    /// Quem manda na conversa aberta está ao alcance?
    var reachable: Bool { conversation.map { isMine($0) || sync?.reaches($0.home ?? "") == true } ?? true }
    /// Dá para escrever: há modelo aqui ou a conversa mora em um aparelho que responde.
    var canAsk: Bool { conversation.map { !isMine($0) && reachable } == true || brain != nil || rests }

    // MARK: - Perguntar

    /// `voice`: a resposta vai ser ouvida, então sai curta e sem pensar antes.
    func send(_ text: String, file: String? = nil, attached: String? = nil, voice: Bool = false) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines); guard !t.isEmpty, !writing, !queued else { return }; notice = nil
        if let c = conversation, !isMine(c), reachable { ask(.init(conv: c.id, kind: .send, text: t, file: file, attached: attached, think: think && !voice, web: useWeb, voice: voice ? true : nil)); return }
        if conversation == nil { let c = Conversation(home: me, place: remote.peers.myName, rev: 0); all.insert(c, at: 0); current = c.id }
        if let c = current { live[c] = nil; push(t, file, attached, to: c, think: think && !voice, web: useWeb, voice: voice) }
    }
    private func push(_ t: String, _ file: String?, _ attached: String?, to c: UUID, think: Bool, web: Bool, voice: Bool, far: Bool = false) {
        guard let i = all.firstIndex(where: { $0.id == c }) else { return }
        all[i].messages.append(ChatMessage(role: "user", text: t, file: file, attached: attached)); runs[c] = Run(think: think, web: web, voice: voice, far: far); save(c)
        if brain != nil { answer(c) } else { runs[c]?.queued = true; tell(c) }
    }

    /// Responde de novo a última pergunta.
    func redo() {
        guard !writing, let c = conversation, c.messages.last?.role == "assistant" else { return }
        if !isMine(c), reachable { ask(.init(conv: c.id, kind: .redo, think: think, web: useWeb)) } else if brain != nil || rests { live[c.id] = nil; again(c.id, think: think, web: useWeb) }
    }
    private func again(_ c: UUID, think: Bool, web: Bool, far: Bool = false) { guard let i = all.firstIndex(where: { $0.id == c }) else { return }; all[i].messages.removeLast(); runs[c] = Run(think: think, web: web, far: far); if brain != nil { answer(c) } else { runs[c]?.queued = true; tell(c); wake() } }

    /// O modelo ligou: responde quem estava esperando.
    private func resume() { for c in runs.filter(\.value.queued).keys { runs[c]?.queued = false; answer(c) } }
    /// Desiste das mensagens que esperavam o modelo ligar.
    func unqueue() { for c in runs.filter(\.value.queued).keys { runs[c]?.queued = false; tell(c) } }

    private func answer(_ c: UUID) {
        guard let brain, let i = all.firstIndex(where: { $0.id == c }), all[i].messages.last?.role == "user" else { return }
        let history = Self.window(all[i].messages.filter { !$0.text.isEmpty }, context: brain.context), answer = ChatMessage(role: "assistant", text: ""); all[i].messages.append(answer); runs[c]?.writing = true; save(c)
        mark(nil, c, brain)
        runs[c]?.job = Task {
            do { try await talk(history, c, answer.id, brain) } catch { if !Task.isCancelled { edit(c, answer.id) { $0.note = "Parou: \(error.localizedDescription)" } } }
            let mine = all.first { $0.id == c }.map(isMine) == true // pode ter passado para outro aparelho no caminho
            if Task.isCancelled { if mine { edit(c, answer.id) { $0.note = "Interrompido" + ($0.note.map { ". \($0)" } ?? "") } } } else { runs[c]?.writing = false }
            if mine { save(c); tell(c) }
        }
    }

    private struct Chunk: Decodable {
        struct Choice: Decodable { struct Delta: Decodable { let content: String?; let reasoning_content: String?; let tool_calls: [Call]? }
            struct Call: Decodable { struct Function: Decodable { let name: String?; let arguments: String? }; let index: Int?; let function: Function? }; let delta: Delta }
        struct Timings: Decodable { let predicted_per_second: Double?; let predicted_n: Int? }
        struct Failure: Decodable { let message: String }
        let choices: [Choice]?; let timings: Timings?; let error: Failure?
    }

    private func mark(_ p: ChatPace?, _ c: UUID, _ b: ChatBrain) {
        if runs[c]?.pace != p { runs[c]?.pace = p }
        #if os(macOS)
        if b === cluster, cluster.pace != p { cluster.pace = p }
        #endif
    }

    /// A pessoa autorizou ou não o comando que está na tela.
    func decide(_ ok: Bool) { guard let c = conversation else { return }; if isMine(c) { settle(c.id, ok) } else { ask(.init(conv: c.id, kind: .decide, ok: ok, step: asking)) } }
    private func settle(_ c: UUID, _ ok: Bool) { let d = runs[c]?.decision; runs[c]?.asking = nil; runs[c]?.decision = nil; d?.resume(returning: ok); tell(c) }

    private static let aloud = " Agora a pessoa está conversando por voz e vai ouvir a resposta. Fale como em uma conversa: de uma a três frases curtas, sem listas, tabelas, código, emojis, símbolos nem endereços, a menos que ela peça. Se o assunto for longo, diga o principal e pergunte se ela quer mais detalhes. A fala dela foi transcrita e pode ter palavras trocadas: entenda pelo contexto."

    static func wire(_ x: ChatMessage) -> [[String: Any]] {
        guard let s = x.steps?.filter({ $0.output != nil }), !s.isEmpty else { return [["role": x.role, "content": x.sent]] }
        return Self.wire(s) + (x.text.isEmpty ? [] : [["role": x.role, "content": x.sent]])
    }
    private static func wire(_ s: [ToolStep]) -> [[String: Any]] {
        [["role": "assistant", "content": "", "tool_calls": s.map { ["id": $0.id, "type": "function", "function": ["name": $0.name, "arguments": $0.args]] }]] + s.map { ["role": "tool", "tool_call_id": $0.id, "content": $0.output ?? ""] }
    }

    /// Responde; se o modelo pedir para consultar o Mac, faz e devolve o resultado para ele continuar.
    private func talk(_ history: [ChatMessage], _ c: UUID, _ m: UUID, _ brain: ChatBrain) async throws {
        #if os(macOS)
        let free = full && (runs[c]?.far != true || farShell()), rules = free ? MacTools.freely : MacTools.rules, rounds = free ? 40 : 12
        #else
        let rules = MacTools.rules, rounds = 12
        #endif
        let mac = useMac, web = runs[c]?.web ?? useWeb, day = Date().formatted(.dateTime.weekday(.wide).day().month(.wide).year().locale(Locale(identifier: "pt_BR")))
        var messages: [[String: Any]] = [["role": "system", "content": "Você é o MacClusterIA, um assistente que roda nos Macs da própria pessoa. Hoje é \(day). Responda em português do Brasil, a menos que peçam outra língua. Se não souber, diga." + (mac ? rules : "") + (web ? WebTools.rules : " Você está sem internet: para o que muda com o tempo, avise que pode estar desatualizado.") + (runs[c]?.voice == true ? Self.aloud : "")]] + history.flatMap(Self.wire)
        let tools = (mac ? MacTools.definitions : []) + (web ? WebTools.definitions : [])
        for round in 0...rounds {
            let calls = try await stream(messages, c, m, brain, tools: round < rounds ? tools : []); if calls.isEmpty { break }
            if calls.count == 1, calls[0].name == MacTools.terminal, let said = MacTools.spoken(calls[0].command) { edit(c, m) { $0.text += ($0.text.isEmpty ? "" : "\n\n") + said }; break }
            var done: [ToolStep] = []
            for x in calls.prefix(6) { done.append(await perform(x, c, m, brain, web)); try Task.checkCancellation() }
            messages += Self.wire(done); save(c)
        }
        if let x = all.first(where: { $0.id == c })?.messages.first(where: { $0.id == m }), x.text.isEmpty { edit(c, m) { $0.note = "O modelo terminou sem resposta" } }
    }

    private func perform(_ call: ToolStep, _ c: UUID, _ m: UUID, _ brain: ChatBrain, _ web: Bool) async -> ToolStep {
        var s = call; let limit = max(1500, min(12_000, brain.context * 3 / 4))
        func show() { edit(c, m) { x in if let i = x.steps?.firstIndex(where: { $0.id == s.id }) { x.steps?[i] = s } else { x.steps = (x.steps ?? []) + [s] } } }
        switch s.name {
        case MacTools.status: s.state = .running; show(); s.output = await brain.report(); s.state = .done
        case WebTools.search where web: s.state = .running; show(); do { s.output = WebTools.show(try await WebTools.find(s.value("busca"))); s.state = .done } catch { s.output = error.localizedDescription; s.state = .failed }
        case WebTools.page where web:
            s.state = .running; show(); let seen = (all.first { $0.id == c }?.messages ?? []).flatMap { [$0.role == "user" ? $0.sent : ""] + ($0.steps ?? []).filter { [WebTools.search, WebTools.page].contains($0.name) }.compactMap(\.output) }
            do { s.output = MacTools.cut(try await WebTools.read(s.value("endereco"), known: seen), limit); s.state = .done } catch { s.output = error.localizedDescription; s.state = .failed }
        #if os(macOS)
        case MacTools.terminal where useMac:
            if let why = MacTools.refusal(s.command) { s.output = why; s.state = .failed; break }
            let free = free(s.command, c); if !free { s.state = .asking; show() }
            let ok = Task.isCancelled ? false : free ? true : await withCheckedContinuation { runs[c]?.decision = $0; runs[c]?.asking = s.id; tell(c) }
            guard ok, !Task.isCancelled else { s.output = "A pessoa não autorizou este comando. Não tente de novo; siga sem ele."; s.state = .denied; break }
            s.state = .running; show(); let r = ShellRun(); runs[c]?.shell = r; let (text, code) = await r.run(s.command, seconds: free ? 600 : 120); runs[c]?.shell = nil
            s.output = MacTools.cut(text.isEmpty ? "(sem saída)" : text, limit) + (code == 0 ? "" : "\n[terminou com código \(code)]"); s.state = code == 0 ? .done : .failed
        #endif
        default: s.output = "Essa ferramenta não existe"; s.state = .failed
        }
        show(); return s
    }

    /// O gpt-oss às vezes gruda "<|channel|>..." no nome da ferramenta.
    static func tool(_ n: String) -> String { (n.range(of: "<|").map { String(n[..<$0.lowerBound]) } ?? n).trimmingCharacters(in: .whitespaces) }

    private func stream(_ messages: [[String: Any]], _ c: UUID, _ m: UUID, _ brain: ChatBrain, tools: [[String: Any]]) async throws -> [ToolStep] {
        var body: [String: Any] = ["stream": true, "timings_per_token": true, "messages": messages]; if !tools.isEmpty { body["tools"] = tools }
        if runs[c]?.think != true { body["chat_template_kwargs"] = brain.direct }
        let answer = brain.lines(try JSONSerialization.data(withJSONObject: body, options: .sortedKeys)) // sempre na mesma ordem: se o começo muda, o motor lê a conversa toda de novo
        let before = all.first { $0.id == c }?.messages.first { $0.id == m }, lead = before.map { $0.text.isEmpty ? "" : $0.text + "\n\n" } ?? "", thought = before?.thinking.map { $0 + "\n\n" } ?? ""
        var calls: [Int: (name: String, args: String)] = [:]
        func full(_ t: String) -> String { t.isEmpty ? before?.text ?? "" : lead + t }; func mindful(_ t: String) -> String? { t.isEmpty ? before?.thinking : thought + t }
        var text = "", mind = "", last = Date.distantPast, pace: ChatPace?
        for try await line in answer {
            guard let k = try? JSONDecoder().decode(Chunk.self, from: Data(line.utf8)) else { continue }
            if let e = k.error { throw TaskError(.render, e.message) }
            text += k.choices?.first?.delta.content ?? ""; mind += k.choices?.first?.delta.reasoning_content ?? ""
            for x in k.choices?.first?.delta.tool_calls ?? [] { var now = calls[x.index ?? 0] ?? ("", ""); now.name += x.function?.name ?? ""; now.args += x.function?.arguments ?? ""; calls[x.index ?? 0] = now }
            if let t = k.timings, let v = t.predicted_per_second, let n = t.predicted_n, n > 2, v.isFinite { pace = ChatPace(perSecond: v, tokens: n) } // os dois primeiros não medem nada
            if Date().timeIntervalSince(last) > 0.06 { last = Date(); edit(c, m) { $0.text = full(text); $0.thinking = mindful(mind); $0.note = pace?.full }; mark(pace, c, brain) }
        }
        try Task.checkCancellation(); edit(c, m) { $0.text = full(text); $0.thinking = mindful(mind); $0.note = pace?.full }; mark(pace, c, brain)
        var asked = calls.sorted { $0.key < $1.key }.map { ToolStep(name: Self.tool($0.value.name), args: $0.value.args.isEmpty ? "{}" : $0.value.args) }
        if asked.isEmpty, !tools.isEmpty, let w = MacTools.written(text) { asked = [w]; edit(c, m) { $0.text = before?.text ?? "" } }
        return asked
    }
}
