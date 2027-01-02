import Foundation
import Network
import CryptoKit
import Security

struct TaskError: LocalizedError, Equatable {
    enum Kind { case lost, refused, render, worker, cancelled } // worker: o problema é do Mac, não da foto
    let kind: Kind
    let text: String
    init(_ kind: Kind, _ text: String) { self.kind = kind; self.text = text }
    var errorDescription: String? { text }
}

/// Conversa entre dois Macs: mensagens JSON com o tamanho na frente e, quando preciso, um arquivo logo depois.
final class TaskLink: @unchecked Sendable {
    static let queue = DispatchQueue(label: "com.monitormac.tasks.link", qos: .userInitiated)
    static let maxMessage = 1_048_576
    private static let chunk = 1_048_576
    let conn: NWConnection

    init(_ conn: NWConnection) { self.conn = conn }

    func open(timeout: TimeInterval = 10) async throws {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            var pending: CheckedContinuation<Void, Error>? = c // só é tocado na fila do link
            func finish(_ r: Result<Void, Error>) { pending?.resume(with: r); pending = nil }
            conn.stateUpdateHandler = { [conn] state in
                switch state {
                case .ready: finish(.success(()))
                case .failed(let e): finish(.failure(TaskError(.lost, "Sem conexão: \(e.localizedDescription)")))
                case .waiting(.posix(.ECONNREFUSED)): finish(.failure(TaskError(.lost, "O outro Mac recusou a conexão"))); conn.cancel()
                case .cancelled: finish(.failure(TaskError(.lost, "Conexão encerrada")))
                default: break
                }
            }
            conn.start(queue: Self.queue)
            Self.queue.asyncAfter(deadline: .now() + timeout) { [conn] in
                if pending != nil { finish(.failure(TaskError(.lost, "O outro Mac não respondeu"))); conn.cancel() }
            }
        }
    }

    func close() { conn.cancel() }

    func send(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            conn.send(content: data, completion: .contentProcessed { e in
                if let e { c.resume(throwing: TaskError(.lost, "Conexão perdida: \(e.localizedDescription)")) } else { c.resume() }
            })
        }
    }

    /// Sem resposta em `timeout` segundos a conexão é fechada.
    func receive(_ count: Int, timeout: TimeInterval = 45) async throws -> Data {
        if count == 0 { return Data() }
        let watchdog = DispatchWorkItem { [conn] in conn.cancel() }
        Self.queue.asyncAfter(deadline: .now() + timeout, execute: watchdog)
        defer { watchdog.cancel() }
        return try await withCheckedThrowingContinuation { c in
            conn.receive(minimumIncompleteLength: count, maximumLength: count) { data, _, _, e in
                if let data, data.count == count { c.resume(returning: data) } else {
                    c.resume(throwing: TaskError(.lost, e.map { "Conexão perdida: \($0.localizedDescription)" } ?? "O outro Mac encerrou a conexão"))
                }
            }
        }
    }

    func send<T: Encodable>(json value: T) async throws {
        let body = try JSONEncoder().encode(value)
        var size = UInt32(body.count).bigEndian
        try await send(Data(bytes: &size, count: 4) + body)
    }

    func receive<T: Decodable>(_ type: T.Type, timeout: TimeInterval = 45, most: Int = maxMessage) async throws -> T {
        let size = try await receive(4, timeout: timeout).reduce(0) { $0 << 8 | Int($1) }
        guard size > 0, size <= most else { throw TaskError(.refused, "Mensagem inválida") }
        return try JSONDecoder().decode(type, from: try await receive(size, timeout: timeout))
    }

    func sendFile(_ url: URL, progress: (@Sendable (Double) -> Void)? = nil) async throws {
        let h = try FileHandle(forReadingFrom: url); defer { try? h.close() }
        let total = max(1, try Self.size(of: url)); var sent: Int64 = 0
        while let part = try h.read(upToCount: Self.chunk), !part.isEmpty {
            try Task.checkCancellation()
            try await send(part); sent += Int64(part.count); progress?(Double(sent) / Double(total))
        }
    }

    /// Manda um arquivo de tamanho já combinado e devolve a assinatura do que foi.
    func sendFile(_ url: URL, size: Int64) async throws -> String {
        let h = try FileHandle(forReadingFrom: url); defer { try? h.close() }; _ = fcntl(h.fileDescriptor, F_NOCACHE, 1); var sha = SHA256(), left = size
        while left > 0 {
            guard let d = try await Task.detached(operation: { try h.read(upToCount: Int(min(left, 1_048_576))) }).value, !d.isEmpty else { throw TaskError(.refused, "O arquivo mudou durante a cópia") }
            sha.update(data: d); try await send(d); left -= Int64(d.count)
        }
        return sha.finalize().hex
    }

    /// Grava o que chega e devolve o SHA-256.
    func receiveFile(to url: URL, size: Int64, progress: (@Sendable (Int64) -> Void)? = nil) async throws -> String {
        try? FileManager.default.removeItem(at: url)
        guard FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600]) else { throw TaskError(.refused, "Não consegui gravar o arquivo recebido") }
        let h = try FileHandle(forWritingTo: url); defer { try? h.close() }
        var left = size, sha = SHA256(), shown = Date()
        while left > 0 {
            let part = try await receive(Int(min(left, Int64(Self.chunk))))
            try h.write(contentsOf: part); sha.update(data: part); left -= Int64(part.count)
            if let progress, Date().timeIntervalSince(shown) > 0.5 { shown = Date(); progress(size - left) }
        }
        return sha.finalize().hex
    }

    static func size(of url: URL) throws -> Int64 {
        (try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
    }

    static func sha256(of url: URL) throws -> String {
        let h = try FileHandle(forReadingFrom: url); defer { try? h.close() }
        var sha = SHA256()
        while let part = try h.read(upToCount: chunk), !part.isEmpty { sha.update(data: part) }
        return sha.finalize().hex
    }

    /// Conexão cifrada em que só entra quem tem o segredo criado na autorização.
    static func secure(_ keys: [(id: String, secret: Data)]) -> NWParameters {
        let tls = NWProtocolTLS.Options(); let o = tls.securityProtocolOptions
        for k in keys {
            let secret = k.secret.withUnsafeBytes { DispatchData(bytes: $0) }, id = Data(k.id.utf8).withUnsafeBytes { DispatchData(bytes: $0) }
            sec_protocol_options_add_pre_shared_key(o, secret as __DispatchData, id as __DispatchData)
        }
        sec_protocol_options_append_tls_ciphersuite(o, tls_ciphersuite_t(rawValue: UInt16(TLS_PSK_WITH_AES_128_GCM_SHA256))!)
        sec_protocol_options_set_min_tls_protocol_version(o, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(o, .TLSv12)
        return NWParameters(tls: tls, tcp: tcp())
    }

    static func plain() -> NWParameters { NWParameters(tls: nil, tcp: tcp()) }

    private static func tcp() -> NWProtocolTCP.Options {
        let t = NWProtocolTCP.Options(); t.enableKeepalive = true; t.keepaliveIdle = 15; t.keepaliveInterval = 5; t.keepaliveCount = 3; t.noDelay = true
        return t
    }
}

extension Sequence where Element == UInt8 {
    var hex: String { map { String(format: "%02x", $0) }.joined() }
}
