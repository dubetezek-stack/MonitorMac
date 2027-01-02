import Foundation
import Network
import Metal

/// Pastas e programas da IA local.
enum AIFiles {
    static let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("MonitorMac/IA", isDirectory: true)
    static var models: URL {
        #if DEBUG
        if let t = ProcessInfo.processInfo.environment["MODELOS"] { return URL(fileURLWithPath: t, isDirectory: true) }
        #endif
        return folder.appendingPathComponent("modelos", isDirectory: true)
    }
    static var cache: URL { folder.appendingPathComponent("pedacos", isDirectory: true) }
    /// O que o llama.cpp já leu das conversas. Ao religar, ele continua daqui sem ler tudo de novo.
    static var told: URL { folder.appendingPathComponent("lidas", isDirectory: true) }
    /// Espaço para isso, em MB: até 10 GB, e nada se o disco está apertado.
    static func toldRoom(free: Int64) -> Int { let n = min(10_240, Int((free - 20_000_000_000) / 4_194_304)); return n < 1024 ? 0 : n }
    /// Endereço e chave para o MacClusterIA (extensão do editor).
    static var api: URL { folder.appendingPathComponent("api.json") }
    static let engine = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/llama", isDirectory: true)
    static var engineVersion: String? { try? String(contentsOf: engine.appendingPathComponent("versao.txt"), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines) }
    /// Memória que a GPU deste Mac pode usar
    static let gpuBytes = Int64(MTLCreateSystemDefaultDevice()?.recommendedMaxWorkingSetSize ?? 0)

    /// Memória livre de verdade para um modelo agora: desconta o que os programas abertos usam. A parte comprimida não conta, porque o macOS a leva para o disco.
    static func room() -> Int64 {
        var v = vm_statistics64(), n = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let ok = withUnsafeMutablePointer(to: &v) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &n) } } == KERN_SUCCESS
        guard ok else { return gpuBytes }
        let used = (Int64(v.internal_page_count) + Int64(v.wire_count)) * Int64(vm_kernel_page_size)
        return max(0, min(gpuBytes, Int64(ProcessInfo.processInfo.physicalMemory) - used))
    }

    static func make(_ u: URL) { try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]) }
    static func size(_ u: URL) -> Int64 {
        (FileManager.default.enumerator(at: u, includingPropertiesForKeys: [.fileSizeKey])?.allObjects as? [URL] ?? []).reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
    }
    static func freePort() -> UInt16 {
        let s = socket(AF_INET, SOCK_STREAM, 0); defer { close(s) }
        var a = sockaddr_in(); a.sin_len = 16; a.sin_family = sa_family_t(AF_INET); a.sin_addr.s_addr = UInt32(0x7F000001).bigEndian; var n = socklen_t(16)
        return withUnsafeMutablePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(s, $0, 16) == 0 && getsockname(s, $0, &n) == 0 } } ? UInt16(bigEndian: a.sin_port) : 0
    }
    static func isOpen(_ port: UInt16) -> Bool {
        let s = socket(AF_INET, SOCK_STREAM, 0); defer { close(s) }
        var a = sockaddr_in(); a.sin_len = 16; a.sin_family = sa_family_t(AF_INET); a.sin_port = port.bigEndian; a.sin_addr.s_addr = UInt32(0x7F000001).bigEndian
        return withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(s, $0, 16) == 0 } }
    }
}

/// Um programa do motor rodando isolado: só fala com este próprio Mac, só lê o modelo e só grava onde precisa.
final class EngineProcess: TaskRunner, @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var lines: [String] = []
    private var asked = false
    var onExit: (@Sendable (Bool, String) -> Void)?

    func run(_ spec: TaskSpec, input: URL, work: URL, progress: @escaping @Sendable (Double, String) -> Void) async throws -> [URL] { [] }

    static func sandbox(read: [URL], write: [URL], engine: URL = AIFiles.engine) -> String {
        func q(_ u: URL) -> String { let p = u.path.withCString { p in realpath(p, nil).map { r in defer { free(r) }; return String(cString: r) } } ?? u.path; return "\"" + p.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\"" }
        let temp = FileManager.default.temporaryDirectory.deletingLastPathComponent(), home = FileManager.default.homeDirectoryForCurrentUser
        return """
        (version 1)(allow default)
        (deny network*)(allow network-bind (local ip "localhost:*"))(allow network-inbound (local ip "localhost:*"))(allow network-outbound (remote ip "localhost:*"))
        (deny process-exec*)(allow process-exec* (subpath \(q(engine))))
        (deny file-write*)(allow file-write* (subpath \(q(temp))) (subpath "/dev") \(write.map { "(subpath \(q($0)))" }.joined(separator: " ")))
        (deny file-read-data (subpath \(q(home))))
        (allow file-read-data (subpath \(q(engine))) (subpath \(q(temp))) \((read + write).map { "(subpath \(q($0)))" }.joined(separator: " ")))
        """
    }

    func start(_ program: String, _ args: [String], read: [URL] = [], write: [URL] = [], env extra: [String: String] = [:], engine: URL = AIFiles.engine) throws {
        let tool = engine.appendingPathComponent(program)
        guard FileManager.default.isExecutableFile(atPath: tool.path) else { throw TaskError(.worker, "Esta cópia do MonitorMac veio sem o motor de IA") }
        let p = Process(), pipe = Pipe(); p.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
        p.arguments = ["-p", Self.sandbox(read: read, write: write, engine: engine), tool.path] + args
        p.environment = ProcessInfo.processInfo.environment.filter { !["LLAMA_", "GGML_", "DYLD_", "HF_", "PYTHON", "OMLX_", "MLX_"].contains(where: $0.key.hasPrefix) }.merging(extra) { $1 }
        p.standardOutput = pipe; p.standardError = pipe; p.standardInput = FileHandle.nullDevice; p.currentDirectoryURL = URL(fileURLWithPath: "/")
        pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData; if d.isEmpty { h.readabilityHandler = nil; return }
            guard let self else { return }
            self.lock.withLock { self.lines += String(decoding: d, as: UTF8.self).split(whereSeparator: \.isNewline).map(String.init); if self.lines.count > 400 { self.lines.removeFirst(self.lines.count - 300) } }
        }
        p.terminationHandler = { [weak self] _ in guard let self else { return }; let a = self.lock.withLock { self.process = nil; return self.asked }; self.onExit?(a, self.why) }
        try lock.withLock { if asked { throw TaskError(.cancelled, "Cancelado") }; try p.run(); process = p }
    }

    var running: Bool { lock.withLock { process?.isRunning ?? false } }
    /// Memória que o programa ocupa agora
    var memory: Int64 {
        guard let id = lock.withLock({ process?.processIdentifier }) else { return 0 }; var r = rusage_info_v4()
        let ok = withUnsafeMutablePointer(to: &r) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(id, RUSAGE_INFO_V4, $0) } }; return ok == 0 ? Int64(r.ri_phys_footprint) : 0
    }
    var log: [String] { lock.withLock { lines } }
    /// Última linha que parece explicar uma falha
    var why: String { let l = log.filter { !$0.contains(".dylib") && !$0.contains("0x0000") }; return String((l.last { s in ["error", "failed", "unable", "abort"].contains { s.lowercased().contains($0) } } ?? l.last ?? "").suffix(220)) }

    /// `now`: encerra na hora. O motor do cluster aborta, com relatório de erro, se as conexões somem antes dele.
    func stop(now: Bool) {
        let p = lock.withLock { () -> Process? in asked = true; return process }
        guard let p, p.isRunning else { return }
        if now { kill(p.processIdentifier, SIGKILL); return }
        kill(p.processIdentifier, SIGCONT); p.terminate()
        DispatchQueue.global().asyncAfter(deadline: .now() + 6) { if p.isRunning { kill(p.processIdentifier, SIGKILL) } }
    }
    func stop() { stop(now: false) }
    func setSuspended(_ on: Bool) { if let p = lock.withLock({ process }), p.isRunning { kill(p.processIdentifier, on ? SIGSTOP : SIGCONT) } }
}

/// Liga duas conexões: o que entra em uma sai na outra.
enum TaskPipe {
    /// Conexão dentro deste Mac, sem segurar pacotes pequenos: cada palavra da IA troca vários deles.
    static func local() -> NWParameters { let t = NWProtocolTCP.Options(); t.noDelay = true; return NWParameters(tls: nil, tcp: t) }
    static func join(_ a: NWConnection, _ b: NWConnection, count: (@Sendable (Int) -> Void)? = nil) async {
        await withTaskGroup(of: Void.self) { g in
            g.addTask { await pump(a, b, count) }; g.addTask { await pump(b, a, count) }
            await g.next(); a.cancel(); b.cancel() // uma ponta fechou: fecha a outra
        }
    }
    private static func pump(_ from: NWConnection, _ to: NWConnection, _ count: (@Sendable (Int) -> Void)?) async {
        while let d = await read(from) {
            let ok = await withCheckedContinuation { c in to.send(content: d, completion: .contentProcessed { c.resume(returning: $0 == nil) }) }
            if !ok { return }; count?(d.count)
        }
    }
    private static func read(_ c: NWConnection) async -> Data? {
        await withCheckedContinuation { k in c.receive(minimumIncompleteLength: 1, maximumLength: 4_194_304) { d, _, _, _ in k.resume(returning: d.flatMap { $0.isEmpty ? nil : $0 }) } }
    }
}
