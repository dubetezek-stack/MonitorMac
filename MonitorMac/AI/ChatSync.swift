import Foundation
import Network

/// As mesmas conversas em todos os aparelhos autorizados. Uma conexão cifrada fica aberta com cada um; por ela passam as conversas, o que está sendo escrito agora e os pedidos para continuar uma conversa que mora do outro lado.
/// O iPhone não recebe conexões: ele liga para os Macs, e um Mac repassa o que é dos outros.
/// Por onde os quadros passam: a rede entre os aparelhos, ou uma janela do editor neste Mac.
@MainActor protocol ChatPipe: AnyObject { func post(_ f: ChatSync.Frame) async throws; func next() async throws -> ChatSync.Frame; func close() }
extension TaskLink: ChatPipe { func post(_ f: ChatSync.Frame) async throws { try await send(json: f) }; func next() async throws -> ChatSync.Frame { try await receive(ChatSync.Frame.self, timeout: 25, most: 24_000_000) } }

@MainActor
final class ChatSync: ObservableObject {
    nonisolated static let key = "MonitorMac.ChatSync"
    static let shared = ChatSync(store: .shared)
    struct Head: Codable { var id: UUID; var rev: Int; var home: String
        var title: String?, place: String?, last: Date? // só para o editor, que pede a conversa inteira quando a pessoa abre
    }
    struct Ack: Codable { var id: UUID; var error: String? }
    struct Frame: Codable { var heads: [Head]?; var gone: [String: Date]?; var near: [String]?; var want: [UUID]?; var conv: Conversation?; var live: ChatLive?; var act: ChatAct?; var ack: Ack?
        var right: AIRight? // do Mac para o iPhone: o que ele pode decidir
    }

    /// Uma conexão. O que é "agora" substitui o anterior se a rede atrasar.
    @MainActor final class Wire {
        let peer: String, link: ChatPipe; var near: Set<String> = [], ok: () -> Bool = { true }
        var local: Bool { ChatSync.isEditor(peer) } // uma janela do editor neste Mac: quem está nela está no Mac
        private var queue: [Frame] = [], live: [UUID: ChatLive] = [:], pumping = false
        init(_ peer: String, _ link: ChatPipe) { self.peer = peer; self.link = link }
        func send(_ f: Frame) { guard ok() else { link.close(); return }; if let x = f.live { live[x.conv] = x } else { queue.append(f) }; pump() }
        private func pump() {
            guard !pumping else { return }; pumping = true
            Task { while let f = queue.isEmpty ? live.popFirst().map({ Frame(live: $0.value) }) : queue.removeFirst() { do { try await link.post(f) } catch { link.close(); break } }; pumping = false }
        }
    }

    /// As janelas do editor com a extensão têm uma identificação própria.
    nonisolated static func isEditor(_ id: String?) -> Bool { id?.hasPrefix("ext-") == true }

    let store: ChatStore
    var on: () -> Bool = { UserDefaults.standard.object(forKey: ChatSync.key) as? Bool ?? true }
    /// O iPhone sempre liga; entre Macs, liga o de menor identificação, e o outro só se ele não aparecer.
    var dials: (TaskPeer) -> Bool = { _ in true }
    @Published private(set) var near: Set<String> = [] // aparelhos ao alcance, direto ou por outro Mac
    /// No iPhone: o que ele pode decidir em cada Mac. Sem valor: fora do ar ou de uma versão antiga.
    @Published private(set) var rights: [String: AIRight] = [:]
    @Published private(set) var old: Set<String> = [] // versão que ainda não sabe fazer isto
    private var wires: [ObjectIdentifier: Wire] = [:]
    private var waits: [UUID: (done: CheckedContinuation<Void, Error>, wire: Wire)] = [:], hops: [UUID: Wire] = [:]
    private var dialing: [String: Task<Void, Never>] = [:], next: [String: Date] = [:], loop: Task<Void, Never>?
    private var peers: TaskPeers { store.remote.peers }

    init(store: ChatStore) { self.store = store }
    #if DEBUG
    func demo(near n: Set<String>, rights r: [String: AIRight]) { store.sync = self; near = n; rights = r }
    #endif

    func start() {
        store.sync = self; guard loop == nil else { return }
        loop = Task { [weak self] in while !Task.isCancelled { self?.round(); try? await Task.sleep(for: .seconds(2)) } }
    }
    func stop() { loop?.cancel(); loop = nil; drop() }
    func drop() { dialing.values.forEach { $0.cancel() }; dialing = [:]; next = [:]; wires.values.forEach { $0.link.close() } }

    private func round() {
        guard on() else { dialing.values.forEach { $0.cancel() }; wires.values.filter { !$0.local }.forEach { $0.link.close() }; return } // o editor é deste Mac: continua
        for w in wires.values where !w.local && (!w.ok() || !peers.list.contains(where: { $0.id == w.peer })) { w.link.close() }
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
        let k = ObjectIdentifier(w); wires[k] = w; w.near = [w.peer]; reach(); w.send(hello(w)); for x in store.busy.compactMap(store.now) + store.live.values.filter({ x in store.all.contains { $0.id == x.conv && $0.home != w.peer && self.direct($0.home) } }) { w.send(Frame(live: x)) }
        let beat = Task { while !Task.isCancelled { try? await Task.sleep(for: .seconds(8)); if !Task.isCancelled, !w.local { w.send(Frame(near: seen(besides: w))) } } }
        do { while true { let f = try await w.link.next(); handle(f, w) } } catch {}
        beat.cancel(); w.link.close(); wires[k] = nil; if !wires.values.contains(where: { $0.peer == w.peer }) { rights[w.peer] = nil }; let was = near; reach(); store.lost(was.subtracting(near))
        for (id, h) in hops where h === w { hops[id] = nil }
        for (id, x) in waits where x.wire === w { waits[id] = nil; x.done.resume(throwing: TaskError(.lost, "O aparelho dessa conversa saiu da rede")) }
    }
    private func direct(_ home: String?) -> Bool { wires.values.contains { $0.peer == home } }
    private func hello(_ w: Wire) -> Frame { Frame(heads: store.all.map { c in var h = Head(id: c.id, rev: c.rev ?? 0, home: c.home ?? store.me); if w.local { h.title = c.title; h.place = c.place; h.last = c.last }; return h }, gone: store.gone, near: seen(besides: w), right: phone(w) ? store.right(w.peer) : nil) }
    private func phone(_ w: Wire) -> Bool { peers.list.contains { $0.id == w.peer && $0.isPhone } }
    private func seen(besides w: Wire) -> [String] { Array(Set(wires.values.filter { $0.peer != w.peer }.map(\.peer))) } // só quem está ligado direto: um repasse basta
    private func reach() { let n = wires.values.reduce(into: Set<String>()) { $0.formUnion($1.near) }.subtracting([store.me]); if n != near { near = n; for w in wires.values { w.send(Frame(near: seen(besides: w))) } } }
    /// Uma conexão por aparelho, menos a de quem mandou.
    private func others(than w: Wire?) -> [Wire] { Dictionary(wires.values.filter { $0.peer != w?.peer }.map { ($0.peer, $0) }) { a, _ in a }.map(\.value) }

    private func handle(_ f: Frame, _ w: Wire) {
        guard w.ok(), w.local || peers.list.contains(where: { $0.id == w.peer }) else { w.link.close(); return } // desautorizado: nada mais passa
        if let n = f.near { let was = near; w.near = Set(n).union([w.peer]); reach(); let left = was.subtracting(near); if !left.isEmpty { store.lost(left) } }
        if let g = f.gone, store.forget(g) { for o in others(than: w) { o.send(Frame(gone: g)) } }
        if let h = f.heads {
            let mine = Dictionary(store.all.map { ($0.id, ($0.rev ?? 0, $0.home ?? store.me)) }) { a, _ in a }, want = h.filter { x in store.gone[x.id.uuidString] == nil && (mine[x.id].map { (x.rev, x.home) > $0 } ?? true) }.map(\.id); if !want.isEmpty { w.send(Frame(want: want)) }
        }
        for id in f.want ?? [] { if let c = store.all.first(where: { $0.id == id }) { w.send(Frame(conv: c)) } }
        if let x = f.right { rights[w.peer] = x }
        if let c = f.conv, store.take(c) { for o in others(than: w) { o.send(Frame(conv: c)) } }
        if var x = f.live, { if w.local { x.far = store.farShell() }; return store.take(x) }() { for o in others(than: w) { o.send(Frame(live: x)) } }
        if let a = f.act { act(a, w) }
        if let a = f.ack { if let k = waits.removeValue(forKey: a.id)?.done { if let e = a.error { k.resume(throwing: TaskError(.refused, e)) } else { k.resume() } } else { hops.removeValue(forKey: a.id)?.send(f) } }
    }

    private func act(_ a: ChatAct, _ w: Wire) {
        do {
            if a.kind == .grant { guard a.hop == 0 else { throw TaskError(.refused, "Essa permissão só é dada direto no Mac") }; try store.grant(phone: w.peer, a.right ?? .mac); w.send(Frame(ack: Ack(id: a.id))); return }
            if let c = store.all.first(where: { $0.id == a.conv }), !store.isMine(c), a.hop == 0, let to = wires.values.first(where: { $0.peer == c.home }) { 
                var b = a; if to.local { try pass(&b, w) } else { b.hop = 1 }; hops[a.id] = w; to.send(Frame(act: b)); return
            }
            try store.perform(a, from: a.hop == 0 && !w.local ? w.peer : nil, here: w.local); w.send(Frame(ack: Ack(id: a.id)))
        } catch { w.send(Frame(ack: Ack(id: a.id, error: error.localizedDescription))) }
    }

    /// Pedido de outro aparelho para uma conversa do editor. O que ele pode fazer é este Mac que diz, nunca o pedido.
    private func pass(_ a: inout ChatAct, _ w: Wire) throws {
        a.right = nil; a.who = nil; guard !w.local else { return } // outra janela do editor: é a mesma pessoa, neste Mac
        a.hop = 1; a.who = peers.list.first { $0.id == w.peer }?.name; a.right = max(store.right(w.peer), store.farShell() ? .each : .mac)
        if a.kind == .decide, a.ok == true, a.right == .mac { throw TaskError(.refused, "Autorize no editor, ou, no iPhone, abra Comandos no Mac") }
    }

    #if os(macOS)
    private var editors: [String: EditorPipe] = [:]
    struct Batch: Encodable { var nova: Bool, n: Int, eu: String, quadros: [Frame] }
    /// Pedido de uma janela do editor neste Mac. `frames`: o que mudou lá. Sem eles, ela espera pelo que há de novo.
    func editor(_ id: String, window: String, seen: Int, frames: [Frame]?, bye: Bool = false, wait: Double = 20) async throws -> Batch {
        guard Self.isEditor(id), store.sync === self else { throw TaskError(.refused, "Conversas fora do ar") }
        if let e = editors[id], e.window != window { guard bye || e.stale else { throw TaskError(.refused, "ocupado") }; if bye { return Batch(nova: false, n: 0, eu: store.me, quadros: []) }; e.close(); editors[id] = nil }
        if bye { editors[id]?.close(); editors[id] = nil; return Batch(nova: false, n: 0, eu: store.me, quadros: []) }
        let old = editors[id].flatMap { $0.closed ? nil : $0 }, e = old ?? EditorPipe(window)
        if old == nil { editors[id] = e; Task { await run(Wire(id, e)); if editors[id] === e { editors[id] = nil } } }
        if let frames { guard old != nil else { return Batch(nova: true, n: e.number, eu: store.me, quadros: []) }; e.give(frames); return Batch(nova: false, n: e.number, eu: store.me, quadros: []) }
        let l = await e.take(after: seen, wait: old == nil ? 0 : wait); return Batch(nova: old == nil, n: e.number, eu: store.me, quadros: l)
    }
    #endif
    /// Conversa de uma janela do editor neste mesmo Mac?
    func isHere(_ home: String?) -> Bool {
        #if os(macOS)
        home.flatMap { editors[$0] } != nil
        #else
        false
        #endif
    }

    // MARK: - Do ChatStore

    func reaches(_ id: String) -> Bool { near.contains(id) }
    func tell(_ c: Conversation) { for w in others(than: nil) { w.send(Frame(conv: c)) } }
    func tell(_ x: ChatLive) { for w in others(than: nil) { w.send(Frame(live: x)) } }
    func tellGone() { for w in others(than: nil) { w.send(Frame(gone: store.gone)) } }
    /// No iPhone: o que ele decide onde a conversa mora. No editor, vale o que foi liberado no Mac em que ele está aberto.
    func right(at home: String?) -> AIRight { mac(of: home).flatMap { rights[$0] } ?? .mac }
    /// Dá para liberar daqui o Mac desta conversa?
    func frees(_ home: String?) -> Bool { mac(of: home).flatMap { rights[$0] } != nil }
    private func mac(of home: String?) -> String? { Self.isEditor(home) ? wires.values.first { $0.near.contains(home!) && rights[$0.peer] != nil }?.peer : home }
    func tellRights() { for w in wires.values where phone(w) { w.send(Frame(right: store.right(w.peer))) } }
    /// Mac em que os comandos são decididos daqui: de preferência o que está com o modelo.
    func handy(_ first: String?) -> String? { let l = Set(wires.values.map(\.peer)).filter { rights[$0] ?? .mac >= .each }; return first.flatMap { l.contains($0) ? $0 : nil } ?? l.min() }
    /// Muda o que este iPhone decide em um Mac. Só direto com ele.
    func grant(_ id: String, _ r: AIRight) async throws {
        guard rights[id] != nil, wires.values.contains(where: { $0.peer == id }) else { throw TaskError(.lost, "Esse Mac está fora do ar") }
        try await ask(ChatAct(conv: UUID(), kind: .grant, right: r), to: id); rights[id] = r
    }
    /// `c`: a conversa que vai junto, para morar lá.
    func ask(_ a: ChatAct, to home: String, with c: Conversation? = nil) async throws {
        guard let w = wires.values.first(where: { $0.peer == home }) ?? wires.values.first(where: { $0.near.contains(home) }) else { throw TaskError(.lost, "O aparelho dessa conversa saiu da rede") }
        try await withCheckedThrowingContinuation { k in
            waits[a.id] = (k, w); w.send(Frame(conv: c, act: a))
            Task { try? await Task.sleep(for: .seconds(12)); waits.removeValue(forKey: a.id)?.done.resume(throwing: TaskError(.lost, "O aparelho dessa conversa não respondeu")) }
        }
    }
}

#if os(macOS)
/// Uma janela do editor neste Mac, como mais um aparelho. Ela deixa um pedido esperando e recebe nele o que há de novo; o que não chegou vai de novo no pedido seguinte.
@MainActor final class EditorPipe: ChatPipe {
    let window: String; private(set) var number = 0, closed = false
    private var heard = Date(), out: [ChatSync.Frame] = [], sent: [ChatSync.Frame] = [], into: [ChatSync.Frame] = []
    private var poll: (UUID, CheckedContinuation<Void, Never>)?, reader: CheckedContinuation<ChatSync.Frame, Error>?, room: [CheckedContinuation<Void, Error>] = []
    init(_ window: String) { self.window = window }
    /// A janela fechou sem avisar.
    var stale: Bool { Date().timeIntervalSince(heard) > 45 }

    func take(after n: Int, wait: Double) async -> [ChatSync.Frame] {
        heard = Date(); if n == number { sent = [] }; guard sent.isEmpty else { return sent }
        wake(); if out.isEmpty, !closed, wait > 0 {
            let id = UUID(); await withCheckedContinuation { k in poll = (id, k); Task { try? await Task.sleep(for: .seconds(wait)); if poll?.0 == id { wake() } } }
        }
        if !out.isEmpty { sent = out; out = []; number += 1; let r = room; room = []; r.forEach { $0.resume() } }
        return sent
    }
    private func wake() { let p = poll; poll = nil; p?.1.resume() }
    func give(_ l: [ChatSync.Frame]) { heard = Date(); for f in l { if let r = reader { reader = nil; r.resume(returning: f) } else { into.append(f) } } }
    private static var gone: TaskError { TaskError(.lost, "A janela do editor fechou") }
    /// O que é "agora" espera o anterior ser levado, para só o mais novo seguir.
    func post(_ f: ChatSync.Frame) async throws { guard !closed else { throw Self.gone }; out.append(f); wake(); if f.live != nil || out.count > 100 { try await withCheckedThrowingContinuation { room.append($0) } } }
    func next() async throws -> ChatSync.Frame {
        if !into.isEmpty { return into.removeFirst() }; guard !closed else { throw Self.gone }
        let watch = Task { while !Task.isCancelled { try? await Task.sleep(for: .seconds(5)); if stale { close() } } }; defer { watch.cancel() }
        return try await withCheckedThrowingContinuation { reader = $0 }
    }
    func close() { closed = true; wake(); let r = room; room = []; r.forEach { $0.resume(throwing: Self.gone) }; reader?.resume(throwing: Self.gone); reader = nil }
}
#endif
