import Foundation
import Network
import AppKit
import CryptoKit

/// Porta de controle para a extensão do editor: ver os modelos, ligar e desligar.
/// Só atende este próprio Mac e só quem lê a chave do arquivo, que é desta conta.
@MainActor
final class AIControl {
    static let shared = AIControl()
    let cluster: AICluster, models: AIModels, file: URL
    var pick: (AIModel) -> Void = { UserDefaults.standard.set($0.id, forKey: "MonitorMac.AIModel") }
    var chat: ChatStore? // só nos testes
    private var listener: NWListener?
    private var asked = Date.distantPast, toured = Date.distantPast
    /// A última resposta de cada Mac. `nil` por dentro: perguntou e ele não respondeu.
    private var seen: [String: WorkerInfo?] = [:]
    private let key = (0..<32).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()

    init(cluster: AICluster = .shared, models: AIModels = .shared, file: URL = AIFiles.folder.appendingPathComponent("controle.json")) { self.cluster = cluster; self.models = models; self.file = file }

    func start() {
        guard listener == nil else { return }
        let p = NWParameters.tcp; p.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        guard let l = try? NWListener(using: p) else { return }; listener = l; models.scan()
        if cluster === AICluster.shared { TaskBrowser.shared.start() } // sem isto, os outros Macs só apareciam depois de abrir uma aba do app
        l.newConnectionHandler = { c in c.start(queue: TaskLink.queue); Task { @MainActor [weak self] in await self?.serve(c) } }
        l.stateUpdateHandler = { [weak self, weak l] s in guard case .ready = s, let port = l?.port?.rawValue else { return }; Task { @MainActor in self?.publish(port) } }
        l.start(queue: TaskLink.queue)
    }
    func stop() { listener?.cancel(); listener = nil; try? FileManager.default.removeItem(at: file) }

    private func publish(_ port: UInt16) {
        AIFiles.make(file.deletingLastPathComponent())
        guard let d = try? JSONSerialization.data(withJSONObject: ["url": "http://127.0.0.1:\(port)", "key": key]) else { return }
        try? FileManager.default.removeItem(at: file); FileManager.default.createFile(atPath: file.path, contents: d, attributes: [.posixPermissions: 0o600])
    }

    // MARK: - HTTP mínimo: um pedido por conexão

    private func serve(_ c: NWConnection) async {
        defer { TaskLink.queue.asyncAfter(deadline: .now() + 2) { c.cancel() } }
        let late = DispatchWorkItem { c.cancel() }; TaskLink.queue.asyncAfter(deadline: .now() + 10, execute: late)
        var body = Data(), head: [String] = [], need = 0
        while head.isEmpty || body.count < need {
            guard let d = await Self.read(c) else { return }; body += d; guard head.isEmpty else { continue }
            guard let cut = body.range(of: Data("\r\n\r\n".utf8)) else { guard body.count <= 65536 else { return }; continue }
            head = String(decoding: body[..<cut.lowerBound], as: UTF8.self).components(separatedBy: "\r\n"); body = Data(body[cut.upperBound...]); need = Self.header("content-length", head).flatMap { Int($0) } ?? 0
            guard need <= (Self.route(head) == Self.talk && allowed(head) ? 24_000_000 : 65536) else { return } // só as conversas do editor são grandes, e só para quem tem a chave
        }
        late.cancel(); let (code, reply) = await answer(head, body), d = reply[Self.raw] as? Data ?? (try? JSONSerialization.data(withJSONObject: reply)) ?? Data("{}".utf8)
        let top = "HTTP/1.1 \(code) \(code == 200 ? "OK" : "Erro")\r\nContent-Type: application/json\r\nContent-Length: \(d.count)\r\nConnection: close\r\n\r\n"
        c.send(content: Data(top.utf8) + d, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in })
    }
    private nonisolated static func read(_ c: NWConnection) async -> Data? { await withCheckedContinuation { k in c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { d, _, _, _ in k.resume(returning: d.flatMap { $0.isEmpty ? nil : $0 }) } } }
    private static func header(_ n: String, _ head: [String]) -> String? { head.dropFirst().first { $0.lowercased().hasPrefix(n + ":") }.map { $0.dropFirst(n.count + 1).trimmingCharacters(in: .whitespaces) } }

    private static let talk = "POST /conversas", raw = "pronto"
    private static func route(_ head: [String]) -> String { (head.first ?? "").split(separator: " ").prefix(2).joined(separator: " ") }
    /// Página da internet sempre manda "Origin": recusa, mesmo que ela descubra a porta.
    private func allowed(_ head: [String]) -> Bool { Self.header("origin", head) == nil && Self.header("authorization", head) == "Bearer " + key }
    private struct Window: Decodable { var id: String, janela: String, visto: Int?, quadros: [ChatSync.Frame]?, tchau: Bool? }
    /// As conversas do app na extensão, e as dela no app e no iPhone.
    private func window(_ body: Data) async -> (Int, [String: Any]) {
        guard let sync = (chat ?? (cluster === AICluster.shared ? .shared : nil))?.sync else { return (503, ["erro": "Conversas fora do ar"]) }
        do {
            let w = try JSONDecoder().decode(Window.self, from: body), b = try await sync.editor(w.id, window: w.janela, seen: w.visto ?? 0, frames: w.quadros, bye: w.tchau ?? false); return (200, [Self.raw: try JSONEncoder().encode(b)])
        } catch let e as TaskError { return (409, ["erro": e.localizedDescription]) } catch { return (400, ["erro": "não entendi a conversa"]) }
    }

    private func answer(_ head: [String], _ body: Data) async -> (Int, [String: Any]) {
        guard allowed(head) else { return (401, ["erro": "sem autorização"]) }
        if Self.route(head) == Self.talk { return await window(body) }
        let q = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
        switch Self.route(head) {
        case "GET /estado": return (200, state())
        case "POST /ligar":
            guard let m = models.list.first(where: { $0.id == q["id"] as? String }) else { return (404, ["erro": Self.gone]) }
            if let why = lacks(m) { return (409, ["erro": why]) }
            let size = (q["contexto"] as? Int).flatMap { n in Self.sizes.contains { $0.0 == n } ? n : nil } ?? cluster.context
            if cluster.isBusy, cluster.model?.id == m.id, cluster.context == size, q["religar"] as? Bool != true { return (200, state()) } // duas janelas do editor pediram o mesmo: não começa de novo
            cluster.context = size
            pick(m); cluster.power(m); return (200, state())
        case "GET /macs": return (200, ["macs": macs(), "todos": cluster.useAll])
        case "POST /macs": // quais Macs usar. Não mexe no modelo ligado: para isso, a pessoa pede para religar
            let known = Set(cluster.peers.list.filter { $0.outboundSecret != nil && !$0.isPhone }.map(\.id))
            cluster.gather(all: q["todos"] as? Bool ?? cluster.useAll, (q["usar"] as? [String]).map { $0.filter(known.contains) }, restart: false); return (200, ["macs": macs(), "todos": cluster.useAll])
        case "POST /contexto": let p = q["parte"] as? String ?? "resumo"; return (200, ["texto": await MacTools.context(p, find: String((q["procurar"] as? String ?? "").prefix(200)), cluster: cluster, chat: cluster === AICluster.shared ? .shared : chat ?? .shared, center: .shared)])
        case "POST /buscar": do { return (200, ["texto": WebTools.show(try await WebTools.find(q["busca"] as? String ?? ""))]) } catch { return (502, ["erro": error.localizedDescription]) }
        case "POST /pagina": // quem pede já conferiu de onde veio o endereço
            let a = q["endereco"] as? String ?? ""; do { return (200, ["texto": MacTools.cut(try await WebTools.read(a, known: [a]), 200_000)]) } catch { return (502, ["erro": error.localizedDescription]) }
        case "POST /desligar": cluster.stop(); return (200, state())
        case "POST /acordar": cluster.wake(); return (200, state()) // a pessoa começou a escrever: o modelo em descanso já vai voltando
        default: return (404, ["erro": "pedido desconhecido"])
        }
    }

    private static let gone = "Este modelo não está mais neste Mac"
    private func lacks(_ m: AIModel) -> String? { m.motor == .meta ? MetaMotor.installed ? nil : "Falta instalar o motor da Meta. O botão fica no MonitorMac, em IA Config, em Motores" : m.mlx ? OMLX.installed ? nil : "Falta instalar o motor oMLX. O botão fica no MonitorMac, em IA Config, em Motores" : AIFiles.engineVersion == nil ? "Esta cópia do MonitorMac veio sem o motor de IA" : nil }

    // MARK: - Pelo iPhone

    /// O iPhone não precisa saber em que pasta o modelo está.
    private static func tag(_ id: String) -> String { AIShelf.tag(id) }
    func menu() async -> AIMenu {
        if models.list.isEmpty { models.scan(); try? await Task.sleep(for: .milliseconds(600)) }
        let s = state(), busy = cluster.isOn ? await cluster.isAnswering() : false, all = s["modelos"] as? [[String: Any]] ?? []
        func names(_ x: Any?) -> [String] { (x as? [[String: Any]] ?? []).compactMap { $0["nome"] as? String } }
        return AIMenu(state: s["estado"] as? String ?? "", text: s["texto"] as? String, model: (s["modelo"] as? String).map(Self.tag), busy: busy, items: all.compactMap { m in
            guard let id = m["id"] as? String, let n = m["nome"] as? String, let b = m["bytes"] as? Int64 else { return nil }
            return AIMenu.Item(id: Self.tag(id), name: n, bytes: b, engine: m["motor"] as? String ?? "", place: m["onde"] as? String ?? "", macs: names(s["modelo"] as? String == id ? s["macs"] : m["macs"]), born: m["lancado"] as? String, size: m["tamanho"] as? String, quick: m["rapido"] as? Bool, why: (m["motivo"] as? String).flatMap { $0.isEmpty ? nil : $0 })
        }, rests: cluster.resting.map { Self.tag($0.id) })
    }
    func power(tag t: String) throws {
        guard let m = models.list.first(where: { Self.tag($0.id) == t }) else { throw TaskError(.refused, Self.gone) }
        if let why = lacks(m) { throw TaskError(.refused, why) }
        if cluster.isBusy, cluster.model?.id == m.id { return }; pick(m); cluster.power(m)
    }

    static let sizes = [(8192, "curta"), (16384, "média"), (32768, "longa"), (65536, "muito longa")]

    /// Cada Mac do cluster, para a pessoa ver no editor. Os outros respondem em segundo plano; aqui vai o que já se sabe.
    func macs() -> [[String: Any]] {
        let others = cluster.peers.list.filter { $0.outboundSecret != nil && !$0.isPhone }, chosen = Set(cluster.chosen), here = TaskQueue.localID, mine = MacTools.mine
        if Date().timeIntervalSince(toured) > 10 { toured = Date(); for p in others { Task { let i = await cluster.look(p.id); seen[p.id] = .some(i) } } }
        func row(_ id: String, _ name: String, _ more: [String: Any?]) -> [String: Any] {
            var o = more.compactMapValues { $0 }; o["id"] = id; o["nome"] = name; o["maximo"] = cluster.most(id) ?? o["maximo"]
            if cluster.isBusy, let b = cluster.loads[id] { o["modelo"] = b }; return o
        }
        return [row(here, cluster.peers.myName, ["este": true, "estado": "no ar", "usar": true, "chip": mine?.chipName, "temp": mine?.cpuTempC, "livre": AIFiles.room()])] + others.map { p in
            let known = seen[p.id], i = known ?? nil, old = i != nil && i?.engine != AIFiles.engineVersion
            return row(p.id, p.name, ["estado": known == nil ? "procurando" : i == nil ? "sem resposta" : old ? "outra versão" : "no ar", "usar": chosen.contains(p.id), "chip": i?.chip, "temp": i?.temp, "livre": i?.room, "maximo": i?.gpuBytes, "ligacao": i == nil ? nil : cluster.dialer.via[p.id]?.name])
        }
    }

    func state() -> [String: Any] {
        if Date().timeIntervalSince(asked) > 20 { asked = Date(); cluster.refresh(); models.scan(); if models === AIModels.shared { Task { await AILibrary.shared.look() } } }
        let ids = cluster.chosen, names = Dictionary(cluster.peers.list.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a }).merging([TaskQueue.localID: cluster.peers.myName]) { $1 }
        func shares(_ s: [String: Int64], _ order: [String]) -> [[String: Any]] { order.compactMap { id in s[id].map { ["nome": names[id] ?? "Mac", "bytes": $0] } } }
        var out: [String: Any] = ["contexto": cluster.context, "contextos": Self.sizes.map { ["valor": $0.0, "nome": $0.1] as [String: Any] }, "app": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""]
        if let p = UserDefaults.standard.string(forKey: "MonitorMac.AIModel") { out["preferido"] = p }
        switch cluster.state { case .off: out["estado"] = "desligado"; case .starting(let s): out["estado"] = "ligando"; out["texto"] = s; case .on: out["estado"] = "ligado"; case .failed(let s): out["estado"] = "falhou"; out["texto"] = s }
        if let m = cluster.resting { out["descansando"] = m.id }; out["descanso"] = cluster.rest
        if cluster.isBusy, let m = cluster.model { out["modelo"] = m.id; out["macs"] = shares(cluster.loads, cluster.parts.map(\.id)) }
        out["modelos"] = models.ranked(fits: cluster.alone).map { m -> [String: Any] in // os mais usados primeiro
            let w = cluster.place(m)
            var why: String?; if !m.motor.ready { why = m.motor == .meta && !MetaMotor.fits ? "O motor da Meta pede o macOS 26.2" : "Falta instalar o motor \(m.motor == .meta ? "da Meta" : m.engine) neste Mac" } else if w.place == .no, !m.splits { why = "Não cabe neste Mac, e este formato não divide" }
            return ["id": m.id, "rapido": m.quick, "motivo": why ?? "", "nome": m.name, "bytes": m.bytes, "motor": m.engine, "lancado": models.born(m)?.text ?? "", "tamanho": m.size, "vezes": models.uses[m.name]?.count ?? 0, "origem": m.home?.name ?? "", "onde": w.place.rawValue, "macs": w.shares.map { ["nome": names[$0.id] ?? "Mac", "bytes": $0.bytes] as [String: Any] }]
        }
        return out
    }
}
