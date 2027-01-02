import Foundation

/// Cada motor abre um formato de modelo. O app escolhe pelo arquivo.
enum AIMotor: String {
    case llama = "llama.cpp", mlx = "oMLX", meta = "Meta"
    init(_ path: String) { switch (path as NSString).pathExtension.lowercased() { case "gguf": self = .llama; case "pte": self = .meta; default: self = .mlx } }
    /// Instalado neste Mac e pronto para abrir um modelo.
    @MainActor var ready: Bool { switch self { case .llama: return AIFiles.engineVersion != nil; case .mlx: return OMLX.shared.ready; case .meta: return MetaMotor.shared.ready && MetaMotor.fits } }
}

/// Motor da Meta (muse-inference, licença Apache 2.0): abre o Muse 1.5 no formato .pte, em um Mac só.
/// Montado aqui quando a pessoa pede: um Python próprio e a lista fechada de peças em MotorMeta/pecas.json, com a assinatura de cada uma. Nada do Python do Mac é usado nem mudado.
@MainActor
final class MetaMotor: ObservableObject {
    static let shared = MetaMotor()
    @Published private(set) var stage = OMLX.Stage.idle
    @Published private(set) var ready = MetaMotor.installed
    private var work: Task<Void, Never>?
    var isBusy: Bool { switch stage { case .idle, .failed: return false; default: return true } }

    nonisolated static let version = "0.1.0rc8"
    nonisolated static let home = URL(string: "https://github.com/meta-models/muse-inference")!
    nonisolated static let source = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/MotorMeta", isDirectory: true)
    /// O motor usa funções da GPU que chegaram no macOS 26.2.
    nonisolated static var fits: Bool { ProcessInfo.processInfo.isOperatingSystemAtLeast(.init(majorVersion: 26, minorVersion: 2, patchVersion: 0)) }
    nonisolated static let folder: URL = {
        #if DEBUG
        if let t = ProcessInfo.processInfo.environment["META_TESTE"] { return URL(fileURLWithPath: t, isDirectory: true) }
        #endif
        return AIFiles.folder.appendingPathComponent("meta", isDirectory: true)
    }()
    nonisolated static var engine: URL { folder.appendingPathComponent(version, isDirectory: true) }
    /// Só aqui o motor pode gravar.
    nonisolated static var desk: URL { folder.appendingPathComponent("trabalho", isDirectory: true) }
    nonisolated static let python = "python/bin/python3.12"
    private nonisolated static var packs: URL { engine.appendingPathComponent("pacotes/muse_inference", isDirectory: true) }
    nonisolated static var installed: Bool { [engine.appendingPathComponent(python), packs.appendingPathComponent("_native/muse_glimmer_batching_worker")].allSatisfy { FileManager.default.isExecutableFile(atPath: $0.path) } }

    struct Piece: Decodable, Sendable {
        var url: URL, bytes: Int64, sha: String
        var name: String { url.lastPathComponent }
        var isSafe: Bool { url.scheme == "https" && AIShelf.plain(name) && bytes > 0 && sha.count == 64 }
    }
    nonisolated static let pieces: [Piece] = {
        guard let d = try? Data(contentsOf: source.appendingPathComponent("pecas.json")), let l = try? JSONDecoder().decode([Piece].self, from: d), l.allSatisfy(\.isSafe), Set(l.map(\.name)).count == l.count else { return [] }; return l
    }()
    nonisolated static var bytes: Int64 { pieces.reduce(0) { $0 + $1.bytes } }

    func look() { ready = Self.installed }

    // MARK: - Instalar

    func install() {
        guard !isBusy, Self.fits, !Self.pieces.isEmpty else { return }
        stage = .downloading(0)
        work = Task {
            do {
                let box = Self.folder.appendingPathComponent("pecas", isDirectory: true); AIFiles.make(Self.folder); AIFiles.make(box); var before: Int64 = 0
                let free = (try? box.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? 0
                guard free > 5_000_000_000 else { throw TaskError(.refused, "Falta espaço em disco: precisa de \(Formatters.gb(5_000_000_000)) livres") }
                for p in Self.pieces {
                    let end = box.appendingPathComponent(p.name), base = before; func here() -> Int64 { (try? TaskLink.size(of: end)) ?? 0 }; var tries = 0
                    while here() < p.bytes {
                        do { try await HTTPFile(end).get(p.url, from: here(), total: p.bytes) { [weak self] n, _ in Task { @MainActor in if case .downloading = self?.stage { self?.stage = .downloading(Double(base + n) / Double(max(1, Self.bytes))) } } }; tries = 0 }
                        catch { try Task.checkCancellation(); tries += 1; if tries > 5 { throw error }; try await Task.sleep(for: .seconds(Double(tries) * 2)) }
                    }
                    guard try await Task.detached(operation: { try TaskLink.sha256(of: end) }).value == p.sha else { try? FileManager.default.removeItem(at: end); throw TaskError(.refused, "uma peça chegou diferente da original") }
                    try Task.checkCancellation(); before += p.bytes; stage = .downloading(Double(before) / Double(max(1, Self.bytes)))
                }
                stage = .opening; try await Task.detached { try Self.build(box) }.value
                try? FileManager.default.removeItem(at: box); stage = .idle
            } catch { stage = Task.isCancelled ? .idle : .failed("A instalação parou: \(error.localizedDescription)") }
            look()
        }
    }
    func cancel() { work?.cancel() }
    func remove() { guard !isBusy else { return }; try? FileManager.default.removeItem(at: Self.folder); look() }

    /// Abre o Python e põe as peças nele, sem internet: só entra o que já foi conferido.
    private nonisolated static func build(_ box: URL) throws {
        let fm = FileManager.default, new = folder.appendingPathComponent("novo", isDirectory: true), all = pieces.map { box.appendingPathComponent($0.name) }
        try? fm.removeItem(at: new); try fm.createDirectory(at: new, withIntermediateDirectories: true); defer { try? fm.removeItem(at: new) }
        func run(_ tool: String, _ args: [String]) throws {
            let p = Process(), out = Pipe(); p.executableURL = URL(fileURLWithPath: tool); p.arguments = args; p.environment = ["PATH": "/usr/bin:/bin", "HOME": new.path, "TMPDIR": fm.temporaryDirectory.path]; p.currentDirectoryURL = new
            p.standardInput = FileHandle.nullDevice; p.standardOutput = out; p.standardError = out; try p.run(); let d = out.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
            guard p.terminationStatus == 0 else { throw TaskError(.worker, "o motor não montou: \(String(decoding: d, as: UTF8.self).suffix(200))") }
        }
        guard let base = all.first(where: { $0.pathExtension == "gz" }) else { throw TaskError(.worker, "falta o Python") }
        try run("/usr/bin/tar", ["-xzf", base.path, "-C", new.path])
        try run(new.appendingPathComponent(python).path, ["-I", "-m", "pip", "--isolated", "install", "--no-index", "--no-deps", "--no-compile", "--no-cache-dir", "--disable-pip-version-check", "-q", "--target", new.appendingPathComponent("pacotes").path] + all.filter { $0.pathExtension == "whl" }.map(\.path))
        try? fm.removeItem(at: engine); try fm.moveItem(at: new, to: engine)
        for u in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] where u.lastPathComponent.first?.isNumber == true && u.lastPathComponent != version { try? fm.removeItem(at: u) } // versões antigas
    }

    // MARK: - Ligar

    nonisolated static func setup(_ m: AIModel, context: Int, talks: Int, port: UInt16, key: String) -> (args: [String], env: [String: String], read: [URL]) {
        let home = desk.appendingPathComponent("casa", isDirectory: true); for u in [desk, home] { AIFiles.make(u) }
        // a chave vai pelo ambiente: na linha de comando, qualquer programa do Mac a veria
        let env = ["MM_KEY": key, "HOME": home.path, "PYTHONPATH": engine.appendingPathComponent("pacotes").path, "PYTHONNOUSERSITE": "1", "PYTHONPYCACHEPREFIX": desk.appendingPathComponent("pyc").path, "HF_HUB_OFFLINE": "1", "HF_HUB_DISABLE_TELEMETRY": "1", "TOKENIZERS_PARALLELISM": "false"]
        return ([source.appendingPathComponent("servidor.py").path, m.file.path, "\(port)", "\(context)", "\(talks)"], env, [m.file.deletingLastPathComponent(), source])
    }

    /// O formato de conversa do Muse 1.5. A extensão do editor lê nele os níveis de esforço.
    nonisolated static var format: String { (try? String(contentsOf: packs.appendingPathComponent("tokenizers/glimmer_1_5/chat_template.jinja"), encoding: .utf8)) ?? "" }
}
