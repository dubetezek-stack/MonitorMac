import Foundation
import CryptoKit

struct AIModel: Identifiable, Equatable {
    var id: String { file.path }
    let file: URL // o primeiro pedaço
    let name: String
    let bytes: Int64
    let arch: String
    var talk = AITalk.unknown
    var aside: Int64 = 0 // parte que fica no disco, ou não é usada, quando o oMLX divide o modelo
    var size = "" // o tamanho dos números: "Q4_K_M", "Q8_0", "4 bits"
    var mtp = false // traz uma camada que adivinha as próximas palavras
    var draft: AIDraft? // arquivo pequeno, ao lado do modelo, que faz o mesmo
    /// Não está neste Mac: mora na pasta da rede ou em outro Mac, e é copiado ao ligar.
    var home: AIHome?
    /// Formato MLX: roda no oMLX, e `file` é o config.json da pasta do modelo. Formato .pte: roda no motor da Meta.
    var motor: AIMotor { AIMotor(file.path) }
    var mlx: Bool { motor == .mlx }
    var engine: String { motor.rawValue }
    /// Dá para dividir entre Macs?
    var splits: Bool { switch motor { case .llama: return true; case .mlx: return MLXPart.splits(arch); case .meta: return false } }
    /// Escreve mais rápido porque algo adianta as próximas palavras. O .pte do Muse já traz isso dentro.
    var quick: Bool { motor == .meta || motor == .llama && (mtp && arch.hasPrefix("qwen4") || draft != nil) }
    var ours: Bool { file.path.hasPrefix(AIFiles.models.path) }
    /// De onde veio, quando foi o app que baixou: a pasta guarda "dono__modelo__versão".
    var repo: String? { let n = file.deletingLastPathComponent().path.dropFirst(AIFiles.models.path.count + 1).split(separator: "/").first.map { String($0).components(separatedBy: "__") } ?? []; return ours && n.count >= 2 && !["recebido", "copia"].contains(n[0]) ? n[0] + "/" + n[1] : nil }
}

/// Rascunho: um modelo pequeno que chuta as próximas palavras, e o grande só confere. A resposta é a mesma, mais rápida.
struct AIDraft: Equatable {
    var file: URL, bytes: Int64, kind: String // o nome que o llama.cpp dá ao tipo
    var need: Int64 { bytes + 500_000_000 } // com a conversa dele
    /// Os que o app sabe baixar, pela família. Um só serve para todas as versões do modelo, porque o grande confere cada palavra.
    static let store: [(family: String, offer: AIOffer)] = [("muse-glimmer-1.5-30b", AIOffer(repo: "AtomicChat/Muse-Glimmer-1.5-30B-Uncensored-GGUF", revision: "c4b679d3abdb77d18bfb3c8bab7cf8848471c458", name: "Acelerador do Muse 1.5 30B", files: [.init(path: "dflash-Muse-Glimmer-1.5-30B-Q4_0.gguf", bytes: 1_573_620_736, sha: "ade49be1cfe1eb9c697431ebd0c86533529207ce19bebc8b98d1ecabe755611a")]))]
    static func offer(for m: AIModel) -> AIOffer? { m.motor != .llama || m.mtp || m.draft != nil || m.home != nil ? nil : store.first { m.name.lowercased().contains($0.family) }?.offer }
    /// Estes arquivos não são modelos de conversar.
    static func isDraft(_ name: String) -> Bool { let n = name.lowercased(); return ["mtp-", "dflash-"].contains(where: n.hasPrefix) }
}

/// Onde mora um modelo que não está neste Mac. `id`: o outro Mac, ou `folder` para a pasta da rede.
struct AIHome: Equatable { static let folder = "pasta"; var id: String; var name: String }

/// Quantização: quantos bits cada número do modelo ocupa. Menos bits, modelo menor e mais rápido, e um pouco menos preciso.
enum AISize {
    static func read(_ name: String) -> String? {
        if let m = name.firstMatch(of: /(?i)(?:^|[-_. ])(I?Q\d+(?:_[A-Z0-9]{1,3})*|oQ\d+[a-z]?|BF16|F16|F32|MXFP\d|NVFP\d)(?=$|[-_. ])/) { let t = String(m.1); return t.lowercased().hasPrefix("oq") ? t : t.uppercased() }
        return name.firstMatch(of: /(?i)(?:^|[-_. ])(\d{1,2})[-_]?bits?(?=$|[-_. ])/).map { "\($0.1) bits" }
    }
    /// O mesmo, do número que vem dentro do GGUF.
    static func read(type: Int64?) -> String { type.flatMap { [0: "F32", 1: "F16", 2: "Q4_0", 3: "Q4_1", 7: "Q8_0", 8: "Q5_0", 9: "Q5_1", 10: "Q2_K", 11: "Q3_K_S", 12: "Q3_K_M", 13: "Q3_K_L", 14: "Q4_K_S", 15: "Q4_K_M", 16: "Q5_K_S", 17: "Q5_K_M", 18: "Q6_K", 32: "BF16"][$0] } ?? "" }
}

/// Um download em andamento, na fila, pausado ou parado por erro.
struct AIDownload: Identifiable, Equatable {
    enum Stage: Equatable { case waiting, running, checking, paused, failed(String) }
    var id: String { offer.id }
    var offer: AIOffer, stage = Stage.waiting, received: Int64 = 0, speed = 0.0
    var isActive: Bool { switch stage { case .waiting, .running, .checking: return true; default: return false } }
    var part: Double { min(1, Double(received) / Double(max(1, offer.bytes))) }
}

/// Quando o modelo saiu: o dia do anúncio oficial ou, para os que não estão nesta lista, o dia em que apareceu na Hugging Face.
struct AIBorn: Equatable {
    var day: String // 2026-12-04
    var official = true
    var text: String { (official ? "Lançado em " : "Na Hugging Face desde ") + day.split(separator: "-").reversed().joined(separator: "/") }

    private static let days = [("qwen4-35b-a3b", "2026-12-04"), ("qwen3.8-27b", "2026-08-14"), ("qwen3.5-9b", "2026-03-02"), ("qwen3-coder-30b", "2025-07-31"), ("qwen2.5-coder-14b", "2024-11-12"), ("qwen2.5-coder-32b", "2024-11-12"), ("devstral-small-2-24b", "2025-12-09"),
                               ("gpt-oss-20b", "2025-08-05"), ("gemma-4-26b", "2026-04-02"), ("gemma-4-12b", "2026-06-03"), ("muse-glimmer-1.5-30b", "2026-12-18"), ("muse-1.5-30b", "2026-12-18"), ("muse-glimmer-30b", "2026-08-10")]
    /// Versões mexidas por outras pessoas saíram em outro dia: a data do original não vale para elas.
    private static let altered = ["uncensored", "heretic", "abliterat", "distill", "reap", "merge", "finetun"]
    static func known(_ name: String) -> AIBorn? {
        let n = name.lowercased().replacingOccurrences(of: #"[ _]"#, with: "-", options: .regularExpression)
        return altered.contains(where: n.contains) ? nil : days.first { n.contains($0.0) }.map { AIBorn(day: $0.1) }
    }
}

/// Como a pessoa quer ver uma lista de modelos: a ordem e há quanto tempo saíram.
struct AISieve: Equatable {
    enum Order: String, CaseIterable, Identifiable { case used = "Mais usados", new = "Mais novos", old = "Mais antigos", name = "Nome", size = "Maiores"; var id: String { rawValue } }
    /// Meses desde o lançamento. 0 = qualquer data.
    static let spans = [(0, "Qualquer data"), (1, "Último mês"), (3, "Últimos 3 meses"), (6, "Últimos 6 meses"), (12, "Último ano")]
    var order = Order.used, months = 0
    /// O primeiro dia que entra, no mesmo formato das datas guardadas.
    func start(_ today: Date = Date()) -> String? { months == 0 ? nil : Calendar(identifier: .gregorian).date(byAdding: .month, value: -months, to: today).map { let f = DateFormatter(); f.calendar = Calendar(identifier: .gregorian); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f.string(from: $0) } }
    /// Sem data conhecida, só aparece quando não há filtro de data, e vai para o fim na ordem por data.
    func apply<T>(_ all: [T], today: Date = Date(), day: (T) -> String?, name: (T) -> String, bytes: (T) -> Int64) -> [T] {
        let from = start(today), kept = all.enumerated().map { ($0.offset, $0.element, day($0.element)) }.filter { x in from.map { f in x.2.map { $0 >= f } ?? false } ?? true }
        return kept.sorted { a, b in
            switch order {
            case .used: break // a lista já vem nessa ordem
            case .new, .old: if a.2 != b.2 { guard let x = a.2 else { return false }; guard let y = b.2 else { return true }; return order == .new ? x > y : x < y }
            case .name: let c = name(a.1).localizedStandardCompare(name(b.1)); if c != .orderedSame { return c == .orderedAscending }
            case .size: if bytes(a.1) != bytes(b.1) { return bytes(a.1) > bytes(b.1) }
            }
            return a.0 < b.0
        }.map(\.1)
    }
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

extension AITalk {
    /// O mesmo cálculo, lido do config.json de um modelo MLX.
    init(config c: [String: Any]) {
        let t = c["text_config"] as? [String: Any] ?? c; var m: [String: [Any]] = [:]
        for (k, v) in ["block_count": "num_hidden_layers", "attention.head_count": "num_attention_heads", "attention.head_count_kv": "num_key_value_heads", "attention.key_length": "head_dim", "embedding_length": "hidden_size", "attention.sliding_window": "sliding_window"] { if let n = t[v] as? NSNumber { m["x." + k] = [n.int64Value] } }
        if let l = t["layer_types"] as? [String] { m["x.attention.sliding_window_pattern"] = l.map { $0 == "sliding_attention" }; m["x.attention.recurrent_layers"] = l.map { !$0.hasSuffix("attention") || $0 == "linear_attention" } }
        self.init("x", m)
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
    var motor: AIMotor { AIMotor(files[0].path) }
    var mlx: Bool { motor == .mlx }
    /// Pelo nome, antes de baixar: dá para dividir, e quanto vai para a memória (no Qwen4, perto de 40% fica no disco).
    var splits: Bool { motor == .llama || mlx && ["qwen4", "qwen3.5"].contains(where: repo.lowercased().contains) }
    var inMemory: Int64 { mlx && repo.lowercased().contains("qwen4") ? Int64(Double(bytes) * 0.61) : bytes }

    /// Modelo MLX: uma pasta inteira. A lista de arquivos e as assinaturas são lidas na hora de baixar, sempre desta mesma revisão.
    static func mlx(_ repo: String, _ rev: String, _ bytes: Int64, name: String, use: String, note: String, _ talk: AITalk) -> AIOffer { AIOffer(repo: repo, revision: rev, name: name, note: note, use: use, talk: talk, files: [.init(path: "config.json", bytes: bytes, sha: nil)]) }
    static func q4(_ repo: String, _ rev: String, _ file: String, _ bytes: Int64, _ sha: String, name: String, use: String, note: String, _ talk: AITalk) -> AIOffer { AIOffer(repo: repo, revision: rev, name: name, note: note, use: use, talk: talk, files: [.init(path: file, bytes: bytes, sha: sha)]) }
    static let coding = "Para programar", general = "Para conversar e escrever", single = "Para o oMLX", meta = "Para o motor da Meta"
    /// Muse 1.5 no motor da Meta, com a conversa em 4 bits e uma cópia guardada para a próxima pergunta (medido: 184 MB a mais de 4,5 para 29 mil tokens).
    static let museTalk = AITalk(full: 10_000)
    /// O repositório da Meta tem um nome técnico. O app mostra o mesmo nome em Meus modelos, na busca, no iPhone e na extensão.
    static let museMeta = "Muse 1.5 30B da Meta"
    static func plain(_ repo: String) -> String { let n = repo.split(separator: "/").last.map(String.init) ?? repo; return n == "Muse-Glimmer-1.5-30B-ExecuTorch" ? museMeta : n }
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
        mlx("mlx-community/Qwen4-35B-A3B-oQ4e-mtp", "d1223e32c3fcd2bcd984824c7ec2f5d7bd55921e", 35_244_833_196, name: "Qwen4 35B MLX", use: single, note: "O mais capaz. Em dois Macs ligados por Thunderbolt, escreve de 1,6 a 2 vezes mais rápido que o GGUF.", AITalk(full: 25_600)),
        mlx("mlx-community/gpt-oss-20b-MXFP4-Q8", "773a7da77e569019bb0fd17a554b263738d669a3", 12_104_218_243, name: "gpt-oss 20B MLX", use: single, note: "Da OpenAI, bom para programar.", AITalk(full: 24_576, near: 24_576, span: 128)),
        mlx("mlx-community/Qwen3.5-9B-MLX-4bit", "938d8919941c6e7efd3c7150eff7fe9d12afa631", 5_977_074_591, name: "Qwen3.5 9B MLX", use: single, note: "Leve, para conversar e escrever.", AITalk(full: 32_768)),
        AIOffer(repo: "meta-models/Muse-Glimmer-1.5-30B-ExecuTorch", revision: "1e1d67413cefd30f42134a7497647929ae5cd1dd", name: museMeta, note: "O Muse oficial. Lê textos longos mais rápido que no llama.cpp e escreve no mesmo ritmo. Só em um Mac.", use: meta, talk: museTalk, files: [.init(path: "metal-int4-text/model.pte", bytes: 16_239_454_976, sha: "43fa4068d0709a7c430ebed4ed8ee642a3778fc69f6767c6a038d0581ac37a6c")]),
    ]
    /// Página do modelo na internet
    var page: URL { URL(string: "https://huggingface.co/" + repo)! }
    /// Onde fica neste Mac
    var folder: URL { AIFiles.models.appendingPathComponent(repo.replacingOccurrences(of: "/", with: "__") + "__" + name.replacingOccurrences(of: "/", with: "-"), isDirectory: true) }
    /// Nome com que aparece em Meus modelos
    var stem: String { motor != .llama ? Self.plain(repo) : (files[0].path.split(separator: "/").last.map(String.init) ?? "").replacingOccurrences(of: #"-\d{5}-of-\d{5}\.gguf$|\.gguf$"#, with: "", options: .regularExpression) }

    /// É este o modelo? Repositórios diferentes usam o mesmo nome: do que o app baixou, vale de onde veio. Dos outros, o nome e o tamanho (no MLX, `bytes` conta também os arquivos pequenos).
    func isSame(_ m: AIModel) -> Bool {
        guard m.name == stem else { return false }; if let r = m.repo { return r.lowercased() == repo.lowercased() }
        return mlx ? (0..<100_000_000).contains(bytes - m.bytes) : m.bytes == bytes
    }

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
    @Published private(set) var downloads: [AIDownload] = []
    @Published private(set) var ready: [AIOffer] = [] // os que terminaram desde que o app abriu
    private var works: [String: (run: UUID, job: Task<Void, Never>)] = [:]
    private var ending: [String: Task<Void, Never>] = [:] // pausados que ainda estão fechando o arquivo
    /// Quantos baixam ao mesmo tempo. Os outros esperam a vez: com muitos juntos, todos ficam lentos.
    static let together = 3
    var isDownloading: Bool { downloads.contains(where: \.isActive) }
    /// Modelos da pasta da rede e dos outros Macs
    var shelf: [AIModel] = [] { didSet { if shelf != oldValue { gather() } } }
    private var local: [AIModel] = []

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

    var places: [URL] { [AIFiles.models] + extra + more }
    func scan() { Task { await rescan(); await date() } }
    private var turn = 0
    func rescan() async {
        turn += 1; let me = turn, places = places, l = await Task.detached { Self.look(places) }.value
        if me > seen { seen = me; local = l; gather() } // uma busca antiga que demorou não desfaz a mais nova
    }
    private var seen = 0
    /// Os daqui primeiro. O que já tem cópia neste Mac não aparece duas vezes.
    private func gather() { let l = local + shelf.filter { s in !local.contains { $0.name == s.name && $0.bytes == s.bytes } }; if l != list { list = l } }

    /// Este da internet já está aqui ou num Mac do cluster?
    func has(_ o: AIOffer) -> Bool { list.contains(where: o.isSame) }

    // MARK: - Uso

    /// Quantas vezes cada modelo foi ligado. Vale o nome, para a conta seguir quando a cópia muda de pasta.
    struct Use: Codable, Equatable { var count = 0; var last = Date.distantPast }
    @Published private(set) var uses: [String: Use] = (try? JSONDecoder().decode([String: Use].self, from: Data(contentsOf: useFile))) ?? [:]
    private static let useFile = AIFiles.folder.appendingPathComponent("usos.json")
    func use(_ m: AIModel) { uses[m.name, default: Use()].count += 1; uses[m.name]?.last = Date(); AIFiles.make(AIFiles.folder); try? JSONEncoder().encode(uses).write(to: Self.useFile, options: .atomic) }
    /// Os mais usados primeiro. Entre os nunca usados: o que cabe neste Mac, o que já está aqui, o mais novo e o maior.
    func ranked(fits: (AIModel) -> Bool) -> [AIModel] {
        let key = list.map { m in (m, uses[m.name] ?? Use(), fits(m) ? 1 : 0, m.home == nil ? 1 : 0, born(m)?.day ?? "") }
        return key.sorted { a, b in a.1.count != b.1.count ? a.1.count > b.1.count : a.1.last != b.1.last ? a.1.last > b.1.last : a.2 != b.2 ? a.2 > b.2 : a.3 != b.3 ? a.3 > b.3 : a.4 != b.4 ? a.4 > b.4 : a.0.bytes != b.0.bytes ? a.0.bytes > b.0.bytes : a.0.id < b.0.id }.map(\.0)
    }

    // MARK: - Lançamento

    /// Dia em que cada repositório apareceu na Hugging Face. Perguntado uma vez só e guardado.
    @Published private(set) var births: [String: String] = (try? JSONDecoder().decode([String: String].self, from: Data(contentsOf: birthFile))) ?? [:]
    private static let birthFile = AIFiles.folder.appendingPathComponent("datas.json")
    private var wondered = Set<String>()
    func born(_ m: AIModel) -> AIBorn? { AIBorn.known(m.name) ?? m.repo.flatMap(since) }
    func born(_ o: AIOffer) -> AIBorn? { AIBorn.known(o.mlx ? o.repo : o.stem) ?? since(o.repo) }
    private func since(_ repo: String) -> AIBorn? { births[repo].map { AIBorn(day: $0, official: false) } }
    private func keep(_ new: [String: String]) { let all = births.merging(new) { a, _ in a }; if all != births { births = all; AIFiles.make(AIFiles.folder); try? JSONEncoder().encode(all).write(to: Self.birthFile, options: .atomic) } }
    private func date() async {
        for r in Set(list.filter { born($0) == nil }.compactMap(\.repo)) where wondered.insert(r).inserted {
            if let x: Birth = try? await Self.get("models/" + r, []), let d = Self.day(x.createdAt) { keep([r: d]) }
        }
    }
    private struct Birth: Decodable, Sendable { let createdAt: String? }
    nonisolated static func day(_ s: String?) -> String? { s.map { String($0.prefix(10)) }.flatMap { $0.wholeMatch(of: /\d{4}-\d{2}-\d{2}/) == nil ? nil : $0 } }

    nonisolated static func look(_ places: [URL]) -> [AIModel] {
        var seen = Set<String>(), out: [AIModel] = []
        for p in places {
            guard let e = FileManager.default.enumerator(at: p, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            for case let u as URL in e {
                if e.level > 4 { e.skipDescendants(); continue }
                let n = u.lastPathComponent; if n == "config.json" { if seen.insert(u.resolvingSymlinksInPath().path).inserted, let m = mlx(u) { out.append(m) }; continue }
                if u.pathExtension.lowercased() == "pte" { if seen.insert(u.resolvingSymlinksInPath().path).inserted, let m = pte(u) { out.append(m) }; continue }
                guard u.pathExtension.lowercased() == "gguf", !n.lowercased().contains("mmproj"), !AIDraft.isDraft(n), !n.hasPrefix("ggml-vocab"), seen.insert(u.resolvingSymlinksInPath().path).inserted else { continue }
                var parts = [u], name = String(n.dropLast(5))
                if let r = name.range(of: #"-\d{5}-of-\d{5}$"#, options: .regularExpression) {
                    let of = Int(name.suffix(5)) ?? 1; guard name[r].hasPrefix("-00001") else { continue }
                    name = String(name[..<r.lowerBound]); parts = (1...max(1, min(of, 99))).map { u.deletingLastPathComponent().appendingPathComponent(name + String(format: "-%05d-of-%05d.gguf", $0, of)) }
                    guard parts.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) else { continue }
                }
                let bytes = parts.reduce(Int64(0)) { $0 + ((try? TaskLink.size(of: $1)) ?? 0) }; guard bytes > 50_000_000, let h = head(u), h.arch != "dflash" else { continue }
                out.append(AIModel(file: u, name: name, bytes: bytes, arch: h.arch, talk: h.talk, size: AISize.read(name) ?? h.size, mtp: h.mtp, draft: draft(for: name, u, wide: h.wide)))
            }
        }
        return out.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// O rascunho que serve para este modelo: na mesma pasta ou entre os que o app baixou para a mesma família. Entre vários, o menor.
    nonisolated static func draft(for name: String, _ u: URL, wide: Int64) -> AIDraft? {
        func inside(_ d: URL) -> [URL] { (try? FileManager.default.contentsOfDirectory(at: d, includingPropertiesForKeys: nil)) ?? [] }
        let n = name.lowercased(), shared = AIDraft.store.filter { n.contains($0.family) }.map { $0.offer.folder }, all = ([u.deletingLastPathComponent()] + shared).flatMap(inside).filter { $0.pathExtension.lowercased() == "gguf" && $0.lastPathComponent.lowercased().hasPrefix("dflash-") }
        return all.compactMap { f in guard let h = head(f), h.arch == "dflash", h.wide == wide, wide > 0, let b = try? TaskLink.size(of: f) else { return nil }; return AIDraft(file: f, bytes: b, kind: h.second ? "draft-dflash2" : "draft-dflash") }.min { $0.bytes < $1.bytes }
    }

    /// Família do modelo e memória da conversa, que ficam no começo do arquivo.
    nonisolated static func head(_ u: URL) -> (arch: String, talk: AITalk, size: String, mtp: Bool, wide: Int64, second: Bool)? {
        guard let h = try? FileHandle(forReadingFrom: u), let d = try? h.read(upToCount: 65536), d.prefix(4) == Data("GGUF".utf8) else { return nil }; try? h.close()
        var g = GGUFHead(d); let m = g.read(), arch = m["general.architecture"]?.first.flatMap { $0 as? String } ?? ""
        func n(_ k: String) -> Int64 { m[arch + "." + k]?.first as? Int64 ?? 0 }
        return (arch, AITalk(arch, m), AISize.read(type: m["general.file_type"]?.first as? Int64), n("nextn_predict_layers") > 0, n("embedding_length"), n("selector_rank") > 0)
    }

    /// Muse exportado pela Meta. O arquivo se chama model.pte: o nome do modelo está na pasta. Outros .pte não servem, porque o motor só conhece o Muse.
    nonisolated static func pte(_ u: URL) -> AIModel? {
        guard let bytes = try? TaskLink.size(of: u), bytes > 1_000_000_000, let h = try? FileHandle(forReadingFrom: u), let d = try? h.read(upToCount: 8), d.count == 8, d.suffix(4).starts(with: Data("ET".utf8)) else { return nil }; try? h.close()
        let up = u.deletingPathExtension().pathComponents.reversed().prefix(4).map { s in let n = s.components(separatedBy: "__"); return n.count == 3 ? n[0] == "copia" ? n[1] : AIOffer.plain(n[1]) : AIOffer.plain(s) } // a cópia guarda o nome que veio do outro Mac
        guard let name = up.first(where: { $0.lowercased().contains("muse") }) else { return nil }
        return AIModel(file: u, name: name, bytes: bytes, arch: "muse-glimmer", talk: AIOffer.museTalk, size: "4 bits")
    }

    nonisolated static func talks(_ kinds: [String]) -> Bool { kinds.contains { $0.hasSuffix("ForCausalLM") || $0.hasSuffix("ForConditionalGeneration") } }

    /// Uma pasta com modelo MLX: config.json e os pesos em .safetensors. Modelos de imagem, voz e busca não conversam e ficam de fora.
    nonisolated static func mlx(_ u: URL) -> AIModel? {
        guard let d = try? Data(contentsOf: u), d.count < 4_000_000, let c = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any], let type = c["model_type"] as? String,
              c["architectures"].map({ talks($0 as? [String] ?? []) }) ?? true else { return nil }
        let dir = u.deletingLastPathComponent(), all = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        guard !all.contains(where: { $0.pathExtension == "parte" }), all.contains(where: { $0.lastPathComponent.hasPrefix("tokenizer") }) else { return nil } // ainda baixando, ou não é de texto
        if let i = try? Data(contentsOf: dir.appendingPathComponent("model.safetensors.index.json")), let map = ((try? JSONSerialization.jsonObject(with: i)) as? [String: Any])?["weight_map"] as? [String: String], !Set(map.values).isSubset(of: all.map(\.lastPathComponent)) { return nil }
        let bytes = all.filter { $0.pathExtension == "safetensors" }.reduce(Int64(0)) { $0 + ((try? TaskLink.size(of: $1)) ?? 0) }; guard bytes > 50_000_000 else { return nil }
        let n = dir.lastPathComponent.components(separatedBy: "__"), name = n.count == 3 ? n[1] : n[0], bits = ((c["quantization"] ?? c["quantization_config"]) as? [String: Any])?["bits"] as? Int
        return AIModel(file: u, name: name, bytes: bytes, arch: type.replacingOccurrences(of: "_", with: "-"), talk: AITalk(config: c), aside: type.hasPrefix("qwen4") ? all.filter { $0.pathExtension == "safetensors" }.reduce(0) { $0 + aside($1) } : 0, size: AISize.read(name) ?? bits.map { "\($0) bits" } ?? "")
    }

    /// No Qwen4, a tabela de consulta (.ple.) fica no disco e a parte de visão não é aberta. Os tamanhos estão no começo de cada arquivo.
    nonisolated private static func aside(_ u: URL) -> Int64 {
        guard let h = try? FileHandle(forReadingFrom: u) else { return 0 }; defer { try? h.close() }
        guard let n = try? h.read(upToCount: 8), n.count == 8 else { return 0 }; let size = n.reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        guard size < 50_000_000, let d = try? h.read(upToCount: Int(size)), let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return 0 }
        return o.reduce(0) { sum, x in guard x.key.contains(".ple.") || x.key.hasPrefix("vision_tower"), let r = (x.value as? [String: Any])?["data_offsets"] as? [NSNumber], r.count == 2 else { return sum }; return sum + max(0, r[1].int64Value - r[0].int64Value) }
    }

    /// Os arquivos de um modelo: todos os pedaços do GGUF, ou a pasta do MLX.
    nonisolated static func files(_ m: AIModel) -> [URL] {
        let dir = m.file.deletingLastPathComponent(), n = m.file.lastPathComponent
        if m.mlx { return ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []).filter { MLXJoin.kinds.contains($0.pathExtension) && !$0.lastPathComponent.hasPrefix(".") } }
        guard let r = n.range(of: #"-\d{5}-of-\d{5}\.gguf$"#, options: [.regularExpression, .caseInsensitive]), let of = Int(n[r].dropLast(5).suffix(5)) else { return [m.file] }
        return (1...max(1, min(of, 99))).map { dir.appendingPathComponent(n[..<r.lowerBound] + String(format: "-%05d-of-%05d.gguf", $0, of)) }.filter { FileManager.default.fileExists(atPath: $0.path) }
    }
    /// Desinstala: vai tudo para a Lixeira, e dá para recuperar. Do que o app baixou, a pasta inteira. Numa pasta da pessoa, só os arquivos deste modelo.
    @discardableResult func remove(_ m: AIModel) throws -> [URL] {
        guard m.home == nil else { return [] }; defer { scan() }
        let dir = m.file.deletingLastPathComponent(); var gone: [URL] = []
        func drop(_ u: URL) throws { var to: NSURL?; try FileManager.default.trashItem(at: u, resultingItemURL: &to); if let to { gone.append(to as URL) } }
        let all = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [], root = places.contains { $0.standardizedFileURL == dir.standardizedFileURL }
        let only = m.mlx && !root && all.allSatisfy { $0.hasPrefix(".") || MLXJoin.kinds.union(["md"]).contains(($0 as NSString).pathExtension) } // a pasta é só deste modelo
        if only || m.ours && dir.deletingLastPathComponent().standardizedFileURL == AIFiles.models.standardizedFileURL { try drop(dir) } else { for u in Self.files(m) { try drop(u) } }
        // o acelerador vai junto com o último modelo que o usava
        if let d = m.draft, let s = AIDraft.store.first(where: { $0.offer.folder.standardizedFileURL == d.file.deletingLastPathComponent().standardizedFileURL }), !list.contains(where: { $0.id != m.id && $0.home == nil && $0.draft?.file == d.file }) { try drop(s.offer.folder) }
        return gone
    }

    // MARK: - Hugging Face

    private struct Hit: Decodable, Sendable { let id: String; let downloads: Int?; let createdAt: String? }
    private struct Repo: Decodable, Sendable { struct Sib: Decodable, Sendable { struct LFS: Decodable, Sendable { let sha256: String? }; let rfilename: String; let size: Int64?; let lfs: LFS?; let blobId: String? }; let id: String; let sha: String; let tags: [String]?; let createdAt: String?; let siblings: [Sib]
        /// O que a Hugging Face leu de dentro do modelo. Se um dia mudar de formato, a busca segue sem isto.
        struct Kind: Decodable, Sendable { var all: [String]?; var arch: String?
            private enum K: String, CodingKey { case architectures, architecture }
            init(from d: Decoder) throws { let c = try? d.container(keyedBy: K.self); all = try? c?.decode([String].self, forKey: .architectures); arch = try? c?.decode(String.self, forKey: .architecture) } }
        let config: Kind?, gguf: Kind?
        /// Aceleradores (DFlash e parecidos) adiantam as palavras de um modelo grande. Sozinhos não conversam.
        var helper: Bool { config?.all.map { !$0.isEmpty && !AIModels.talks($0) } ?? false }
        func helps(_ file: String) -> Bool { let n = (file as NSString).lastPathComponent.lowercased(); return AIDraft.isDraft(n) || n.hasPrefix("dflash") || gguf?.arch == "dflash" && n.contains("dflash") }
    }

    private nonisolated static func get<T: Decodable>(_ path: String, _ q: [URLQueryItem]) async throws -> T {
        var c = URLComponents(string: "https://huggingface.co/api/" + path)!; c.queryItems = q
        var r = URLRequest(url: c.url!, timeoutInterval: 20); r.setValue("MacClusterIA", forHTTPHeaderField: "User-Agent")
        let (d, res) = try await URLSession.shared.data(for: r), code = (res as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw TaskError(.lost, code == 429 ? "A Hugging Face pediu para esperar um pouco" : code == 401 || code == 403 ? "Este modelo pede conta na Hugging Face" : "A Hugging Face respondeu \(code)") }
        return try JSONDecoder().decode(T.self, from: d)
    }

    #if DEBUG
    static func offers(json: String) -> [AIOffer] { (try? JSONDecoder().decode(Repo.self, from: Data(json.utf8))).map(offers) ?? [] }
    #endif
    /// Junta os pedaços de cada versão do modelo.
    private static func offers(_ r: Repo) -> [AIOffer] {
        var groups: [String: [Repo.Sib]] = [:]
        for s in r.siblings where s.rfilename.hasSuffix(".gguf") && !s.rfilename.lowercased().contains("mmproj") && !["mtp-", "dflash-"].contains(where: s.rfilename.lowercased().contains) && !r.helps(s.rfilename) && !s.rfilename.contains("imatrix") {
            groups[s.rfilename.replacingOccurrences(of: #"-\d{5}-of-\d{5}\.gguf$|\.gguf$"#, with: "", options: .regularExpression), default: []].append(s)
        }
        // MLX: a pasta inteira é um modelo só. Programas que venham junto (.py) não são baixados.
        let flat = r.siblings.filter { !$0.rfilename.contains("/") && !$0.rfilename.hasPrefix(".") && ($0.size ?? 0) > 0 && ["json", "safetensors", "jinja", "txt", "model", "tiktoken"].contains(($0.rfilename as NSString).pathExtension) }.sorted { ($0.rfilename == "config.json" ? 0 : 1, $0.rfilename) < ($1.rfilename == "config.json" ? 0 : 1, $1.rfilename) }
        // Alguns trazem numa pasta à parte o vocabulário no formato comum, que dispensa esses programas.
        let compat = r.siblings.filter { $0.rfilename.hasPrefix("tokenizer-compat/") && ($0.size ?? 0) > 0 && ["json", "jinja", "txt"].contains(($0.rfilename as NSString).pathExtension) }, names = Set(compat.map { ($0.rfilename as NSString).lastPathComponent })
        if (r.tags ?? []).contains("mlx"), !r.helper, flat.first?.rfilename == "config.json", flat.contains(where: { $0.rfilename.hasSuffix(".safetensors") }) {
            return [AIOffer(repo: r.id, revision: r.sha, name: r.id.split(separator: "/").last.map(String.init) ?? r.id, files: (flat.filter { !names.contains($0.rfilename) } + compat).map { .init(path: $0.rfilename, bytes: $0.size ?? 0, sha: $0.lfs?.sha256 ?? $0.blobId) })]
        }
        if let p = r.siblings.first(where: { $0.rfilename == "metal-int4-text/model.pte" }), r.id.lowercased().contains("muse") { // a versão para Mac do motor da Meta
            return [AIOffer(repo: r.id, revision: r.sha, name: AIOffer.plain(r.id), talk: AIOffer.museTalk, files: [.init(path: p.rfilename, bytes: p.size ?? 0, sha: p.lfs?.sha256)])]
        }
        return groups.map { k, v in AIOffer(repo: r.id, revision: r.sha, name: k.split(separator: "/").last.map(String.init) ?? k, files: v.sorted { $0.rfilename < $1.rfilename }.map { .init(path: $0.rfilename, bytes: $0.size ?? 0, sha: $0.lfs?.sha256) }) }.filter { $0.bytes > 50_000_000 }.sorted { $0.bytes < $1.bytes }
    }

    /// Com data ou "mais novos", olha os 100 mais baixados com esse nome e fica com os que servem, para não trazer o que ninguém usa.
    func search(_ text: String, limit: Int64, mlx: Bool = false, sieve: AISieve = AISieve()) {
        guard !searching, !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        searching = true; searchNote = nil; found = []
        Task {
            defer { searching = false }
            do {
                if let l = AIOffer.link(text) {
                    let r: Repo = try await Self.get("models/" + l.repo, [.init(name: "blobs", value: "true")]), all = Self.offers(r)
                    keep([r.id: r.createdAt].compactMapValues { Self.day($0) }); found = l.file.flatMap { $0.hasSuffix(".gguf") ? $0 : nil }.map { f in all.filter { $0.files.contains { $0.path == f } } } ?? all
                    if found.isEmpty { searchNote = r.helper || r.siblings.contains { $0.rfilename.hasSuffix(".gguf") && r.helps($0.rfilename) } ? "Esse link é de um acelerador: ele só trabalha junto com um modelo e não conversa sozinho. Procure o modelo." : "Esse link não tem um modelo GGUF nem MLX, nem o Muse da Meta para Mac, que são os formatos que os motores leem. Procure uma dessas versões do mesmo modelo." }
                    return
                }
                let picky = sieve.months > 0 || sieve.order == .new || sieve.order == .old, most: [Hit] = try await Self.get("models", [.init(name: "search", value: text), .init(name: "filter", value: mlx ? "mlx" : "gguf"), .init(name: "sort", value: "downloads"), .init(name: "limit", value: picky ? "100" : "12")])
                let hits = picky ? Array(AISieve(order: [.new, .old].contains(sieve.order) ? sieve.order : .used, months: sieve.months).apply(most) { (AIBorn.known($0.id)?.day) ?? Self.day($0.createdAt) } name: { $0.id } bytes: { _ in 0 }.prefix(12)) : most
                counts = Dictionary(hits.map { ($0.id, $0.downloads ?? 0) }, uniquingKeysWith: { a, _ in a })
                let repos = await withTaskGroup(of: (Int, Repo?).self) { g in
                    for (i, h) in hits.enumerated() { g.addTask { (i, try? await Self.get("models/" + h.id, [.init(name: "blobs", value: "true")])) } }
                    var all: [Int: Repo] = [:]; for await (i, r) in g { all[i] = r }; return all.sorted { $0.key < $1.key }.map(\.value)
                }
                keep(Dictionary(repos.compactMap { r in Self.day(r.createdAt).map { (r.id, $0) } }) { a, _ in a })
                // 12 e não 8, porque alguns são só aceleradores
                found = repos.map { Self.offers($0).filter { $0.inMemory < limit && $0.mlx == mlx }.suffix(4) }.filter { !$0.isEmpty }.prefix(8).flatMap { $0 }
                if found.isEmpty { searchNote = most.isEmpty ? "Nada encontrado" : hits.isEmpty ? "Nenhum modelo com esse nome saiu nesse período" : mlx ? "Nenhuma versão cabe na memória deste Mac" : "Nenhuma versão cabe na memória dos Macs escolhidos" }
            } catch { searchNote = error.localizedDescription }
        }
    }

    /// Entra na fila, ou continua de onde parou. Até `together` baixam ao mesmo tempo.
    #if DEBUG
    func demo(_ d: [AIDownload], _ r: [AIOffer] = []) { downloads = d; ready = r }
    #endif
    func download(_ offer: AIOffer) {
        if let i = downloads.firstIndex(where: { $0.id == offer.id }) { guard !downloads[i].isActive else { return }; downloads[i].stage = .waiting; downloads[i].speed = 0 } else { downloads.append(AIDownload(offer: offer)) }
        ready.removeAll { $0.id == offer.id }; next()
    }
    /// O que já veio fica guardado.
    func pause(_ id: String) { set(id) { if $0.isActive { $0.stage = .paused; $0.speed = 0 } }; drop(id); next() }
    private func drop(_ id: String) { guard let j = works.removeValue(forKey: id)?.job else { return }; j.cancel(); ending[id] = j }
    /// Tira da lista e apaga o pedaço que veio.
    func discard(_ id: String) {
        guard let d = downloads.first(where: { $0.id == id }) else { return }; drop(id); downloads.removeAll { $0.id == id }; next()
        let dir = d.offer.folder, old = ending[id]; ending[id] = Task { await old?.value; try? FileManager.default.removeItem(at: dir) }
    }
    private func set(_ id: String, _ change: (inout AIDownload) -> Void) { if let i = downloads.firstIndex(where: { $0.id == id }) { change(&downloads[i]) } }
    private func next() {
        for d in downloads where d.stage == .waiting && works[d.id] == nil {
            guard works.count < Self.together else { return }; let run = UUID(), id = d.id; set(id) { $0.stage = .running }
            let old = ending.removeValue(forKey: id) // dois ao mesmo tempo no mesmo arquivo estragariam o que já veio
            works[id] = (run, Task { await old?.value; await self.run(d.offer, run) })
        }
    }

    private func run(_ offer: AIOffer, _ run: UUID) async {
        let id = offer.id; func mine() -> Bool { works[id]?.run == run }
        do {
            var o = offer
            if o.files.contains(where: { $0.sha == nil || $0.bytes == 0 }) { // confere tamanho e assinatura antes
                let r: Repo = try await Self.get("models/\(o.repo)/revision/\(o.revision)", [.init(name: "blobs", value: "true")])
                guard let full = Self.offers(r).first(where: { $0.mlx ? o.mlx : $0.files[0].path == o.files[0].path }), full.files.allSatisfy({ $0.sha != nil }) else { throw TaskError(.refused, "Esse arquivo não tem como ser conferido") }
                o = AIOffer(repo: o.repo, revision: o.revision, name: offer.name, note: offer.note, use: offer.use, talk: offer.talk, files: full.files)
            }
            let dir = offer.folder; AIFiles.make(dir)
            // o que já veio antes de uma pausa conta desde o começo
            let had = o.files.reduce(Int64(0)) { n, f in let u = dir.appendingPathComponent((f.path as NSString).lastPathComponent); return n + ((try? TaskLink.size(of: u)) ?? (try? TaskLink.size(of: u.appendingPathExtension("parte"))) ?? 0) }
            guard mine() else { return }; set(id) { $0.received = had }
            let free = (try? dir.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? 0
            let others = downloads.filter { $0.id != id && ($0.stage == .running || $0.stage == .checking) }.reduce(Int64(0)) { $0 + max(0, $1.offer.bytes - $1.received) }, want = o.bytes - had + others + 10_000_000_000
            guard free > want else { throw TaskError(.refused, "Falta espaço em disco: precisa de \(Formatters.gb(want)) livres\(others > 0 ? ", contando os outros downloads" : "")") }
            var before: Int64 = 0
            for f in o.files {
                let base = before
                try await fetch(f, o, into: dir, checking: { on in if mine() { self.set(id) { $0.stage = on ? .checking : .running } } }) { [weak self] n, s in Task { @MainActor in if let me = self, me.works[id]?.run == run { me.set(id) { $0.received = max($0.received, base + n); $0.speed = s } } } }
                before += f.bytes
            }
            guard mine() else { return }; works[id] = nil; downloads.removeAll { $0.id == id }; ready.append(offer); scan()
        } catch {
            guard mine() else { return }; works[id] = nil // pausado ou tirado da lista: quem pediu já cuidou
            set(id) { $0.stage = .failed(error.localizedDescription); $0.speed = 0 }
        }
        next()
    }

    /// Arquivos pequenos da Hugging Face têm a assinatura do git.
    nonisolated static func blob(_ u: URL) throws -> String { let d = try Data(contentsOf: u); return Insecure.SHA1.hash(data: Data("blob \(d.count)\0".utf8) + d).map { String(format: "%02x", $0) }.joined() }

    private func fetch(_ f: AIDownloadFile, _ o: AIOffer, into dir: URL, checking: (Bool) -> Void, progress: @escaping @Sendable (Int64, Double) -> Void) async throws {
        guard let name = f.path.split(separator: "/").last.map(String.init), !name.hasPrefix("."), let sha = f.sha else { throw TaskError(.refused, "Arquivo inválido") }
        let end = dir.appendingPathComponent(name), part = dir.appendingPathComponent(name + ".parte")
        if (try? TaskLink.size(of: end)) == f.bytes { progress(f.bytes, 0); return }
        let url = URL(string: "https://huggingface.co/\(o.repo)/resolve/\(o.revision)/" + f.path.split(separator: "/").map { $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "" }.joined(separator: "/"))!
        var tries = 0
        while ((try? TaskLink.size(of: part)) ?? 0) < f.bytes {
            do { let had = (try? TaskLink.size(of: part)) ?? 0; try await HTTPFile(part).get(url, from: had, total: f.bytes, progress: progress); tries = 0 } catch { try Task.checkCancellation(); tries += 1; if tries > 6 { throw error }; try await Task.sleep(for: .seconds(Double(tries) * 2)) }
        }
        checking(true); defer { checking(false) }
        try Task.checkCancellation()
        guard try await Task.detached(operation: { try sha.count == 40 ? Self.blob(part) : TaskLink.sha256(of: part) }).value == sha else { try? FileManager.default.removeItem(at: part); throw TaskError(.refused, "o arquivo chegou diferente do original") }
        try? FileManager.default.removeItem(at: end); try FileManager.default.moveItem(at: part, to: end)
    }
}

/// Baixa para um arquivo, continuando de onde parou.
final class HTTPFile: NSObject, URLSessionDataDelegate, @unchecked Sendable {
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
