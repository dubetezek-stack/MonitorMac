import Foundation
import AppKit

/// Biblioteca: modelos que moram numa pasta da rede ou em outro Mac do cluster. Ao ligar um deles, o app copia para este Mac e abre a cópia;
/// das próximas vezes, abre direto do disco daqui. Faltando espaço, apaga as cópias usadas há mais tempo. Os originais nunca.
@MainActor
final class AILibrary: ObservableObject {
    static let shared = AILibrary(models: .shared, remote: .shared)
    let models: AIModels, remote: RemoteAI, store: UserDefaults
    private nonisolated static let bookKey = "MonitorMac.AILibrary", joinKey = "MonitorMac.AILibraryMacs"
    /// A pasta da rede. Guardada de um jeito que o macOS liga de novo ao servidor sozinho.
    @Published private(set) var folder: URL?
    @Published private(set) var problem: String?
    @Published private(set) var busy: String? // cópia para a pasta da rede, com o andamento
    /// Mostrar aqui os modelos dos outros Macs, e deixar que eles copiem os daqui.
    @Published var joins: Bool { didSet { store.set(joins, forKey: Self.joinKey); if !joins { far = [:]; fill() } else { Task { await look(now: true) } } } }
    private var near: [AIModel] = [], far: [String: [AIModel]] = [:]
    private var looking = false, looked = Date.distantPast, putting: Task<Void, Never>?

    init(models: AIModels, remote: RemoteAI, store: UserDefaults = .standard) {
        self.models = models; self.remote = remote; self.store = store; joins = store.object(forKey: Self.joinKey) as? Bool ?? true
    }

    // MARK: - O que existe

    /// Procura de novo, no máximo uma vez por minuto. Um servidor fora do ar pode demorar a responder: nada aqui segura a tela.
    func look(now: Bool = false) async {
        guard !looking, now || Date().timeIntervalSince(looked) > 60 else { return }; looking = true; defer { looking = false; looked = Date() }
        if let d = store.data(forKey: Self.bookKey) {
            let (u, l, new) = await Task.detached { Self.open(d) }.value; if let new { store.set(new, forKey: Self.bookKey) }
            folder = u ?? folder; problem = u == nil ? "A pasta da rede não respondeu. Confira se o servidor está ligado." : nil; near = l
        } else { folder = nil; near = []; problem = nil }
        if joins {
            let ids = remote.peers.list.filter { $0.outboundSecret != nil && !$0.isPhone }.map(\.id)
            await withTaskGroup(of: (String, [AIShelf]?).self) { g in
                for id in ids { g.addTask { (id, try? await self.remote.call(id, "estante", timeout: 8).shelf) } }
                for await (id, l) in g { if let l { far[id] = l.compactMap { $0.model(AIHome(id: id, name: remote.name(id))) } } else { far[id] = nil } }
            }
            far = far.filter { ids.contains($0.key) }
        }
        fill()
    }
    private func fill() {
        var seen = Set<String>(), out: [AIModel] = []
        for m in near + far.keys.sorted().flatMap({ far[$0] ?? [] }) where seen.insert("\(m.name)|\(m.bytes)").inserted { out.append(m) }
        models.shelf = out
    }
    private nonisolated static func open(_ d: Data) -> (URL?, [AIModel], Data?) {
        var old = false
        guard let u = try? URL(resolvingBookmarkData: d, options: [.withoutUI], bookmarkDataIsStale: &old), FileManager.default.fileExists(atPath: u.path) else { return (nil, [], nil) }
        return (u, shelf(u), old ? try? u.bookmarkData() : nil)
    }
    nonisolated static func shelf(_ u: URL) -> [AIModel] { AIModels.look([u]).map { var m = $0; m.home = AIHome(id: AIHome.folder, name: u.lastPathComponent); return m } }

    func choose(_ u: URL?) {
        if let u { do { store.set(try u.bookmarkData(), forKey: Self.bookKey) } catch { problem = error.localizedDescription; return } } else { store.removeObject(forKey: Self.bookKey) }
        folder = u; near = []; fill(); Task { while looking { try? await Task.sleep(for: .milliseconds(200)) }; await look(now: true) }
    }

    // MARK: - Trazer para este Mac

    /// Pasta da cópia. O nome não deixa confundir com o que a pessoa baixou.
    static func inbox(_ m: AIModel) -> URL { AIFiles.models.appendingPathComponent("copia__" + m.name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: "__", with: "_") + "__" + ["MLX", "META", "GGUF"][m.mlx ? 0 : m.motor == .meta ? 1 : 2], isDirectory: true) }
    private nonisolated static let mark = "origem.txt"
    static let spare: Int64 = 15_000_000_000 // o que sempre fica livre no disco

    /// Uma cópia foi usada agora: é a última a sair quando faltar espaço.
    nonisolated static func touch(_ m: AIModel) { let u = m.file.deletingLastPathComponent().appendingPathComponent(mark); if FileManager.default.fileExists(atPath: u.path) { try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: u.path) } }

    /// Copia o modelo para este Mac e devolve a cópia. `say` conta o andamento.
    func bring(_ m: AIModel, say: @escaping @MainActor (String) -> Void) async throws -> AIModel {
        guard let home = m.home else { return m }
        let dir = Self.inbox(m); AIFiles.make(AIFiles.models); try await room(for: m, keep: dir); AIFiles.make(dir)
        try home.name.write(to: dir.appendingPathComponent(Self.mark), atomically: true, encoding: .utf8)
        let t0 = Date(), step: @Sendable (Int64, Int64) -> Void = { n, all in Task { @MainActor in say(Self.pace("Copiando \(m.name) para este Mac, só na primeira vez", n, all, t0)) } }
        if home.id == AIHome.folder { try await Self.copy(AIModels.files(m), to: dir, step) } else { try await fetch(m, home, dir, step) }
        let got = await Task.detached { AIModels.look([dir]) }.value
        guard let x = got.first(where: { $0.name == m.name && $0.bytes == m.bytes }) else { throw TaskError(.refused, "A cópia de \(m.name) chegou incompleta. Tente de novo.") }
        await models.rescan(); return x
    }
    static func pace(_ text: String, _ n: Int64, _ all: Int64, _ t0: Date) -> String {
        let t = Date().timeIntervalSince(t0), v = Double(n) / max(0.5, t), left = Double(all - n) / max(1, v)
        return "\(text): \(Formatters.gb(n)) de \(Formatters.gb(all))" + (t > 2 && n > 0 ? ", faltam \(left < 90 ? "\(Int(max(1, left))) s" : "\(Int((left / 60).rounded(.up))) min")" : "")
    }

    /// Espaço para a cópia. Só apaga cópias que ainda existem na origem, das usadas há mais tempo para as mais novas.
    private func room(for m: AIModel, keep dir: URL) async throws {
        let want = m.bytes + Self.spare - AIFiles.size(dir), known = Set((near + far.values.flatMap { $0 }).map { "\($0.name)|\($0.bytes)" }), using = AICluster.shared.isBusy ? AICluster.shared.model?.file.deletingLastPathComponent().path : nil
        func free() -> Int64 { (try? AIFiles.models.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? 0 }
        if free() >= want { return }
        let copies = models.list.filter { $0.home == nil && known.contains("\($0.name)|\($0.bytes)") }.compactMap { c -> (URL, Date, Int64)? in
            let d = c.file.deletingLastPathComponent(), at = (try? FileManager.default.attributesOfItem(atPath: d.appendingPathComponent(Self.mark).path))?[.modificationDate] as? Date
            return d.lastPathComponent.hasPrefix("copia__") && d != dir && d.path != using ? at.map { (d, $0, c.bytes) } : nil
        }.sorted { $0.1 < $1.1 }
        guard free() + copies.reduce(0, { $0 + $1.2 }) >= want else { throw TaskError(.refused, "Falta espaço neste Mac para a cópia de \(m.name): precisa de \(Formatters.gb(want)) livres e há \(Formatters.gb(free())).") }
        for c in copies { if free() >= want { break }; try? FileManager.default.removeItem(at: c.0) }
        await models.rescan(); guard free() >= want else { throw TaskError(.refused, "Falta espaço neste Mac para a cópia de \(m.name): precisa de \(Formatters.gb(want)) livres.") }
    }

    /// Copia sem passar pela memória de arquivos do macOS: um modelo grande tiraria de lá o que os programas abertos usam.
    nonisolated static func copy(_ files: [URL], to dir: URL, _ step: @escaping @Sendable (Int64, Int64) -> Void) async throws {
        let job = Task.detached(priority: .userInitiated) {
            let sizes = try files.map { try TaskLink.size(of: $0) }, all = sizes.reduce(0, +); var done: Int64 = 0, shown = Date.distantPast
            guard !files.isEmpty, all > 0 else { throw TaskError(.lost, "A pasta da rede não respondeu") }
            for (f, size) in zip(files, sizes) {
                let end = dir.appendingPathComponent(f.lastPathComponent), part = end.appendingPathExtension("parte")
                if (try? TaskLink.size(of: end)) == size { done += size; continue }
                try? FileManager.default.removeItem(at: part); guard FileManager.default.createFile(atPath: part.path, contents: nil, attributes: [.posixPermissions: 0o600]) else { throw TaskError(.refused, "Não consegui gravar em \(dir.lastPathComponent)") }
                defer { try? FileManager.default.removeItem(at: part) }
                let a = try FileHandle(forReadingFrom: f), b = try FileHandle(forWritingTo: part); defer { try? a.close(); try? b.close() }
                _ = fcntl(a.fileDescriptor, F_NOCACHE, 1); _ = fcntl(b.fileDescriptor, F_NOCACHE, 1); var n: Int64 = 0
                while true {
                    try Task.checkCancellation()
                    guard let d = try autoreleasepool(invoking: { try a.read(upToCount: 8_388_608) }), !d.isEmpty else { break }
                    try b.write(contentsOf: d); n += Int64(d.count); done += Int64(d.count); if Date().timeIntervalSince(shown) > 0.5 { shown = Date(); step(done, all) }
                }
                guard n == size else { throw TaskError(.lost, "A cópia parou no meio. Tente de novo.") }
                try b.synchronize(); try? FileManager.default.removeItem(at: end); try FileManager.default.moveItem(at: part, to: end)
            }
        }
        try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
    }

    /// Guarda um modelo deste Mac na pasta da rede, para os outros usarem.
    func put(_ m: AIModel) {
        guard m.home == nil, let folder, putting == nil else { return }; let name = Self.inbox(m).lastPathComponent.replacingOccurrences(of: "copia__", with: ""), dir = folder.appendingPathComponent(name.components(separatedBy: "__")[0], isDirectory: true), t0 = Date(); problem = nil; busy = "Preparando a cópia"
        putting = Task {
            do {
                let free = (try? folder.resourceValues(forKeys: [.volumeAvailableCapacityKey]))?.volumeAvailableCapacity.map(Int64.init) ?? .max
                guard free > m.bytes + 2_000_000_000 else { throw TaskError(.refused, "Falta espaço na pasta da rede: precisa de \(Formatters.gb(m.bytes + 2_000_000_000)) livres") }
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                try await Self.copy(AIModels.files(m), to: dir) { n, all in Task { @MainActor in if self.putting != nil { self.busy = Self.pace("Copiando \(m.name) para a pasta da rede", n, all, t0) } } }
            } catch { if !Task.isCancelled { problem = error.localizedDescription } }
            putting = nil; busy = nil; await look(now: true)
        }
    }
    func stop() { putting?.cancel() }

    // MARK: - Entre os Macs

    /// O que este Mac mostra aos outros do cluster.
    func offer() -> [AIShelf] { joins ? models.list.filter { $0.home == nil }.map(AIShelf.init) : [] }

    /// Manda um modelo daqui. Quem pede diz quais arquivos ainda não tem; a assinatura vai depois de cada um.
    func hand(_ tag: String, _ link: TaskLink) async throws {
        guard joins else { throw TaskError(.refused, "Este Mac não está mostrando os modelos dele") }
        guard let m = models.list.first(where: { $0.home == nil && AIShelf.tag($0.id) == tag }) else { throw TaskError(.refused, "Este modelo não está mais neste Mac") }
        let list = AIModels.files(m), sizes = try list.map { AIShelf.File(name: $0.lastPathComponent, size: try TaskLink.size(of: $0)) }
        try await link.send(json: TaskWire.Reply(files: sizes))
        let want = Set((try await link.receive(TaskWire.Reply.self, timeout: 60).text ?? "").split(separator: "\n").map(String.init))
        for (u, f) in zip(list, sizes) where want.contains(f.name) { let sha = try await link.sendFile(u, size: f.size); try await link.send(json: TaskWire.Reply(text: sha)) }
        _ = try? await link.receive(1, timeout: 30)
    }

    private func fetch(_ m: AIModel, _ home: AIHome, _ dir: URL, _ step: @escaping @Sendable (Int64, Int64) -> Void) async throws {
        let link = try await remote.open(home.id, "pegar", job: m.file.deletingLastPathComponent().lastPathComponent); defer { link.close() }
        try await withTaskCancellationHandler {
            let r = try await link.receive(TaskWire.Reply.self, timeout: 60); guard r.ok, let list = r.files else { throw TaskError(.refused, "\(home.name): \(r.error ?? "não mandou o modelo")") }
            guard AIShelf.isSafe(list, m) else { throw TaskError(.refused, "\(home.name) mandou uma lista de arquivos inválida") }
            func has(_ f: AIShelf.File) -> Bool { (try? TaskLink.size(of: dir.appendingPathComponent(f.name))) == f.size }
            let missing = list.filter { !has($0) }, all = missing.reduce(Int64(0)) { $0 + $1.size }; var before: Int64 = 0
            try await link.send(json: TaskWire.Reply(text: missing.map(\.name).joined(separator: "\n")))
            for f in missing {
                let end = dir.appendingPathComponent(f.name), part = end.appendingPathExtension("parte"), base = before; defer { try? FileManager.default.removeItem(at: part) }
                let sha = try await link.receiveFile(to: part, size: f.size) { n in step(base + n, all) }, said = try await link.receive(TaskWire.Reply.self, timeout: 60).text
                guard sha == said else { throw TaskError(.refused, "O modelo chegou com erro. Tente de novo.") }
                try? FileManager.default.removeItem(at: end); try FileManager.default.moveItem(at: part, to: end); before += f.size
            }
        } onCancel: { link.close() }
        try Task.checkCancellation()
    }
}

extension AIShelf {
    init(_ m: AIModel) { self.init(id: Self.tag(m.id), name: m.name, bytes: m.bytes, arch: m.arch, talk: [m.talk.full, m.talk.near, m.talk.span], aside: m.aside, mlx: m.mlx, size: m.size, pte: m.motor == .meta ? true : nil) }
    /// O modelo do outro Mac, com um endereço que não existe aqui: a pasta é a identificação que ele entende.
    func model(_ home: AIHome) -> AIModel? {
        guard Self.plain(name), !name.contains("__"), id.count == 16, id.allSatisfy(\.isHexDigit), bytes > 0, size.count < 20, talk.count == 3, talk.allSatisfy({ (0...1 << 40).contains($0) }) else { return nil }
        return AIModel(file: URL(fileURLWithPath: "/outro-mac/\(home.id)/\(id)/\(pte == true ? "model.pte" : mlx ? "config.json" : name + ".gguf")"), name: name, bytes: bytes, arch: arch, talk: AITalk(full: talk[0], near: talk[1], span: talk[2]), aside: aside, size: size, home: home)
    }
    /// O outro Mac só pode mandar os arquivos do modelo que ele mostrou: nada vira caminho sem passar por isto.
    static func isSafe(_ l: [File], _ m: AIModel) -> Bool {
        let ok = l.allSatisfy { f in let e = (f.name as NSString).pathExtension.lowercased(); return plain(f.name) && f.size >= 0 && f.size < 400_000_000_000 && (m.mlx ? MLXJoin.kinds.contains(e) : m.motor == .meta ? e == "pte" : e == "gguf" && f.name.hasPrefix(m.name)) }
        return ok && (1...400).contains(l.count) && Set(l.map(\.name)).count == l.count && l.filter { m.mlx ? $0.name.hasSuffix(".safetensors") : true }.reduce(Int64(0)) { $0 + $1.size } == m.bytes
    }
}
