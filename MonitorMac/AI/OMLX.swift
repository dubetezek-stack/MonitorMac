import Foundation
import CryptoKit

/// oMLX (omlx.ai, licença Apache 2.0): o motor para modelos MLX, em um Mac ou dividido em dois.
/// Baixado do site oficial quando a pessoa pede. Versão e conferência fixas, como no outro motor.
@MainActor
final class OMLX: ObservableObject {
    static let shared = OMLX()
    enum Stage: Equatable { case idle, downloading(Double), checking, opening, failed(String) }
    @Published private(set) var stage = Stage.idle
    @Published private(set) var ready = OMLX.installed
    @Published private(set) var kept: Int64 = 0 // leituras guardadas no disco
    private var work: Task<Void, Never>?
    var isBusy: Bool { switch stage { case .idle, .failed: return false; default: return true } }

    nonisolated static let version = "0.8.9"
    nonisolated static let home = URL(string: "https://github.com/jundot/omlx")!
    /// O pacote certo para o macOS deste Mac. Antes do 15 não existe.
    nonisolated static var package: AIDownloadFile? {
        switch ProcessInfo.processInfo.operatingSystemVersion.majorVersion {
        case ..<15: return nil
        case ..<26: return .init(path: "oMLX-0.8.9-macos15-sequoia.dmg", bytes: 393_522_131, sha: "9ba54443d82b6180d3396eb689c098b026a9b15b1eb599d884a0698dd8b8f412")
        default: return .init(path: "oMLX-0.8.9-macos26-27.dmg", bytes: 405_651_272, sha: "a8d48a76ebf0253cea0bbca61ebe8d3c39af0c19877b63ffca7676080a6264f9")
        }
    }

    /// Vocabulário público da OpenAI, que o gpt-oss pede. O motor tentaria baixar sozinho, mas roda sem internet.
    nonisolated static let words = AIDownloadFile(path: "https://openaipublic.blob.core.windows.net/encodings/o200k_base.tiktoken", bytes: 3_613_922, sha: "446a9538cb6c348e3516120d7c08b09f57c36495e2acfffe59a5bf8b0cfb1a2d")
    nonisolated static let folder: URL = {
        #if DEBUG
        if let t = ProcessInfo.processInfo.environment["OMLX_TESTE"] { return URL(fileURLWithPath: t, isDirectory: true) }
        #endif
        return AIFiles.folder.appendingPathComponent("omlx", isDirectory: true)
    }()
    nonisolated static var engine: URL { folder.appendingPathComponent(version, isDirectory: true) }
    /// Só aqui o motor pode gravar: ajustes, leituras guardadas e arquivos dele mesmo.
    nonisolated static var desk: URL { folder.appendingPathComponent("trabalho", isDirectory: true) }
    nonisolated static var kepts: URL { desk.appendingPathComponent("base/cache", isDirectory: true) }
    nonisolated static var python: URL { engine.appendingPathComponent("Python/cpython-3.11/bin/python3") }
    nonisolated static var installed: Bool { FileManager.default.isExecutableFile(atPath: python.path) && FileManager.default.fileExists(atPath: engine.appendingPathComponent("vocabulario/o200k_base.tiktoken").path) }

    func look() { ready = Self.installed; Task { kept = await Task.detached { AIFiles.size(Self.kepts) }.value } }

    // MARK: - Instalar

    func install() {
        guard !isBusy, let f = Self.package, let sha = f.sha else { return }
        stage = .downloading(0)
        work = Task {
            do {
                AIFiles.make(Self.folder); let dmg = Self.folder.appendingPathComponent(f.path), here = { (try? TaskLink.size(of: dmg)) ?? 0 }
                let free = (try? Self.folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? 0
                guard free > 12_000_000_000 else { throw TaskError(.refused, "Falta espaço em disco: precisa de \(Formatters.gb(12_000_000_000)) livres") }
                let (w, res) = try await URLSession.shared.data(from: URL(string: Self.words.path)!)
                guard (res as? HTTPURLResponse)?.statusCode == 200, SHA256.hash(data: w).map({ String(format: "%02x", $0) }).joined() == Self.words.sha else { throw TaskError(.refused, "o vocabulário chegou diferente do original") }
                let url = Self.home.appendingPathComponent("releases/download/v\(Self.version)/\(f.path)"); var tries = 0
                while here() < f.bytes {
                    do { try await HTTPFile(dmg).get(url, from: here(), total: f.bytes) { [weak self] n, _ in Task { @MainActor in if case .downloading = self?.stage { self?.stage = .downloading(Double(n) / Double(f.bytes)) } } }; tries = 0 }
                    catch { try Task.checkCancellation(); tries += 1; if tries > 5 { throw error }; try await Task.sleep(for: .seconds(Double(tries) * 2)) }
                }
                stage = .checking
                guard try await Task.detached(operation: { try TaskLink.sha256(of: dmg) }).value == sha else { try? FileManager.default.removeItem(at: dmg); throw TaskError(.refused, "o arquivo chegou diferente do original") }
                try Task.checkCancellation(); stage = .opening
                try await Task.detached { try Self.unpack(dmg, words: w); try MLXPart.prepare() }.value
                try? FileManager.default.removeItem(at: dmg); stage = .idle
            } catch { stage = Task.isCancelled ? .idle : .failed("A instalação parou: \(error.localizedDescription)") }
            look()
        }
    }
    func cancel() { work?.cancel() }

    /// Tira do pacote só o motor; o aplicativo oMLX não é instalado.
    nonisolated private static func unpack(_ dmg: URL, words: Data) throws {
        let fm = FileManager.default, disk = fm.temporaryDirectory.appendingPathComponent("omlx-\(UUID().uuidString)"), new = folder.appendingPathComponent("novo", isDirectory: true)
        try fm.createDirectory(at: disk, withIntermediateDirectories: true); defer { try? fm.removeItem(at: disk) }
        func run(_ args: [String]) throws { let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil"); p.arguments = args; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice; try p.run(); p.waitUntilExit(); if p.terminationStatus != 0 { throw TaskError(.worker, "o pacote não abriu") } }
        try run(["attach", "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", disk.path, dmg.path]); defer { try? run(["detach", "-force", disk.path]) }
        try? fm.removeItem(at: new); try fm.createDirectory(at: new, withIntermediateDirectories: true)
        for n in ["Python", "omlx", "omlx_web"] { try fm.copyItem(at: disk.appendingPathComponent("oMLX.app/Contents/Resources/" + n), to: new.appendingPathComponent(n)) }
        let v = new.appendingPathComponent("vocabulario"); try fm.createDirectory(at: v, withIntermediateDirectories: true); try words.write(to: v.appendingPathComponent("o200k_base.tiktoken"))
        try? fm.removeItem(at: engine); try fm.moveItem(at: new, to: engine)
        // versões antigas deste mesmo motor
        for u in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] where u.lastPathComponent.wholeMatch(of: /\d+\.\d+\.\d+/) != nil && u.lastPathComponent != version { try? fm.removeItem(at: u) }
    }

    func remove() { guard !isBusy else { return }; try? FileManager.default.removeItem(at: Self.folder); look() }
    func forget() { try? FileManager.default.removeItem(at: Self.kepts); look() }

    // MARK: - Ligar

    /// Deixa na mesa do motor um atalho para o modelo e os ajustes, e devolve como abrir o programa.
    nonisolated static func setup(_ m: AIModel, context: Int, most: Int64, port: UInt16, key: String) throws -> (args: [String], env: [String: String], read: [URL]) {
        let fm = FileManager.default, base = desk.appendingPathComponent("base", isDirectory: true), list = desk.appendingPathComponent("modelos", isDirectory: true), home = desk.appendingPathComponent("casa", isDirectory: true), dir = m.file.deletingLastPathComponent()
        try? fm.removeItem(at: list); for u in [desk, base, list, home] { AIFiles.make(u) }
        try fm.createSymbolicLink(at: list.appendingPathComponent(m.name), withDestinationURL: dir)
        // Página da internet não fala com ele. A GPU volta a descansar um minuto depois da última resposta.
        let set: [String: Any] = ["version": "1.0", "server": ["cors_origins": ["http://localhost"], "gpu_keep_warm_idle_window": 60], "sampling": ["max_context_window_policy": context]]
        let file = base.appendingPathComponent("settings.json"); try? fm.removeItem(at: file)
        fm.createFile(atPath: file.path, contents: try JSONSerialization.data(withJSONObject: set), attributes: [.posixPermissions: 0o600])
        let free = (try? desk.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? 0
        let keep = free > 30_000_000_000 ? ["--paged-ssd-cache-dir", kepts.path, "--paged-ssd-cache-max-size", "10GB"] : ["--no-cache"]
        let args = ["-m", "omlx.cli", "serve", "--model-dir", list.path, "--host", "127.0.0.1", "--port", "\(port)", "--headless", "--no-hf-cache", "--base-path", base.path, "--memory-guard-gb", String(format: "%.1f", Double(most) / 1_073_741_824)] + keep
        let lib = engine.appendingPathComponent("Python/framework-mlx-base/lib/python3.11/site-packages").path
        // a chave vai pelo ambiente: na linha de comando, qualquer programa do Mac a veria
        let env = ["OMLX_API_KEY": key, "OMLX_USAGE_HISTORY": "false", "HOME": home.path, "PYTHONHOME": engine.appendingPathComponent("Python/cpython-3.11").path, "PYTHONPATH": engine.path + ":" + lib, "PYTHONNOUSERSITE": "1", "PYTHONPYCACHEPREFIX": desk.appendingPathComponent("pyc").path, "HF_HUB_OFFLINE": "1", "TIKTOKEN_ENCODINGS_BASE": engine.appendingPathComponent("vocabulario").path]
        return (args, env, [dir])
    }

    /// O formato de conversa que veio com o modelo. A extensão do editor lê nele os níveis de esforço.
    nonisolated static func format(_ m: AIModel) -> String {
        let dir = m.file.deletingLastPathComponent(); if let t = try? String(contentsOf: dir.appendingPathComponent("chat_template.jinja"), encoding: .utf8) { return t }
        guard let d = try? Data(contentsOf: dir.appendingPathComponent("tokenizer_config.json")), let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return "" }
        return o["chat_template"] as? String ?? ((o["chat_template"] as? [[String: Any]])?.first { $0["name"] as? String == "default" }?["template"] as? String) ?? ""
    }
}

/// O oMLX só diz a velocidade no fim. Aqui ela é medida durante a resposta, no mesmo formato do outro motor.
struct OMLXPace {
    private var n = 0, first: Date?, last = Date()
    mutating func add(_ line: String, now: Date = Date()) -> String {
        guard var o = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] else { return line }
        let d = ((o["choices"] as? [[String: Any]])?.first?["delta"] as? [String: Any]) ?? [:]
        // O pedido de ferramenta chega inteiro no fim: sozinho, não diz quando a escrita começou.
        let said = ["content", "reasoning_content"].contains { (d[$0] as? String)?.isEmpty == false }, ended = (o["choices"] as? [[String: Any]])?.first?["finish_reason"] is String; var told: Double?
        if said || d["tool_calls"] is [Any] { if said, first == nil { first = now }; last = now; n += 1 } else if ended { last = now }
        if let u = o["usage"] as? [String: Any], let k = u["completion_tokens"] as? Int { n = k; told = (u["generation_tokens_per_second"] as? Double).flatMap { $0 > 0 ? $0 : nil } }
        guard n > 2, let v = told ?? first.flatMap({ last > $0 ? Double(n - 1) / last.timeIntervalSince($0) : nil }) else { return line }
        o["timings"] = ["predicted_n": n, "predicted_per_second": v]
        return (try? JSONSerialization.data(withJSONObject: o)).map { String(decoding: $0, as: UTF8.self) } ?? line
    }
}
