import Foundation
import Network

/// Modelo ligado em um Mac e oferecido aos aparelhos autorizados.
struct AIShare: Codable, Equatable, Sendable {
    var model: String
    var context: Int
    var macs: [String]
    var quick: Data // como pedir resposta direta a este modelo
    var rests: Bool? // a memória está livre: ele liga sozinho ao receber a mensagem, e demora mais para começar
    var engine: String? // oMLX ou llama.cpp
    var direct: [String: Any] { (try? JSONSerialization.jsonObject(with: quick)) as? [String: Any] ?? [:] }
}
/// Os modelos de um Mac, para escolher pelo iPhone.
struct AIMenu: Codable, Equatable, Sendable {
    struct Item: Codable, Equatable, Identifiable, Sendable { var id: String; var name: String; var bytes: Int64; var engine: String; var place: String; var macs: [String]; var born: String?
        var size: String? // quantização: "Q4_K_M", "4 bits"
        var quick: Bool? // algo adianta as próximas palavras
        var why: String? // por que não liga, quando não é só falta de memória
    }
    var state: String // desligado, ligando, ligado, falhou
    var text: String?
    var model: String? // o que está ligado ou ligando
    var busy = false // respondendo a alguém agora
    var items: [Item]
    var rests: String? // soltou a memória e volta sozinho com uma mensagem
}
struct ChatAsk: Codable, Sendable { var body: Data }
struct ChatLine: Codable, Sendable { var data: String?; var error: String?; var end: Bool? }

/// Quem responde: o modelo deste Mac ou o de outro.
@MainActor
protocol ChatBrain: AnyObject {
    var context: Int { get }
    var direct: [String: Any] { get }
    func lines(_ body: Data) -> AsyncThrowingStream<String, Error>
    func report() async -> String
}

/// Modelos ligados nos outros Macs do cluster. A conversa vai pela conexão cifrada; a chave do modelo nunca sai do Mac dele.
@MainActor
final class RemoteAI: ObservableObject {
    static let shared = RemoteAI(peers: .shared)
    let peers: TaskPeers
    var routes: @MainActor (String) -> [TaskRoute]
    @Published private(set) var offers: [String: AIShare] = [:]
    @Published var picked: String?

    init(peers: TaskPeers, routes: @escaping @MainActor (String) -> [TaskRoute] = { TaskBrowser.shared.routes($0) }) { self.peers = peers; self.routes = routes }

    func name(_ id: String) -> String { peers.list.first { $0.id == id }?.name ?? "outro Mac" }
    var order: [String] { offers.keys.sorted { (offers[$0]?.rests == true ? 1 : 0, name($0), $0) < (offers[$1]?.rests == true ? 1 : 0, name($1), $1) } } // os já ligados primeiro
    var chosen: String? { picked.flatMap { offers[$0] == nil ? nil : $0 } ?? order.first }
    func brain() -> RemoteBrain? { chosen.flatMap { id in offers[id].map { RemoteBrain(id: id, share: $0, remote: self) } } }
    func set(_ id: String, _ s: AIShare?) { if offers[id] != s { offers[id] = s } }

    /// Pergunta a todos quem está com modelo ligado.
    func refresh() async {
        await withTaskGroup(of: Void.self) { g in for p in peers.list where p.outboundSecret != nil && !p.isPhone { g.addTask { let r = try? await self.call(p.id, "chat-estado"); await self.set(p.id, r?.ai) } } }
    }

    func call(_ id: String, _ op: String, job: String? = nil, command: String? = nil, timeout: TimeInterval = 15) async throws -> TaskWire.Reply {
        let l = try await open(id, op, job: job, command: command); defer { l.close() }
        let r = try await l.receive(TaskWire.Reply.self, timeout: timeout); guard r.ok else { throw TaskError(.refused, r.error ?? "Sem resposta") }; return r
    }

    /// Pelo caminho mais rápido que responder, com o pedido já enviado.
    func open(_ id: String, _ op: String, job: String? = nil, command: String? = nil) async throws -> TaskLink {
        guard let s = peers.list.first(where: { $0.id == id })?.outboundSecret else { throw TaskError(.refused, "Este Mac não está mais autorizado") }
        var last: Error = TaskError(.lost, "\(name(id)) está fora da rede"); let all = routes(id)
        for (i, w) in all.enumerated() {
            let l = TaskLink(NWConnection(to: w.endpoint, using: TaskLink.secure([(peers.myID, s)])))
            do { try await l.open(timeout: i == all.count - 1 ? 8 : 2.5); var q = TaskWire.Request(op, from: peers.myID); q.job = job; q.command = command; q.sign(s); try await l.send(json: q); return l } catch { l.close(); last = error }
            try Task.checkCancellation()
        }
        throw last
    }
}

@MainActor
final class RemoteBrain: ChatBrain {
    let id: String, share: AIShare, remote: RemoteAI
    init(id: String, share: AIShare, remote: RemoteAI) { self.id = id; self.share = share; self.remote = remote }
    var context: Int { share.context }
    var direct: [String: Any] { share.direct }

    /// Fecha a conexão quando a pessoa clica em Parar.
    private final class Line: @unchecked Sendable {
        private let lock = NSLock(); private var link: TaskLink?, over = false
        func hold(_ l: TaskLink) { let late = lock.withLock { link = l; return over }; if late { l.close() } }
        func close() { lock.withLock { over = true; return link }?.close() }
    }

    func lines(_ body: Data) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { k in
            let line = Line(), id = id, remote = remote
            let t = Task { @MainActor in
                do {
                    let l = try await remote.open(id, "chat"); line.hold(l); defer { l.close() }
                    try await l.send(json: ChatAsk(body: body))
                    while true {
                        let x = try await l.receive(ChatLine.self, timeout: 900)
                        if let e = x.error { throw TaskError(.render, e) }
                        if x.end == true { break }
                        if let d = x.data { k.yield(d) }
                    }
                    k.finish()
                } catch { k.finish(throwing: error) }
            }
            k.onTermination = { _ in t.cancel(); line.close() }
        }
    }

    func report() async -> String {
        #if os(macOS)
        return await MacTools.report(.shared, using: share)
        #else
        return (try? await remote.call(id, "chat-relatorio"))?.text ?? "O Mac não respondeu"
        #endif
    }
}

#if os(macOS)
extension AICluster: ChatBrain {
    nonisolated static let shareKey = "MonitorMac.AIShare"
    static var shares: Bool { UserDefaults.standard.object(forKey: shareKey) as? Bool ?? true }
    var direct: [String: Any] { Self.quick(model?.arch ?? "") }
    /// Em descanso, continua oferecido: quem mandar mensagem acorda o modelo.
    var share: AIShare? {
        guard isOn || resting != nil || lately && isBusy, let m = resting ?? model else { return nil }
        return AIShare(model: m.name, context: context, macs: isOn ? parts.map(\.name) : [peers.myName], quick: (try? JSONSerialization.data(withJSONObject: Self.quick(m.arch))) ?? Data(), rests: isOn ? nil : true, engine: m.engine)
    }
    func report() async -> String { await MacTools.report(self) }

    func lines(_ body: Data) -> AsyncThrowingStream<String, Error> {
        touch(); let port = port, key = key, mlx = model.map { $0.motor != .llama } ?? false; var body = body
        if mlx, var o = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] { o["model"] = model?.name ?? ""; o["stream_options"] = ["include_usage": true]; body = (try? JSONSerialization.data(withJSONObject: o, options: .sortedKeys)) ?? body }
        let ask = body
        return AsyncThrowingStream { k in
            let t = Task {
                do {
                    var r = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/v1/chat/completions")!, timeoutInterval: 900); r.httpMethod = "POST"; r.httpBody = ask; var pace = OMLXPace()
                    r.setValue("application/json", forHTTPHeaderField: "Content-Type"); r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
                    let (bytes, res) = try await URLSession.shared.bytes(for: r)
                    if let code = (res as? HTTPURLResponse)?.statusCode, code != 200 { throw TaskError(.render, code == 400 ? "A mensagem não coube na conversa máxima" : "O modelo respondeu com erro \(code)") }
                    for try await l in bytes.lines where l.hasPrefix("data: ") { let s = String(l.dropFirst(6)); k.yield(mlx ? pace.add(s) : s) }
                    k.finish()
                } catch { k.finish(throwing: error) }
            }
            k.onTermination = { _ in t.cancel() }
        }
    }

    /// Atende a conversa de outro aparelho. Dele só passam as mensagens e as ferramentas; o resto quem decide é este Mac.
    func serve(_ link: TaskLink) async throws {
        let ask = try await link.receive(ChatAsk.self, timeout: 20)
        wake(); while lately, isBusy, !isOn { try await Task.sleep(for: .milliseconds(200)) }
        if case .failed(let why) = state { throw TaskError(.refused, why) }
        guard isOn else { throw TaskError(.refused, "O modelo foi desligado") }
        guard let o = try? JSONSerialization.jsonObject(with: ask.body) as? [String: Any], o["messages"] is [[String: Any]] else { throw TaskError(.refused, "Pedido inválido") }
        var body = o.filter { ["messages", "tools", "chat_template_kwargs"].contains($0.key) }; body["stream"] = true; body["timings_per_token"] = true
        let data = try JSONSerialization.data(withJSONObject: body, options: .sortedKeys), stream = lines(data)
        let work = Task { for try await d in stream { try await link.send(json: ChatLine(data: d)) }; try Task.checkCancellation(); try await link.send(json: ChatLine(end: true)) }
        let watch = Task { _ = try? await link.receive(1, timeout: 7200); work.cancel() } // quem pediu parou ou caiu
        defer { watch.cancel() }
        try await work.value
    }
}
#endif
