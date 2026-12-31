import Foundation
import CryptoKit

struct AIModel: Identifiable, Equatable {
    var id: String { file.path }
    let file: URL // o primeiro pedaço
    let name: String
    let bytes: Int64
    let arch: String
    var ours: Bool { file.path.hasPrefix(AIFiles.models.path) }
}

struct AIDownloadFile: Codable, Equatable { let path: String; let bytes: Int64; let sha: String? }

/// Um modelo para baixar da Hugging Face.
struct AIOffer: Codable, Identifiable, Equatable {
    var id: String { repo + files[0].path }
    let repo: String
    let revision: String
    let name: String
    var note = ""
    let files: [AIDownloadFile]
    var bytes: Int64 { files.reduce(0) { $0 + $1.bytes } }

    static let picks = [
        AIOffer(repo: "unsloth/Qwen4-35B-A3B-GGUF", revision: "e1bd2361e113c6445bcacb4f1f9c8b99e46a2dda", name: "Qwen4 35B", note: "O mais capaz da lista e rápido mesmo dividido. Pede 2 Macs ou mais.", files: [
            .init(path: "UD-Q4_K_M/Qwen4-35B-A3B-UD-Q4_K_M-00001-of-00002.gguf", bytes: 23_664_328_800, sha: "d37d19099ff3c2eebc58c0bea9e0919fb4a1a4697d61e6081660762489b5f433"),
            .init(path: "UD-Q4_K_M/Qwen4-35B-A3B-UD-Q4_K_M-00002-of-00002.gguf", bytes: 11_520_258_240, sha: "419b93856e79a6f2338160d98d3b6b75042c57786af92c3010405b7b808dc4b4")]),
        AIOffer(repo: "unsloth/gemma-4-12b-it-GGUF", revision: "fc034cfff751157913579611efad8462ac1be606", name: "Gemma 4 12B", note: "Leve. Cabe em um Mac só.", files: [.init(path: "gemma-4-12b-it-Q4_K_M.gguf", bytes: 0, sha: nil)])
    ]
}

@MainActor
final class AIModels: ObservableObject {
    static let shared = AIModels()
    private static let foldersKey = "MonitorMac.AIFolders"
    @Published private(set) var list: [AIModel] = []
    @Published private(set) var found: [AIOffer] = []
    @Published private(set) var searching = false
    @Published private(set) var searchNote: String?
    @Published private(set) var downloading: AIOffer?
    @Published private(set) var received: Int64 = 0
    @Published private(set) var speed = 0.0
    @Published private(set) var stage = ""
    @Published var error: String?
    private var work: Task<Void, Never>?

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
        let places = [AIFiles.models] + extra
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
                let bytes = parts.reduce(Int64(0)) { $0 + ((try? TaskLink.size(of: $1)) ?? 0) }; guard bytes > 50_000_000, let arch = arch(u) else { continue }
                out.append(AIModel(file: u, name: name, bytes: bytes, arch: arch))
            }
        }
        return out.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Família do modelo, que fica no começo do arquivo.
    nonisolated static func arch(_ u: URL) -> String? {
        guard let h = try? FileHandle(forReadingFrom: u), let d = try? h.read(upToCount: 65536), d.prefix(4) == Data("GGUF".utf8) else { return nil }
        guard let r = d.range(of: Data("general.architecture".utf8)), d.count > r.upperBound + 12 else { return "" }
        let n = Int(d[r.upperBound + 4]); return n < 64 ? String(decoding: d[(r.upperBound + 12)..<min(d.count, r.upperBound + 12 + n)], as: UTF8.self) : ""
    }

    /// Só apaga o que o próprio app baixou.
    func remove(_ m: AIModel) { guard m.ours else { return }; try? FileManager.default.trashItem(at: m.file.deletingLastPathComponent(), resultingItemURL: nil); scan() }

    // MARK: - Hugging Face

    private struct Hit: Decodable { let id: String }
    private struct Repo: Decodable { struct Sib: Decodable { struct LFS: Decodable { let sha256: String? }; let rfilename: String; let size: Int64?; let lfs: LFS? }; let id: String; let sha: String; let siblings: [Sib] }

    private static func get<T: Decodable>(_ path: String, _ q: [URLQueryItem]) async throws -> T {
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
                let hits: [Hit] = try await Self.get("models", [.init(name: "search", value: text), .init(name: "filter", value: "gguf"), .init(name: "sort", value: "downloads"), .init(name: "limit", value: "4")])
                for h in hits { if let r: Repo = try? await Self.get("models/" + h.id, [.init(name: "blobs", value: "true")]) { let all = Self.offers(r).filter { $0.bytes < limit }; found += all.suffix(4) } }
                if found.isEmpty { searchNote = hits.isEmpty ? "Nada encontrado" : "Nenhuma versão cabe na memória dos Macs escolhidos" }
            } catch { searchNote = error.localizedDescription }
        }
    }

    func download(_ offer: AIOffer) {
        guard downloading == nil else { return }
        downloading = offer; received = 0; speed = 0; error = nil; stage = "Baixando"
        work = Task {
            do {
                var o = offer
                if o.files.contains(where: { $0.sha == nil || $0.bytes == 0 }) { // confere tamanho e assinatura antes
                    let r: Repo = try await Self.get("models/\(o.repo)/revision/\(o.revision)", [.init(name: "blobs", value: "true")])
                    guard let full = Self.offers(r).first(where: { $0.files[0].path == o.files[0].path }), full.files.allSatisfy({ $0.sha != nil }) else { throw TaskError(.refused, "Esse arquivo não tem como ser conferido") }
                    o = full; downloading = AIOffer(repo: o.repo, revision: o.revision, name: offer.name, note: offer.note, files: o.files)
                }
                let dir = AIFiles.models.appendingPathComponent(o.repo.replacingOccurrences(of: "/", with: "__") + "__" + o.name, isDirectory: true); AIFiles.make(dir)
                let free = (try? dir.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? 0
                guard free > o.bytes + 10_000_000_000 else { throw TaskError(.refused, "Falta espaço em disco: precisa de \(Formatters.gb(o.bytes + 10_000_000_000))") }
                var before: Int64 = 0
                for f in o.files { let base = before; try await fetch(f, o, into: dir) { [weak self] n, s in Task { @MainActor in self?.received = base + n; self?.speed = s } }; before += f.bytes }
                scan()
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
