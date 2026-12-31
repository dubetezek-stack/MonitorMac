import Foundation

/// Conta ao iPhone quais apps estão abertos nele. O iOS não deixa um app ver os outros, mas o Xcode do Mac consegue ler de um iPhone pareado. Só lê: não abre nem fecha nada.
actor PhoneInspector {
    static let shared = PhoneInspector()
    private static let tool = "/Library/Developer/PrivateFrameworks/CoreDevice.framework/Versions/A/Resources/bin/devicectl"
    private static let icons = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("MonitorMac/icones-iphone", isDirectory: true)

    private struct Out<T: Decodable>: Decodable { let result: T }
    struct Devices: Decodable { struct Device: Decodable { struct Hard: Decodable { let productType: String?; let reality: String? }; struct Props: Decodable { let osVersionNumber: String? }; let identifier: String; let hardwareProperties: Hard; let deviceProperties: Props }; let devices: [Device] }
    struct Apps: Decodable { struct App: Decodable { let bundleIdentifier: String; let name: String; let version: String?; let url: String; let hidden: Bool?; let removable: Bool?; let appClip: Bool? }; let apps: [App] }
    struct Running: Decodable { struct Process: Decodable { let executable: String?; let processIdentifier: Int }; let runningProcesses: [Process] }

    private var devices: [String: String] = [:]
    private var installed: (device: String, date: Date, apps: [Apps.App])?

    /// `phone`: "iPhone18,2|27.2.1", o modelo e o sistema de quem pergunta.
    func apps(_ phone: String) async throws -> [PhoneApp] {
        let d = try await device(phone); async let procs = ask(Running.self, ["device", "info", "processes", "--device", d])
        if installed?.device != d || Date().timeIntervalSince(installed!.date) > 120 { installed = (d, Date(), try await ask(Apps.self, ["device", "info", "apps", "--device", d, "--include-all-apps"]).apps) }
        return Self.join(installed?.apps ?? [], try await procs.runningProcesses)
    }
    func icon(_ bundle: String, _ phone: String) async throws -> Data {
        guard Self.isBundle(bundle) else { throw TaskError(.refused, "App inválido") }; let f = Self.icons.appendingPathComponent(bundle + ".png")
        if let d = try? Data(contentsOf: f), let made = (try? f.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate, Date().timeIntervalSince(made) < 30 * 86400 { return d }
        let id = try await device(phone); try FileManager.default.createDirectory(at: Self.icons, withIntermediateDirectories: true)
        let tmp = Self.icons.appendingPathComponent(UUID().uuidString + ".png"); defer { try? FileManager.default.removeItem(at: tmp) }
        try await run(["device", "info", "appIcon", "--device", id, "--app-bundle-id", bundle, "--width", "60", "--height", "60", "--scale", "2", "--destination", tmp.path])
        let d = try Data(contentsOf: tmp); guard d.count < 400_000 else { throw TaskError(.refused, "Ícone grande demais") }; try d.write(to: f, options: .atomic); return d
    }

    static func isBundle(_ s: String) -> Bool { (1...155).contains(s.count) && !s.hasPrefix("-") && !s.hasPrefix(".") && s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0)) } }
    /// Só o programa principal de cada app; extensões e serviços ficam de fora. O aberto por último vem primeiro.
    static func join(_ apps: [Apps.App], _ procs: [Running.Process]) -> [PhoneApp] {
        func plain(_ s: String) -> String { var s = s.replacingOccurrences(of: "file:///private/", with: "file:///"); while s.hasSuffix("/") { s.removeLast() }; return s }
        var pids: [String: Int] = [:]
        for p in procs { guard let e = p.executable, let r = e.range(of: ".app/", options: .backwards), !e[r.upperBound...].contains("/"), !e.contains(".appex/") else { continue }; let k = plain(String(e[..<r.upperBound])); pids[k] = max(pids[k] ?? 0, p.processIdentifier) }
        let known: Set = ["com.apple.Preferences", "com.apple.mobilephone"]
        return apps.compactMap { a in guard a.hidden != true, a.appClip != true, a.removable == true || known.contains(a.bundleIdentifier), let pid = pids[plain(a.url)] else { return nil }; return PhoneApp(id: a.bundleIdentifier, name: a.name, version: a.version, pid: pid) }.sorted { $0.pid > $1.pid }
    }

    private func device(_ phone: String) async throws -> String {
        if let d = devices[phone] { return d }; let p = phone.split(separator: "|").map(String.init); guard p.count == 2 else { throw TaskError(.refused, "iPhone inválido") }
        let found = try await ask(Devices.self, ["list", "devices"]).devices.filter { $0.hardwareProperties.reality == "physical" && $0.hardwareProperties.productType == p[0] && $0.deviceProperties.osVersionNumber == p[1] }
        guard found.count == 1 else { throw TaskError(.refused, found.isEmpty ? "Este iPhone não está pareado com o Xcode deste Mac" : "Há mais de um iPhone igual pareado neste Mac") }
        devices[phone] = found[0].identifier; return found[0].identifier
    }
    private func ask<T: Decodable>(_ t: T.Type, _ args: [String]) async throws -> T {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("mm-\(UUID().uuidString).json"); defer { try? FileManager.default.removeItem(at: f) }
        try await run(args + ["--json-output", f.path]); return try JSONDecoder().decode(Out<T>.self, from: Data(contentsOf: f)).result
    }
    private func run(_ args: [String]) async throws {
        guard FileManager.default.isExecutableFile(atPath: Self.tool) else { throw TaskError(.refused, "Este Mac não tem o Xcode") }
        let p = Process(); p.executableURL = URL(fileURLWithPath: Self.tool); p.arguments = args + ["--timeout", "15"]; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
        let code: Int32 = try await withCheckedThrowingContinuation { k in p.terminationHandler = { k.resume(returning: $0.terminationStatus) }; do { try p.run(); DispatchQueue.global().asyncAfter(deadline: .now() + 20) { if p.isRunning { p.terminate() } } } catch { p.terminationHandler = nil; k.resume(throwing: error) } }
        guard code == 0 else { devices = [:]; throw TaskError(.lost, "O Mac não conseguiu falar com o iPhone. Deixe os dois na mesma rede e o iPhone desbloqueado.") }
    }
}
