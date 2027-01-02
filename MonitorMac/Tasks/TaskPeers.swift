import Foundation
import CryptoKit

/// Mac autorizado. `inbound`: pode mandar tarefas para este Mac. `outbound`: aceita tarefas deste Mac.
struct TaskPeer: Codable, Identifiable, Hashable {
    let id: String
    var name: String
    var inboundSecret: Data?
    var outboundSecret: Data?
    /// "fone": só acompanha e controla as tarefas, não manda trabalho
    var role: String?
    /// Placas de rede, para acordar o Mac quando ele estiver dormindo
    var macs: [String]?
    var isPhone: Bool { role == "fone" }
}

/// Nome curto de um Mac: "MacBook Pro de Eduardo (2)" vira "MacBook Pro". Com dois iguais na lista, mostra o que separa um do outro.
enum MacName {
    private static func cut(_ n: String, _ r: String) -> String { let s = n.replacingOccurrences(of: r, with: "", options: .regularExpression); return s.isEmpty ? n : s }
    static func short(_ n: String, among all: [String] = []) -> String {
        let base = { cut($0, #" (de|do|da) .+$| \(\d+\)$"#) }, owner = { cut($0, #" \(\d+\)$"#) }, me = base(n), twins = all.filter { $0 != n && base($0) == me }
        return twins.isEmpty ? me : twins.contains { owner($0) == owner(n) } ? n : owner(n)
    }
}

@MainActor
final class TaskPeers: ObservableObject {
    static let shared = TaskPeers(folder: defaultFolder)
    nonisolated static var defaultFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("MonitorMac/Tarefas", isDirectory: true)
    }

    let folder: URL
    let myID: String
    let myName: String
    @Published private(set) var list: [TaskPeer] = []
    /// Quando cada um entrou, só enquanto o app está aberto
    private(set) var joined: [String: Date] = [:]
    private var file: URL { folder.appendingPathComponent("autorizados.json") }

    init(folder: URL, name: String? = nil) {
        self.folder = folder
        #if os(macOS)
        myName = name ?? Host.current().localizedName ?? ProcessInfo.processInfo.hostName
        #else
        myName = name ?? "iPhone"
        #endif
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let idFile = folder.appendingPathComponent("id.txt")
        if let saved = try? String(contentsOf: idFile, encoding: .utf8), UUID(uuidString: saved) != nil { myID = saved } else {
            myID = UUID().uuidString; try? myID.write(to: idFile, atomically: true, encoding: .utf8)
        }
        if let d = try? Data(contentsOf: file), let l = try? JSONDecoder().decode([TaskPeer].self, from: d) { list = l }
    }

    func add(id: String, name: String, secret: Data, inbound: Bool, role: String? = nil) {
        var p = list.first { $0.id == id } ?? TaskPeer(id: id, name: name)
        p.name = name; p.role = role
        if inbound { p.inboundSecret = secret } else { p.outboundSecret = secret }
        list.removeAll { $0.id == id }; list.append(p); save()
    }

    /// Mac do cluster: um pode usar o outro, nos dois sentidos.
    func join(id: String, name: String, secret: Data) { joined[id] = Date(); add(id: id, name: name, secret: secret, inbound: true); add(id: id, name: name, secret: secret, inbound: false) }

    func leave(_ id: String) { list.removeAll { $0.id == id }; save() }

    func secret(from id: String) -> Data? { list.first { $0.id == id }?.inboundSecret }

    func remember(_ id: String, macs: [String]) {
        guard let i = list.firstIndex(where: { $0.id == id }), !macs.isEmpty, list[i].macs != macs else { return }
        list[i].macs = Array(macs.prefix(8)); save()
    }

    func remove(_ id: String, inbound: Bool) {
        guard let i = list.firstIndex(where: { $0.id == id }) else { return }
        if inbound { list[i].inboundSecret = nil } else { list[i].outboundSecret = nil }
        if list[i].inboundSecret == nil && list[i].outboundSecret == nil { list.remove(at: i) }
        save()
    }

    private func save() {
        guard let d = try? JSONEncoder().encode(list) else { return }
        try? d.write(to: file, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}

/// Autorização com código igual nas duas telas. Quem pede se compromete com a própria chave antes de ver a do outro,
/// então ninguém no meio do caminho consegue fabricar um código igual.
enum TaskPairing {
    struct Ask: Codable { let id: String; let name: String; let role: String; let commit: Data }
    struct Answer: Codable { let id: String; let name: String; let key: Data; let nonce: Data }
    struct Reveal: Codable { let key: Data; let nonce: Data }
    struct Verdict: Codable { let ok: Bool }
    struct Outcome { let id: String; let name: String; let role: String; let code: String; let secret: Data }

    static func clean(_ s: String) -> String {
        let t = String(s.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }.prefix(60)); return t.isEmpty ? "Mac" : t
    }

    private static func nonce() -> Data { SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) } }

    static func derive(asker: Ask, answer: Answer, reveal: Reveal, mine: Curve25519.KeyAgreement.PrivateKey, theirs: Data, id: String, name: String) throws -> Outcome {
        var h = SHA256()
        for part in [Data(asker.id.utf8), Data(asker.role.utf8), Data(answer.id.utf8), reveal.key, answer.key, reveal.nonce, answer.nonce] {
            var n = UInt32(part.count).bigEndian; h.update(data: Data(bytes: &n, count: 4)); h.update(data: part)
        }
        let transcript = Data(h.finalize())
        let number = SHA256.hash(data: Data("codigo".utf8) + transcript).prefix(8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) } % 1_000_000
        let shared = try mine.sharedSecretFromKeyAgreement(with: .init(rawRepresentation: theirs))
        let key = shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: transcript, sharedInfo: Data("monitormac-tarefas".utf8), outputByteCount: 32)
        return Outcome(id: id, name: clean(name), role: asker.role, code: String(format: "%06d", number), secret: key.withUnsafeBytes { Data($0) })
    }

    static func ask(_ link: TaskLink, id: String, name: String, role: String = "mac") async throws -> Outcome {
        let mine = Curve25519.KeyAgreement.PrivateKey(); let reveal = Reveal(key: mine.publicKey.rawRepresentation, nonce: nonce())
        let ask = Ask(id: id, name: name, role: role, commit: Data(SHA256.hash(data: reveal.key + reveal.nonce)))
        try await link.send(json: ask)
        let answer = try await link.receive(Answer.self, timeout: 15)
        guard UUID(uuidString: answer.id) != nil, answer.nonce.count == 32 else { throw TaskError(.refused, "Resposta inválida") }
        try await link.send(json: reveal)
        return try derive(asker: ask, answer: answer, reveal: reveal, mine: mine, theirs: answer.key, id: answer.id, name: answer.name)
    }

    static func answer(_ link: TaskLink, id: String, name: String) async throws -> Outcome {
        let ask = try await link.receive(Ask.self, timeout: 15)
        guard UUID(uuidString: ask.id) != nil, ask.id != id, ["mac", "fone"].contains(ask.role) else { throw TaskError(.refused, "Pedido inválido") }
        let mine = Curve25519.KeyAgreement.PrivateKey(); let answer = Answer(id: id, name: name, key: mine.publicKey.rawRepresentation, nonce: nonce())
        try await link.send(json: answer)
        let reveal = try await link.receive(Reveal.self, timeout: 15)
        guard reveal.nonce.count == 32, Data(SHA256.hash(data: reveal.key + reveal.nonce)) == ask.commit else { throw TaskError(.refused, "Pedido adulterado") }
        return try derive(asker: ask, answer: answer, reveal: reveal, mine: mine, theirs: reveal.key, id: ask.id, name: ask.name)
    }
}
