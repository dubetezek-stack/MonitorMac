import Foundation
import Network

/// As mesmas conversas em todos os aparelhos autorizados. Uma conexão cifrada fica aberta com cada um; por ela passam as conversas, o que está sendo escrito agora e os pedidos para continuar uma conversa que mora do outro lado.
/// O iPhone não recebe conexões: ele liga para os Macs, e um Mac repassa o que é dos outros.
@MainActor
final class ChatSync: ObservableObject {
    nonisolated static let key = "MonitorMac.ChatSync"
    static let shared = ChatSync(store: .shared)
    struct Head: Codable { var id: UUID; var rev: Int; var home: String }
    struct Ack: Codable { var id: UUID; var error: String? }
    struct Frame: Codable { var heads: [Head]?; var gone: [String: Date]?; var near: [String]?; var want: [UUID]?; var conv: Conversation?; var live: ChatLive?; var act: ChatAct?; var ack: Ack? }

    /// Uma conexão. O que é "agora" substitui o anterior se a rede atrasar.
    @MainActor final class Wire {
        let peer: String, link: TaskLink; var near: Set<String> = [], ok: () -> Bool = { true }
        private var queue: [Frame] = [], live: [UUID: ChatLive] = [:], pumping = false
        init(_ peer: String, _ link: TaskLink) { self.peer = peer; self.link = link }
        func send(_ f: Frame) { guard ok() else { link.close(); return }; if let x = f.live { live[x.conv] = x } else { queue.append(f) }; pump() }
        private func pump() {
            guard !pumping else { return }; pumping = true
            Task { while let f = queue.isEmpty ? live.popFirst().map({ Frame(live: $0.value) }) : queue.removeFirst() { do { try await link.send(json: f) } catch { link.close(); break } }; pumping = false }
        }
    }

    let store: ChatStore
    var on: () -> Bool = { UserDefaults.standard.object(forKey: ChatSync.key) as? Bool ?? true }
    /// O iPhone sempre liga; entre Macs, liga o de menor identificação, e o outro só se ele não aparecer.
    var dials: (TaskPeer) -> Bool = { _ in true }
    @Published private(set) var near: Set<String> = [] // aparelhos ao alcance, direto ou por outro Mac
    @Published private(set) var old: Set<String> = [] // versão que ainda não sabe fazer isto
    private var wires: [ObjectIdentifier: Wire] = [:]
    private var waits: [UUID: CheckedContinuation<Void, Error>] = [:], hops: [UUID: Wire] = [:]
    private var dialing: [String: Task<Void, Never>] = [:], next: [String: Date] = [:], loop: Task<Void, Never>?
    private var peers: TaskPeers { store.remote.peers }

    init(store: ChatStore) { self.store = store }

    func start() {
        store.sync = self; guard loop == nil else { return }
        loop = Task { [weak self] in while !Task.isCancelled { self?.round(); try? await Task.sleep(for: .seconds(2)) } }
    }
    func stop() { loop?.cancel(); loop = nil; drop() }
    func drop() { dialing.values.forEach { $0.cancel() }; dialing = [:]; next = [:]; wires.values.forEach { $0.link.close() } }

    private func round() {
        guard on() else { if !wires.isEmpty { drop() }; return }
        for w in wires.values where !w.ok() || !peers.list.contains(where: { $0.id == w.peer }) { w.link.close() }
        for p in peers.list where p.outboundSecret != nil && !p.isPhone && dialing[p.id] == nil && !wires.values.contains(where: { $0.peer == p.id }) && next[p.id] ?? .distantPast < Date() {
            if next[p.id] == nil, !dials(p) { next[p.id] = Date().addingTimeInterval(12); continue }
            dialing[p.id] = Task { [weak self] in await self?.dial(p.id); self?.dialing[p.id] = nil }
        }
    }

    private func dial(_ id: String) async {
        next[id] = Date().addingTimeInterval(5)
        do {
            let l = try await store.remote.open(id, "conversas"); defer { l.close() }
            let r = try await l.receive(TaskWire.Reply.self, timeout: 12)
            guard r.ok else { next[id] = Date().addingTimeInterval(45); if (r.error ?? "") == "Pedido desconhecido" { old.insert(id) }; return }
            old.remove(id); await run(Wire(id, l))
        } catch { next[id] = Date().addingTimeInterval(6) }
    }

    /// Atende quem ligou.
    /// `ok`: continua autorizado? Desligar o controle pelo iPhone fecha também a conexão que já estava aberta.
    func serve(_ link: TaskLink, from id: String, while ok: @escaping () -> Bool = { true }) async throws {
        guard on(), store.sync === self else { throw TaskError(.refused, "Conversas compartilhadas estão desligadas aqui") }
        try await link.send(json: TaskWire.Reply()); let w = Wire(id, link); w.ok = ok; await run(w)
    }

    // MARK: - Conexão

    private func run(_ w: Wire) async {
        let k = ObjectIdentifier(w); wires[k] = w; w.near = [w.peer]; reach(); w.send(hello(w)); for c in store.busy { if let x = store.now(c) { w.send(Frame(live: x)) } }
        let beat = Task { while !Task.isCancelled { try? await Task.sleep(for: .seconds(8)); if !Task.isCancelled { w.send(Frame(near: seen(besides: w))) } } }
        do { while true { let f = try await w.link.receive(Frame.self, timeout: 25, most: 24_000_000); handle(f, w) } } catch {}
        beat.cancel(); w.link.close(); wires[k] = nil; let was = near; reach(); store.lost(was.subtracting(near))
        for (id, h) in hops where h === w { hops[id] = nil }
    }
    private func hello(_ w: Wire) -> Frame { Frame(heads: store.all.map { .init(id: $0.id, rev: $0.rev ?? 0, home: $0.home ?? store.me) }, gone: store.gone, near: seen(besides: w)) }
    private func seen(besides w: Wire) -> [String] { Array(Set(wires.values.filter { $0.peer != w.peer }.map(\.peer))) } // só quem está ligado direto: um repasse basta
    private func reach() { let n = wires.values.reduce(into: Set<String>()) { $0.formUnion($1.near) }.subtracting([store.me]); if n != near { near = n; for w in wires.values { w.send(Frame(near: seen(besides: w))) } } }
    /// Uma conexão por aparelho, menos a de quem mandou.
    private func others(than w: Wire?) -> [Wire] { Dictionary(wires.values.filter { $0.peer != w?.peer }.map { ($0.peer, $0) }) { a, _ in a }.map(\.value) }

    private func handle(_ f: Frame, _ w: Wire) {
        guard w.ok() else { w.link.close(); return }
        if let n = f.near { let was = near; w.near = Set(n).union([w.peer]); reach(); let left = was.subtracting(near); if !left.isEmpty { store.lost(left) } }
        if let g = f.gone, store.forget(g) { for o in others(than: w) { o.send(Frame(gone: g)) } }
        if let h = f.heads {
            let mine = Dictionary(store.all.map { ($0.id, ($0.rev ?? 0, $0.home ?? store.me)) }) { a, _ in a }, want = h.filter { x in store.gone[x.id.uuidString] == nil && (mine[x.id].map { (x.rev, x.home) > $0 } ?? true) }.map(\.id); if !want.isEmpty { w.send(Frame(want: want)) }
        }
        for id in f.want ?? [] { if let c = store.all.first(where: { $0.id == id }) { w.send(Frame(conv: c)) } }
        if let c = f.conv, store.take(c) { for o in others(than: w) { o.send(Frame(conv: c)) } }
        if let x = f.live, store.take(x) { for o in others(than: w) { o.send(Frame(live: x)) } }
        if let a = f.act { act(a, w) }
        if let a = f.ack { if let k = waits.removeValue(forKey: a.id) { if let e = a.error { k.resume(throwing: TaskError(.refused, e)) } else { k.resume() } } else { hops.removeValue(forKey: a.id)?.send(f) } }
    }

    private func act(_ a: ChatAct, _ w: Wire) {
        do {
            if let c = store.all.first(where: { $0.id == a.conv }), !store.isMine(c), a.hop == 0, let to = wires.values.first(where: { $0.peer == c.home }) { var b = a; b.hop = 1; hops[a.id] = w; to.send(Frame(act: b)); return }
            try store.perform(a); w.send(Frame(ack: Ack(id: a.id)))
        } catch { w.send(Frame(ack: Ack(id: a.id, error: error.localizedDescription))) }
    }

    // MARK: - Do ChatStore

    func reaches(_ id: String) -> Bool { near.contains(id) }
    func tell(_ c: Conversation) { for w in others(than: nil) { w.send(Frame(conv: c)) } }
    func tell(_ x: ChatLive) { for w in others(than: nil) { w.send(Frame(live: x)) } }
    func tellGone() { for w in others(than: nil) { w.send(Frame(gone: store.gone)) } }
    func ask(_ a: ChatAct, to home: String) async throws {
        guard let w = wires.values.first(where: { $0.peer == home }) ?? wires.values.first(where: { $0.near.contains(home) }) else { throw TaskError(.lost, "O aparelho dessa conversa saiu da rede") }
        try await withCheckedThrowingContinuation { k in
            waits[a.id] = k; w.send(Frame(act: a))
            Task { try? await Task.sleep(for: .seconds(12)); waits.removeValue(forKey: a.id)?.resume(throwing: TaskError(.lost, "O aparelho dessa conversa não respondeu")) }
        }
    }
}
