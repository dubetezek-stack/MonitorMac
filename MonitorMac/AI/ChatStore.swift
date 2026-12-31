import Foundation
import Combine

struct ChatMessage: Codable, Identifiable, Equatable { var id = UUID(); var role: String; var text: String; var thinking: String?; var note: String?; var file: String?; var attached: String?
    /// O que o modelo lê: a pergunta e o arquivo anexado
    var sent: String { attached.map { "\(text)\n\nArquivo \(file ?? "")\n```\n\($0)\n```" } ?? text }
}
struct Conversation: Codable, Identifiable, Equatable { var id = UUID(); var date = Date(); var messages: [ChatMessage] = []
    var title: String { messages.first.map { String($0.text.prefix(48)).replacingOccurrences(of: "\n", with: " ") } ?? "Conversa nova" }
}

/// Conversas com o modelo do cluster. Ficam só neste Mac.
@MainActor
final class ChatStore: ObservableObject {
    static let shared = ChatStore(cluster: .shared, file: AIFiles.folder.appendingPathComponent("conversas.json"))
    @Published private(set) var all: [Conversation]
    @Published var current: UUID?
    @Published private(set) var writing = false
    @Published var think = false
    @Published var queued = false // esperando o modelo ligar
    private var watch: AnyCancellable?
    let cluster: AICluster
    private let file: URL
    private var job: Task<Void, Never>?

    init(cluster: AICluster, file: URL) {
        self.cluster = cluster; self.file = file
        all = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([Conversation].self, from: $0) } ?? []; current = nil
        watch = cluster.$state.receive(on: DispatchQueue.main).sink { [weak self] s in if s == .on, let self, self.queued { self.queued = false; self.answer() } }
    }
    var conversation: Conversation? { all.first { $0.id == current } }

    func new() { stop(); current = nil }
    func remove(_ id: UUID) { if id == current { stop(); current = nil }; all.removeAll { $0.id == id }; save() }
    func stop() { job?.cancel(); job = nil; writing = false; queued = false }
    private func save() { AIFiles.make(file.deletingLastPathComponent()); if let d = try? JSONEncoder().encode(Array(all.prefix(200))) { try? d.write(to: file, options: .atomic); try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path) } }
    private func edit(_ c: UUID, _ m: UUID, _ f: (inout ChatMessage) -> Void) { if let i = all.firstIndex(where: { $0.id == c }), let j = all[i].messages.firstIndex(where: { $0.id == m }) { f(&all[i].messages[j]) } }

    /// As mensagens mais novas que cabem na memória da conversa.
    static func window(_ m: [ChatMessage], context: Int) -> [ChatMessage] {
        var left = context * 2, out: [ChatMessage] = [] // folga para a resposta
        for x in m.reversed() { left -= x.sent.count; if left < 0 && !out.isEmpty { break }; out.insert(x, at: 0) }
        while out.first?.role == "assistant" { out.removeFirst() }
        return out
    }

    func send(_ text: String, file: String? = nil, attached: String? = nil) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines); guard !t.isEmpty, !writing, !queued else { return }
        if conversation == nil { let c = Conversation(); all.insert(c, at: 0); current = c.id }
        guard let c = current, let i = all.firstIndex(where: { $0.id == c }) else { return }
        all[i].messages.append(ChatMessage(role: "user", text: t, file: file, attached: attached)); save()
        if cluster.isOn { answer() } else { queued = true }
    }

    /// Responde de novo a última pergunta.
    func redo() { guard !writing, cluster.isOn, let i = all.firstIndex(where: { $0.id == current }), all[i].messages.last?.role == "assistant" else { return }; all[i].messages.removeLast(); answer() }

    private func answer() {
        guard let c = current, let i = all.firstIndex(where: { $0.id == c }), all[i].messages.last?.role == "user" else { return }
        let history = Self.window(all[i].messages.filter { !$0.text.isEmpty }, context: cluster.context), answer = ChatMessage(role: "assistant", text: ""); all[i].messages.append(answer); save()
        writing = true
        job = Task {
            do { try await stream(history, c, answer.id) } catch { if !Task.isCancelled { edit(c, answer.id) { $0.note = "Parou: \(error.localizedDescription)" } } }
            if Task.isCancelled { edit(c, answer.id) { $0.note = "Interrompido" } } else { writing = false }
            save()
        }
    }

    private struct Chunk: Decodable {
        struct Choice: Decodable { struct Delta: Decodable { let content: String?; let reasoning_content: String? }; let delta: Delta }
        struct Timings: Decodable { let predicted_per_second: Double?; let predicted_n: Int? }
        struct Failure: Decodable { let message: String }
        let choices: [Choice]?; let timings: Timings?; let error: Failure?
    }

    private func stream(_ history: [ChatMessage], _ c: UUID, _ m: UUID) async throws {
        var r = URLRequest(url: URL(string: "http://127.0.0.1:\(cluster.port)/v1/chat/completions")!, timeoutInterval: 900); r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type"); r.setValue("Bearer \(cluster.key)", forHTTPHeaderField: "Authorization")
        var body: [String: Any] = ["stream": true, "messages": [["role": "system", "content": "Você é o MacClusterIA, um assistente que roda nos Macs da própria pessoa, sem internet. Responda em português do Brasil, a menos que peçam outra língua. Se não souber, diga."]] + history.map { ["role": $0.role, "content": $0.sent] }]
        if !think { body["chat_template_kwargs"] = AICluster.quick(cluster.model?.arch ?? "") }
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (bytes, res) = try await URLSession.shared.bytes(for: r)
        if let code = (res as? HTTPURLResponse)?.statusCode, code != 200 { throw TaskError(.render, code == 400 ? "A mensagem não coube na conversa máxima" : "O modelo respondeu com erro \(code)") }
        var text = "", mind = "", last = Date.distantPast
        for try await line in bytes.lines {
            guard line.hasPrefix("data: "), let k = try? JSONDecoder().decode(Chunk.self, from: Data(line.dropFirst(6).utf8)) else { continue }
            if let e = k.error { throw TaskError(.render, e.message) }
            text += k.choices?.first?.delta.content ?? ""; mind += k.choices?.first?.delta.reasoning_content ?? ""
            let speed = k.timings?.predicted_per_second
            if speed != nil || Date().timeIntervalSince(last) > 0.06 { last = Date(); edit(c, m) { $0.text = text; $0.thinking = mind.isEmpty ? nil : mind; if let speed { $0.note = String(format: "%.1f pedaços de palavra por segundo", locale: Locale(identifier: "pt_BR"), speed) } } }
        }
        try Task.checkCancellation(); edit(c, m) { $0.text = text; $0.thinking = mind.isEmpty ? nil : mind }
        if text.isEmpty { edit(c, m) { $0.note = "O modelo terminou sem resposta" } }
    }
}
