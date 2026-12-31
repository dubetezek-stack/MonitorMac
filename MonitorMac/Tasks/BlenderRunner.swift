import Foundation

struct SceneInfo: Codable, Equatable {
    var cameras: [String]
    var activeCamera: String?
    var frameStart: Int
    var frameEnd: Int
    var width: Int
    var height: Int
    var samples: Int?
    var engine: String
    var scripts: Bool
    var physics: Bool
}

/// Abre o Blender sem janela. Só roda os roteiros fixos daqui de dentro; os scripts guardados nas cenas ficam desligados.
final class BlenderRunner: TaskRunner, @unchecked Sendable {
    static let pathKey = "MonitorMac.BlenderPath"

    static func locate() -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let options = [UserDefaults.standard.string(forKey: pathKey), "/Applications/Blender.app", "\(home)/Applications/Blender.app"].compactMap { $0 }
        return options.map { URL(fileURLWithPath: $0).appendingPathComponent("Contents/MacOS/Blender") }.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    private static let versionLock = NSLock()
    nonisolated(unsafe) private static var versionCache: [String: String] = [:]

    /// "5.2.3"; bloqueia por um instante na primeira vez
    static func version(_ blender: URL) -> String? {
        versionLock.lock(); defer { versionLock.unlock() }
        let stamp = (try? FileManager.default.attributesOfItem(atPath: blender.path)[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let key = "\(blender.path)|\(stamp)"
        if let v = versionCache[key] { return v }
        let p = Process(), out = Pipe(); p.executableURL = blender; p.arguments = ["--version"]; p.standardOutput = out; p.standardError = FileHandle.nullDevice
        let ended = Self.exitSignal(p)
        guard (try? p.run()) != nil else { return nil }
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self); ended.wait()
        guard let v = text.split(whereSeparator: \.isNewline).first?.split(separator: " ").dropFirst().first.map(String.init) else { return nil }
        versionCache[key] = v; return v
    }

    static func sameSeries(_ a: String?, _ b: String?) -> Bool {
        guard let a, let b else { return false }
        return a.split(separator: ".").prefix(2) == b.split(separator: ".").prefix(2)
    }

    /// `waitUntilExit` fora da thread principal às vezes não percebe o fim do processo e trava; este sinal não.
    private static func exitSignal(_ p: Process) -> DispatchSemaphore {
        let s = DispatchSemaphore(value: 0); p.terminationHandler = { _ in s.signal() }; return s
    }

    private let lock = NSLock()
    private var process: Process?
    private var stopped = false

    func run(_ spec: TaskSpec, input: URL, work: URL, progress: @escaping @Sendable (Double, String) -> Void) async throws -> [URL] {
        [try await render(scene: input, spec: spec, workFolder: work, progress: progress)]
    }

    /// Congela o Blender enquanto o Mac esfria.
    func setSuspended(_ on: Bool) {
        lock.lock(); let p = process; lock.unlock()
        if let p, p.isRunning { kill(p.processIdentifier, on ? SIGSTOP : SIGCONT) }
    }

    func stop() {
        lock.lock(); stopped = true; let p = process; lock.unlock()
        guard let p, p.isRunning else { return }
        kill(p.processIdentifier, SIGCONT); p.terminate()
        DispatchQueue.global().asyncAfter(deadline: .now() + 4) { if p.isRunning { kill(p.processIdentifier, SIGKILL) } }
    }

    func inspect(_ scene: URL) async throws -> SceneInfo {
        let lines = try await run(scene: scene, script: Self.inspectScript, arguments: [], sandboxFolder: nil)
        guard let json = lines.last(where: { $0.hasPrefix("@@CENA ") })?.dropFirst(7), let info = try? JSONDecoder().decode(SceneInfo.self, from: Data(json.utf8)) else { throw TaskError(.render, "Não consegui ler essa cena") }
        return info
    }

    /// Cópia com texturas e arquivos ligados dentro de um .blend só. Devolve o que não coube. O original não é tocado.
    func pack(_ scene: URL, to out: URL) async throws -> [String] {
        let lines = try await run(scene: scene, script: Self.packScript, arguments: [out.path], sandboxFolder: nil)
        guard FileManager.default.fileExists(atPath: out.path) else { throw TaskError(.render, "Não consegui preparar a cópia da cena") }
        return lines.filter { $0.hasPrefix("@@FORA ") }.map { String($0.dropFirst(7)) }
    }

    func render(scene: URL, spec: TaskSpec, workFolder: URL, progress: @escaping @Sendable (Double, String) -> Void) async throws -> URL {
        let out = workFolder.appendingPathComponent("saida.png"), order = workFolder.appendingPathComponent("pedido.json")
        try? FileManager.default.removeItem(at: out)
        try JSONEncoder().encode(spec).write(to: order)
        _ = try await run(scene: scene, script: Self.renderScript, arguments: [order.path, out.path], sandboxFolder: workFolder) { line in
            guard line.hasPrefix("@@") else { return }
            if let r = line.range(of: #"Sample (\d+)/(\d+)"#, options: .regularExpression) {
                let n = line[r].dropFirst(7).split(separator: "/").compactMap { Double($0) }
                if n.count == 2, n[1] > 0 { progress(min(1, n[0] / n[1]), "Renderizando") }
            } else { progress(0, "Preparando a cena") }
        }
        guard let h = try? FileHandle(forReadingFrom: out), let head = try? h.read(upToCount: 8), head == Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) else { throw TaskError(.render, "O Blender terminou sem gerar a imagem") }
        return out
    }

    // MARK: - Processo

    private func run(scene: URL, script: String, arguments: [String], sandboxFolder: URL?, line onLine: (@Sendable (String) -> Void)? = nil) async throws -> [String] {
        guard let blender = Self.locate() else { throw TaskError(.render, "O Blender não está instalado neste Mac") }
        let scriptFile = FileManager.default.temporaryDirectory.appendingPathComponent("monitormac-\(UUID().uuidString).py")
        defer { try? FileManager.default.removeItem(at: scriptFile) }
        let p = Process(), pipe = Pipe()
        var args = ["-b", "--factory-startup", "--disable-autoexec", scene.path, "--python-exit-code", "7"]
        if let sandboxFolder {
            let copy = sandboxFolder.appendingPathComponent("roteiro.py"); try script.write(to: copy, atomically: true, encoding: .utf8)
            args += ["-P", copy.path, "--"] + arguments
            p.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
            p.arguments = ["-p", Self.sandbox(work: sandboxFolder, scene: scene, blender: blender), blender.path] + args
        } else {
            try script.write(to: scriptFile, atomically: true, encoding: .utf8)
            p.executableURL = blender; p.arguments = args + ["-P", scriptFile.path, "--"] + arguments
        }
        p.standardOutput = pipe; p.standardError = pipe; p.standardInput = FileHandle.nullDevice
        var env = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("BLENDER_") && !$0.key.hasPrefix("PYTHON") && !$0.key.hasPrefix("DYLD_") }
        env["PYTHONDONTWRITEBYTECODE"] = "1"; p.environment = env

        let ended = Self.exitSignal(p)
        lock.lock()
        if stopped { lock.unlock(); throw TaskError(.cancelled, "Cancelado") }
        process = p
        do { try p.run() } catch { process = nil; lock.unlock(); throw TaskError(.render, "Não consegui abrir o Blender: \(error.localizedDescription)") }
        lock.unlock()

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { c in
                DispatchQueue.global(qos: .userInitiated).async { [self] in
                    var buffer = Data(), kept: [String] = []
                    let h = pipe.fileHandleForReading
                    while case let d = h.availableData, !d.isEmpty {
                        buffer.append(d)
                        while let nl = buffer.firstIndex(of: 10) {
                            let s = String(decoding: buffer[buffer.startIndex..<nl], as: UTF8.self); buffer.removeSubrange(buffer.startIndex...nl)
                            onLine?(s)
                            if !s.hasPrefix("@@S ") { kept.append(s); if kept.count > 4000 { kept.removeFirst(1000) } }
                        }
                    }
                    ended.wait()
                    lock.lock(); process = nil; let wasStopped = stopped; lock.unlock()
                    if wasStopped { c.resume(throwing: TaskError(.cancelled, "Cancelado")); return }
                    if p.terminationStatus != 0 {
                        let why = kept.last { $0.contains("Error") && !$0.contains("script failed") || $0.lowercased().contains("out of memory") } ?? kept.last ?? ""
                        c.resume(throwing: TaskError(.render, "O Blender parou (\(p.terminationStatus)). \(why.prefix(200))")); return
                    }
                    c.resume(returning: kept)
                }
            }
        } onCancel: { self.stop() }
    }

    /// O Blender só grava na pasta da tarefa e nos temporários, não lê a pasta pessoal e não usa a rede.
    private static func sandbox(work: URL, scene: URL, blender: URL) -> String {
        func q(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\"" }
        func real(_ u: URL) -> String { u.path.withCString { p in realpath(p, nil).map { r in defer { free(r) }; return String(cString: r) } } ?? u.path }
        let home = real(FileManager.default.homeDirectoryForCurrentUser)
        let app = real(blender.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent())
        let temp = real(FileManager.default.temporaryDirectory.deletingLastPathComponent())
        return """
        (version 1)(allow default)(deny network*)
        (deny file-write*)
        (allow file-write* (subpath \(q(real(work)))) (subpath \(q(temp))) (subpath \(q(home + "/Library/Caches"))) (subpath "/dev"))
        (deny file-read-data (subpath \(q(home))))
        (allow file-read-data (subpath \(q(real(work)))) (literal \(q(real(scene)))) (subpath \(q(app))) (subpath \(q(home + "/Library/Caches"))) (subpath \(q(temp))))
        """
    }

    #if DEBUG
    /// Tenta sair do isolamento; devolve o que conseguiu.
    func probe(_ scene: URL, work: URL) async throws -> [String] {
        try await run(scene: scene, script: """
        import os, socket
        H = os.path.expanduser('~')
        def t(n, f):
            try: f(); print('@@ESCAPOU ' + n, flush=True)
            except OSError: print('@@BLOQUEADO ' + n, flush=True)
        t('gravar na pasta pessoal', lambda: open(H + '/monitormac-teste.txt', 'w'))
        t('gravar em Documentos', lambda: open(H + '/Documents/monitormac-teste.txt', 'w'))
        t('ler arquivo pessoal', lambda: open(H + '/.zshrc').read() if os.path.exists(H + '/.zshrc') else open(H + '/.CFUserTextEncoding').read())
        t('ler autorizados', lambda: open(H + '/Library/Application Support/MonitorMac/Tarefas/id.txt').read())
        t('usar a rede', lambda: socket.create_connection(('127.0.0.1', 22), 2))
        t('abrir programa que grava', lambda: (_ for _ in ()).throw(OSError()) if os.system('touch ' + H + '/monitormac-teste2.txt 2>/dev/null') else None)
        """, arguments: [], sandboxFolder: work).filter { $0.hasPrefix("@@") }
    }
    #endif

    // MARK: - Roteiros

    private static let externalHelper = """
    import bpy, os, sys, json
    A = sys.argv[sys.argv.index('--') + 1:]
    S = bpy.context.scene
    def fora():
        r = set()
        for p in bpy.utils.blend_paths(absolute=True, packed=False, local=False): r.add(p)
        for i in bpy.data.images:
            if i.source in {'MOVIE', 'SEQUENCE'} and i.filepath: r.add(bpy.path.abspath(i.filepath))
        return sorted(os.path.basename(p.rstrip('/')) or p for p in r)

    """

    private static let inspectScript = externalHelper + """
    c = [o.name for o in S.objects if o.type == 'CAMERA']
    r = S.render
    print('@@CENA ' + json.dumps(dict(cameras=sorted(c), activeCamera=S.camera.name if S.camera else None, frameStart=S.frame_start, frameEnd=S.frame_end,
        width=r.resolution_x * r.resolution_percentage // 100, height=r.resolution_y * r.resolution_percentage // 100,
        samples=S.cycles.samples if r.engine == 'CYCLES' else None, engine=r.engine,
        scripts=any(t.use_module for t in bpy.data.texts),
        physics=bool(S.rigidbody_world) or any(m.type in {'CLOTH', 'FLUID', 'SOFT_BODY', 'DYNAMIC_PAINT', 'PARTICLE_SYSTEM'} for o in S.objects for m in o.modifiers))), flush=True)
    """

    private static let packScript = externalHelper + """
    for op in (bpy.ops.file.pack_libraries, bpy.ops.file.pack_all):
        try: op()
        except RuntimeError as e: print('aviso', e)
    for i in bpy.data.images:
        if not i.packed_file and i.source in {'FILE', 'TILED'} and i.filepath:
            try: i.pack()
            except RuntimeError as e: print('aviso', e)
    bpy.ops.wm.save_as_mainfile(filepath=A[0], copy=True, compress=True)
    bpy.ops.wm.open_mainfile(filepath=A[0], load_ui=False, use_scripts=False)
    S = bpy.context.scene
    for p in fora(): print('@@FORA ' + p, flush=True)
    """

    private static let renderScript = externalHelper + """
    J = json.load(open(A[0])); R = S.render
    if J.get('camera'):
        o = S.objects.get(J['camera'])
        if o is None or o.type != 'CAMERA': raise RuntimeError('a camera nao existe na cena')
        for m in S.timeline_markers: m.camera = None
        S.camera = o
    if S.camera is None: raise RuntimeError('a cena nao tem camera')
    if J.get('width'):
        w = int(J['width']); R.resolution_y = max(1, round(R.resolution_y * w / R.resolution_x)); R.resolution_x = w; R.resolution_percentage = 100
    if R.engine == 'CYCLES':
        p = bpy.context.preferences.addons['cycles'].preferences; p.compute_device_type = 'METAL'; p.get_devices()
        for d in p.devices: d.use = d.type == 'METAL'
        S.cycles.device = 'GPU' if any(d.use for d in p.devices) else 'CPU'
        if J.get('samples'): S.cycles.samples = int(J['samples'])
    I = R.image_settings
    if hasattr(I, 'media_type'): I.media_type = 'IMAGE'
    I.file_format = 'PNG'
    R.use_file_extension = False; R.filepath = A[1]
    if J.get('frame') is not None: S.frame_set(int(J['frame']))
    bpy.app.handlers.render_stats.append(lambda *a: print('@@S', a[0], flush=True))
    bpy.ops.render.render(write_still=True)
    """
}
