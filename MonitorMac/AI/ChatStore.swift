import Foundation
import Combine

struct ChatMessage: Codable, Identifiable, Equatable { var id = UUID(); var role: String; var text: String; var thinking: String?; var note: String?; var file: String?; var attached: String?; var steps: [ToolStep]?
    /// O que o modelo lê: a pergunta e o arquivo anexado
    var sent: String { attached.map { "\(text)\n\nArquivo \(file ?? "")\n```\n\($0)\n```" } ?? text }
}
struct Conversation: Codable, Identifiable, Equatable { var id = UUID(); var date = Date(); var messages: [ChatMessage] = []
    var title: String { messages.first.map { String($0.text.prefix(48)).replacingOccurrences(of: "\n", with: " ") } ?? "Conversa nova" }
}

/// Velocidade medida pelo motor, só da escrita (sem contar a leitura da pergunta).
struct ChatPace: Equatable {
    var perSecond: Double, tokens: Int
    private static func n(_ v: Double) -> String { String(format: "%.1f", locale: Locale(identifier: "pt_BR"), v) }
    var short: String { "\(Self.n(perSecond)) tokens/s" }
    var full: String { "\(short), \(tokens) tokens em \(Self.n(Double(tokens) / max(perSecond, 0.01))) s" }
}

/// Conversas com o modelo do cluster. Ficam só neste Mac.
@MainActor
final class ChatStore: ObservableObject {
    #if os(macOS)
    static let shared = ChatStore(cluster: .shared, file: AIFiles.folder.appendingPathComponent("conversas.json"))
    private var watch: AnyCancellable?
    let cluster: AICluster
    private var shell: ShellRun?
    private static var testing: Bool { ClusterPicks.testing }
    #else
    static let shared = ChatStore(file: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("MonitorMac/conversas.json"))
    private static let testing = false
    #endif
    let remote: RemoteAI
    /// Ritmo da resposta que está saindo ou da última
    @Published private(set) var pace: ChatPace?
    @Published private(set) var all: [Conversation]
    @Published var current: UUID?
    @Published private(set) var writing = false
    @Published var think = false
    @Published var useMac: Bool { didSet { if !Self.testing { UserDefaults.standard.set(useMac, forKey: "MonitorMac.AIUseMac") } } }
    @Published private(set) var asking: String? // comando esperando a pessoa decidir
    private var decision: CheckedContinuation<Bool, Never>?
    @Published var queued = false // esperando o modelo ligar
    private let file: URL
    private var job: Task<Void, Never>?

    #if os(macOS)
    init(cluster: AICluster, file: URL, remote: RemoteAI = .shared) {
        self.cluster = cluster; self.file = file; self.remote = remote; useMac = UserDefaults.standard.object(forKey: "MonitorMac.AIUseMac") as? Bool ?? true; all = Self.load(file)
        watch = cluster.$state.receive(on: DispatchQueue.main).sink { [weak self] s in if s == .on, let self, self.queued { self.queued = false; self.answer() } }
    }
    /// O modelo deste Mac; se estiver desligado, o que outro Mac do cluster já ligou.
    var brain: ChatBrain? { cluster.isOn ? cluster : cluster.isBusy ? nil : remote.brain() }
    #else
    init(file: URL, remote: RemoteAI = .shared) { self.file = file; self.remote = remote; useMac = UserDefaults.standard.object(forKey: "MonitorMac.AIUseMac") as? Bool ?? true; all = Self.load(file) }
    var brain: ChatBrain? { remote.brain() }
    #endif
    private static func load(_ f: URL) -> [Conversation] { (try? Data(contentsOf: f)).flatMap { try? JSONDecoder().decode([Conversation].self, from: $0) } ?? [] }
    /// "Qwen4-35B-A3B-UD-Q4_K_M" → "Qwen4 35B A3B"
    static func short(_ n: String) -> String { n.replacingOccurrences(of: #"[-_.](UD|Q\d|IQ\d|BF16|F16|it|Instruct).*$"#, with: "", options: [.regularExpression, .caseInsensitive]).replacingOccurrences(of: "-", with: " ") }
    var conversation: Conversation? { all.first { $0.id == current } }

    func new() { stop(); current = nil }
    func remove(_ id: UUID) { if id == current { stop(); current = nil }; all.removeAll { $0.id == id }; save() }
    func stop() { job?.cancel(); job = nil; decide(false)
        #if os(macOS)
        shell?.stop(); shell = nil
        #endif
        writing = false; queued = false }
    private func save() { try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]); if let d = try? JSONEncoder().encode(Array(all.prefix(200))) { try? d.write(to: file, options: .atomic); try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path) } }
    private func edit(_ c: UUID, _ m: UUID, _ f: (inout ChatMessage) -> Void) { if let i = all.firstIndex(where: { $0.id == c }), let j = all[i].messages.firstIndex(where: { $0.id == m }) { f(&all[i].messages[j]) } }

    /// As mensagens mais novas que cabem na memória da conversa.
    static func window(_ m: [ChatMessage], context: Int) -> [ChatMessage] {
        var left = context * 2, out: [ChatMessage] = [] // folga para a resposta
        for x in m.reversed() { left -= x.sent.count + (x.steps ?? []).reduce(0) { $0 + $1.args.count + ($1.output?.count ?? 0) }; if left < 0 && !out.isEmpty { break }; out.insert(x, at: 0) }
        while out.first?.role == "assistant" { out.removeFirst() }
        return out
    }

    func send(_ text: String, file: String? = nil, attached: String? = nil) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines); guard !t.isEmpty, !writing, !queued else { return }
        if conversation == nil { let c = Conversation(); all.insert(c, at: 0); current = c.id }
        guard let c = current, let i = all.firstIndex(where: { $0.id == c }) else { return }
        all[i].messages.append(ChatMessage(role: "user", text: t, file: file, attached: attached)); save()
        if brain != nil { answer() } else { queued = true }
    }

    /// Responde de novo a última pergunta.
    func redo() { guard !writing, brain != nil, let i = all.firstIndex(where: { $0.id == current }), all[i].messages.last?.role == "assistant" else { return }; all[i].messages.removeLast(); answer() }

    private func answer() {
        guard let brain, let c = current, let i = all.firstIndex(where: { $0.id == c }), all[i].messages.last?.role == "user" else { return }
        let history = Self.window(all[i].messages.filter { !$0.text.isEmpty }, context: brain.context), answer = ChatMessage(role: "assistant", text: ""); all[i].messages.append(answer); save()
        writing = true; mark(nil, brain)
        job = Task {
            do { try await talk(history, c, answer.id, brain) } catch { if !Task.isCancelled { edit(c, answer.id) { $0.note = "Parou: \(error.localizedDescription)" } } }
            if Task.isCancelled { edit(c, answer.id) { $0.note = "Interrompido" + ($0.note.map { ". \($0)" } ?? "") } } else { writing = false }
            save()
        }
    }

    private struct Chunk: Decodable {
        struct Choice: Decodable { struct Delta: Decodable { let content: String?; let reasoning_content: String?; let tool_calls: [Call]? }
            struct Call: Decodable { struct Function: Decodable { let name: String?; let arguments: String? }; let index: Int?; let function: Function? }; let delta: Delta }
        struct Timings: Decodable { let predicted_per_second: Double?; let predicted_n: Int? }
        struct Failure: Decodable { let message: String }
        let choices: [Choice]?; let timings: Timings?; let error: Failure?
    }

    private func mark(_ p: ChatPace?, _ b: ChatBrain) {
        if pace != p { pace = p }
        #if os(macOS)
        if b === cluster, cluster.pace != p { cluster.pace = p }
        #endif
    }

    /// A pessoa autorizou ou não o comando que está na tela.
    func decide(_ ok: Bool) { asking = nil; decision?.resume(returning: ok); decision = nil }

    static func wire(_ x: ChatMessage) -> [[String: Any]] {
        guard let s = x.steps?.filter({ $0.output != nil }), !s.isEmpty else { return [["role": x.role, "content": x.sent]] }
        return Self.wire(s) + (x.text.isEmpty ? [] : [["role": x.role, "content": x.sent]])
    }
    private static func wire(_ s: [ToolStep]) -> [[String: Any]] {
        [["role": "assistant", "content": "", "tool_calls": s.map { ["id": $0.id, "type": "function", "function": ["name": $0.name, "arguments": $0.args]] }]] + s.map { ["role": "tool", "tool_call_id": $0.id, "content": $0.output ?? ""] }
    }

    /// Responde; se o modelo pedir para consultar o Mac, faz e devolve o resultado para ele continuar.
    private func talk(_ history: [ChatMessage], _ c: UUID, _ m: UUID, _ brain: ChatBrain) async throws {
        let mac = useMac
        var messages: [[String: Any]] = [["role": "system", "content": "Você é o MacClusterIA, um assistente que roda nos Macs da própria pessoa, sem internet. Responda em português do Brasil, a menos que peçam outra língua. Se não souber, diga." + (mac ? MacTools.rules : "")]] + history.flatMap(Self.wire)
        for round in 0..<9 {
            let calls = try await stream(messages, c, m, brain, tools: mac && round < 8); if calls.isEmpty { break }
            if calls.count == 1, calls[0].name == MacTools.terminal, let said = MacTools.spoken(calls[0].command) { edit(c, m) { $0.text += ($0.text.isEmpty ? "" : "\n\n") + said }; break }
            var done: [ToolStep] = []
            for x in calls.prefix(6) { done.append(await perform(x, c, m, brain)); try Task.checkCancellation() }
            messages += Self.wire(done); save()
        }
        if let x = all.first(where: { $0.id == c })?.messages.first(where: { $0.id == m }), x.text.isEmpty { edit(c, m) { $0.note = "O modelo terminou sem resposta" } }
    }

    private func perform(_ call: ToolStep, _ c: UUID, _ m: UUID, _ brain: ChatBrain) async -> ToolStep {
        var s = call; let limit = max(1500, min(12_000, brain.context * 3 / 4))
        func show() { edit(c, m) { x in if let i = x.steps?.firstIndex(where: { $0.id == s.id }) { x.steps?[i] = s } else { x.steps = (x.steps ?? []) + [s] } } }
        switch s.name {
        case MacTools.status: s.state = .running; show(); s.output = await brain.report(); s.state = .done
        #if os(macOS)
        case MacTools.terminal:
            if let why = MacTools.refusal(s.command) { s.output = why; s.state = .failed; break }
            s.state = .asking; show()
            let ok = Task.isCancelled ? false : await withCheckedContinuation { decision = $0; asking = s.id }
            guard ok, !Task.isCancelled else { s.output = "A pessoa não autorizou este comando. Não tente de novo; siga sem ele."; s.state = .denied; break }
            s.state = .running; show(); let r = ShellRun(); shell = r; let (text, code) = await r.run(s.command); shell = nil
            s.output = MacTools.cut(text.isEmpty ? "(sem saída)" : text, limit) + (code == 0 ? "" : "\n[terminou com código \(code)]"); s.state = code == 0 ? .done : .failed
        #endif
        default: s.output = "Essa ferramenta não existe"; s.state = .failed
        }
        show(); return s
    }

    private func stream(_ messages: [[String: Any]], _ c: UUID, _ m: UUID, _ brain: ChatBrain, tools: Bool) async throws -> [ToolStep] {
        var body: [String: Any] = ["stream": true, "timings_per_token": true, "messages": messages]; if tools { body["tools"] = MacTools.definitions }
        if !think { body["chat_template_kwargs"] = brain.direct }
        let answer = brain.lines(try JSONSerialization.data(withJSONObject: body))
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
            if Date().timeIntervalSince(last) > 0.06 { last = Date(); edit(c, m) { $0.text = full(text); $0.thinking = mindful(mind); $0.note = pace?.full }; mark(pace, brain) }
        }
        try Task.checkCancellation(); edit(c, m) { $0.text = full(text); $0.thinking = mindful(mind); $0.note = pace?.full }; mark(pace, brain)
        var asked = calls.sorted { $0.key < $1.key }.map { ToolStep(name: $0.value.name, args: $0.value.args.isEmpty ? "{}" : $0.value.args) }
        if asked.isEmpty, tools, let w = MacTools.written(text) { asked = [w]; edit(c, m) { $0.text = before?.text ?? "" } }
        return asked
    }
}
