import Foundation
import CryptoKit

struct AIModel: Identifiable, Equatable {
    var id: String { file.path }
    let file: URL // o primeiro pedaço
    let name: String
    let bytes: Int64
    let arch: String
    var talk = AITalk.unknown
    var ours: Bool { file.path.hasPrefix(AIFiles.models.path) }
}

/// Memória que a conversa ocupa: cada modelo guarda uma quantidade por palavra lida.
struct AITalk: Codable, Equatable {
    var full: Int64 // bytes por token, na conversa inteira
    var near: Int64 = 0 // bytes por token nas camadas que só olham o trecho final
    var span: Int64 = 0 // tamanho desse trecho
    static let unknown = AITalk(full: 150_000)
    func bytes(_ context: Int) -> Int64 { full * Int64(context) + near * min(Int64(context), span * 2 + 512) }

    init(full: Int64, near: Int64 = 0, span: Int64 = 0) { self.full = full; self.near = near; self.span = span }
    init(_ arch: String, _ m: [String: [Any]]) {
        func n(_ k: String) -> [Int64] { (m[arch + "." + k] ?? []).compactMap { $0 as? Int64 } }
        func flags(_ k: String) -> [Bool]? { (m[arch + "." + k] as? [Bool]).flatMap { $0.isEmpty ? nil : $0 } }
        guard let layers = n("block_count").first, (1...2000).contains(layers), let heads = n("attention.head_count").first, heads > 0 else { self = .unknown; return }
        let kv = n("attention.head_count_kv"), wide = n("attention.key_length").first ?? (n("embedding_length").first ?? 0) / heads, thin = n("attention.key_length_swa").first ?? wide
        let slides = flags("attention.sliding_window_pattern"), skips = flags("attention.recurrent_layers"), every = n("full_attention_interval").first ?? 0
        var a: Int64 = 0, b: Int64 = 0
        for i in 0..<Int(layers) {
            if let s = skips { if i < s.count, s[i] { continue } } else if every > 1, (i + 1) % Int(every) != 0 { continue } // camadas sem memória por palavra
            let h = min(kv.isEmpty ? heads : i < kv.count ? kv[i] : kv[kv.count - 1], 1024)
            // chave e valor, 2 bytes cada número
            if slides.map({ i < $0.count && $0[i] }) ?? (arch == "gpt-oss" && i % 2 == 0) { b += h * min(thin, 8192) * 4 } else { a += h * min(wide, 8192) * 4 }
        }
        if !n("attention.indexer.head_count").isEmpty { a += a / 4 } // índice de atenção do Qwen4
        self = a + b > 0 ? AITalk(full: a, near: b, span: min(n("attention.sliding_window").first ?? 0, 1 << 20)) : .unknown
    }
}

/// Lê os dados do começo de um arquivo GGUF. O arquivo vem da internet: qualquer coisa fora do lugar encerra a leitura.
struct GGUFHead {
    private let d: [UInt8]
    private var at = 24
    init(_ x: Data) { d = [UInt8](x) }
    private struct End: Error {}
    private mutating func number(_ n: Int) throws -> UInt64 { guard n <= d.count - at else { throw End() }; defer { at += n }; return d[at..<(at + n)].reversed().reduce(0) { $0 << 8 | UInt64($1) } }
    private mutating func text() throws -> String { let n = try number(8); guard n <= UInt64(d.count - at) else { throw End() }; defer { at += Int(n) }; return String(decoding: d[at..<(at + Int(n))], as: UTF8.self) }
    private mutating func value(_ t: UInt64) throws -> Any {
        switch t {
        case 0: return Int64(try number(1)); case 1: return Int64(Int8(truncatingIfNeeded: try number(1)))
        case 2: return Int64(try number(2)); case 3: return Int64(Int16(truncatingIfNeeded: try number(2)))
        case 4: return Int64(try number(4)); case 5: return Int64(Int32(truncatingIfNeeded: try number(4)))
        case 6: return Double(Float(bitPattern: UInt32(try number(4)))); case 7: return try number(1) != 0
        case 8: return try text(); case 10, 11: return Int64(truncatingIfNeeded: try number(8)); case 12: return Double(bitPattern: try number(8))
        default: throw End()
        }
    }
    mutating func read() -> [String: [Any]] {
        var out: [String: [Any]] = [:]; guard d.count > 24 else { return out }
        do {
            while out.count < 500 {
                let k = try text(), t = try number(4); if k.hasPrefix("tokenizer") { break }
                if t == 9 { let e = try number(4), n = try number(8); guard n < 65536 else { break }; var l: [Any] = []; for _ in 0..<n { l.append(try value(e)) }; out[k] = l } else { out[k] = [try value(t)] }
            }
        } catch {}
        return out
    }
}

struct AIDownloadFile: Codable, Equatable { let path: String; let bytes: Int64; let sha: String? }

/// Um modelo para baixar da Hugging Face.
struct AIOffer: Codable, Identifiable, Equatable {
    var id: String { repo + files[0].path }
    let repo: String
    let revision: String
    let name: String
    var note = ""
    var use = ""
    var talk = AITalk.unknown
    let files: [AIDownloadFile]
    var bytes: Int64 { files.reduce(0) { $0 + $1.bytes } }

    static func q4(_ repo: String, _ rev: String, _ file: String, _ bytes: Int64, _ sha: String, name: String, use: String, note: String, _ talk: AITalk) -> AIOffer { AIOffer(repo: repo, revision: rev, name: name, note: note, use: use, talk: talk, files: [.init(path: file, bytes: bytes, sha: sha)]) }
    static let coding = "Para programar", general = "Para conversar e escrever"
    static let picks = [
        AIOffer(repo: "unsloth/Qwen4-35B-A3B-GGUF", revision: "e1bd2361e113c6445bcacb4f1f9c8b99e46a2dda", name: "Qwen4 35B", note: "O mais capaz da lista e rápido mesmo dividido entre Macs.", use: coding, talk: AITalk(full: 25_600), files: [
            .init(path: "UD-Q4_K_M/Qwen4-35B-A3B-UD-Q4_K_M-00001-of-00002.gguf", bytes: 23_664_328_800, sha: "d37d19099ff3c2eebc58c0bea9e0919fb4a1a4697d61e6081660762489b5f433"),
            .init(path: "UD-Q4_K_M/Qwen4-35B-A3B-UD-Q4_K_M-00002-of-00002.gguf", bytes: 11_520_258_240, sha: "419b93856e79a6f2338160d98d3b6b75042c57786af92c3010405b7b808dc4b4")]),
        q4("unsloth/Qwen3-Coder-30B-A3B-Instruct-GGUF", "b17cb02dd882d5b6ab62fc777ad2995f19668350", "Qwen3-Coder-30B-A3B-Instruct-Q4_K_M.gguf", 18_556_689_568, "fadc3e5f8d42bf7e894a785b05082e47daee4df26680389817e2093056f088ad", name: "Qwen3 Coder 30B", use: coding, note: "Feito para código. Do tipo MoE: responde rápido dividido.", AITalk(full: 98_304)),
        q4("unsloth/Devstral-Small-2-24B-Instruct-2512-GGUF", "6e458b8add42681bfd023de5eab93637694aaf82", "Devstral-Small-2-24B-Instruct-2512-Q4_K_M.gguf", 14_334_446_752, "d14ba9edee1bb4c4996a726deb81e49ae81800a3216f0774634238c380aee496", name: "Devstral Small 2 24B", use: coding, note: "Da Mistral, feito para agentes que editam código. Mais lento.", AITalk(full: 163_840)),
        q4("unsloth/gpt-oss-20b-GGUF", "d449b42d93e1c2c7bda5312f5c25c8fb91dfa9b4", "gpt-oss-20b-Q4_K_M.gguf", 11_624_759_488, "c27536640e410032865dc68781d80a08b98f8db5e93575919af8ccc0568aeb4f", name: "gpt-oss 20B", use: coding, note: "Da OpenAI. Do tipo MoE, rápido em um Mac só.", AITalk(full: 24_576, near: 24_576, span: 128)),
        q4("Qwen/Qwen2.5-Coder-14B-Instruct-GGUF", "d0a692ef765eefbf2fabb130b3cb2e8917e3d225", "qwen2.5-coder-14b-instruct-q4_k_m.gguf", 8_988_110_272, "c1e659736d89ac1065fb495330fb824d94001974a4bfa78e7270e43476a8d940", name: "Qwen2.5 Coder 14B, versão leve", use: coding, note: "O mesmo 14B, com metade da memória da versão Q8.", AITalk(full: 196_608)),
        q4("unsloth/Qwen3.8-27B-GGUF", "4af51b3542f775b0a8e4b310bfb3f17e01c306c9", "Qwen3.8-27B-UD-Q4_K_M.gguf", 16_564_259_744, "1bce504dfecd84153666928a41d8a66706f0158d3a317bc5196b72819d7dc529", name: "Qwen3.8 27B", use: general, note: "Modelo inteiro, sem MoE: mais lento quando dividido.", AITalk(full: 65_536)),
        q4("unsloth/gemma-4-26B-A4B-it-GGUF", "c099eb48e663fd284577b04978a94ffccb261841", "gemma-4-26B-A4B-it-UD-Q4_K_M.gguf", 16_947_541_728, "f2c28b3dc4776931ac6f879e11f203dec637ea0f14267a86ec8f6165f63f293f", name: "Gemma 4 26B", use: general, note: "Do Google. Do tipo MoE: responde rápido dividido.", AITalk(full: 20_480, near: 204_800, span: 1024)),
        q4("unsloth/gemma-4-12b-it-GGUF", "fc034cfff751157913579611efad8462ac1be606", "gemma-4-12b-it-Q4_K_M.gguf", 7_121_861_440, "0a270ec9fe6b34f4a0d33992b6135117b484ebc4766ab76b51d4ae8c457e4c42", name: "Gemma 4 12B", use: general, note: "Do Google. Leve.", AITalk(full: 16_384, near: 327_680, span: 1024)),
        q4("unsloth/Qwen3.5-9B-GGUF", "3885219b6810b007914f3a7950a8d1b469d598a5", "Qwen3.5-9B-Q4_K_M.gguf", 5_680_522_464, "03b74727a860a56338e042c4420bb3f04b2fec5734175f4cb9fa853daf52b7e8", name: "Qwen3.5 9B", use: general, note: "O mais leve da lista.", AITalk(full: 32_768)),
    ]
    /// Página do modelo na internet
    var page: URL { URL(string: "https://huggingface.co/" + repo)! }
    /// Onde fica neste Mac
    var folder: URL { AIFiles.models.appendingPathComponent(repo.replacingOccurrences(of: "/", with: "__") + "__" + name.replacingOccurrences(of: "/", with: "-"), isDirectory: true) }
    /// Nome com que aparece em Meus modelos
    var stem: String { (files[0].path.split(separator: "/").last.map(String.init) ?? "").replacingOccurrences(of: #"-\d{5}-of-\d{5}\.gguf$|\.gguf$"#, with: "", options: .regularExpression) }

    /// Link colado da Hugging Face: o repositório e, se for o caso, o arquivo.
    static func link(_ s: String) -> (repo: String, file: String?)? {
        guard let m = s.firstMatch(of: /(?:huggingface\.co|hf\.co)\/([\w.-]+\/[\w.-]+)(?:\/(?:blob|resolve)\/[^\/\s]+\/([^\s?#]+))?/), !["models", "datasets", "spaces", "docs", "collections"].contains(m.1.split(separator: "/")[0]) else { return nil }
        return (String(m.1), m.2.map { String($0).removingPercentEncoding ?? String($0) })
    }
}

@MainActor
final class AIModels: ObservableObject {
    static let shared = AIModels()
    private static let foldersKey = "MonitorMac.AIFolders"
    @Published private(set) var list: [AIModel] = []
    @Published private(set) var found: [AIOffer] = []
    @Published private(set) var counts: [String: Int] = [:] // downloads de cada repositório achado
    @Published private(set) var searching = false
    @Published private(set) var searchNote: String?
    @Published private(set) var downloading: AIOffer?
    @Published private(set) var received: Int64 = 0
    @Published private(set) var speed = 0.0
    @Published private(set) var stage = ""
    @Published private(set) var ready: AIOffer? // o último que terminou
    @Published var error: String?
    private var work: Task<Void, Never>?

    var more: [URL] = [] // só para os testes

    private var extra: [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return (UserDefaults.standard.stringArray(forKey: Self.foldersKey) ?? []).map { URL(fileURLWithPath: $0) } + ["modelos-llm", "llama.cpp", ".lmstudio/models", ".cache/lm-studio/models"].map { home.appendingPathComponent($0) }
    }

    func add(_ u: URL) {
        let dir = u.hasDirectoryPath ? u : u.deletingLastPathComponent(), now = UserDefaults.standard.stringArray(forKey: Self.foldersKey) ?? []
        if !now.contains(dir.path) { UserDefaults.standard.set(now + [dir.path], forKey: Self.foldersKey) }
        scan()
    }

    func scan() {
        let places = [AIFiles.models] + extra + more
        Task { let l = await Task.detached { Self.look(places) }.value; if l != list { list = l } }
    }

    nonisolated static func look(_ places: [URL]) -> [AIModel] {
        var seen = Set<String>(), out: [AIModel] = []
        for p in places {
            guard let e = FileManager.default.enumerator(at: p, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            for case let u as URL in e {
                if e.level > 4 { e.skipDescendants(); continue }
                let n = u.lastPathComponent; guard u.pathExtension.lowercased() == "gguf", !n.lowercased().contains("mmproj"), !n.lowercased().hasPrefix("mtp"), !n.hasPrefix("ggml-vocab"), seen.insert(u.resolvingSymlinksInPath().path).inserted else { continue }
                var parts = [u], name = String(n.dropLast(5))
                if let r = name.range(of: #"-\d{5}-of-\d{5}$"#, options: .regularExpression) {
                    let of = Int(name.suffix(5)) ?? 1; guard name[r].hasPrefix("-00001") else { continue }
                    name = String(name[..<r.lowerBound]); parts = (1...max(1, min(of, 99))).map { u.deletingLastPathComponent().appendingPathComponent(name + String(format: "-%05d-of-%05d.gguf", $0, of)) }
                    guard parts.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) else { continue }
                }
                let bytes = parts.reduce(Int64(0)) { $0 + ((try? TaskLink.size(of: $1)) ?? 0) }; guard bytes > 50_000_000, let h = head(u) else { continue }
                out.append(AIModel(file: u, name: name, bytes: bytes, arch: h.arch, talk: h.talk))
            }
        }
        return out.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Família do modelo e memória da conversa, que ficam no começo do arquivo.
    nonisolated static func head(_ u: URL) -> (arch: String, talk: AITalk)? {
        guard let h = try? FileHandle(forReadingFrom: u), let d = try? h.read(upToCount: 65536), d.prefix(4) == Data("GGUF".utf8) else { return nil }; try? h.close()
        var g = GGUFHead(d); let m = g.read(), arch = m["general.architecture"]?.first.flatMap { $0 as? String } ?? ""
        return (arch, AITalk(arch, m))
    }

    /// Só apaga o que o próprio app baixou.
    func remove(_ m: AIModel) { guard m.ours else { return }; try? FileManager.default.trashItem(at: m.file.deletingLastPathComponent(), resultingItemURL: nil); scan() }

    // MARK: - Hugging Face

    private struct Hit: Decodable, Sendable { let id: String; let downloads: Int? }
    private struct Repo: Decodable, Sendable { struct Sib: Decodable, Sendable { struct LFS: Decodable, Sendable { let sha256: String? }; let rfilename: String; let size: Int64?; let lfs: LFS? }; let id: String; let sha: String; let siblings: [Sib] }

    private nonisolated static func get<T: Decodable>(_ path: String, _ q: [URLQueryItem]) async throws -> T {
        var c = URLComponents(string: "https://huggingface.co/api/" + path)!; c.queryItems = q
        var r = URLRequest(url: c.url!, timeoutInterval: 20); r.setValue("MacClusterIA", forHTTPHeaderField: "User-Agent")
        let (d, res) = try await URLSession.shared.data(for: r), code = (res as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw TaskError(.lost, code == 429 ? "A Hugging Face pediu para esperar um pouco" : code == 401 || code == 403 ? "Este modelo pede conta na Hugging Face" : "A Hugging Face respondeu \(code)") }
        return try JSONDecoder().decode(T.self, from: d)
    }

    /// Junta os pedaços de cada versão do modelo.
    private static func offers(_ r: Repo) -> [AIOffer] {
        var groups: [String: [Repo.Sib]] = [:]
        for s in r.siblings where s.rfilename.hasSuffix(".gguf") && !s.rfilename.lowercased().contains("mmproj") && !s.rfilename.lowercased().contains("mtp-") && !s.rfilename.contains("imatrix") {
            groups[s.rfilename.replacingOccurrences(of: #"-\d{5}-of-\d{5}\.gguf$|\.gguf$"#, with: "", options: .regularExpression), default: []].append(s)
        }
        return groups.map { k, v in AIOffer(repo: r.id, revision: r.sha, name: k.split(separator: "/").last.map(String.init) ?? k, files: v.sorted { $0.rfilename < $1.rfilename }.map { .init(path: $0.rfilename, bytes: $0.size ?? 0, sha: $0.lfs?.sha256) }) }.filter { $0.bytes > 50_000_000 }.sorted { $0.bytes < $1.bytes }
    }

    func search(_ text: String, limit: Int64) {
        guard !searching, !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        searching = true; searchNote = nil; found = []
        Task {
            defer { searching = false }
            do {
                if let l = AIOffer.link(text) {
                    let r: Repo = try await Self.get("models/" + l.repo, [.init(name: "blobs", value: "true")]), all = Self.offers(r)
                    found = l.file.map { f in all.filter { $0.files.contains { $0.path == f } } } ?? all
                    if found.isEmpty { searchNote = "Esse link não tem arquivo .gguf, o formato que o motor lê. Procure a versão GGUF do mesmo modelo." }
                    return
                }
                let hits: [Hit] = try await Self.get("models", [.init(name: "search", value: text), .init(name: "filter", value: "gguf"), .init(name: "sort", value: "downloads"), .init(name: "limit", value: "8")])
                counts = Dictionary(hits.map { ($0.id, $0.downloads ?? 0) }, uniquingKeysWith: { a, _ in a })
                let repos = await withTaskGroup(of: (Int, Repo?).self) { g in
                    for (i, h) in hits.enumerated() { g.addTask { (i, try? await Self.get("models/" + h.id, [.init(name: "blobs", value: "true")])) } }
                    var all: [Int: Repo] = [:]; for await (i, r) in g { all[i] = r }; return all.sorted { $0.key < $1.key }.map(\.value)
                }
                for r in repos { found += Self.offers(r).filter { $0.bytes < limit }.suffix(4) }
                if found.isEmpty { searchNote = hits.isEmpty ? "Nada encontrado" : "Nenhuma versão cabe na memória dos Macs escolhidos" }
            } catch { searchNote = error.localizedDescription }
        }
    }

    func download(_ offer: AIOffer) {
        guard downloading == nil else { return }
        downloading = offer; received = 0; speed = 0; error = nil; ready = nil; stage = "Baixando"
        work = Task {
            do {
                var o = offer
                if o.files.contains(where: { $0.sha == nil || $0.bytes == 0 }) { // confere tamanho e assinatura antes
                    let r: Repo = try await Self.get("models/\(o.repo)/revision/\(o.revision)", [.init(name: "blobs", value: "true")])
                    guard let full = Self.offers(r).first(where: { $0.files[0].path == o.files[0].path }), full.files.allSatisfy({ $0.sha != nil }) else { throw TaskError(.refused, "Esse arquivo não tem como ser conferido") }
                    o = full; downloading = AIOffer(repo: o.repo, revision: o.revision, name: offer.name, note: offer.note, use: offer.use, talk: offer.talk, files: o.files)
                }
                let dir = offer.folder; AIFiles.make(dir)
                let free = (try? dir.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? 0
                guard free > o.bytes + 10_000_000_000 else { throw TaskError(.refused, "Falta espaço em disco: precisa de \(Formatters.gb(o.bytes + 10_000_000_000))") }
                var before: Int64 = 0
                for f in o.files { let base = before; try await fetch(f, o, into: dir) { [weak self] n, s in Task { @MainActor in self?.received = base + n; self?.speed = s } }; before += f.bytes }
                scan(); ready = offer
            } catch { if !Task.isCancelled { self.error = "Download parou: \(error.localizedDescription). Clique de novo para continuar de onde parou." } }
            downloading = nil; stage = ""
        }
    }
    func cancelDownload() { work?.cancel() }

    private func fetch(_ f: AIDownloadFile, _ o: AIOffer, into dir: URL, progress: @escaping @Sendable (Int64, Double) -> Void) async throws {
        guard let name = f.path.split(separator: "/").last.map(String.init), !name.hasPrefix("."), let sha = f.sha else { throw TaskError(.refused, "Arquivo inválido") }
        let end = dir.appendingPathComponent(name), part = dir.appendingPathComponent(name + ".parte")
        if (try? TaskLink.size(of: end)) == f.bytes { progress(f.bytes, 0); return }
        let url = URL(string: "https://huggingface.co/\(o.repo)/resolve/\(o.revision)/" + f.path.split(separator: "/").map { $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "" }.joined(separator: "/"))!
        var tries = 0
        while ((try? TaskLink.size(of: part)) ?? 0) < f.bytes {
            do { let had = (try? TaskLink.size(of: part)) ?? 0; try await HTTPFile(part).get(url, from: had, total: f.bytes, progress: progress); tries = 0 } catch { try Task.checkCancellation(); tries += 1; if tries > 6 { throw error }; try await Task.sleep(for: .seconds(Double(tries) * 2)) }
        }
        stage = "Conferindo"; defer { stage = "Baixando" }
        guard try await Task.detached(operation: { try TaskLink.sha256(of: part) }).value == sha else { try? FileManager.default.removeItem(at: part); throw TaskError(.refused, "o arquivo chegou diferente do original") }
        try? FileManager.default.removeItem(at: end); try FileManager.default.moveItem(at: part, to: end)
    }
}

/// Baixa para um arquivo, continuando de onde parou.
private final class HTTPFile: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    let file: URL
    private var handle: FileHandle?, done: CheckedContinuation<Void, Error>?, have: Int64 = 0, total: Int64 = 0, start: Int64 = 0, t0 = Date(), last = Date.distantPast, report: (@Sendable (Int64, Double) -> Void)?, failure: Error?
    init(_ f: URL) { file = f }

    func get(_ url: URL, from: Int64, total: Int64, progress: @escaping @Sendable (Int64, Double) -> Void) async throws {
        if !FileManager.default.fileExists(atPath: file.path) { FileManager.default.createFile(atPath: file.path, contents: nil) }
        have = from; start = from; self.total = total; report = progress
        handle = try FileHandle(forWritingTo: file); try handle?.seekToEnd(); defer { try? handle?.close() }
        var r = URLRequest(url: url, timeoutInterval: 60); r.setValue("MacClusterIA", forHTTPHeaderField: "User-Agent"); if from > 0 { r.setValue("bytes=\(from)-", forHTTPHeaderField: "Range") }
        let q = OperationQueue(); q.maxConcurrentOperationCount = 1
        let s = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: q); defer { s.finishTasksAndInvalidate() }
        let t = s.dataTask(with: r)
        try await withTaskCancellationHandler { try await withCheckedThrowingContinuation { done = $0; t.resume() } } onCancel: { t.cancel() }
    }
    func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive r: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        let c = (r as? HTTPURLResponse)?.statusCode ?? 0
        if c != (start > 0 ? 206 : 200) { failure = TaskError(.lost, "o servidor respondeu \(c)"); completionHandler(.cancel) } else { completionHandler(.allow) }
    }
    func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive d: Data) {
        do { guard have + Int64(d.count) <= total else { throw TaskError(.refused, "arquivo maior que o esperado") }; try handle?.write(contentsOf: d) } catch { failure = error; dataTask.cancel(); return }
        have += Int64(d.count)
        if Date().timeIntervalSince(last) > 0.5 { last = Date(); report?(have, Double(have - start) / max(0.1, Date().timeIntervalSince(t0))) }
    }
    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError e: Error?) { if let e = failure ?? e { done?.resume(throwing: e) } else { done?.resume() }; done = nil }
}
