import Foundation
import Network
import CryptoKit

/// oMLX dividido entre dois Macs: cada um carrega só as suas camadas.
enum MLXPart {
    /// Muda quando a pasta MotorMLX muda: os Macs só trabalham juntos com a mesma.
    static let version = OMLX.version + "-c1"
    static let source = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/MotorMLX", isDirectory: true)
    static var folder: URL { OMLX.engine.appendingPathComponent("cluster", isDirectory: true) }
    static var installed: Bool { OMLX.installed && (try? String(contentsOf: folder.appendingPathComponent("versao.txt"), encoding: .utf8)) == version }
    /// Famílias testadas divididas. As outras rodam em um Mac só.
    static func splits(_ arch: String) -> Bool { arch.hasPrefix("qwen4") || arch.hasPrefix("qwen3-5") }

    /// Copia o motor original e aplica nele o que falta para dividir. O original fica como veio.
    static func prepare() throws {
        guard !installed else { return }
        guard OMLX.installed else { throw TaskError(.worker, "Falta instalar o motor oMLX") }
        let fm = FileManager.default, new = OMLX.engine.appendingPathComponent("cluster-novo", isDirectory: true)
        try? fm.removeItem(at: new); try fm.createDirectory(at: new, withIntermediateDirectories: true); defer { try? fm.removeItem(at: new) }
        try fm.copyItem(at: OMLX.engine.appendingPathComponent("omlx"), to: new.appendingPathComponent("omlx"))
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/patch"); p.arguments = ["-p1", "-s", "-N", "-f", "-d", new.path, "-i", source.appendingPathComponent("motor.patch").path]
        p.standardInput = FileHandle.nullDevice; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice; try p.run(); p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw TaskError(.worker, "Não consegui preparar o oMLX para dividir modelos") }
        try fm.copyItem(at: source.appendingPathComponent("qwen4_moe_mlx_lm"), to: new.appendingPathComponent("omlx/patches/qwen4_moe_mlx_lm"))
        for n in ["plano.py", "servidor.py"] { try fm.copyItem(at: source.appendingPathComponent(n), to: new.appendingPathComponent(n)) }
        try version.write(to: new.appendingPathComponent("versao.txt"), atomically: true, encoding: .utf8)
        try? fm.removeItem(at: folder); try fm.moveItem(at: new, to: folder)
    }

    // MARK: - Modelo

    static func files(_ dir: URL) throws -> [MLXJoin.File] {
        try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil).filter { MLXJoin.kinds.contains($0.pathExtension) && !$0.lastPathComponent.hasPrefix(".") }.map { u in
            let n = try TaskLink.size(of: u); return .init(name: u.lastPathComponent, size: n, sha: n < 50_000_000 ? try TaskLink.sha256(of: u) : nil)
        }.filter { $0.size > 0 }.sorted { $0.name < $1.name }
    }
    static func matches(_ dir: URL, _ f: MLXJoin.File) -> Bool {
        let u = dir.appendingPathComponent(f.name); guard (try? TaskLink.size(of: u)) == f.size else { return false }
        return f.sha == nil || (try? TaskLink.sha256(of: u)) == f.sha
    }
    /// Pasta dos modelos que vieram de outro Mac
    static func inbox(_ model: String) -> URL { AIFiles.models.appendingPathComponent("recebido__\(model)__MLX", isDirectory: true) }
    static func find(_ q: MLXJoin, _ list: [AIModel]) -> URL? {
        (list.filter { $0.mlx && $0.name == q.model }.map { $0.file.deletingLastPathComponent() } + [inbox(q.model)]).first { d in q.files.allSatisfy { matches(d, $0) } }
    }

    // MARK: - Programa

    struct Split: Decodable { var erro: String?; var plano: String?; var marca: String?; var camadas: [Int]?; var bytes: [Int64]?; var mtp: Bool? }

    private static var desk: URL { OMLX.desk.appendingPathComponent("cluster", isDirectory: true) }
    private static func env() -> [String: String] {
        let lib = OMLX.engine.appendingPathComponent("Python/framework-mlx-base/lib/python3.11/site-packages").path, home = OMLX.desk.appendingPathComponent("casa", isDirectory: true); AIFiles.make(OMLX.desk); AIFiles.make(home); AIFiles.make(desk)
        return ["HOME": home.path, "OMLX_BASE_PATH": desk.path, "PYTHONHOME": OMLX.engine.appendingPathComponent("Python/cpython-3.11").path, "PYTHONPATH": folder.path + ":" + lib, "PYTHONNOUSERSITE": "1", "PYTHONPYCACHEPREFIX": OMLX.desk.appendingPathComponent("pyc").path, "HF_HUB_OFFLINE": "1",
                "TIKTOKEN_ENCODINGS_BASE": OMLX.engine.appendingPathComponent("vocabulario").path, "MLX_MAX_OPS_PER_BUFFER": "16", "MLX_MAX_MB_PER_BUFFER": "512", "MLX_METAL_FAST_SYNCH": "1"]
    }
    private static let python = "Python/cpython-3.11/bin/python3"

    /// Quantas camadas ficam em cada Mac.
    static func split(_ dir: URL, context: Int, here: Int64, other: Int64, want: Int64) async throws -> Split {
        let e = EngineProcess(); try e.start(python, [folder.appendingPathComponent("plano.py").path, dir.path, "\(context)", "\(here)", "\(other)", "\(want)"], read: [dir], write: [OMLX.desk], env: env(), engine: OMLX.engine)
        for _ in 0..<300 { try await Task.sleep(for: .milliseconds(200)); if !e.running { break } }; e.stop(); try await Task.sleep(for: .milliseconds(100))
        guard let l = e.log.last(where: { $0.hasPrefix("{") }), let s = try? JSONDecoder().decode(Split.self, from: Data(l.utf8)) else { throw TaskError(.worker, "O oMLX não conseguiu dividir este modelo: \(e.why)") }
        return s
    }

    /// Abre a parte deste Mac. `ring`: porta onde ele espera o outro. `next`: porta que leva até o outro. `talk`: porta do canal de controle. `api`: porta e chave, só em quem responde.
    static func start(_ e: EngineProcess, _ q: MLXJoin, dir: URL, rank: Int, ring: UInt16, next: UInt16, talk: UInt16, most: Int64, api: (port: UInt16, key: String, context: Int)? = nil) throws {
        var v = env(); let me = desk.appendingPathComponent("parte", isDirectory: true); try? FileManager.default.removeItem(at: me); AIFiles.make(me)
        let hosts = rank == 0 ? [ring, next] : [next, ring], list = me.appendingPathComponent("macs.json"); try JSONEncoder().encode(hosts.map { ["127.0.0.1:\($0)"] }).write(to: list)
        let set: [String: Any] = ["version": "1.0", "memory": ["memory_guard_tier": "custom", "memory_guard_custom_ceiling_gb": (Double(most) / 1_073_741_824 * 10).rounded(.down) / 10]]
        try JSONSerialization.data(withJSONObject: set).write(to: desk.appendingPathComponent("settings.json"))
        v["MLX_RANK"] = "\(rank)"; v["MLX_HOSTFILE"] = list.path; v["MM_KEY"] = api?.key; v["MM_CONTEXT"] = api.map { "\($0.context)" }
        var args = [folder.appendingPathComponent("servidor.py").path, "--backend", "ring", "--port", "\(api?.port ?? AIFiles.freePort())", "--deployment-id", "monitormac", "--plan-hash", q.mark, "--plan", q.plan, "--control-host", "127.0.0.1", "--control-port", "\(talk)", "--control-token", q.token,
                    "--model", dir.path, "--state-dir", me.path, "--execution-profile", "interactive", "--sampling-rank-only", "--async-overlap",
                    "--prompt-concurrency", "1", "--prefill-step-size", "1024"] // ler um texto por vez, em blocos menores: dois juntos estouravam a memória do Mac de 16 GB (medido), e a velocidade é a mesma
        if q.mtp { args += ["--mtp", "--mtp-depth", "2", "--mtp-fixed-depth"] }
        try e.start(python, args, read: [dir], write: [OMLX.desk], env: v, engine: OMLX.engine)
    }
    static func isLoaded(_ e: EngineProcess) -> Bool { e.log.contains { $0.contains("rank_ready") } }
    /// Cada Mac só começa a responder depois deste aviso.
    static func release(_ q: MLXJoin) throws { try JSONSerialization.data(withJSONObject: ["schema_version": 1, "deployment_id": "monitormac", "plan_hash": q.mark, "world_size": 2]).write(to: desk.appendingPathComponent("parte/monitormac-serve.json"), options: .atomic) }
}

/// Porta neste Mac que entrega cada conexão a quem estiver esperando por ela. Serve para o motor daqui chamar o do outro Mac pela conexão que o outro já abriu.
@MainActor
final class BackDoor {
    private var l: NWListener?
    private var came: [NWConnection] = []
    private var waiting: [(id: UUID, k: CheckedContinuation<NWConnection?, Never>)] = []
    private(set) var port: UInt16 = 0

    func open() async throws {
        let params = TaskPipe.local(); params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let n = try NWListener(using: params); l = n
        n.newConnectionHandler = { c in c.start(queue: TaskLink.queue); Task { @MainActor in self.take(c) } }
        port = try await n.ready()
    }
    private func take(_ c: NWConnection) { if l == nil { c.cancel() } else if waiting.isEmpty { came.append(c) } else { waiting.removeFirst().k.resume(returning: c) } }
    func next(_ id: UUID) async -> NWConnection? {
        if l == nil { return nil }; if !came.isEmpty { return came.removeFirst() }
        return await withCheckedContinuation { waiting.append((id, $0)) }
    }
    func leave(_ id: UUID) { if let i = waiting.firstIndex(where: { $0.id == id }) { waiting.remove(at: i).k.resume(returning: nil) } }
    func close() { l?.cancel(); l = nil; came.forEach { $0.cancel() }; came = []; waiting.forEach { $0.k.resume(returning: nil) }; waiting = [] }
}

extension NWListener {
    /// Começa a escutar e devolve a porta.
    func ready() async throws -> UInt16 {
        try await withCheckedThrowingContinuation { k in
            var pending: CheckedContinuation<UInt16, Error>? = k
            stateUpdateHandler = { [self] s in
                switch s { case .ready: pending?.resume(returning: port?.rawValue ?? 0); pending = nil; case .failed(let e): pending?.resume(throwing: e); pending = nil; case .cancelled: pending?.resume(throwing: TaskError(.cancelled, "Cancelado")); pending = nil; default: break }
            }
            start(queue: TaskLink.queue)
        }
    }
}

extension TaskPipe {
    /// Conexão com um programa daqui que ainda pode estar abrindo.
    static func reach(_ port: UInt16, seconds: Double = 60) async throws -> NWConnection {
        let t0 = Date()
        while true {
            let c = NWConnection(host: "127.0.0.1", port: .init(rawValue: port)!, using: local())
            do { try await TaskLink(c).open(timeout: 5); return c } catch { c.cancel(); if Date().timeIntervalSince(t0) > seconds || Task.isCancelled { throw error }; try await Task.sleep(for: .milliseconds(100)) }
        }
    }
}
