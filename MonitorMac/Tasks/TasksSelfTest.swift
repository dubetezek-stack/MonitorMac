#if DEBUG
import AppKit
import Network
import SwiftUI

/// Testes sem janela, só na versão de desenvolvimento:
///   --tasks-test cena.blend pasta [fala.aiff video.mov]   tudo neste Mac, com dois "Macs" de mentira
///   --tasks-worker pasta               ajudante que aceita a autorização sozinho
///   --tasks-network cena.blend pasta [fala.aiff video.mov]   acha os ajudantes na rede e divide com eles
///   --tasks-preview pasta [cena]       imagens da aba
@MainActor
enum TasksSelfTest {
    static var bad = 0
    static func say(_ s: String) { print(s); fflush(stdout) }
    static func check(_ ok: Bool, _ what: String) { say("\(ok ? "ok   " : "FALHA") \(what)"); if !ok { bad += 1 } }
    static func wait(_ seconds: Double, _ test: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { if test() { return true }; try? await Task.sleep(for: .milliseconds(100)) }
        return test()
    }
    static func dir(_ base: URL, _ n: String) -> URL { let u = base.appendingPathComponent(n); try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true); return u }
    static func blenders() -> Int {
        let p = Process(), o = Pipe(); p.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep"); p.arguments = ["-f", "Blender -b --factory-startup"]; p.standardOutput = o; try? p.run()
        let d = o.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit(); return String(decoding: d, as: UTF8.self).split(separator: "\n").count
    }

    nonisolated static func runIfAsked() {
        let a = CommandLine.arguments
        guard let i = a.firstIndex(where: { $0.hasPrefix("--tasks-") || $0 == "--ia-test" || $0 == "--ia-mac" || $0 == "--ia-rede" || $0 == "--ia-conversas" || $0 == "--ia-editor" || $0 == "--ia-menu" || $0 == "--ia-web" || $0 == "--ia-voz" || $0 == "--ia-baixa" || $0 == "--ia-mlx" || $0 == "--ia-meta" || $0 == "--ia-duplo" || $0 == "--ia-biblioteca" || $0 == "--ia-varios" }) else { return }
        let mode = a[i], rest = Array(a[(i + 1)...])
        Task { @MainActor in
            switch mode {
            case "--tasks-test": await local(URL(fileURLWithPath: rest[0]), URL(fileURLWithPath: rest[1]), rest.dropFirst(2).map { URL(fileURLWithPath: $0) })
            case "--tasks-worker": await helper(URL(fileURLWithPath: rest[0])); return
            case "--tasks-network": await network(URL(fileURLWithPath: rest[0]), URL(fileURLWithPath: rest[1]), rest.dropFirst(2).map { URL(fileURLWithPath: $0) })
            case "--ia-menu": await picker(URL(fileURLWithPath: rest[0]))
            case "--tasks-preview": await preview(URL(fileURLWithPath: rest[0]), rest.count > 1 ? URL(fileURLWithPath: rest[1]) : nil)
            case "--ia-test": await ai(rest)
            case "--ia-mac": await macTools(rest.first)
            case "--ia-rede": await sharedChat(rest[0])
            case "--ia-conversas": await everywhere()
            case "--ia-editor": await editor(URL(fileURLWithPath: rest[0]), rest.count > 1 ? rest[1] : "/opt/homebrew/bin/node")
            case "--ia-web": await web()
            case "--ia-voz": await voice(rest)
            case "--tasks-iphone": await iphone(rest.first)
            case "--ia-baixa": await fetch(rest[0])
            case "--ia-mlx": await mlx(rest)
            case "--ia-meta": await meta(rest)
            case "--ia-duplo": await twoMacs(rest)
            case "--ia-biblioteca": await library()
            case "--ia-varios": await several(rest[0])
            case "--tasks-phone": await phoneHost(URL(fileURLWithPath: rest[0]), URL(fileURLWithPath: rest[1]))
            default: say("modo desconhecido")
            }
            say(bad == 0 ? "TUDO CERTO" : "\(bad) FALHAS"); exit(bad == 0 ? 0 : 1)
        }
        while true { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.2)) }
    }

    static func pair(_ a: TaskPeers, _ w: TaskWorker, _ e: NWEndpoint, role: String = "mac") async throws -> (String, String?) {
        let l = TaskLink(NWConnection(to: e, using: TaskLink.plain())); defer { l.close() }
        try await l.open(); let r = try await TaskPairing.ask(l, id: a.myID, name: a.myName, role: role)
        _ = await wait(5) { w.prompt != nil }; let other = w.prompt?.code; w.answer(true)
        guard try await l.receive(TaskPairing.Verdict.self).ok else { throw TaskError(.refused, "recusado") }
        if role == "mac" { a.join(id: r.id, name: r.name, secret: r.secret) } else { a.add(id: r.id, name: r.name, secret: r.secret, inbound: false) }; try await l.send(json: TaskPairing.Verdict(ok: true)); try? await Task.sleep(for: .milliseconds(400))
        return (r.code, other)
    }

    static func raw(_ q: TaskWire.Request, _ e: NWEndpoint, id: String, secret: Data) async throws -> TaskWire.Reply {
        let l = TaskLink(NWConnection(to: e, using: TaskLink.secure([(id, secret)]))); defer { l.close() }
        try await l.open(timeout: 5); try await l.send(json: q); return try await l.receive(TaskWire.Reply.self, timeout: 8)
    }

    static func texts(_ base: URL) -> [URL] {
        let d = dir(base, "textos"), a = d.appendingPathComponent("ata.txt"), b = d.appendingPathComponent("email.txt")
        try? "Reunião de obra. A concretagem da laje do segundo andar ficou para terça-feira. O Marcos vai pedir os 30 metros de cabo. A Ana confirma a entrega das janelas até sexta.".write(to: a, atomically: true, encoding: .utf8)
        try? "Bom dia. A entrega das portas atrasou dois dias por causa da chuva e deve chegar na quinta-feira pela manhã.".write(to: b, atomically: true, encoding: .utf8); return [a, b]
    }
    static func pictures(_ base: URL, _ n: Int) -> [URL] {
        let d = dir(base, "originais")
        return (0..<n).map { i in
            let u = d.appendingPathComponent("foto \(i).png"), w = 3000, h = 2000
            if !FileManager.default.fileExists(atPath: u.path) {
                let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
                for k in 0..<600 { c.setFillColor(CGColor(red: Double((k * 7 + i) % 100) / 100, green: Double(k * 13 % 100) / 100, blue: Double(k * 29 % 100) / 100, alpha: 1)); c.fill(CGRect(x: k * 47 % w, y: k * 91 % h, width: 200, height: 160)) }
                try? NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])?.write(to: u)
            }
            return u
        }
    }
    static func outs(_ q: TaskQueue?) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: q?.outputFolder?.path ?? "/nada")) ?? []).sorted() }
    static func size(_ u: URL) -> Int { NSImage(contentsOf: u)?.representations.first?.pixelsWide ?? 0 }
    static func files(_ k: TaskKind, _ f: [URL], _ base: URL, _ w: [String], preset: String? = nil, side: Int? = nil) -> TaskJob { TaskJob(name: k.name, spec: TaskSpec(kind: k, preset: preset, size: side, language: "pt_BR"), output: dir(base, "prontos").path, workers: w, items: TaskQueue.items(files: f)) }
    static func scene(_ s: URL, _ items: [TaskItem], _ base: URL, _ w: [String], width: Int, samples: Int) -> TaskJob { TaskJob(name: "cena", spec: TaskSpec(kind: .blender, width: width, samples: samples), scene: s.path, output: dir(base, "prontos").path, workers: w, items: items) }

    static func plan() {
        check(TaskPlan.finish(pending: 3, macs: [(10, 0), (20, 0)]) == 20, "plano: 3 fotos com ritmos 10 e 20 terminam em 20")
        check(!TaskPlan.worthTaking(pace: 100, pending: 1, others: [(10, 5)]) && TaskPlan.worthTaking(pace: 100, pending: 30, others: [(10, 5)]) && TaskPlan.worthTaking(pace: 100, pending: 1, others: []), "plano: lento só ajuda quando compensa")
        // o último item sempre tem dono, com qualquer mistura de velocidades e vagas
        var orphan = 0
        for _ in 0..<5000 {
            let macs = (0..<Int.random(in: 1...4)).map { _ in (pace: Double.random(in: 0.1...50), slots: Int.random(in: 1...8)) }
            if !macs.indices.contains(where: { m in TaskPlan.worthTaking(pace: macs[m].pace, pending: 1, others: macs.indices.filter { $0 != m }.flatMap { TaskPlan.hands(pace: macs[$0].pace, slots: macs[$0].slots, busy: []) }) }) { orphan += 1 }
        }
        check(orphan == 0, "o último item nunca fica sem dono (5000 sorteios)")
        let n = TaskQueue.items(cameras: ["a/b", "a:b", "..", "Á"]).map(\.stem); check(Set(n).count == 4 && !n.contains { $0.contains("/") || $0.hasPrefix(".") }, "nomes de arquivo seguros: \(n)")
        func net(_ k: TaskRoute.Kind, _ ip: String) -> LocalNet { LocalNet(name: "x", kind: k, ip: LocalNet.parse(ip[...])!, mask: 0xFFFFFF00, mac: nil) }
        let mine = [net(.wifi, "10.0.2.15"), net(.thunderbolt, "10.0.5.2"), net(.cable, "10.0.2.16")], r = LocalNet.routes("t10.0.5.1,c10.0.2.45,w10.0.2.81,c10.9.9.9,x", port: 5000, mine: mine)
        check(r.map(\.kind) == [.thunderbolt, .cable, .wifi], "ordem dos caminhos: \(r.map(\.kind.name))")
        check(LocalNet.routes("w10.0.2.81", port: 5000, mine: [mine[0]]).map(\.kind) == [.wifi], "funciona só com Wi-Fi")
        func cable(_ ip: String, _ mbps: Int) -> LocalNet { var n = net(.cable, ip); n.linkMbps = mbps; return n }
        let two = LocalNet.routes("c10.0.2.45,c10.0.3.45,w10.0.4.45", port: 5000, mine: [cable("10.0.2.9", 1000), cable("10.0.3.9", 2500), net(.wifi, "10.0.4.9")], speeds: "1000,2500,300").map { "\($0.endpoint)" }
        check(two == ["10.0.3.45:5000", "10.0.2.45:5000", "10.0.4.45:5000"], "cabo de 2,5 Gb/s antes do de 1 Gb/s: \(two)")
        check(LocalNet.routes("c10.0.2.45,w10.0.4.45", port: 5000, mine: [cable("10.0.2.9", 100), net(.wifi, "10.0.4.9")], speeds: "100,300").map(\.kind) == [.wifi, .cable], "Wi-Fi antes de cabo de 100 Mb/s")
        say("      redes daqui: " + LocalNet.all().map { "\($0.name) \($0.kind.name) \($0.speed)" }.joined(separator: ", "))
        check(TaskWire.safeExt("../x") == nil && TaskWire.safeExt("MP4") == "mp4", "extensão segura")
        check(SpeechRunner.stamp(3661.5) == "01:01:01,500" && SpeechRunner.subtitles([(0, 1, "Oi."), (1, 2, " Tudo"), (2, 3, " bem?")]).count == 2, "legenda no formato certo")
        let long = String(repeating: "palavra ", count: 3000), c = AIRunner.chunks(long); check(c.allSatisfy { $0.count <= 4500 } && c.joined().count >= long.count - 5, "texto longo em \(c.count) partes, sem perder nada")
    }

    static func devices() -> DiskUnit? {
        let list: [String: Any] = ["AllDisksAndPartitions": [["DeviceIdentifier": "disk4", "Size": 256_000_000_000, "Partitions": [["DeviceIdentifier": "disk4s1", "Size": 209_715_200, "Content": "EFI", "VolumeName": "EFI"], ["DeviceIdentifier": "disk4s2", "Size": 156_000_000_000, "Content": "Microsoft Basic Data", "VolumeName": "OBRA", "MountPoint": "/"], ["DeviceIdentifier": "disk4s3", "Size": 99_000_000_000, "Content": "Apple_APFS"]]],
            ["DeviceIdentifier": "disk5", "APFSPhysicalStores": [["DeviceIdentifier": "disk4s3"]], "APFSVolumes": [["DeviceIdentifier": "disk5s1", "VolumeName": "Backup", "MountPoint": "/Volumes/Backup", "Size": 99_000_000_000, "CapacityInUse": 40_000_000_000], ["DeviceIdentifier": "disk5s1s1", "VolumeName": "Backup", "CapacityInUse": 40_000_000_000]]], ["DeviceIdentifier": "disk9", "Size": 5]]]
        let u = DiskInventory.units(from: list, ids: ["disk4"]) { _ in ["MediaName": "SanDisk Extreme", "BusProtocol": "USB", "Internal": false, "SolidState": true] }
        check(u.count == 1 && u[0].title == "OBRA" && u[0].bus == "USB" && u[0].parts.count == 3 && u[0].parts[2].usedBytes == 40_000_000_000 && u[0].parts[2].volumes.count == 1, "pendrive com 3 partições: \(u.first?.parts.map(\.name) ?? [])")
        check(NetInventory.label("USB 10/100/1G/2.5G LAN", "en8").kind == "usb" && NetInventory.label("Thunderbolt Bridge", "bridge0").kind == "thunderbolt" && NetInventory.label("iPhone USB", "en9").kind == "iphone" && NetInventory.label("Ethernet", "en0").kind == "cabo" && NetInventory.label("", "utun4").kind == "vpn", "tipos de rede")
        return u.first
    }

    static func gates() {
        final class Fake: TaskRunner, @unchecked Sendable { var on = false; func run(_ s: TaskSpec, input: URL, work: URL, progress: @escaping @Sendable (Double, String) -> Void) async throws -> [URL] { [] }; func stop() {}; func setSuspended(_ o: Bool) { on = o } }
        let g = LaneGate(), f = Fake(); var t = 60.0; g.temperature = { t }; g.critical = { false }; g.oneAtATime = false; g.idleSeconds = { 5 }
        check(g.refusal(.gpu, remote: true) == nil, "fila livre aceita"); g.enter(.gpu, f)
        check(g.refusal(.gpu, remote: true) != nil && g.refusal(.media, remote: true) == nil, "GPU ocupada, chip de vídeo livre"); g.oneAtATime = true; check(g.refusal(.media, remote: true) != nil, "Mac sem ventoinha faz uma coisa por vez"); g.oneAtATime = false
        t = 96; check(g.refusal(.media, remote: false) == "esfriando" && f.on, "quente: pausa e congela o Blender"); t = 90; check(g.refusal(.media, remote: false) != nil, "ainda esfriando a 90"); t = 80; check(g.refusal(.media, remote: false) == nil && !f.on, "voltou a 80")
        g.leave(.gpu, f); g.settings.idleOnly = true; check(g.refusal(.gpu, remote: true) != nil && g.refusal(.gpu, remote: false) == nil, "com gente usando, só o dono"); g.idleSeconds = { 900 }; check(g.refusal(.gpu, remote: true) == nil, "parado, ajuda")
        g.settings.gpu = false; check(g.refusal(.gpu, remote: true) != nil && g.slots["gpu"] == 0, "GPU reservada para o dono")
    }

    static func local(_ blend: URL, _ base: URL, _ media: [URL]) async {
        plan(); gates()
        let pa = TaskPeers(folder: dir(base, "A"), name: "Mac A"), pb = TaskPeers(folder: dir(base, "B"), name: "Mac B"), ga = LaneGate(), gb = LaneGate()
        ga.oneAtATime = false; gb.oneAtATime = false
        let w = TaskWorker(peers: pb, gate: gb), c = TaskCenter(peers: pa, gate: ga); w.remembers = false; w.set(visible: true, remember: false)
        check(await wait(8) { w.pairPort != nil }, "ajudante no ar"); check(w.taskPort == nil, "sem autorizados, não aceita tarefas")
        func at(_ p: UInt16?) -> NWEndpoint { .hostPort(host: "127.0.0.1", port: .init(rawValue: p ?? 1)!) }
        do { let k = try await pair(pa, w, at(w.pairPort)); check(k.0 == k.1 && k.0.count == 6, "mesmo código nos dois lados") } catch { check(false, "autorização: \(error.localizedDescription)") }
        check(await wait(8) { w.taskPort != nil } && w.helps && !w.phone, "aceitar já liga a ajuda, só para Macs"); check(pb.list.first?.outboundSecret != nil, "cluster vale nos dois sentidos")
        let sa = pa.list.first?.outboundSecret; check(sa == pb.list.first?.inboundSecret && sa?.count == 32, "mesmo segredo nos dois lados")
        // o primeiro caminho está morto de propósito: tem que usar o segundo
        c.routes = { _ in [TaskRoute(endpoint: at(9), kind: .thunderbolt), TaskRoute(endpoint: at(w.taskPort), kind: .cable)] }
        do { let (v, k) = try await c.measure(pb.myID); check(k == .cable, "Thunderbolt caiu, foi pelo cabo; \(Int(v / 1e6)) Mb/s cifrados") } catch { check(false, "velocidade: \(error.localizedDescription)") }

        // iPhone: acompanha e comanda, mas não manda trabalho
        let pf = TaskPeers(folder: dir(base, "F"), name: "iPhone"); w.state = { c.state }; w.command = { c.command($0, $1) }
        do {
            let port0 = w.taskPort; _ = try await pair(pf, w, at(w.pairPort), role: "fone"); _ = await wait(5) { w.taskPort != nil }; let sf = pf.list[0].outboundSecret!; check(await wait(4) { w.taskPort == port0 }, "mesma porta depois de autorizar outro aparelho")
            func phone(_ op: String, as from: String? = nil, _ s: Data? = nil) async -> TaskWire.Reply? { var q = TaskWire.Request(op, from: from ?? pf.myID); q.sign(s ?? sf); q.spec = TaskSpec(kind: .photos); return try? await raw(q, at(w.taskPort), id: pf.myID, secret: sf) }
            check(await phone("estado")?.state?.name == "Mac A", "iPhone acompanha")
            for op in ["info", "fazer", "cena", "velocidade", "vigia", "ia", "tunel"] { let r = await phone(op); if r?.ok != false { check(false, "iPhone conseguiu \(op)") } }; check(true, "iPhone não manda trabalho")
            check(await phone("info", as: pa.myID)?.ok == false, "iPhone não se passa pelo Mac"); check(await phone("apps")?.ok == false, "pedido de apps sem modelo é recusado")
            for op in ["apps", "icone"] { var m = TaskWire.Request(op, from: pa.myID); m.job = "iPhone18,2|27.2.1"; m.sign(sa!); check((try? await raw(m, at(w.taskPort), id: pa.myID, secret: sa!))?.ok == false, "só o iPhone pede \(op)") }
            var q = TaskWire.Request("comando", from: pa.myID); q.sign(sa!); check((try? await raw(q, at(w.taskPort), id: pa.myID, secret: sa!))?.ok == false, "Mac autorizado não usa os comandos do iPhone")
        } catch { check(false, "iPhone: \(error.localizedDescription)") }
        do { _ = try await raw(.init("info", from: pa.myID), at(w.taskPort), id: pa.myID, secret: Data(repeating: 7, count: 32)); check(false, "intruso entrou") } catch { check(true, "segredo errado é recusado") }
        do { let l = TaskLink(NWConnection(to: at(w.taskPort), using: TaskLink.plain())); try await l.open(); try await l.send(json: TaskWire.Request("info", from: pa.myID)); _ = try await l.receive(TaskWire.Reply.self, timeout: 5); check(false, "entrou sem cifra") } catch { check(true, "sem cifra é recusado") }
        do {
            try? FileManager.default.createDirectory(at: TaskPeers.defaultFolder, withIntermediateDirectories: true)
            let r = try await BlenderRunner().probe(blend, work: dir(base, "sonda")); check(r.count == 6 && r.allSatisfy { $0.hasPrefix("@@BLOQUEADO") }, "isolamento do Blender bloqueou \(r.count) tentativas")
        } catch { check(false, "sonda: \(error.localizedDescription)") }

        // tudo ao mesmo tempo, dois Macs
        let both = [TaskQueue.localID, pb.myID], pics = pictures(base, 12), txt = texts(base), before = try? TaskLink.sha256(of: blend), t0 = Date()
        let info = try? await BlenderRunner().inspect(blend), names = info?.cameras ?? []; check(names.count == 4, "leu a cena: \(names)")
        let jb = c.add(scene(blend, TaskQueue.items(cameras: names), base, both, width: 320, samples: 16)), jp = c.add(files(.photos, pics, base, both, preset: "avif", side: 1200)), ja = c.add(files(.ai, txt, base, both, preset: "resumir"))
        let jv = media.count > 1 ? c.add(files(.video, Array(media.dropFirst()), base, both, preset: "site720")) : nil, js = media.isEmpty ? nil : c.add(files(.speech, [media[0]], base, both))
        check(js == nil || js?.phase == .waiting, "transcrição espera a IA terminar (mesma fila)"); check(c.jobs.filter(\.isActive).count == (media.count > 1 ? 4 : 3), "\(c.jobs.filter(\.isActive).count) tarefas diferentes ao mesmo tempo")
        check(await wait(110) { c.jobs.allSatisfy(\.isOver) }, "tudo terminou em \(Int(Date().timeIntervalSince(t0))) s")
        for q in c.jobs { check(q.phase == .finished, "\(q.job.spec.kind.name): \(q.phase) \(q.job.items.compactMap(\.error).first ?? "")"); for k in q.cards { say("      \(k.name): \(k.done), \(k.status), \(k.route?.name ?? "local")") } }
        check(jb?.cards.allSatisfy { $0.done > 0 } == true, "os dois Macs trabalharam"); check(jb?.job.warnings == [], "texturas dentro da cópia")
        if let o = jb?.outputFolder { check(jb!.job.items.allSatisfy { size(o.appendingPathComponent($0.stem + ".png")) == 320 }, "Blender com 320 px: \(outs(jb))") }
        if let o = jp?.outputFolder { check(outs(jp).count == 12 && outs(jp).allSatisfy { $0.hasSuffix(".avif") } && size(o.appendingPathComponent(outs(jp).first ?? "x")) == 1200, "12 fotos AVIF com 1200 px") }
        if let o = ja?.outputFolder { say("      resumo: \((try? String(contentsOf: o.appendingPathComponent("ata.txt"), encoding: .utf8))?.prefix(200) ?? "nada")") }
        if let js, let o = js.outputFolder { let t = (try? String(contentsOf: o.appendingPathComponent(outs(js).first { $0.hasSuffix(".txt") } ?? "x"), encoding: .utf8)) ?? ""; check(t.count > 20 && outs(js).count == 2, "transcrição: \(t.prefix(140))") }
        if jv != nil { check(outs(jv).count == media.count - 1, "vídeos: \(outs(jv))") }
        check((try? TaskLink.sha256(of: blend)) == before && pics.allSatisfy { FileManager.default.fileExists(atPath: $0.path) }, "originais intactos")
        check(await wait(5) { ((try? FileManager.default.contentsOfDirectory(atPath: w.scenes.path)) ?? []).isEmpty }, "cópias apagadas no fim"); c.jobs.forEach(c.remove); check(c.jobs.isEmpty, "lista limpa")

        // ajudante cai no meio; comandos do iPhone; retomada
        let q = c.add(scene(blend, TaskQueue.items(frames: 1...3), base, both, width: 1600, samples: 3000))!
        _ = await wait(60) { w.working.first.map { $0.progress > 0 } ?? false }; check(w.working.first?.name == "Mac A", "ajudante trabalhando para \(w.working.first?.name ?? "ninguém")"); w.set(help: false, remember: false)
        check(await wait(12) { q.count(.running) == 1 && q.count(.failed) == 0 }, "queda: a foto voltou para a fila"); check(await wait(10) { blenders() <= 1 }, "Blender do ajudante foi encerrado")
        c.command(q.id, "pausar"); check(q.phase == .paused, "pausou pelo iPhone"); c.command(q.id, "continuar"); check(q.phase == .running, "continuou pelo iPhone"); c.command(q.id, "cancelar")
        check(await wait(10) { !q.isActive }, "cancelou: \(q.phase)"); check(await wait(8) { blenders() == 0 }, "nenhum Blender sobrando")
        let c2 = TaskCenter(peers: pa, gate: LaneGate()); c2.restore(); check(c2.jobs.first?.job.items.count == 3 && c2.jobs.first?.isOver == true, "tarefa interrompida é lembrada"); c.remove(q)

        // falhas de verdade
        let bad = c.add(scene(blend, TaskQueue.items(cameras: ["Fantasma", "Frente"]), base, [TaskQueue.localID], width: 160, samples: 4))!, junk = dir(base, "ruins").appendingPathComponent("x.jpg"); try? Data("nada".utf8).write(to: junk)
        let bp = c.add(files(.photos, [junk, pics[0]], base, [TaskQueue.localID], preset: "jpg", side: 9000))!; _ = await wait(60) { !bad.isActive && !bp.isActive }
        check(bad.job.items[0].state == .failed && bad.job.items[1].state == .done && bad.job.items[0].error?.contains("camera nao existe") == true, "erro explicado: \(bad.job.items[0].error ?? "") \(bad.phase) \(bad.job.items.map { "\($0.state) \($0.attempts) \($0.error ?? "")" })")
        check(bp.job.items[0].state == .failed && bp.job.items[1].state == .done, "foto estragada não atrapalha a boa: \(bp.job.items[0].error ?? "")"); if let o = bp.outputFolder { check(size(o.appendingPathComponent("foto 0.jpg")) == 3000, "não aumenta foto") }
        w.set(help: true, remember: false); _ = await wait(8) { w.taskPort != nil }; w.revoke(pa.myID); try? await Task.sleep(for: .milliseconds(500))
        do { _ = try await raw({ var r = TaskWire.Request("info", from: pa.myID); r.sign(sa!); return r }(), at(w.taskPort), id: pa.myID, secret: sa!); check(false, "removido ainda entra") } catch { check(true, "removido não entra mais") }
    }

    static func helper(_ folder: URL) async {
        let p = TaskPeers(folder: folder), g = LaneGate(); let w = TaskWorker(peers: p, gate: g); w.remembers = false; w.onPrompt = { say("codigo \(w.prompt?.code ?? "")"); w.answer(true) }; w.set(visible: true, remember: false); say("ajudante \(p.myName), uma por vez: \(g.oneAtATime)")
        while true { try? await Task.sleep(for: .seconds(5)); if let l = w.lending { say("IA de \(l)") }; for f in w.working { say("\(f.kind.name) para \(f.name) \(Int(f.progress * 100))%") }; if let e = w.lastError { say(e) } }
    }

    /// --ia-test pasta modelo.gguf [segundos]   liga o modelo com os ajudantes da rede (MACS=n), conversa e derruba um
    static func ai(_ a: [String]) async {
        let base = URL(fileURLWithPath: a[0]), want = Int(ProcessInfo.processInfo.environment["MACS"] ?? "0") ?? 0, b = TaskBrowser.shared, p = TaskPeers(folder: dir(base, "ia")), real = Set(TaskPeers.shared.list.map(\.id)) // os apps de verdade ficam fora do teste
        check(ChatStore.window([.init(role: "user", text: "a"), .init(role: "assistant", text: String(repeating: "x", count: 900)), .init(role: "user", text: "b")], context: 100).map(\.text) == ["b"], "conversa longa corta o começo")
        let bl = MessageView.blocks("oi\n```swift\nlet a = 1\n```\nfim"); check(bl.map(\.code) == [false, true, false] && bl[1].text == "let a = 1", "separa os blocos de código")
        guard let m = AIModels.look([URL(fileURLWithPath: a[1]).deletingLastPathComponent()]).first(where: { $0.file.path == a[1] }) else { check(false, "modelo não achado"); return }
        say("      \(m.name) \(Formatters.gb(m.bytes)) família \(m.arch), motor \(AIFiles.engineVersion ?? "faltando")")
        var ids: [String] = []
        if want > 0 {
            b.start(); check(await wait(20) { b.macs.filter { $0.pairEndpoint != nil && $0.joins && !real.contains($0.id) }.count >= want }, "Macs na rede: \(b.macs.map(\.name))")
            do { for x in b.macs where x.pairEndpoint != nil && x.joins && !real.contains(x.id) {
                let l = TaskLink(NWConnection(to: x.pairEndpoint!, using: TaskLink.plain())); try await l.open(); let r = try await TaskPairing.ask(l, id: p.myID, name: p.myName); guard try await l.receive(TaskPairing.Verdict.self).ok else { continue }
                p.join(id: r.id, name: r.name, secret: r.secret); try await l.send(json: TaskPairing.Verdict(ok: true)); try? await Task.sleep(for: .milliseconds(500)); l.close(); _ = await wait(12) { b.macs.contains { $0.id == r.id && $0.taskEndpoint != nil && $0.helps } }; ids.append(r.id)
            } } catch { check(false, error.localizedDescription) }
        }
        let c = AICluster(peers: p, gate: LaneGate(), api: base.appendingPathComponent("api.json")), t = Date(), everyone = want > 0 && ProcessInfo.processInfo.environment["TODOS"] != "0"; c.useAll = everyone // TODOS=0: o app escolhe quantos
        // LIMITE=6,8,9: GB para este Mac e para cada um dos outros
        let lim = (ProcessInfo.processInfo.environment["LIMITE"] ?? "").split(separator: ",").compactMap { Int64($0) }; for (i, id) in ([TaskQueue.localID] + ids).enumerated() where i < lim.count { c.limit(id, lim[i] * 1_000_000_000) }
        c.start(m, with: ids)
        var last = ""; _ = await wait(Double(a.count > 2 ? a[2] : "100") ?? 100) { if case .starting(let s) = c.state, s != last, Int.random(in: 0..<12) == 0 { last = s; say("      \(Int(Date().timeIntervalSince(t))) s: \(s)") }; if case .failed = c.state { return true }; return c.isOn }
        check(c.isOn, "ligou em \(Int(Date().timeIntervalSince(t))) s: \(c.state)"); for l in c.engineLog where l.contains("buffer size") { say("      motor: " + l.suffix(90)) }; for x in c.parts { say("      \(x.name) [\(x.route?.name ?? "local")] \(Formatters.gb(x.bytes))") }
        guard c.isOn else { for l in c.engineLog.suffix(45) { say("      motor: " + l.prefix(200)) }; c.stop(); return }
        let helpers = everyone ? want : c.parts.count - 1; check(c.parts.count == helpers + 1, "\(c.parts.count) Macs no cluster")
        let took = AICluster.loads(c.engineLog, doors: Dictionary((c.engineLog.compactMap { $0.firstMatch(of: /127\.0\.0\.1:(\d+)\]/).map { String($0.1) } }).map { ($0, $0) }, uniquingKeysWith: { a, _ in a }), here: "x").values.reduce(0, +), plan = AICluster.need(m, context: c.context) + (c.draft(m, ids)?.need ?? 0); check(took > 0 && c.loads.count == helpers + 1 && abs(c.loads.values.reduce(0, +) - took) < 2_000_000 && abs(Double(plan - took)) < 0.08 * Double(took), "GB por Mac do motor: \(c.parts.map { "\($0.name) \(Formatters.gb(c.loads[$0.id] ?? 0))" }), soma \(Formatters.gb(took)), previsão \(Formatters.gb(plan))")
        var q = URLRequest(url: URL(string: "http://127.0.0.1:\(c.port)/v1/models")!); q.setValue("Bearer errada", forHTTPHeaderField: "Authorization"); let chat = "http://127.0.0.1:\(c.port)/v1/chat/completions"; q.url = URL(string: chat); q.httpMethod = "POST"; q.httpBody = Data("{}".utf8)
        let code = ((try? await URLSession.shared.data(for: q))?.1 as? HTTPURLResponse)?.statusCode; check(code == 401, "sem a chave não responde (\(code ?? 0))")
        let perm = (try? FileManager.default.attributesOfItem(atPath: c.apiFile.path)[.posixPermissions] as? Int) ?? 0; check(perm == 0o600, "chave só para esta conta")
        let s = ChatStore(cluster: c, file: base.appendingPathComponent("conversas.json"))
        for n in 0..<(Int(ProcessInfo.processInfo.environment["VEZES"] ?? "") ?? 0) {
            s.new(); s.send("Em duas frases, para que serve uma laje de cobertura?"); let ended = await wait(40) { !s.writing || s.asking != nil }, x = s.conversation?.messages.last
            say("      \(n + 1): \(!ended ? "TRAVOU" : s.asking != nil ? "pediu autorização" : "respondeu") \(x?.note ?? "") \((x?.steps ?? []).map { "\($0.name) \($0.args.prefix(120)) \($0.state)" })"); if !ended { bad += 1; for l in c.engineLog.suffix(12) { say("      motor: " + l.prefix(200)) } }; if s.asking != nil { s.decide(false); _ = await wait(30) { !s.writing || s.asking != nil } }; s.stop()
        }
        s.new(); s.useMac = false // daqui para baixo, só conversa
        for ask in ["Em duas frases, para que serve uma laje de cobertura?", "Agora escreva em Swift uma função que soma os números pares de um array. Só o código."] {
            let t = Date(); s.send(ask); check(await wait(80) { !s.writing }, "respondeu em \(Int(Date().timeIntervalSince(t))) s"); let r = s.conversation?.messages.last; check((r?.text.count ?? 0) > 20, "\(r?.note ?? ""): \(r?.text.prefix(220) ?? "")")
        }
        if let n = Int(ProcessInfo.processInfo.environment["FICA"] ?? ""), n > 0 { say("no ar"); try? await Task.sleep(for: .seconds(n == 1 ? 60 : n)) }
        do { // duas conversas ao mesmo tempo, uma delas pedindo uma ferramenta do Mac
            let o = ChatStore(cluster: c, file: base.appendingPathComponent("outra.json")); o.new(); o.useMac = true; s.new(); o.send("Quanta memória livre tem cada Mac agora? Consulte antes de responder."); s.send("Escreva em Swift uma struct Ponto com x e y e a distância até outro ponto. Só o código.")
            check(await wait(80) { !s.writing && (!o.writing || o.asking != nil) }, "as duas terminaram"); let x = s.conversation?.messages.last, y = o.conversation?.messages.last; check(x?.text.contains("struct Ponto") == true, "uma: \(x?.note ?? "") \(x?.text.prefix(80) ?? "")"); check(y?.steps?.isEmpty == false && (y?.text.count ?? 0) > 10, "outra, com ferramenta: \(y?.note ?? "") \((y?.steps ?? []).map(\.name)) \(y?.text.prefix(100) ?? "")"); o.stop()
        }
        if ProcessInfo.processInfo.environment["VOLTA"] == "1" { // descansa e volta: a conversa continua do disco
            func first(_ q: String, _ file: String? = nil) async -> Double { let t = Date(); if let file { s.send(q, file: "a.txt", attached: file) } else { s.send(q) }; _ = await wait(90) { (s.conversation?.messages.last?.role == "assistant" && !(s.conversation?.messages.last?.text ?? "").isEmpty) || !s.writing }; let d = Date().timeIntervalSince(t); _ = await wait(60) { !s.writing }; return d }
            s.new(); let cold = await first("Resuma em uma frase.", (0..<260).map { "Dia \($0): a concretagem da laje foi conferida e a umidade anotada." }.joined(separator: " ")), hot = await first("E em cinco palavras?"); check(hot < cold * 0.6, "segunda pergunta sem descanso: \(String(format: "%.1f", hot)) s"); c.doze(); check(c.resting != nil && !c.isBusy, "descansou"); c.wake(); check(await wait(100) { c.isOn }, "voltou: \(c.state)")
            let told = base.appendingPathComponent("lidas"); check(AIFiles.size(told) > 1_000_000, "no disco: \(Formatters.gb(AIFiles.size(told)))"); let warm = await first("E em três palavras?"); if ProcessInfo.processInfo.environment["REGISTRO"] == "1" { for l in c.engineLog where ["cache", "checkpoint", "n_past", "prompt processing done", "similarity", "forcing", "new prompt"].contains(where: l.contains) { say("      motor: " + l.prefix(230)) } }; check(warm < cold * 0.6, "começou a responder em \(String(format: "%.1f", warm)) s; da primeira vez, \(String(format: "%.1f", cold)) s: \(s.conversation?.messages.last?.text.prefix(60) ?? "")")
        }
        if ProcessInfo.processInfo.environment["TROCA"] == "1" { // o Thunderbolt some e volta
            let real = c.dialer.routes; c.dialer.routes = { real($0).filter { $0.kind != .thunderbolt && $0.kind != .auto } }; c.start(m, with: ids); check(await wait(200) { c.isOn }, "ligou sem o Thunderbolt: \(c.parts.compactMap { $0.route?.name })"); check(!c.parts.contains { $0.route == .thunderbolt }, "está pelo caminho lento")
            s.new(); s.send("Conte de 1 até 60 por extenso, em português."); _ = await wait(20) { (s.conversation?.messages.last?.text.count ?? 0) > 20 }; c.dialer.routes = real; let t = Date(); check(await wait(100) { !s.writing } && (s.conversation?.messages.last?.text.count ?? 0) > 100 && c.isOn, "não troca no meio de uma resposta")
            check(await wait(60) { !c.isOn }, "percebeu a volta: \(c.state)"); check(await wait(100) { c.isOn } && c.parts.dropFirst().allSatisfy { $0.route == .thunderbolt }, "voltou ao Thunderbolt em \(Int(Date().timeIntervalSince(t))) s: \(c.parts.compactMap { $0.route?.name })")
        }
        if ProcessInfo.processInfo.environment["QUEDA"] == "1" {
            say("derrube um"); let t = Date(); check(await wait(90) { !c.isOn }, "percebeu a queda em \(Int(Date().timeIntervalSince(t))) s: \(c.state)")
            check(await wait(170) { c.isOn }, "voltou sozinho em \(Int(Date().timeIntervalSince(t))) s: \(c.state)"); check(c.parts.count >= want, "agora com \(c.parts.count) Macs"); s.new(); s.send("Quanto é 12 vezes 12?"); check(await wait(60) { !s.writing } && s.conversation?.messages.last?.text.contains("144") == true, "responde certo depois da queda: \(s.conversation?.messages.last?.text.prefix(80) ?? "")")
        }
        s.send("Conte de 1 até 300 por extenso."); _ = await wait(8) { (s.conversation?.messages.last?.text.count ?? 0) > 30 }; s.stop(); check(!s.writing, "parou no meio")
        c.stop(); check(await wait(8) { !AIFiles.isOpen(18765) } && !FileManager.default.fileExists(atPath: c.apiFile.path), "desligou e apagou a chave")
    }

    /// Ferramentas do Mac. Com um modelo, conversa de verdade.
    static func macTools(_ model: String?) async {
        let g: (Int64) -> Int64 = { $0 * 1_000_000_000 }, sp = AICluster.split(g(20), [("a", AICluster.margin + g(15)), ("b", AICluster.margin + g(5))]); check(sp == ["a": g(15), "b": g(5)], "divide na proporção: \(sp)")
        check(StayAwake.isHalf(9, lidClosed: false) && !StayAwake.isHalf(15, lidClosed: false) && !StayAwake.isHalf(9, lidClosed: true), "só acorda por completo quem está pela metade e de tampa aberta")
        do { // quem entra e quanto recebe
            let k = AICluster.margin, seat = { (id: String, b: Int64, free: Int64, wired: Bool) in AICluster.Seat(id: id, bytes: k + g(b), free: g(free), wired: wired) }, mini = seat("mini", 11, 9, true), air = seat("air", 11, 5, true), pro = seat("pro", 18, 8, true)
            check(AICluster.choose(need: g(10), mine: pro.bytes, others: [air, mini], all: false) == [], "cabe em um: usa um"); check(AICluster.choose(need: g(24), mine: pro.bytes, others: [air, mini], all: false) == ["mini"], "cabe em dois: usa dois, com quem tem mais livre")
            check(AICluster.choose(need: g(24), mine: pro.bytes, others: [air, seat("mini", 11, 9, false)], all: false) == ["air"], "prefere o Thunderbolt"); check(AICluster.choose(need: g(24), mine: pro.bytes, others: [seat("a", 3, 3, true), seat("b", 9, 1, false)], all: false) == ["b"], "um grande vale mais que dois pequenos")
            check(AICluster.choose(need: g(36), mine: pro.bytes, others: [air, mini], all: false)?.count == 2, "não cabe em dois: usa três"); check(AICluster.choose(need: g(10), mine: pro.bytes, others: [air, mini], all: true)?.count == 2, "a pessoa pode pedir todos"); check(AICluster.choose(need: g(99), mine: pro.bytes, others: [air, mini], all: false) == nil && AICluster.choose(need: g(99), mine: pro.bytes, others: [], all: false) == nil, "não cabe: avisa")
            for (need, seats) in [(24, [pro, mini]), (36, [pro, mini, air]), (40, [pro, mini, air]), (24, [air, pro]), (24, [pro, mini, air]), (5, [pro, mini, air])] as [(Int64, [AICluster.Seat])] {
                let r = AICluster.share(g(need), seats), sum = r.reduce(Int64(0)) { $0 + $1.bytes - k }, lead = r.first { $0.id == "pro" }!.bytes
                check(abs(sum - g(need)) < 10 && zip(r, seats).allSatisfy { $0.id == $1.id && $0.bytes > k && $0.bytes <= $1.bytes } && r.allSatisfy { $0.bytes <= lead }, "\(need) GB em \(seats.count): \(r.map { "\($0.id) \(Formatters.gb($0.bytes - k))" })")
            }
        }
        let ld = AICluster.loads(["load_tensors: RPC0[127.0.0.1:5001] model buffer size =  1000.00 MiB", "load_tensors:  MTL0_Mapped model buffer size =   500.00 MiB", "load_tensors:   CPU_Mapped model buffer size =  9000.00 MiB", "llama_kv_cache: RPC0[127.0.0.1:5001] KV buffer size =   24.00 MiB", "sched_reserve: MTL0 compute buffer size = 90.00 MiB", "sched_reserve: MTL0 compute buffer size = 100.00 MiB"], doors: ["5001": "a"], here: "eu").mapValues { $0 / 1_048_576 }
        check(ld == ["a": 1024, "eu": 600], "lê o que o motor pegou: \(ld)")
        check(AICluster.better(.thunderbolt, than: .wifi) && AICluster.better(.thunderbolt, than: .auto) && AICluster.better(.cable, than: .wifi) && !AICluster.better(.wifi, than: .auto) && !AICluster.better(.wifi, than: .thunderbolt) && !AICluster.better(.thunderbolt, than: .thunderbolt) && !AICluster.better(nil, than: .wifi), "só troca por um caminho mais rápido")
        do { let w = TaskWorker(peers: TaskPeers(folder: dir(FileManager.default.temporaryDirectory, "ia-pronto-\(UUID().uuidString)")), gate: LaneGate()); w.remembers = false; var on = true; w.plugged = { on }; w.set(help: true, visible: false, remember: false); check(!w.awake, "sem cluster, deixa o Mac dormir"); w.peers.add(id: UUID().uuidString, name: "x", secret: Data(count: 32), inbound: true); w.set(help: true, remember: false); check(w.awake, "no cluster e na tomada, não dorme"); on = false; w.set(help: true, remember: false); check(!w.awake, "na bateria, deixa dormir"); on = true; w.ready = false; check(!w.awake, "a pessoa pode desligar"); w.set(help: false, remember: false) }
        let l1 = AIOffer.link("https://huggingface.co/unsloth/Qwen3-14B-GGUF/blob/main/Qwen3-14B-Q4_K_M.gguf?x=1"), l2 = AIOffer.link("hf.co/Qwen/Qwen3-8B-GGUF"); check(l1?.repo == "unsloth/Qwen3-14B-GGUF" && l1?.file == "Qwen3-14B-Q4_K_M.gguf" && l2?.repo == "Qwen/Qwen3-8B-GGUF" && l2?.file == nil && AIOffer.link("qwen coder") == nil && AIOffer.link("https://huggingface.co/datasets/a/b") == nil, "entende link da Hugging Face")
        check(AIOffer.picks.allSatisfy { $0.bytes > 0 && $0.revision.count == 40 && ($0.mlx || $0.files.allSatisfy { $0.sha?.count == 64 }) } && Set(AIOffer.picks.map(\.id)).count == AIOffer.picks.count, "sugestões com tamanho e assinatura")
        let br = NetInventory.bridge(["bridge0": (0, 200, 0), "en1": (10, 100, 0), "en2": (1, 2, 0), "en8": (7, 7, 0)], names: ["en1": "Thunderbolt 1", "en2": "Thunderbolt 2", "en8": "Thunderbolt Ethernet Slot 1"]); check(br?.0 == 11 && br?.1 == 102, "ponte do Thunderbolt sem contar em dobro")
        for m in AIModels.look([URL(fileURLWithPath: NSHomeDirectory() + "/modelos-llm")]) where m.name.contains("14B") { check(m.talk == AITalk(full: 196_608), "conversa do \(m.name): \(m.talk.full) bytes por palavra") }
        var gg = Data("GGUF".utf8) + Data(count: 20); gg += Data([255, 255, 255, 255, 255, 255, 255, 255, 1]); var gh = GGUFHead(gg); check(gh.read().isEmpty && AITalk("x", [:]) == .unknown, "arquivo estragado não derruba")
        await control(model)
        let lc = AICluster(peers: TaskPeers(folder: dir(FileManager.default.temporaryDirectory, "ia-lim")), gate: LaneGate(), api: FileManager.default.temporaryDirectory.appendingPathComponent("ia-lim.json")), here = TaskQueue.localID
        check(lc.most(here) == AIFiles.gpuBytes && lc.most("x") == nil, "memória no automático"); lc.limit(here, 8_000_000_000); check(lc.most(here) == 8_000_000_000, "memória escolhida à mão"); lc.limit(here, 1); check(lc.most(here) == AICluster.least, "respeita o mínimo"); lc.limit(here, .max); check(lc.most(here) == AIFiles.gpuBytes, "respeita o máximo do Mac")
        if let model, let m = AIModels.look([URL(fileURLWithPath: model).deletingLastPathComponent()]).first(where: { $0.file.path == model }) {
            lc.limit(here, AICluster.least); lc.start(m, with: []); _ = await wait(10) { if case .failed = lc.state { return true }; return lc.isOn }
            var why = ""; if case .failed(let s) = lc.state { why = s }; check(why.contains("Aumente a memória"), "limite baixo não liga: \(why)"); lc.stop()
        }
        lc.limit(here, nil); check(lc.limits.isEmpty, "volta ao automático")
        check(MacTools.refusal("ls -la\npwd") == nil && MacTools.refusal("ls \u{202E}fr mr") != nil && MacTools.refusal("ls\u{200B}") != nil && MacTools.refusal("a\rb") != nil && MacTools.refusal(" ") != nil, "comando com letra invisível é recusado")
        check(MacTools.written("```json\n{\"name\": \"terminal\", \"arguments\": {\"comando\": \"df -h\"}}\n```")?.command == "df -h" && MacTools.written("{\"name\": \"outra\"}") == nil && MacTools.written("Use df -h") == nil, "pedido escrito como texto")
        check(MacTools.spoken("echo 'Uma laje protege a casa da chuva.'") == "Uma laje protege a casa da chuva." && MacTools.spoken("echo 'Uma laje protege a casa da chuva.' > a.txt") == nil && MacTools.spoken("echo \"$(rm -rf x) aaaaaaaaaaaaaaaaaa\"") == nil && MacTools.spoken("echo oi") == nil, "echo do próprio texto vira resposta")
        let long = MacTools.cut(String(repeating: "a", count: 9000) + "fim", 3000); check(long.count < 3100 && long.hasSuffix("fim"), "resultado longo cortado")
        let a = await ShellRun().run("echo oi; echo erro >&2; exit 3"); check(a.text.contains("oi") && a.text.contains("erro") && a.code == 3, "roda e lê o código \(a.code)")
        let t = Date(), b = await ShellRun().run("sleep 77 & sleep 77", seconds: 1); check(Date().timeIntervalSince(t) < 5 && b.text.contains("parou depois"), "tempo máximo")
        let c = ShellRun(), t2 = Date(); Task { try? await Task.sleep(for: .milliseconds(500)); c.stop() }; _ = await c.run("sleep 78 | cat"); check(Date().timeIntervalSince(t2) < 4, "parar encerra")
        try? await Task.sleep(for: .seconds(2)); let left = await ShellRun().run("pgrep -f '^sleep 7[78]' | wc -l"); check(left.text.trimmingCharacters(in: .whitespacesAndNewlines) == "0", "nada ficou rodando: \(left.text)")
        let read = await ShellRun().run("read x; echo fim"); check(read.text.contains("fim"), "comando que pede teclado não trava"); let big = await ShellRun().run("yes | head -c 3000000; echo ultimo"); check(big.text.count < 650_000 && big.text.contains("ultimo"), "saída enorme não enche a memória")
        guard let model, let m = AIModels.look([URL(fileURLWithPath: model).deletingLastPathComponent()]).first(where: { $0.file.path == model }) else { return }
        let d = dir(FileManager.default.temporaryDirectory, "ia-mac"), k = AICluster(peers: TaskPeers(folder: d), gate: LaneGate(), api: d.appendingPathComponent("api.json")), s = ChatStore(cluster: k, file: d.appendingPathComponent("c.json")); s.useMac = true
        k.start(m, with: []); check(await wait(100) { k.isOn }, "ligou \(m.name): \(k.state)"); guard k.isOn else { return }
        func last() -> ChatMessage? { s.conversation?.messages.last }
        func show(_ n: String) { say("      \(n): " + (last()?.steps ?? []).map { "\($0.name) \($0.command) → \($0.state)" }.joined(separator: "; ") + " | \(last()?.text.prefix(260) ?? "") | \(last()?.note ?? "")") }
        s.send("Quanta memória este Mac tem no total e qual modelo de IA está em uso?"); check(await wait(80) { !s.writing } && last()?.steps?.first?.name == MacTools.status && last()?.text.isEmpty == false, "viu o estado sozinho"); show("estado")
        let probe = d.appendingPathComponent("prova.txt"); try? FileManager.default.removeItem(at: probe)
        s.send("Use o terminal para criar o arquivo \(probe.path) com a palavra azul dentro."); check(await wait(60) { s.asking != nil }, "pediu antes de rodar"); check(!FileManager.default.fileExists(atPath: probe.path), "nada rodou sem autorização"); s.decide(false)
        check(await wait(60) { !s.writing || s.asking != nil }, "seguiu depois do não"); if s.asking != nil { s.decide(false); _ = await wait(40) { !s.writing || s.asking != nil } }; s.stop(); check(!FileManager.default.fileExists(atPath: probe.path), "recusado não roda"); show("não")
        s.new(); s.send("Rode no terminal: sw_vers -productVersion"); check(await wait(60) { s.asking != nil }, "pediu de novo"); s.decide(true); check(await wait(80) { !s.writing || s.asking != nil }, "terminou"); let v = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        check(last()?.steps?.first?.state == .done && last()?.text.contains("\(v)") == true, "leu o resultado do comando"); check(last()?.note?.contains("tokens/s") == true, "mostra tokens por segundo"); show("sim"); s.stop()
        s.send("Rode no terminal: sleep 79"); if await wait(60, { s.asking != nil }) { s.decide(true); try? await Task.sleep(for: .seconds(1)); s.stop(); try? await Task.sleep(for: .seconds(2)); let z = await ShellRun().run("pgrep -f '^sleep 79' | wc -l"); check(z.text.trimmingCharacters(in: .whitespacesAndNewlines) == "0", "Parar encerra o comando") } else { check(false, "não pediu o sleep") }
        s.useMac = false; s.new(); s.send("Oi, tudo bem?"); check(await wait(60) { !s.writing } && last()?.steps == nil, "desligado não usa o Mac"); s.useWeb = true; s.new(); s.send("Procure na internet a população de Curitiba, abra uma página e me diga o número com o endereço."); check(await wait(60) { !s.writing }, "busca terminou"); let ws = last()?.steps ?? []; check(ws.contains { $0.name == WebTools.search && $0.state == .done }, "usou a internet: \(ws.map { "\($0.name) \($0.args) \($0.state)" }) | \(last()?.text.prefix(300) ?? "")"); s.useWeb = false; s.new(); k.stop(); _ = await wait(8) { !AIFiles.isOpen(18765) }
    }

    /// A porta que a extensão do editor usa para ligar e desligar.
    static func control(_ model: String?) async {
        let d = dir(FileManager.default.temporaryDirectory, "ia-controle"), c = AICluster(peers: TaskPeers(folder: d), gate: LaneGate(), api: d.appendingPathComponent("api.json")), ms = AIModels(), k = AIControl(cluster: c, models: ms, file: d.appendingPathComponent("controle.json")); var chosen = ""; k.pick = { chosen = $0.id }; if let model { ms.more = [URL(fileURLWithPath: model).deletingLastPathComponent()] }
        try? FileManager.default.removeItem(at: k.file); k.start(); check(await wait(5) { FileManager.default.fileExists(atPath: k.file.path) }, "porta de controle aberta"); defer { k.stop() }
        guard let j = (try? JSONSerialization.jsonObject(with: Data(contentsOf: k.file))) as? [String: String], let url = j["url"], let key = j["key"] else { check(false, "arquivo de controle"); return }
        check((try? FileManager.default.attributesOfItem(atPath: k.file.path)[.posixPermissions] as? Int) == 0o600, "chave do controle só para esta conta")
        func ask(_ method: String, _ path: String, _ body: [String: Any]? = nil, key: String, origin: String? = nil) async -> (Int, [String: Any]) {
            var r = URLRequest(url: URL(string: url + path)!, timeoutInterval: 10); r.httpMethod = method; r.setValue("Bearer " + key, forHTTPHeaderField: "Authorization"); if let origin { r.setValue(origin, forHTTPHeaderField: "Origin") }; if let body { r.httpBody = try? JSONSerialization.data(withJSONObject: body) }
            guard let (d, s) = try? await URLSession.shared.data(for: r) else { return (0, [:]) }; return ((s as? HTTPURLResponse)?.statusCode ?? 0, (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] ?? [:])
        }
        let bad = await ask("GET", "/estado", key: "x"), web = await ask("POST", "/desligar", key: key, origin: "https://site.com"); check(bad.0 == 401 && web.0 == 401, "sem a chave ou vindo de um site, recusa")
        _ = await wait(8) { !ms.list.isEmpty }; let s = await ask("GET", "/estado", key: key); check(s.0 == 200 && s.1["estado"] as? String == "desligado" && (s.1["modelos"] as? [[String: Any]])?.count == ms.list.count, "lista \(ms.list.count) modelos")
        for m in s.1["modelos"] as? [[String: Any]] ?? [] { say("      \(m["nome"] ?? "") \(m["onde"] ?? "") \((m["macs"] as? [[String: Any]] ?? []).map { "\($0["nome"] ?? "") \(Formatters.gb($0["bytes"] as? Int64 ?? 0))" })") }
        let l = await ask("GET", "/macs", key: key), one = (l.1["macs"] as? [[String: Any]])?.first; check(l.0 == 200 && one?["este"] as? Bool == true && (one?["livre"] as? Int64 ?? 0) > 0 && (one?["maximo"] as? Int64 ?? 0) > 0, "lista os Macs do cluster")
        // o que o MonitorMac sabe, a escolha de Macs e a internet, pela extensão
        let cs = ChatStore(cluster: c, file: d.appendingPathComponent("conversas-ctx.json")); try? JSONEncoder().encode([Conversation(messages: [.init(role: "user", text: "Qual traço de concreto para laje?"), .init(role: "assistant", text: "Use 1:2:3.")])]).write(to: d.appendingPathComponent("ctx.json")); k.chat = ChatStore(cluster: c, file: d.appendingPathComponent("ctx.json")); _ = cs
        func tell(_ p: String, _ q: String = "") async -> String { (await ask("POST", "/contexto", ["parte": p, "procurar": q], key: key)).1["texto"] as? String ?? "" }
        let r1 = await tell("resumo"), r2 = await tell("processos"), r3 = await tell("processos", "MonitorMac"), r4 = await tell("conversas"), r5 = await tell("conversas", "laje concreto"), r6 = await tell("tarefas")
        check(r1.contains("Macs:") && r2.contains("Mais memória") && r3.contains("pid"), "contexto: \(r2.split(separator: "\n").prefix(3).joined(separator: " / "))"); check(r4.contains("traço") && r5.contains("IA: Use 1:2:3.") && !r6.isEmpty, "conversas do IA Chat pela extensão"); check(!(r1 + r2).contains("192.168."), "sem endereços de rede")
        check((await ask("POST", "/contexto", ["parte": "resumo"], key: "x")).0 == 401, "contexto só com a chave")
        let pg = await ask("POST", "/pagina", ["endereco": "http://127.0.0.1:\(url.split(separator: ":").last ?? "")/estado"], key: key); check(pg.0 == 502, "página da rede local é recusada")
        do { let g: Int64 = 1_000_000_000, air = AICluster.Seat(id: "air", bytes: 12 * g, free: 11 * g), mini = AICluster.Seat(id: "mini", bytes: 12 * g, free: 8 * g), far = AICluster.Seat(id: "longe", bytes: 12 * g, free: 12 * g, wired: false)
            check(AICluster.partner([air, mini], has: [], tight: [])?.id == "air" && AICluster.partner([air, mini], has: ["mini"], tight: [])?.id == "mini" && AICluster.partner([air, mini], has: [], tight: ["air"])?.id == "mini" && AICluster.partner([far, mini], has: ["longe"], tight: [])?.id == "mini" && AICluster.partner([far, air], has: ["longe"], tight: ["air"])?.id == "longe" && AICluster.partner([], has: [], tight: []) == nil, "segundo Mac do oMLX: quem já tem o modelo, e nunca um sem espaço")
        }
        check(AIBorn.known("Qwen4-35B-A3B-UD-Q4_K_M")?.text == "Lançado em 04/12/2026" && AIBorn.known("Qwen2.5-Coder-32B-Instruct-Q6_K")?.day == "2024-11-12" && AIBorn.known("Muse-Glimmer-1.5-30B-Uncensored-Q4_K_M") == nil && AIBorn.known("Qwen2.5-Coder-7B") == nil && AIOffer.picks.allSatisfy { ms.born($0)?.official == true }, "data de lançamento")
        _ = await wait(15) { ms.list.allSatisfy { ms.born($0) != nil } }; for m in ms.list { say("      \(m.name): \(ms.born(m)?.text ?? "sem data")") }
        let no = await ask("POST", "/ligar", ["id": "/etc/passwd"], key: key); check(no.0 == 404 && !c.isBusy, "só liga modelo da lista")
        guard let model, ms.list.contains(where: { $0.id == model }) else { return }
        let on = await ask("POST", "/ligar", ["id": model, "contexto": 8192], key: key); check(on.1["estado"] as? String == "ligando" && chosen == model && c.context == 8192, "ligando pela extensão"); check(await wait(60) { c.isOn }, "ligou: \(c.state)")
        let again = await ask("POST", "/ligar", ["id": model, "contexto": 8192], key: key); check(again.1["estado"] as? String == "ligado", "pedir de novo o mesmo modelo não religa")
        let now = await ask("GET", "/estado", key: key), use = (now.1["macs"] as? [[String: Any]])?.first?["bytes"] as? Int64 ?? 0, plan = AICluster.need(ms.list.first { $0.id == model }!, context: 8192); check(use > 1_000_000_000 && Double(abs(use - plan)) < 0.35 * Double(plan), "memória de verdade \(Formatters.gb(use)), previsão \(Formatters.gb(plan))")
        let off = await ask("POST", "/desligar", key: key); check(off.1["estado"] as? String == "desligado" && !c.isBusy, "desligou pela extensão"); _ = await wait(6) { !AIFiles.isOpen(18765) }
    }

    /// Um "Mac" liga o modelo; outro "Mac" e um "iPhone" conversam com ele pela conexão cifrada.
    static func sharedChat(_ model: String) async {
        guard let m = AIModels.look([URL(fileURLWithPath: model).deletingLastPathComponent()]).first(where: { $0.file.path == model }) else { check(false, "modelo não achado"); return }
        let d = dir(FileManager.default.temporaryDirectory, "ia-rede"), ph = TaskPeers(folder: dir(d, "dono"), name: "Dono"), pa = TaskPeers(folder: dir(d, "outro"), name: "Outro"), pf = TaskPeers(folder: dir(d, "fone"), name: "iPhone")
        for p in [ph, pa, pf] { p.list.map(\.id).forEach(p.leave) }
        let k = AICluster(peers: ph, gate: LaneGate(), api: d.appendingPathComponent("api.json")), w = TaskWorker(peers: ph, gate: LaneGate()); var share = true
        w.remembers = false; w.brain = k; w.shares = { share }; w.set(visible: true, remember: false); _ = await wait(8) { w.pairPort != nil }
        func at(_ p: UInt16?) -> NWEndpoint { .hostPort(host: "127.0.0.1", port: .init(rawValue: p ?? 1)!) }
        do { _ = try await pair(pa, w, at(w.pairPort)); _ = await wait(6) { w.taskPort != nil }; _ = try await pair(pf, w, at(w.pairPort), role: "fone"); _ = await wait(6) { w.taskPort != nil } } catch { check(false, "autorizar: \(error.localizedDescription)"); return }
        let way: @MainActor (String) -> [TaskRoute] = { _ in [TaskRoute(endpoint: at(w.taskPort), kind: .cable)] }, ra = RemoteAI(peers: pa, routes: way), rf = RemoteAI(peers: pf, routes: way)
        // o iPhone escolhe o modelo
        let ms = AIModels(); ms.more = [m.file.deletingLastPathComponent()]; ms.scan(); _ = await wait(10) { ms.list.contains { $0.id == m.id } }; var picked: String?; let desk = AIControl(cluster: k, models: ms, file: d.appendingPathComponent("controle.json")); desk.pick = { picked = $0.id }
        check((try? await rf.call(ph.myID, "modelos")) == nil, "sem mesa, não responde"); w.desk = desk
        func menu(_ op: String = "modelos", _ id: String? = nil, _ r: RemoteAI) async -> AIMenu? { try? await r.call(ph.myID, op, job: id).menu }
        let list = await menu("modelos", nil, rf), one = list?.items.first { $0.name == m.name && $0.bytes == m.bytes }; check(list?.state == "desligado" && one != nil && list?.items.contains { $0.id.contains("/") } == false, "iPhone vê \(list?.items.count ?? 0) modelos, sem as pastas")
        check(await menu("modelos", nil, ra) == nil, "outro Mac não usa a lista do iPhone"); check(await menu("modelo-ligar", "../../etc", rf) == nil && !k.isBusy, "só liga modelo da lista")
        share = false; check(await menu("modelo-ligar", one?.id, rf) == nil && !k.isBusy, "sem compartilhar, o iPhone não liga"); share = true
        w.set(phone: false, remember: false); check(await menu("modelo-ligar", one?.id, rf) == nil && !k.isBusy, "controle pelo iPhone desligado, também não"); w.set(phone: true, remember: false); _ = await wait(6) { w.taskPort != nil }
        await ra.refresh(); check(ra.offers.isEmpty, "modelo desligado não aparece"); let going = await menu("modelo-ligar", one?.id, rf); check(going?.state == "ligando" && going?.model == one?.id && picked == m.id, "ligando pelo iPhone"); check(await wait(60) { k.isOn }, "ligou: \(k.state)"); guard k.isOn else { return }
        let now = await menu("modelos", nil, rf); check(now?.state == "ligado" && now?.model == one?.id && now?.busy == false && now?.items.first { $0.id == one?.id }?.macs.count == 1, "iPhone vê ligado"); let run = k.port; _ = await menu("modelo-ligar", one?.id, rf); check(k.isOn && k.port == run, "pedir o mesmo não religa")
        await ra.refresh(); await rf.refresh(); check(ra.offers[ph.myID]?.model == m.name && rf.offers.count == 1, "os dois veem \(m.name)")
        let off = AICluster(peers: pa, gate: LaneGate(), api: d.appendingPathComponent("api2.json")), a = ChatStore(cluster: off, file: d.appendingPathComponent("a.json"), remote: ra), f = ChatStore(cluster: AICluster(peers: pf, gate: LaneGate(), api: d.appendingPathComponent("api3.json")), file: d.appendingPathComponent("f.json"), remote: rf); a.new(); f.new(); a.useMac = false; f.useMac = false
        a.send("Quanto é 12 vezes 12? Só o número."); f.send("Escreva uma frase curta sobre o mar."); check(a.writing && f.writing && !a.queued, "os dois conversando ao mesmo tempo"); check(await wait(60) { !a.writing && !f.writing }, "os dois terminaram")
        let ta = a.conversation?.messages.last, tf = f.conversation?.messages.last; check(ta?.text.contains("144") == true, "outro Mac: \(ta?.text.prefix(80) ?? "") | \(ta?.note ?? "")"); check((tf?.text.count ?? 0) > 10 && tf?.note?.contains("tokens/s") == true, "iPhone: \(tf?.text.prefix(120) ?? "") | \(tf?.note ?? "")")
        let rep = try? await rf.call(ph.myID, "chat-relatorio"); check(rep?.text?.contains(m.name) == true, "iPhone lê o estado dos Macs: \(rep?.text?.prefix(200) ?? "")")
        // acentos partidos e texto grande
        a.send("Resuma em uma frase.", file: "a.txt", attached: String(repeating: "A concretagem da laje ficou para terça-feira. ", count: 200)); check(await wait(60) { !a.writing } && (a.conversation?.messages.last?.text.count ?? 0) > 10, "arquivo anexado: \(a.conversation?.messages.last?.text.prefix(120) ?? "")")
        // descanso: solta a memória parado e volta sozinho com a mensagem
        let slow = k.rest, port = k.port; k.minute = 4; k.rest = 1; f.send("Conte de 1 até 200 por extenso, sem pular nenhum."); _ = await wait(20) { f.writing }; let t1 = Date(); _ = await wait(9) { !f.writing }; check(k.isOn && (f.writing || Date().timeIntervalSince(t1) < 9), "respondendo há \(Int(Date().timeIntervalSince(t1))) s, não descansa"); f.stop()
        check(await wait(15) { k.resting?.id == m.id }, "parado, descansou"); check(!k.isBusy && k.parts.isEmpty && k.port == 0, "sem modelo na memória"); check(await wait(6) { !AIFiles.isOpen(port) }, "o motor fechou")
        await ra.refresh(); await rf.refresh(); check(ra.offers[ph.myID]?.rests == true && rf.offers[ph.myID]?.rests == true, "os outros aparelhos veem em descanso"); let nap = await menu("modelos", nil, rf); check(nap?.state == "desligado" && nap?.rests == one?.id, "iPhone vê qual modelo descansa")
        let told = d.appendingPathComponent("lidas"); check(await wait(8) { ((try? FileManager.default.contentsOfDirectory(atPath: told.path)) ?? []).contains { $0.hasSuffix(".cache") } } || m.mlx, "guardou no disco o que já leu: \(Formatters.gb(AIFiles.size(told)))"); check(AIFiles.toldRoom(free: 15_000_000_000) == 0 && AIFiles.toldRoom(free: 500_000_000_000) == 10_240, "disco apertado não guarda")
        k.holds = { true }; let t2 = Date(); f.new(); f.send("Quanto é 3 vezes 5? Só o número."); check(await wait(60) { !f.writing && (f.conversation?.messages.last?.text.count ?? 0) > 0 }, "a mensagem do iPhone acordou o modelo"); check(f.conversation?.messages.last?.text.contains("15") == true && k.isOn && k.resting == nil, "respondeu \(String(format: "%.1f", Date().timeIntervalSince(t2))) s depois: \(f.conversation?.messages.last?.text.prefix(60) ?? "")")
        try? await Task.sleep(for: .seconds(7)); check(k.isOn, "com o chat aberto na tela, não descansa"); k.holds = { false }; check(await wait(15) { k.resting != nil }, "fechou o chat, descansou"); k.minute = 60; k.rest = slow
        a.new(); a.send("Quanto é 4 vezes 5? Só o número."); check(await wait(60) { !a.writing && !a.queued && a.conversation?.messages.last?.text.contains("20") == true }, "outro Mac também acorda: \(a.conversation?.messages.last?.text.prefix(60) ?? "")"); await ra.refresh(); await rf.refresh(); check(ra.offers[ph.myID]?.rests == nil, "e volta a aparecer ligado")
        // parar de um lado para o motor do outro
        f.send("Conte de 1 até 500 por extenso, sem pular nenhum."); _ = await wait(20) { (f.conversation?.messages.last?.text.count ?? 0) > 40 }; f.stop()
        func busy() async -> Int {
            var r = URLRequest(url: URL(string: "http://127.0.0.1:\(k.port)" + (m.mlx ? "/admin/api/activity" : m.motor == .meta ? "/ocupado" : "/slots"))!); r.setValue("Bearer \(k.key)", forHTTPHeaderField: "Authorization"); guard let (d, _) = try? await URLSession.shared.data(for: r), let o = try? JSONSerialization.jsonObject(with: d) else { return -1 }
            if m.mlx { return ((o as? [String: Any])?["active_models"] as? [String: Any])?["total_active_requests"] as? Int ?? -1 }; if m.motor == .meta { return (o as? [String: Any])?["ocupado"] as? Bool == false ? 0 : 1 }; return (o as? [[String: Any]])?.filter { $0["is_processing"] as? Bool == true }.count ?? -1
        }
        var n = 9; for _ in 0..<30 { n = await busy(); if n == 0 { break }; try? await Task.sleep(for: .milliseconds(200)) }; check(n == 0, "Parar no iPhone libera o modelo (\(n) ocupados)")
        // o que não pode
        do { let l = try await rf.open(ph.myID, "chat"); try await l.send(json: ChatAsk(body: Data("{\"prompt\":\"x\"}".utf8))); let r = try await l.receive(ChatLine.self, timeout: 5); check(r.error == "Pedido inválido", "pedido estranho é recusado"); l.close() } catch { check(false, "pedido estranho: \(error.localizedDescription)") }
        let r1 = try? await rf.call(ph.myID, "ia"), r2 = try? await rf.call(ph.myID, "info"); check(r1 == nil && r2 == nil, "iPhone continua sem mandar trabalho")
        w.set(phone: false, remember: false); check((try? await rf.call(ph.myID, "chat-estado")) == nil, "controle pelo iPhone desligado bloqueia o chat"); await ra.refresh(); check(ra.offers.count == 1, "e o outro Mac continua"); w.set(phone: true, remember: false)
        share = false; await ra.refresh(); check(ra.offers.isEmpty, "sem compartilhar, some"); a.new(); a.send("oi"); check(a.queued, "e a mensagem espera"); a.stop(); share = true; await ra.refresh()
        a.new(); a.send("Conte de 1 até 500 por extenso."); _ = await wait(20) { (a.conversation?.messages.last?.text.count ?? 0) > 40 }; let gone = await menu("modelo-desligar", nil, rf); check(gone?.state == "desligado" && !k.isBusy, "desligou pelo iPhone"); check(await wait(10) { !a.writing } && a.conversation?.messages.last?.note != nil, "modelo desligado no meio: \(a.conversation?.messages.last?.note ?? "")"); a.stop(); f.stop()
    }

    /// Modelo de mentira: responde devagar, e pede um comando quando a pergunta fala em terminal.
    private final class Echo: ChatBrain {
        var context = 16384, direct: [String: Any] = [:], words = 6, line = "echo feito"
        func report() async -> String { "tudo bem" }
        func lines(_ body: Data) -> AsyncThrowingStream<String, Error> {
            let all = ((try? JSONSerialization.jsonObject(with: body)) as? [String: Any])?["messages"] as? [[String: Any]] ?? [], last = all.last?["content"] as? String ?? "", tool = all.last?["role"] as? String == "tool", n = words, line = line
            return AsyncThrowingStream { k in
                let t = Task {
                    func out(_ d: [String: Any]) { k.yield(String(decoding: try! JSONSerialization.data(withJSONObject: ["choices": [["delta": d]]]), as: UTF8.self)) }
                    if last.contains("terminal"), !tool { out(["tool_calls": [["index": 0, "function": ["name": MacTools.terminal, "arguments": "{\"comando\":\"\(line)\"}"]]]]) }
                    else { for i in 1...n { try? await Task.sleep(for: .milliseconds(120)); if Task.isCancelled { return }; out(["content": tool ? "saida \(last.prefix(5)) " : "p\(i) "]) } }
                    k.finish()
                }; k.onTermination = { _ in t.cancel() }
            }
        }
    }

    /// O modelo que já está ligado neste Mac, pelo endereço local.
    private final class Local: ChatBrain {
        private struct Api: Decodable { let key, url: String; let context: Int }
        private let api: Api; let direct: [String: Any] = ["enable_thinking": false]; var context: Int { api.context }
        init?() { guard let d = try? Data(contentsOf: ProcessInfo.processInfo.environment["API"].map { URL(fileURLWithPath: $0) } ?? AIFiles.folder.appendingPathComponent("api.json")), let a = try? JSONDecoder().decode(Api.self, from: d) else { return nil }; api = a }
        func report() async -> String { "tudo bem" }
        func lines(_ body: Data) -> AsyncThrowingStream<String, Error> {
            var r = URLRequest(url: URL(string: api.url + "/chat/completions")!); r.httpMethod = "POST"; r.httpBody = body; r.setValue("Bearer \(api.key)", forHTTPHeaderField: "Authorization"); r.setValue("application/json", forHTTPHeaderField: "Content-Type"); let q = r
            return AsyncThrowingStream { k in let t = Task { do { for try await l in try await URLSession.shared.bytes(for: q).0.lines where l.hasPrefix("data: {") { k.yield(String(l.dropFirst(6))) }; k.finish() } catch { k.finish(throwing: error) } }; k.onTermination = { _ in t.cancel() } }
        }
    }

    /// Conversa por voz com fala gravada no lugar do microfone, som mudo e modelo de mentira. Com "modelo", usa o que estiver ligado nos Macs.
    private static func voice(_ files: [String]) async {
        // Frases para falar
        func all(_ t: String, step: Int = 3) -> [String] { var f = SpeechFeed(), o: [String] = [], n = 0; while n < t.count { n = min(t.count, n + step); o += f.take(String(t.prefix(n)), done: false) }; return o + f.take(t, done: true) }
        for s in [1, 4, 1000] {
            check(all("Oi! Tudo bem. O Dr. João pagou R$ 1.300,50 às 10.5 horas", step: s) == ["Oi!", "Tudo bem.", "O Dr. João pagou R$ 1.300,50 às 10.5 horas"], "frases, de \(s) em \(s)")
            check(all("Veja:\n\n1. **Pro:** 58 °C\n2. Air com 9 GB\n\n```swift\nlet a = 1. \nprint(a)\n```\nPronto.", step: s) == ["Veja:", "1. Pro: 58 graus", "2. Air com 9 gigabytes", SpeechFeed.code, "Pronto."], "lista e código, de \(s) em \(s): \(all("Veja:\n\n1. **Pro:** 58 °C\n2. Air com 9 GB\n\n```swift\nlet a = 1. \nprint(a)\n```\nPronto.", step: s))")
            check(all("Olhe.\n| a | b |\n|---|---|\n| 1 | 2 |\nFim 😀 em [site](https://x.com/y).", step: s) == ["Olhe.", SpeechFeed.table, "Fim em site."], "tabela, emoji e endereço, de \(s) em \(s)")
        }
        check(all("```\nsem fim") == [SpeechFeed.code] && all("   ").isEmpty && all("Sim") == ["Sim"], "código sem fim, vazio e sem ponto")
        check(all(String(repeating: "palavra, ", count: 60)).count > 1, "frase longa demais é repartida na vírgula")
        var f = SpeechFeed(); _ = f.take("Uma frase inteira. Outra", done: false); check(f.take("Uma", done: false).isEmpty, "resposta que encolheu não derruba")
        // Barulho do lugar
        var g = VoiceGate(); let t0 = Date(); for i in 0..<100 { g.hear(-48 + Double(i % 3), at: t0 + Double(i) * 0.05, for: 0.05) }; check(g.last.map { $0.timeIntervalSince(t0) < 1 } ?? true, "ventilador não conta como fala")
        for i in 100..<120 { g.hear(-22, at: t0 + Double(i) * 0.05, for: 0.05) }; check(abs((g.quiet(at: t0 + 7) ?? 0) - 1.05) < 0.1, "percebe quando a fala parou")
        check(VoiceChat.leaving("Tchau!") && VoiceChat.leaving("Encerrar a conversa.") && !VoiceChat.leaving("Como encerrar a conversa com o cliente?"), "pedido de encerrar")
        if let d = try? JSONDecoder().decode(ChatAct.self, from: Data(#"{"id":"\#(UUID().uuidString)","conv":"\#(UUID().uuidString)","kind":"send","text":"a","hop":0}"#.utf8)) { check(d.voice == nil, "pedido de um aparelho sem a versão nova continua lido") } else { check(false, "pedido antigo") }
        let v = VoiceMouth.voices(); check(!v.isEmpty && zip(v, v.dropFirst()).allSatisfy { $0.quality >= $1.quality }, "vozes: \(v.map { "\($0.name) \($0.quality)" })")
        guard files.count >= 2 else { return }
        // A conversa inteira
        let d = dir(FileManager.default.temporaryDirectory, "ia-voz"); try? FileManager.default.removeItem(at: d); let p = TaskPeers(folder: dir(d, "p"), name: "Voz"), real = files.contains("modelo"), urls = files.filter { $0 != "modelo" }.map { URL(fileURLWithPath: $0) }
        let s = ChatStore(cluster: AICluster(peers: p, gate: LaneGate(), api: d.appendingPathComponent("api.json")), file: d.appendingPathComponent("c.json"), remote: real ? .shared : RemoteAI(peers: p)); let e = Echo(); e.words = 8; s.useWeb = false; s.useMac = real
        if real { s.fake = Local() } else { s.fake = e }
        guard s.brain != nil else { check(false, "nenhum modelo ligado"); return }
        let c = VoiceChat(chat: s); c.tape = [urls[0]]; c.mouth.volume = 0; c.start()
        var seen: [VoiceChat.Stage] = [], marks: [VoiceChat.Stage: Date] = [:]; func follow(_ n: Double, _ until: () -> Bool) async -> Bool { await wait(n) { if seen.last != c.stage { seen.append(c.stage); marks[c.stage] = Date() }; return until() } }
        check(await follow(45) { c.stage == .paused || c.stage == .off }, "uma pergunta e uma resposta: \(seen)"); if let x = c.problem { check(false, x) }
        let m = s.conversation?.messages ?? []; say("      ouviu: \(m.first?.text ?? "nada")"); say("      falou: \(c.mouth.spoken)")
        if let a = marks[.thinking], let b = marks[.speaking] { say("      da pergunta pronta até a voz: \(String(format: "%.1f", b.timeIntervalSince(a))) s") }
        check(m.count == 2 && m[0].text.lowercased().contains("céu"), "entendeu a pergunta"); check(seen.contains(.speaking) && !c.mouth.spoken.isEmpty, "falou a resposta")
        if real { return }
        // interromper enquanto responde
        e.words = 80; c.mouth.stop(); c.tape = [urls[1]]; c.tap(); check(await follow(20) { s.writing }, "segunda pergunta na mesma conversa"); c.tap(); check(await wait(2) { !s.writing && c.stage != .thinking && c.stage != .speaking && !c.mouth.busy }, "o toque interrompe"); check(s.conversation?.messages.count == 4, "tudo ficou na mesma conversa")
        // comando pede autorização e a voz avisa
        _ = await wait(3) { c.stage == .paused }; c.close(); check(c.stage == .off && !s.writing, "encerrar")
        e.words = 6; s.useMac = true; s.new(); c.tape = [urls[0]]; c.start(); check(await wait(20) { c.stage == .listening }, "abre de novo"); c.close(); try? await Task.sleep(for: .milliseconds(400)); check(c.stage == .off && s.all.count == 1, "fechar no meio da fala não manda nada")
    }

    /// Uma janela do editor de mentira, com a extensão de verdade. Cada pedido é um trecho de JavaScript que roda lá.
    private final class Window {
        let p = Process(), to = Pipe(), from = Pipe(); private var rest = Data()
        init(_ folder: URL, _ node: String, _ work: URL) throws { p.executableURL = URL(fileURLWithPath: node); p.arguments = [folder.appendingPathComponent("teste-ponte.js").path, work.path]; p.standardInput = to; p.standardOutput = from; try p.run() }
        func line() async -> String {
            await withCheckedContinuation { k in DispatchQueue.global().async { [self] in
                while !rest.contains(10) { let d = from.fileHandleForReading.availableData; if d.isEmpty { k.resume(returning: "fim"); return }; rest += d }
                let i = rest.firstIndex(of: 10)!; let l = String(decoding: rest[..<i], as: UTF8.self); rest = Data(rest[(i + 1)...]); k.resume(returning: l)
            } }
        }
        func js(_ s: String) async -> String { to.fileHandleForWriting.write(Data((s.replacingOccurrences(of: "\n", with: " ") + "\n").utf8)); return await line() }
        func has(_ n: Double, _ s: String) async -> Bool { await js("(async () => { for (let i = 0; i < \(Int(n * 20)); i++) { if (\(s)) return true; await wait(50); } return !!(\(s)); })()") == "true" }
        func close() async { to.fileHandleForWriting.write(Data("sair\n".utf8)); while p.isRunning { try? await Task.sleep(for: .milliseconds(50)) } }
    }

    /// As conversas do app na extensão, e as dela no app e no iPhone: tudo ligado de verdade, menos os modelos.
    static func editor(_ folder: URL, _ node: String) async {
        let d = dir(FileManager.default.temporaryDirectory, "ia-editor"); try? FileManager.default.removeItem(at: d); _ = dir(d.deletingLastPathComponent(), "ia-editor")
        let ps = ["Dono", "Outro", "iPhone"].map { TaskPeers(folder: dir(d, $0), name: $0) }; for p in ps { p.list.map(\.id).forEach(p.leave) }
        let w = TaskWorker(peers: ps[0], gate: LaneGate()); w.remembers = false; w.set(visible: true, remember: false); _ = await wait(8) { w.pairPort != nil }
        func at(_ p: UInt16?) -> NWEndpoint { .hostPort(host: "127.0.0.1", port: .init(rawValue: p ?? 1)!) }
        do { _ = try await pair(ps[1], w, at(w.pairPort)); _ = await wait(6) { w.taskPort != nil }; _ = try await pair(ps[2], w, at(w.pairPort), role: "fone"); _ = await wait(6) { w.taskPort != nil } } catch { check(false, "autorizar: \(error.localizedDescription)"); return }
        let way: @MainActor (String) -> [TaskRoute] = { _ in [TaskRoute(endpoint: at(w.taskPort), kind: .cable)] }
        let st = ps.enumerated().map { i, p in ChatStore(cluster: AICluster(peers: p, gate: LaneGate(), api: d.appendingPathComponent("api\(i).json")), file: d.appendingPathComponent("c\(i).json"), remote: RemoteAI(peers: p, routes: way)) }, sy = st.map { ChatSync(store: $0) }
        let e = Echo(); e.words = 3; for s in st { s.fake = e; s.useMac = true; s.useWeb = false; s.farShell = { false } }; for y in sy { y.on = { true } }; w.talks = sy[0]
        let (a, b, f) = (st[0], st[1], st[2]), dono = ps[0].myID; func conv(_ s: ChatStore, _ id: UUID) -> Conversation? { s.all.first { $0.id == id } }; func text(_ s: ChatStore, _ id: UUID) -> String { conv(s, id)?.messages.last?.text ?? "" }
        func idle(_ s: ChatStore...) async { _ = await wait(8) { s.allSatisfy { !$0.writing && !$0.queued && $0.asking == nil } } }
        a.send("do app"); b.send("do outro Mac"); f.useMac = false; f.send("do iPhone"); await idle(a, b, f); let (ca, cb, cf) = (a.current!, b.current!, f.current!)
        for y in sy { y.start() }; _ = await wait(10) { sy[0].near.count == 2 }
        var control = AIControl(cluster: a.cluster, file: d.appendingPathComponent("controle.json")); control.chat = a; control.start(); _ = await wait(5) { FileManager.default.fileExists(atPath: control.file.path) }
        guard var x = try? Window(folder, node, d), await x.line() == "\"pronto\"" else { check(false, "a janela do editor não abriu"); return }
        func low(_ u: UUID) -> String { u.uuidString.lowercased() }
        check(await wait(8) { sy[2].near.contains(where: ChatSync.isEditor) }, "a janela do editor aparece para o iPhone")
        check(await x.has(5, "net.list().length === 3"), "e vê as conversas do app, do outro Mac e do iPhone: \(await x.js("net.list().map(f => f.title + ' em ' + f.place)"))")

        // do editor para os outros
        _ = await x.js("(hub.show(hub.add()), hub.last.receive({ type: 'enviar', text: 'longo do editor' }), 1)"); func mine(_ s: ChatStore) -> Conversation? { s.all.first { ChatSync.isEditor($0.home) } }
        check(await wait(5) { mine(f) != nil && f.isWriting(mine(f)!.id) && (mine(f)?.messages.last?.text.contains("p4") ?? false) }, "conversa nova do editor chega ao iPhone ao vivo: \(mine(f)?.messages.last?.text ?? "nada")"); guard let c = mine(f)?.id else { return }
        check(mine(f)?.place == "Antigravity: obra" && mine(a)?.title == "longo do editor", "com o nome do projeto e o título"); f.current = c; a.current = c; check(f.farPlace == "Antigravity: obra" && f.inEditor && f.reachable, "o iPhone sabe onde ela mora")
        f.stop(); check(await wait(5) { !f.writing && f.conversation?.messages.last?.note?.contains("Interrompido") == true }, "o iPhone para a resposta do editor: \(f.conversation?.messages.last?.note ?? "")")
        f.send("sigo do iPhone"); check(await wait(6) { !f.writing && text(f, c) == "editor ouviu sigo do iPhone" }, "o iPhone continua e o editor responde: \(text(f, c)) \(f.notice ?? "")"); check(await x.js("hub.last.now.items.filter(x => x.kind === 'user').at(-1).de") == "\"iPhone\"", "o editor mostra de quem veio")
        a.send("sigo do app", file: "nota.txt", attached: "conteúdo do anexo"); check(await wait(6) { !a.writing && text(a, c) == "editor ouviu sigo do app" && text(f, c) == text(a, c) }, "o app também continua: \(text(a, c))"); check(await x.js("asked.at(-1).at(-1).content.includes('conteúdo do anexo')") == "true", "com o arquivo anexado"); await idle(a, f)
        b.current = c; b.send("sigo do outro Mac"); check(await wait(6) { !b.writing && text(b, c) == "editor ouviu sigo do outro Mac" }, "o outro Mac continua, passando pelo Dono: \(text(b, c)) \(b.notice ?? "")"); await idle(a, b, f)

        // autorizar
        _ = await x.js("(hub.last.receive({ type: 'enviar', text: 'comando no editor' }), 1)"); check(await wait(6) { f.asking != nil && a.asking != nil }, "o pedido de comando aparece no iPhone e no app"); check(!f.mayAllow && a.mayAllow, "sem permissão o iPhone não autoriza; o app, neste Mac, sim")
        f.decide(true); check(await wait(4) { f.notice?.contains("Autorize no editor") == true }, "e o Mac recusa se ele tentar: \(f.notice ?? "")"); f.notice = nil; check(await x.js("!!hub.last.agent.waiting") == "true", "o comando segue esperando")
        b.decide(true); check(await wait(4) { b.notice?.contains("Autorize no editor") == true }, "o outro Mac também não autoriza"); b.notice = nil; a.decide(true); check(await wait(6) { !a.writing && text(a, c).hasPrefix("deu: rodou") }, "pelo app, roda: \(text(a, c))"); await idle(f)
        try? await sy[2].grant(dono, .each); check(f.mayAllow, "com Autorizar daqui, o iPhone pode"); f.send("comando do iPhone"); check(await wait(6) { f.asking != nil }, "pergunta no iPhone"); f.decide(true); check(await wait(6) { !f.writing && text(f, c).hasPrefix("deu: rodou") }, "e ele autoriza: \(text(f, c))"); check(f.conversation?.messages.last?.steps?.last?.output?.contains("rodou") == true && f.conversation?.messages.last?.steps?.last?.isTerminal == true, "com o resultado do comando")
        _ = await x.js("(hub.last.agent.mode = 'full', 1)"); f.send("comando com o editor no Full"); check(await wait(6) { f.asking != nil }, "o Full do editor não vale para quem está longe"); f.decide(false); check(await wait(6) { !f.writing && f.conversation?.messages.last?.steps?.last?.state == .denied }, "recusar de longe"); await idle(a, f)
        _ = await x.js("(hub.last.agent.mode = 'perguntar', 1)"); try? await sy[2].grant(dono, .full); f.send("comando no Full do iPhone"); var seen = false; check(await wait(6) { seen = seen || f.asking != nil; return f.conversation?.messages.last?.role == "assistant" && !f.writing && text(f, c).hasPrefix("deu: rodou") } && !seen, "o Full do iPhone roda sem perguntar"); f.send("perigoso"); check(await wait(6) { f.asking != nil }, "mas o que apaga tudo pergunta"); f.decide(false); await idle(a, f)
        try? await sy[2].grant(dono, .each); f.send("edita o arquivo"); check(await wait(6) { f.asking != nil }, "mudança em arquivo pergunta"); let ch = f.conversation?.messages.last?.steps?.last; check(ch?.change?.contains("+ let a = 2") == true && ch?.change?.contains("- let a = 1") == true && ch?.value("caminho") == "a.js", "e mostra as linhas que mudam: \(ch?.change ?? "nada")"); f.decide(true); await idle(a, f); check(await x.js("fs.readFileSync(path.join(root, 'a.js'), 'utf8')") == "\"let a = 2\\n\"", "aceita do iPhone, o arquivo mudou no projeto")
        check(await wait(4) { conv(a, c)?.messages == conv(f, c)?.messages && conv(b, c)?.messages == conv(a, c)?.messages }, "a conversa fica igual em todos")

        // do editor para as conversas dos outros
        func open(_ u: UUID) async -> Bool { _ = await x.js("(hub.open('\(low(u))'), 1)"); return await x.has(5, "hub.last.now.id === '\(low(u))' && hub.last.now.items.length > 1") }
        check(await open(ca), "abre no editor a conversa do app: \(await x.js("texts(hub.last)"))"); _ = await x.js("(hub.last.receive({ type: 'enviar', text: 'continuo do editor' }), 1)"); check(await wait(6) { conv(a, ca)?.messages.count == 4 && !a.isWriting(ca) && text(a, ca).contains("p3") }, "continua, e quem responde é o app"); check(await x.has(4, "texts(hub.last).length === 4 && !hub.last.busy"), "a resposta aparece no editor: \(await x.js("texts(hub.last)"))")
        _ = await x.js("(hub.last.receive({ type: 'enviar', text: 'use o terminal' }), 1)"); check(await x.has(6, "hub.last.now.items.at(-1).state === 'asking'"), "o comando do app pergunta no editor"); check(await x.js("tabs.at(-1).posts.filter(p => p.type === 'estado').at(-1).longe.pode") == "true", "quem está neste Mac autoriza"); _ = await x.js("(hub.last.receive({ type: 'responder', id: hub.last.now.items.at(-1).id, ok: true }), 1)"); check(await wait(6) { !a.isWriting(ca) && text(a, ca).contains("saida") }, "e roda no Mac: \(text(a, ca))")
        e.words = 40; _ = await x.has(4, "!hub.last.busy"); _ = await x.js("(hub.last.receive({ type: 'enviar', text: 'comprida' }), 1)"); _ = await wait(5) { text(a, ca).contains("p3") }; check(await x.has(4, "hub.last.busy"), "o editor mostra que está respondendo"); _ = await x.js("(hub.last.halt(), 1)"); check(await wait(5) { !a.isWriting(ca) && conv(a, ca)?.messages.last?.note?.contains("Interrompido") == true }, "e para a resposta do app"); e.words = 3
        check(await open(cf), "abre a do iPhone"); _ = await x.js("(hub.last.receive({ type: 'enviar', text: 'do editor para o iPhone' }), 1)"); check(await wait(6) { conv(f, cf)?.messages.count == 4 && !f.isWriting(cf) }, "o iPhone responde a do iPhone"); check(await open(cb), "abre a do outro Mac"); _ = await x.js("(hub.last.receive({ type: 'enviar', text: 'do editor para o outro' }), 1)"); check(await wait(6) { conv(b, cb)?.messages.count == 4 && !b.isWriting(cb) }, "e o outro Mac a dele")

        // trazer, nome, apagar, tamanho
        _ = await open(ca); _ = await x.has(5, "!hub.last.busy"); _ = await x.js("(hub.last.receive({ type: 'trazer' }), 1)"); check(await wait(6) { ChatSync.isEditor(conv(f, ca)?.home) }, "trazer para o projeto: a conversa passa a morar no editor"); f.current = ca; f.send("e agora"); check(await wait(6) { text(f, ca) == "editor ouviu e agora" }, "e quem responde é o agente do editor: \(text(f, ca))"); check(await x.js("asked.at(-1).filter(m => m.role === 'user').length") == "5", "que leu a conversa desde o começo"); await idle(f)
        _ = await x.js("(answers.push('Nome da pessoa'), hub.rename('\(low(ca))'), 1)"); check(await wait(4) { conv(f, ca)?.title == "Nome da pessoa" }, "o nome dado no editor aparece no iPhone")
        let huge = String(repeating: "linha grande de texto\n", count: 20_000); a.current = nil; a.send("grande " + huge); await idle(a); let cg = a.current!; check(await open(cg), "conversa de \(huge.count / 1000) mil letras chega inteira ao editor"); check(await x.js("hub.last.now.items[0].text.length") == "\(("grande " + huge).trimmingCharacters(in: .whitespacesAndNewlines).count)", "sem cortar"); _ = await x.has(5, "!hub.last.busy"); _ = await x.js("(hub.last.receive({ type: 'trazer' }), 1)"); check(await wait(6) { ChatSync.isEditor(conv(a, cg)?.home) && conv(a, cg)?.messages.first?.text.count ?? 0 > 400_000 }, "e volta do mesmo tamanho")
        f.remove(cg); check(await x.has(5, "!hub.store.load('\(low(cg))') && !net.far.has('\(low(cg))')"), "apagada no iPhone, sai do editor"); _ = await x.js("(answers.push('Apagar'), hub.remove('\(low(cf))'), 1)"); check(await wait(5) { conv(f, cf) == nil && conv(a, cf) == nil && conv(b, cf) == nil }, "apagada no editor, sai de todos")

        // o editor fecha, a conversa continua no Mac e volta
        await x.close(); check(await wait(6) { !sy[2].near.contains(where: ChatSync.isEditor) && !a.sync!.near.contains(where: ChatSync.isEditor) }, "fechar o editor avisa na hora"); a.current = c; check(!a.reachable && !a.inEditor && a.canAsk, "o app diz que ele está fora"); let n = conv(a, c)!.messages.count; a.send("sem o editor"); await idle(a); check(conv(a, c)?.messages.count == n + 2 && a.isMine(conv(a, c)!), "e continua aqui")
        guard let y = try? Window(folder, node, d), await y.line() == "\"pronto\"" else { check(false, "a janela não reabriu"); return }; x = y
        check(await wait(8) { ChatSync.isEditor(conv(a, c)?.home) && ChatSync.isEditor(conv(f, c)?.home) }, "reaberto, ela volta para o projeto"); check(await x.js("hub.store.list().map(s => hub.store.load(s.id)).some(s => s.items.some(i => i.text === 'sem o editor') && s.wire.some(m => m.content === 'sem o editor'))") == "true", "com o que foi dito nesse tempo"); check(conv(a, c)?.messages.count == n + 2 && a.all.count == f.all.count, "sem perder nem repetir nada")
        a.send("de volta"); check(await wait(6) { text(a, c) == "editor ouviu de volta" }, "e responde de lá: \(text(a, c))"); await idle(a, f)
        // o app reinicia
        control.stop(); control = AIControl(cluster: a.cluster, file: d.appendingPathComponent("controle.json")); control.chat = a; control.start(); _ = await x.js("(hub.show(hub.add()), hub.last.receive({ type: 'enviar', text: 'depois do reinício' }), 1)"); check(await wait(12) { f.all.contains { $0.title == "depois do reinício" && $0.messages.count == 2 } }, "o app reiniciou e a extensão se religou sozinha")
        // desligar a opção
        _ = await x.js("(hub.share(false), 1)"); check(await wait(5) { !sy[2].near.contains(where: ChatSync.isEditor) }, "desligada a opção, o editor sai"); let m = a.all.count; _ = await x.js("(hub.show(hub.add()), hub.last.receive({ type: 'enviar', text: 'só no editor' }), 1)"); _ = await x.has(5, "hub.last.now.items.length > 2 && !hub.last.busy"); try? await Task.sleep(for: .seconds(1)); check(a.all.count == m, "e nada novo sai dele"); _ = await x.js("(hub.share(true), 1)"); check(await wait(8) { a.all.contains { $0.title == "só no editor" } }, "ligada de novo, aparece")
        check(await x.js("notes.filter(n => n.startsWith('ERRO'))") == "[]", "sem erros na extensão: \(await x.js("notes"))")

        // quem não tem a chave não entra
        let g = try! JSONSerialization.jsonObject(with: Data(contentsOf: control.file)) as! [String: String], url = URL(string: g["url"]! + "/conversas")!
        func post(_ h: [String: String], _ body: Data) async -> Int { var q = URLRequest(url: url); q.httpMethod = "POST"; q.httpBody = body; q.timeoutInterval = 4; h.forEach { q.setValue($1, forHTTPHeaderField: $0) }; return ((try? await URLSession.shared.data(for: q))?.1 as? HTTPURLResponse)?.statusCode ?? 0 }
        let body = Data(#"{"id":"ext-x","janela":"y","visto":0}"#.utf8), auth = "Bearer " + g["key"]!
        check(await post([:], body) == 401, "sem a chave"); check(await post(["Authorization": auth, "Origin": "https://site"], body) == 401, "página da internet"); check(await post(["Authorization": "Bearer x"], Data(count: 300_000)) == 0, "pedido grande sem a chave nem é lido"); check(await post(["Authorization": auth], Data("lixo".utf8)) == 400, "pedido sem sentido"); check(await post(["Authorization": auth], Data(#"{"id":"\#(dono)","janela":"y"}"#.utf8)) == 409, "não dá para fingir ser outro aparelho")
        await x.close(); control.stop(); sy.forEach { $0.stop() }; w.set(visible: false, remember: false)
    }

    /// Conversas em todos os aparelhos: dois Macs e um iPhone. O iPhone e o outro Mac só se falam pelo Dono.
    static func everywhere() async {
        let d = dir(FileManager.default.temporaryDirectory, "ia-conversas"); try? FileManager.default.removeItem(at: d); let ps = ["Dono", "Outro", "iPhone"].map { TaskPeers(folder: dir(d, $0), name: $0) }; for p in ps { p.list.map(\.id).forEach(p.leave) }
        let w = TaskWorker(peers: ps[0], gate: LaneGate()); w.remembers = false; w.set(visible: true, remember: false); _ = await wait(8) { w.pairPort != nil }
        func at(_ p: UInt16?) -> NWEndpoint { .hostPort(host: "127.0.0.1", port: .init(rawValue: p ?? 1)!) }
        do { _ = try await pair(ps[1], w, at(w.pairPort)); _ = await wait(6) { w.taskPort != nil }; _ = try await pair(ps[2], w, at(w.pairPort), role: "fone"); _ = await wait(6) { w.taskPort != nil } } catch { check(false, "autorizar: \(error.localizedDescription)"); return }
        let way: @MainActor (String) -> [TaskRoute] = { _ in [TaskRoute(endpoint: at(w.taskPort), kind: .cable)] }
        let st = ps.enumerated().map { i, p in ChatStore(cluster: AICluster(peers: p, gate: LaneGate(), api: d.appendingPathComponent("api\(i).json")), file: d.appendingPathComponent("c\(i).json"), remote: RemoteAI(peers: p, routes: way)) }, sy = st.map { ChatSync(store: $0) }
        let e = Echo(); var far = false; for s in st { s.fake = e; s.useMac = true; s.useWeb = false; s.farShell = { far } }; for y in sy { y.on = { true } }; w.talks = sy[0]
        let (a, b, f) = (st[0], st[1], st[2]); func text(_ s: ChatStore, _ id: UUID) -> String { s.all.first { $0.id == id }?.messages.last?.text ?? "" }
        b.send("de antes"); _ = await wait(5) { !b.writing }; let before = b.current!
        for y in sy { y.start() }; check(await wait(10) { sy[1].near.count == 2 && sy[2].near.count == 2 && sy[0].near.count == 2 }, "os três se veem, o iPhone vê o outro Mac pelo Dono: \(sy.map(\.near.count))")
        check(await wait(5) { a.all.contains { $0.id == before } && f.all.contains { $0.id == before } }, "conversa antiga apareceu nos outros"); check(f.all.first { $0.id == before }?.place == "Outro", "com o nome do aparelho")
        e.words = 25; b.new(); b.send("oi do outro"); let c1 = b.current!; check(await wait(4) { text(f, c1).contains("p3") && text(a, c1).contains("p3") && f.isWriting(c1) }, "resposta ao vivo nos outros"); check(await wait(8) { !b.writing && !f.isWriting(c1) && text(f, c1) == text(b, c1) }, "texto final igual")
        f.current = c1; f.send("continuo do iPhone"); check(await wait(4) { b.all.first { $0.id == c1 }?.messages.count == 4 && f.writing }, "iPhone continua a conversa do outro Mac, passando pelo Dono"); check(b.all.first { $0.id == c1 }?.home == ps[1].myID, "ela segue morando lá")
        f.stop(); check(await wait(4) { !b.isWriting(c1) && !f.writing }, "o iPhone para a resposta de lá"); check(await wait(3) { f.conversation?.messages.last?.note?.contains("Interrompido") == true }, "e vê que parou")
        // comando
        e.words = 2; a.current = c1; a.send("use o terminal"); check(await wait(4) { a.asking != nil && f.asking != nil }, "pedido de comando aparece em todos"); check(!a.mayAllow, "mas só o Mac dele autoriza"); a.decide(true); check(await wait(4) { a.notice?.contains("Autorize no Outro") == true } && b.all.first { $0.id == c1 }?.messages.last?.steps?.first?.output == nil, "autorizar de longe é recusado: \(a.notice ?? "")")
        a.decide(false); check(await wait(5) { !a.writing && a.conversation?.messages.last?.steps?.first?.state == .denied }, "recusar de longe pode")
        far = true; a.send("terminal de novo"); check(await wait(4) { a.asking != nil && a.mayAllow }, "com a opção ligada, autoriza de longe"); a.decide(true); check(await wait(8) { !a.writing && text(a, c1).contains("feito") }, "rodou lá e respondeu: \(text(a, c1))")
        // modo Full
        far = false; b.current = nil; b.full = true; b.send("terminal sozinho"); let cf = b.current!; check(await wait(8) { !b.writing && text(b, cf).contains("feito") }, "Full: roda sem perguntar"); check(b.all.first { $0.id == cf }?.messages.last?.steps?.first?.state == .done, "e mostra o comando que rodou")
        check(await wait(4) { f.all.contains { $0.id == cf } }, "aparece no iPhone"); f.current = cf; _ = await wait(5) { !f.writing && f.conversation?.messages.last?.text.contains("saida") == true }; f.send("terminal do iPhone"); check(await wait(5) { b.isAsking(cf) }, "pedido de longe ainda pergunta: \(b.all.first { $0.id == cf }?.messages.map { "\($0.role) \($0.text) \($0.steps?.map(\.state.rawValue) ?? [])" } ?? [])"); check(b.all.first { $0.id == cf }?.messages.count == 4, "e chegou ao Mac"); b.decide(false); _ = await wait(5) { !b.writing && !f.writing }
        far = true; f.send("terminal do iPhone outra vez"); check(await wait(8) { !b.isWriting(cf) && text(b, cf).contains("feito") }, "com a autorização de longe, roda sozinho"); _ = await wait(3) { !f.writing }
        e.line = "echo rm -rf ~/"; b.send("terminal perigoso"); check(await wait(5) { b.asking != nil }, "o que apaga tudo pergunta até no Full"); b.decide(false); _ = await wait(5) { !b.writing }; e.line = "echo feito"
        b.full = false; b.send("terminal normal"); check(await wait(5) { b.asking != nil }, "desligado, volta a perguntar"); b.full = true; check(await wait(8) { !b.writing && text(b, cf).contains("feito") }, "ligar o Full libera o pedido que estava na tela"); b.full = false
        // comandos decididos pelo iPhone: nada, um por um, e Full
        far = false; a.useMac = false; f.useMac = true; let dono = ps[0].myID, fone = ps[2].myID
        check(sy[2].rights == [dono: .mac] && sy[1].rights.isEmpty, "o iPhone sabe em que Mac pode pedir permissão: \(sy[2].rights)")
        check((try? await sy[1].ask(ChatAct(conv: UUID(), kind: .grant, right: .full), to: dono)) == nil && a.rights.isEmpty, "outro Mac não se libera sozinho"); check((try? await sy[2].grant(ps[1].myID, .full)) == nil && b.rights.isEmpty, "nem o iPhone em um Mac que não o autorizou")
        var said: [AIRight] = []; a.onGrant = { _, r in said.append(r) }
        do { try await sy[2].grant(dono, .each) } catch { check(false, "permissão: \(error.localizedDescription)") }; check(a.right(fone) == .each && said == [.each], "um por um: o Mac guardou e avisou")
        f.new(); f.send("terminal pelo iPhone"); let c3 = f.current!; check(await wait(5) { f.asking != nil && a.isAsking(c3) }, "conversa nova do iPhone pede o comando: \(f.notice ?? "")"); check(f.conversation?.home == dono && f.mayAllow, "ela mora no Mac, e o iPhone pode autorizar"); f.decide(true); check(await wait(8) { !f.writing && text(f, c3).contains("feito") }, "autorizou do iPhone e rodou no Mac: \(text(f, c3))")
        f.send("terminal de novo"); check(await wait(5) { f.asking != nil }, "o próximo pergunta de novo"); do { try await sy[2].grant(dono, .full) } catch { check(false, "full: \(error.localizedDescription)") }
        check(await wait(8) { !f.writing && text(f, c3).contains("feito") }, "ligar o Full do iPhone libera o que esperava"); f.send("terminal sem perguntar"); var asked = false; check(await wait(8) { asked = asked || a.isAsking(c3); return f.conversation?.messages.count == 6 && !f.writing && text(f, c3).contains("feito") } && !asked, "Full do iPhone roda sem perguntar")
        e.line = "echo rm -rf ~/"; f.send("terminal perigoso do iPhone"); check(await wait(5) { f.asking != nil && f.mayAllow }, "o que apaga tudo pergunta no iPhone"); f.decide(false); _ = await wait(5) { !f.writing }; e.line = "echo feito"
        a.useMac = true; a.new(); a.send("terminal do dono"); check(await wait(5) { a.asking != nil }, "o Full do iPhone não vale para quem está no Mac"); a.decide(false); _ = await wait(5) { !a.writing }
        f.current = cf; f.send("terminal no outro Mac"); check(await wait(5) { b.isAsking(cf) && f.asking != nil } && !f.mayAllow, "nem para outro Mac, passando pelo Dono"); b.decide(false); _ = await wait(5) { !b.writing && !f.writing }
        try? await sy[2].grant(dono, .mac); f.current = c3; f.send("terminal sem permissão"); check(await wait(5) { f.asking != nil } && !f.mayAllow, "sem permissão, só o Mac autoriza"); f.decide(true); check(await wait(4) { f.notice?.contains("Autorize no Dono") == true } && a.isAsking(c3), "e o pedido do iPhone é recusado"); a.current = c3; a.decide(false); _ = await wait(5) { !f.writing }; f.notice = nil
        try? await sy[2].grant(dono, .each)
        for c in ["rm -rf /", "rm -r -f \"$HOME\"", "rm -rf ~/", "rm -rf ~/*", "cd /tmp && rm -rf /Users/eu; ls", "diskutil eraseDisk APFS x disk2", "sudo dd if=/dev/zero of=/dev/disk2"] { check(MacTools.wipes(c), "perigoso: \(c)") }
        check(!["rm -rf build", "rm -rf /tmp/x", "rm -rf ~/Projects/x/build", "rm a.txt", "diskutil list", "ls ~/"].contains(where: MacTools.wipes), "comandos comuns passam")
        // o outro sai da rede: a conversa passa para quem continuar
        a.current = c1; sy[1].stop(); check(await wait(6) { !sy[0].near.contains(ps[1].myID) && !sy[2].near.contains(ps[1].myID) }, "saída percebida"); check(!a.reachable && a.canAsk, "avisa que está fora")
        b.current = c1; b.send("escrevi sozinho"); _ = await wait(5) { !b.writing }; a.send("sigo daqui"); check(await wait(5) { !a.writing } && a.isMine(a.conversation!), "passou para o Dono"); a.send("mais uma"); _ = await wait(5) { !a.writing }
        let kept = Set((a.all + b.all).flatMap(\.messages).filter { $0.role == "user" }.map(\.text)); sy[1].start(); check(await wait(20) { sy[1].near.count == 2 }, "voltou")
        check(await wait(6) { Set(a.all.map(\.id)) == Set(b.all.map(\.id)) && Set(a.all.map(\.id)) == Set(f.all.map(\.id)) && a.all.allSatisfy { x in b.all.contains { $0 == x } } }, "as listas ficam iguais: \(st.map(\.all.count))"); check(Set(b.all.flatMap(\.messages).filter { $0.role == "user" }.map(\.text)) == kept, "nada escrito nos dois lados se perdeu")
        a.remove(before); check(await wait(4) { !b.all.contains { $0.id == before } && !f.all.contains { $0.id == before } }, "apagar vale em todos"); sy[2].stop(); f.remove(c1); sy[2].start(); check(await wait(12) { !a.all.contains { $0.id == c1 } && !b.all.contains { $0.id == c1 } }, "até o que foi apagado sem rede")
        // sem autorização, nada passa
        w.set(phone: false, remember: false); let g = a.all.count; check(await wait(12) { !sy[2].near.contains(ps[0].myID) }, "sem controle pelo iPhone, ele sai"); a.new(); a.send("segredo"); _ = await wait(4) { !a.writing }; try? await Task.sleep(for: .seconds(1)); check(a.all.count == g + 1 && !f.all.contains { $0.messages.first?.text == "segredo" }, "e não recebe conversa nova"); w.set(phone: true, remember: false)
        w.revoke(ps[1].myID); check(await wait(8) { !sy[1].near.contains(ps[0].myID) }, "Mac desautorizado sai"); _ = await wait(12) { sy[2].rights[dono] == .each }; check(sy[2].rights[dono] == .each, "a permissão volta com a conexão"); w.revoke(fone); check(await wait(4) { a.rights.isEmpty && a.right(fone) == .mac }, "iPhone desautorizado perde a permissão"); f.useMac = true; f.new(); f.send("terminal depois de sair"); check(await wait(6) { f.bounced != nil } && !a.all.contains { $0.messages.first?.text == "terminal depois de sair" } && f.current == nil, "e o que ele mandar não roda: \(f.notice ?? "")"); _ = await wait(6) { sy[2].near.isEmpty }; f.send("sozinho"); check(await wait(6) { !f.writing } && f.isMine(f.conversation!), "sem Mac, a conversa fica no iPhone"); sy.forEach { $0.stop() }
    }

    /// Apps abertos do iPhone. Com "modelo|sistema", lê também o aparelho de verdade.
    private static func iphone(_ phone: String?) async {
        typealias A = PhoneInspector.Apps.App; typealias P = PhoneInspector.Running.Process
        func app(_ id: String, _ n: String, hidden: Bool = false, removable: Bool = true) -> A { A(bundleIdentifier: id, name: n, version: "1", url: "file:///private/var/containers/Bundle/\(n)%20X.app/", hidden: hidden, removable: removable, appClip: false) }
        func run(_ n: String, _ pid: Int, _ tail: String = "") -> P { P(executable: "file:///var/containers/Bundle/\(n)%20X.app/\(tail.isEmpty ? n : tail)", processIdentifier: pid) }
        let l = PhoneInspector.join([app("a", "A"), app("b", "B"), app("c", "C"), app("d", "D", hidden: true), app("e", "E", removable: false), app("com.apple.Preferences", "P", removable: false)], [run("A", 5), run("A", 90), run("B", 40), run("C", 7, "PlugIns/W.appex/W"), run("D", 8), run("E", 9), run("P", 60), P(executable: nil, processIdentifier: 1)])
        check(l.map(\.name) == ["A", "P", "B"] && l[0].pid == 90, "só apps de verdade, o mais novo primeiro: \(l.map(\.name))")
        func bat(_ now: Int, _ source: String, _ charging: Bool, _ empty: Int = 0, _ full: Int = 0, type: String = "InternalBattery") -> MacBattery? { .from(["Type": type, "Is Present": true, "Current Capacity": now, "Max Capacity": 100, "Power Source State": source, "Is Charging": charging, "Time to Empty": empty, "Time to Full Charge": full]) }
        check(bat(62, "Battery Power", false, 320)?.text == "Fora da tomada, cerca de 5\u{00A0}h\u{00A0}20\u{00A0}min restantes" && bat(62, "Battery Power", false, -1)?.text == "Fora da tomada", "bateria fora da tomada")
        check(bat(40, "AC Power", true, 0, 43)?.text == "Carregando, 43\u{00A0}min para completar" && bat(100, "AC Power", false)?.text == "Carregada, na tomada" && bat(80, "AC Power", false)?.text == "Na tomada, sem carregar", "bateria na tomada")
        check(bat(90, "AC Power", false, type: "UPS") == nil && MacBattery.from([:]) == nil, "no-break e Mac de mesa não contam como bateria")
        print("      bateria deste Mac: \(MacBattery.read().map { "\($0.percent)%, \($0.text)" } ?? "não tem")")
        if let d = try? JSONEncoder().encode(CenterState(name: "a", jobs: [])), let s = try? JSONDecoder().decode(CenterState.self, from: d) { check(s.battery == nil, "Mac sem a versão nova continua lido") } else { check(false, "estado sem bateria") }
        check(PhoneInspector.isBundle("net.whatsapp.WhatsApp") && !["", "-x", "../a", "a b", "a;b", ".a"].contains(where: PhoneInspector.isBundle), "nome de app conferido")
        if (try? await PhoneInspector.shared.icon("../../x", "iPhone18,2|1")) != nil { check(false, "aceitou nome estranho") }
        do { _ = try await PhoneInspector.shared.apps("iPhone1,1|1.0"); check(false, "achou um iPhone que não existe") } catch { check(true, "aparelho desconhecido: \(error.localizedDescription)") }
        if let phone { let t = Date(); do { let a = try await PhoneInspector.shared.apps(phone); check(a.count > 3, "\(a.count) apps abertos em \(String(format: "%.1f", Date().timeIntervalSince(t))) s"); let t2 = Date(), d = try await PhoneInspector.shared.icon(a[0].id, phone); check(d.starts(with: [0x89, 0x50]), "ícone com \(d.count) bytes em \(String(format: "%.1f", Date().timeIntervalSince(t2))) s") } catch { check(false, error.localizedDescription) } }
    }
    /// Endereços que podem e que não podem, leitura de HTML e uma busca de verdade.
    static func web() async {
        for x in ["127.0.0.1", "10.1.2.3", "192.168.0.1", "172.20.1.1", "169.254.169.254", "100.70.0.1", "0.0.0.0", "::1", "fe80::1", "fd00::1", "::ffff:192.168.0.1", "64:ff9b::7f00:1", "224.0.0.1", "x"] { check(!WebTools.isPublic(x), "bloqueia \(x)") }
        for x in ["8.8.8.8", "172.32.0.1", "2606:4700::1111"] { check(WebTools.isPublic(x), "aceita \(x)") }
        for x in ["http://localhost/", "file:///etc/passwd", "http://192.168.0.1/", "https://a:b@example.com/", "https://example.com:8443/", "http://mac.local/"] { check(!(await WebTools.allowed(URL(string: x)!)), "não abre \(x)") }
        check(WebTools.links("veja (https://a.com/b/). e <https://c.com?x=1>") == ["https://a.com/b", "https://c.com?x=1"], "acha endereços: \(WebTools.links("veja (https://a.com/b/). e <https://c.com?x=1>"))")
        let t = WebTools.text("<html><title>T&iacute;tulo</title><script>mau()</script><nav>menu</nav><p>Pre&ccedil;o: R$&nbsp;10 &#8364; &amp; mais</p><ul><li>um<li>dois</ul>"); check(t.contains("Título") && t.contains("Preço: R$ 10 € & mais") && t.contains("- um") && !t.contains("mau") && !t.contains("menu"), "lê HTML: \(t)")
        do { _ = try await WebTools.read("https://example.com/?x=segredo", known: ["https://example.com/"]); check(false, "endereço montado passou") } catch { check(error.localizedDescription.contains("não veio da busca"), "recusa endereço montado") }
        do { let h = try await WebTools.find("previsão do tempo Curitiba"); check(h.count >= 3 && h.allSatisfy { $0.url.hasPrefix("http") }, "busca: \(h.count) resultados, \(h.first?.title ?? "") \(h.first?.url ?? "")"); let p = try await WebTools.read("https://pt.wikipedia.org/wiki/Curitiba", known: ["https://pt.wikipedia.org/wiki/Curitiba"]); check(p.count > 5000 && p.contains("Paraná") && !p.contains("<div") && !p.contains("</"), "página: \(p.count) letras"); say("      \(p.prefix(160))") } catch { check(false, "internet: \(error.localizedDescription)") }
    }

    /// Procura, baixa com pausa no meio, confere e apaga um modelo pequeno.
    /// --ia-mlx [pasta/config.json]   o motor oMLX, na pasta OMLX_TESTE. Sem modelo, só confere as contas.
    static func mlx(_ a: [String]) async {
        let q: [String: Any] = ["model_type": "qwen3_5", "text_config": ["num_hidden_layers": 32, "num_attention_heads": 16, "num_key_value_heads": 4, "head_dim": 256, "hidden_size": 4096, "layer_types": (0..<32).map { $0 % 4 == 3 ? "full_attention" : "linear_attention" }] as [String: Any]]
        check(AITalk(config: q).full == 32_768, "memória da conversa do Qwen3.5, igual à do GGUF: \(AITalk(config: q).full)")
        let g: [String: Any] = ["num_hidden_layers": 24, "num_attention_heads": 64, "num_key_value_heads": 8, "head_dim": 64, "sliding_window": 128, "layer_types": (0..<24).map { $0 % 2 == 0 ? "sliding_attention" : "full_attention" }], gt = AITalk(config: g)
        check(gt.full == 24_576 && gt.near == 24_576 && gt.span == 128, "memória da conversa do gpt-oss: \(gt)"); check(AITalk(config: ["a": 1]) == .unknown, "config estranho não derruba")
        var p = OMLXPace(); let t0 = Date(); var out = ""; for i in 0..<5 { out = p.add(#"{"choices":[{"delta":{"content":"a"}}]}"#, now: t0.addingTimeInterval(Double(i) * 0.1)) }; var late = OMLXPace(); _ = late.add(#"{"choices":[{"delta":{"content":"Vou criar"}}]}"#, now: t0); _ = late.add(#"{"choices":[{"delta":{"content":"."}}]}"#, now: t0.addingTimeInterval(0.5)); _ = late.add(#"{"choices":[{"delta":{},"finish_reason":"length"}]}"#, now: t0.addingTimeInterval(100)); let slow = late.add(#"{"choices":[],"usage":{"completion_tokens":5001}}"#, now: t0.addingTimeInterval(100)); check(slow.contains(#""predicted_per_second":50"#), "conta o tempo escrevendo um arquivo em silêncio: \(slow)")
        check(out.contains("predicted_n") && p.add("[DONE]") == "[DONE]", "mede a velocidade: \(out.suffix(90))")
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("blob-\(UUID().uuidString)"); try? Data("hello\n".utf8).write(to: tmp); check((try? AIModels.blob(tmp)) == "ce013625030ba8dba906f756967f9e9ca394464a", "assinatura do git"); try? FileManager.default.removeItem(at: tmp)
        check(ChatStore.tool("estado_dos_macs<|channel|>commentary") == "estado_dos_macs" && ChatStore.tool("rodar") == "rodar", "limpa o nome da ferramenta"); let o = AIOffer.picks.filter(\.mlx); check(o.count == 3 && o.allSatisfy { $0.stem.contains("-") && $0.use == AIOffer.single }, "sugestões MLX: \(o.map(\.stem))")
        guard let path = a.first else { return }
        let e = OMLX.shared; if !e.ready { let t = Date(); e.install(); _ = await wait(110) { !e.isBusy }; check(e.ready, "instalou em \(Int(Date().timeIntervalSince(t))) s: \(e.stage)") }; guard e.ready else { return }
        guard let m = AIModels.look([URL(fileURLWithPath: path).deletingLastPathComponent()]).first(where: { $0.file.path == path }) else { check(false, "modelo não achado"); return }
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("ia-mlx"); try? FileManager.default.removeItem(at: base); AIFiles.make(base)
        let c = AICluster(peers: TaskPeers(folder: base), gate: LaneGate(), api: base.appendingPathComponent("api.json")); c.context = 16384; say("      \(m.name) \(Formatters.gb(m.bytes)) família \(m.arch), pede \(Formatters.gb(AICluster.need(m, context: c.context)))")
        c.limit(TaskQueue.localID, AICluster.least); c.start(m, with: []); _ = await wait(10) { if case .failed = c.state { return true }; return c.isOn }; if case .failed(let s) = c.state { check(s.contains(m.splits ? "não há outro Mac" : "um Mac só"), "não cabe: \(s)") } else { check(false, "devia recusar") }; c.limit(TaskQueue.localID, nil)
        let t = Date(); c.start(m, with: ["mac-que-nao-existe"]); _ = await wait(100) { if case .failed = c.state { return true }; return c.isOn }; check(c.isOn, "ligou em \(Int(Date().timeIntervalSince(t))) s: \(c.state)")
        guard c.isOn else { c.engineLog.suffix(40).forEach { say("      motor: " + $0.prefix(200)) }; c.stop(); return }
        check(c.parts.count == 1 && (c.loads.values.first ?? 0) > m.bytes / 2, "só neste Mac, ocupa \(Formatters.gb(c.loads.values.first ?? 0))")
        let i = (try? JSONSerialization.jsonObject(with: Data(contentsOf: c.apiFile))) as? [String: Any] ?? [:]; check(i["motor"] as? String == "omlx" && (i["formato"] as? String ?? "").count > 200, "a extensão recebe o motor e o formato de conversa")
        func ask(_ key: String, _ body: [String: Any]) async -> (Int, String) { var r = URLRequest(url: URL(string: "http://127.0.0.1:\(c.port)/v1/chat/completions")!, timeoutInterval: 60); r.httpMethod = "POST"; r.setValue("application/json", forHTTPHeaderField: "Content-Type"); r.setValue("Bearer " + key, forHTTPHeaderField: "Authorization"); r.httpBody = try? JSONSerialization.data(withJSONObject: body); let x = try? await URLSession.shared.data(for: r); return ((x?.1 as? HTTPURLResponse)?.statusCode ?? 0, String(decoding: x?.0 ?? Data(), as: UTF8.self)) }
        let no = await ask("errada", ["model": m.name, "messages": [["role": "user", "content": "oi"]]]); check(no.0 == 401, "sem a chave não responde (\(no.0))")
        let long = await ask(i["key"] as? String ?? "", ["model": m.name, "max_tokens": 5, "messages": [["role": "user", "content": String(repeating: "casa de praia ", count: 9000)]]]); check(long.0 == 400, "texto maior que a conversa é recusado (\(long.0)): \(long.1.prefix(160))")
        let s = ChatStore(cluster: c, file: base.appendingPathComponent("conversas.json")); s.new(); s.useMac = false; s.useWeb = false
        for (ask, has) in [("Em duas frases, para que serve uma laje de cobertura?", "laje"), ("Quanto é 12 vezes 12? Só o número.", "144")] { let t = Date(); s.send(ask); check(await wait(60) { !s.writing } && s.conversation?.messages.last?.text.lowercased().contains(has) == true, "respondeu em \(Int(Date().timeIntervalSince(t))) s, \(s.conversation?.messages.last?.note ?? "sem velocidade"): \(s.conversation?.messages.last?.text.prefix(150) ?? "")") }
        s.new(); s.useMac = true; s.send("Consulte este Mac e me diga quanta memória está em uso agora."); _ = await wait(60) { !s.writing || s.asking != nil }; if s.asking != nil { s.decide(false); _ = await wait(40) { !s.writing } }
        let l = s.conversation?.messages.last; check(l?.steps?.isEmpty == false && l?.text.isEmpty == false, "usa as ferramentas: \((l?.steps ?? []).map(\.name)) \(l?.text.prefix(150) ?? "")")
        s.useMac = false; s.send("Conte de 1 até 300 por extenso."); _ = await wait(15) { (s.conversation?.messages.last?.text.count ?? 0) > 30 }; s.stop(); check(!s.writing, "parou no meio"); s.send("Quanto é 7 vezes 8? Só o número."); check(await wait(40) { !s.writing } && s.conversation?.messages.last?.text.contains("56") == true, "responde depois de parar")
        if let n = Int(ProcessInfo.processInfo.environment["FICA"] ?? "") { say("api \(c.apiFile.path)"); try? await Task.sleep(for: .seconds(n)) }
        let port = c.port; c.stop(); check(await wait(8) { !AIFiles.isOpen(port) } && !FileManager.default.fileExists(atPath: c.apiFile.path), "desligou, fechou a porta e apagou a chave")
    }

    /// --ia-meta [pasta/model.pte]   o motor da Meta, na pasta META_TESTE. Instala se faltar. Sem modelo, só confere as contas.
    static func meta(_ a: [String]) async {
        let l = MetaMotor.pieces; check(l.count == 48 && MetaMotor.bytes < 100_000_000 && l.allSatisfy { ["files.pythonhosted.org", "github.com"].contains($0.url.host() ?? "") }, "lista de peças: \(l.count), \(MetaMotor.bytes / 1_000_000) MB")
        let j = #"{"url":"%@","bytes":1,"sha":"\#(String(repeating: "a", count: 64))"}"#; func piece(_ u: String) -> Bool { (try? JSONDecoder().decode(MetaMotor.Piece.self, from: Data(j.replacingOccurrences(of: "%@", with: u).utf8)))?.isSafe == true }
        check(piece("https://a.b/x.whl") && !piece("http://a.b/x.whl") && !piece("https://a.b/..%2Fx.whl") && !piece("https://a.b/.x"), "peça de endereço estranho não entra")
        check(AIMotor("/a/b.GGUF") == .llama && AIMotor("/a/config.json") == .mlx && AIMotor("/a/model.pte") == .meta, "motor pelo arquivo")
        // um .pte só serve se for o Muse
        let d = dir(FileManager.default.temporaryDirectory, "ia-pte"); func fake(_ n: String, _ head: String) { let u = dir(d, n).appendingPathComponent("model.pte"); FileManager.default.createFile(atPath: u.path, contents: Data("\0\0\0\0\(head)".utf8)); if let h = try? FileHandle(forWritingTo: u) { try? h.truncate(atOffset: 1_200_000_000); try? h.close() } }
        fake("meta-models__Muse-Glimmer-1.5-30B-ExecuTorch__x", "ET12"); fake("outro__Llama__x", "ET12"); fake("dono__Muse-falso__x", "GGUF")
        let seen = AIModels.look([d]); check(seen.map(\.name) == [AIOffer.museMeta] && seen[0].motor == .meta && seen[0].engine == "Meta" && !seen[0].splits && seen[0].quick && AIDraft.offer(for: seen[0]) == nil, "só o Muse entra na lista: \(seen.map(\.name))")
        if let m = seen.first {
            let x = AIShelf(m), far = x.model(AIHome(id: "a", name: "b")); check(x.pte == true && far?.motor == .meta && far?.name == m.name && AIShelf.isSafe([.init(name: "model.pte", size: m.bytes)], m) && !AIShelf.isSafe([.init(name: "model.py", size: m.bytes)], m), "dá para copiar de outro Mac")
            check(AILibrary.inbox(m).lastPathComponent == "copia__\(m.name)__META" && AIModels.files(m).map(\.lastPathComponent) == ["model.pte"], "a cópia guarda o nome"); check(AIModels.shared.born(m)?.day == "2026-12-18", "data de lançamento")
        }
        try? FileManager.default.removeItem(at: d)
        let o = AIOffer.picks.filter { $0.motor == .meta }; check(o.count == 1 && o[0].stem == AIOffer.museMeta && o[0].name == o[0].stem && !o[0].splits && !o[0].mlx, "sugestão: \(o.map(\.name))")
        let e = MetaMotor.shared; if !e.ready { let t = Date(); e.install(); _ = await wait(100) { !e.isBusy }; check(e.ready, "instalou em \(Int(Date().timeIntervalSince(t))) s: \(e.stage)") }; guard e.ready, let path = a.first else { return }
        guard let m = AIModels.look([URL(fileURLWithPath: path).deletingLastPathComponent().deletingLastPathComponent()]).first(where: { $0.file.path == path }) else { check(false, "modelo não achado"); return }
        let base = dir(FileManager.default.temporaryDirectory, "ia-meta"), c = AICluster(peers: TaskPeers(folder: base), gate: LaneGate(), api: base.appendingPathComponent("api.json")); c.context = Int(ProcessInfo.processInfo.environment["CONTEXTO"] ?? "") ?? 16384; say("      \(m.name) \(Formatters.gb(m.bytes)), pede \(Formatters.gb(AICluster.need(m, context: c.context)))")
        c.limit(TaskQueue.localID, AICluster.least); c.start(m, with: []); _ = await wait(10) { if case .failed = c.state { return true }; return c.isOn }; if case .failed(let s) = c.state { check(s.contains("um Mac só"), "não cabe: \(s)") } else { check(false, "devia recusar") }; c.limit(TaskQueue.localID, nil)
        let t = Date(); c.start(m, with: ["mac-que-nao-existe"]); _ = await wait(100) { if case .failed = c.state { return true }; return c.isOn }; check(c.isOn, "ligou em \(Int(Date().timeIntervalSince(t))) s: \(c.state)")
        guard c.isOn else { c.engineLog.suffix(40).forEach { say("      motor: " + $0.prefix(200)) }; c.stop(); return }
        let i = (try? JSONSerialization.jsonObject(with: Data(contentsOf: c.apiFile))) as? [String: Any] ?? [:]; check(c.parts.count == 1 && i["motor"] as? String == "meta" && (i["formato"] as? String ?? "").contains("reasoning_effort"), "só neste Mac, e a extensão recebe o motor e o formato de conversa")
        func ask(_ key: String, _ body: [String: Any], _ path: String = "chat/completions") async -> (Int, String) { var r = URLRequest(url: URL(string: "http://127.0.0.1:\(c.port)/v1/\(path)")!, timeoutInterval: 60); r.httpMethod = "POST"; r.setValue("application/json", forHTTPHeaderField: "Content-Type"); r.setValue("Bearer " + key, forHTTPHeaderField: "Authorization"); r.httpBody = try? JSONSerialization.data(withJSONObject: body); let x = try? await URLSession.shared.data(for: r); return ((x?.1 as? HTTPURLResponse)?.statusCode ?? 0, String(decoding: x?.0 ?? Data(), as: UTF8.self)) }
        let key = i["key"] as? String ?? "", no = await ask("errada", ["messages": [["role": "user", "content": "oi"]]]), side = await ask(key, [:], "sessions/x/reset"); check(no.0 == 401 && side.0 == 404, "sem a chave não responde (\(no.0)), e só a conversa passa (\(side.0))")
        let long = await ask(key, ["max_tokens": 5, "messages": [["role": "user", "content": String(repeating: "casa de praia ", count: c.context * 2 / 3)]]]); check(long.0 == 400, "texto maior que a conversa é recusado (\(long.0)): \(long.1.prefix(160))")
        let s = ChatStore(cluster: c, file: base.appendingPathComponent("conversas.json")); s.new(); s.useMac = false; s.useWeb = false
        for (q, has) in [("Em duas frases, para que serve uma laje de cobertura?", "laje"), ("Quanto é 12 vezes 12? Só o número.", "144")] { let t = Date(); s.send(q); _ = await wait(20) { s.conversation?.messages.last?.thinking?.isEmpty == false || s.conversation?.messages.last?.text.isEmpty == false }; let at = await c.isAnswering(); check(await wait(60) { !s.writing } && s.conversation?.messages.last?.text.lowercased().contains(has) == true, "respondeu em \(Int(Date().timeIntervalSince(t))) s (ocupado no meio: \(at)), \(s.conversation?.messages.last?.note ?? "sem velocidade"): \(s.conversation?.messages.last?.text.prefix(150) ?? "")") }
        check(await !c.isAnswering(), "livre depois de responder")
        s.new(); s.useMac = true; s.send("Consulte este Mac e me diga quanta memória está em uso agora."); _ = await wait(60) { !s.writing || s.asking != nil }; if s.asking != nil { s.decide(false); _ = await wait(40) { !s.writing } }
        let w = s.conversation?.messages.last; check(w?.steps?.isEmpty == false && w?.text.isEmpty == false, "usa as ferramentas: \((w?.steps ?? []).map(\.name)) \(w?.text.prefix(150) ?? "")")
        s.useMac = false; s.send("Conte de 1 até 300 por extenso."); _ = await wait(25) { (s.conversation?.messages.last?.text.count ?? 0) > 30 }; s.stop(); check(!s.writing, "parou no meio"); s.send("Quanto é 7 vezes 8? Só o número."); check(await wait(40) { !s.writing } && s.conversation?.messages.last?.text.contains("56") == true, "responde depois de parar")
        if let n = Int(ProcessInfo.processInfo.environment["FICA"] ?? "") { say("api \(c.apiFile.path)"); try? await Task.sleep(for: .seconds(n)) }
        let port = c.port; c.stop(); check(await wait(12) { !AIFiles.isOpen(port) } && !FileManager.default.fileExists(atPath: c.apiFile.path), "desligou, fechou a porta e apagou a chave")
        func left() -> String { let p = Process(), out = Pipe(); p.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep"); p.arguments = ["-f", MetaMotor.engine.path]; p.standardOutput = out; try? p.run(); let d = out.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit(); return String(decoding: d, as: UTF8.self) }
        let t1 = Date(); check(await wait(8) { left().isEmpty }, "nenhum programa do motor ficou aberto (\(String(format: "%.1f", Date().timeIntervalSince(t1))) s)")
        // ligar e desligar seguido: o segundo espera o primeiro soltar a memória
        c.start(m, with: []); _ = await wait(60) { c.isOn }; c.start(m, with: []); check(await wait(60) { c.isOn } && left().split(separator: "\n").count <= 3, "religou sem deixar dois abertos: \(left().split(separator: "\n").count) programas"); c.stop(); _ = await wait(8) { left().isEmpty }
    }

    /// --ia-duplo pasta/config.json   modelo MLX dividido com um ajudante da rede (--tasks-worker no outro Mac, com OMLX_TESTE e MODELOS). Sem modelo, só confere o que não pode.
    static func twoMacs(_ a: [String]) async {
        let ok = MLXJoin(model: "Modelo-1", files: [.init(name: "config.json", size: 10, sha: String(repeating: "a", count: 64)), .init(name: "model-00001-of-00002.safetensors", size: 9_000_000_000)], plan: "abc_-=", mark: String(repeating: "b", count: 64), token: String(repeating: "c", count: 48))
        check(ok.isSafe, "pedido normal é aceito")
        let wrong: [(String, (inout MLXJoin) -> Void)] = [("sair da pasta", { $0.files[1].name = "../x.json" }), ("pasta dentro", { $0.files[1].name = "a/b.json" }), ("programa", { $0.files[1].name = "modelo.py" }), ("escondido", { $0.files[1].name = ".x.json" }), ("nome do modelo", { $0.model = "../../x" }), ("sem config", { $0.files.removeFirst() }), ("repetido", { $0.files.append($0.files[0]) }), ("tamanho", { $0.files[0].size = -1 }), ("plano vira opção", { $0.plan = "--trust-remote-code" }), ("plano com espaço", { $0.plan = "a b" }), ("marca", { $0.mark = "x/y" }), ("senha curta", { $0.token = "abc" })]
        for (n, f) in wrong { var x = ok; f(&x); check(!x.isSafe, "recusa: \(n)") }
        guard let path = a.first else { return }
        let base = dir(FileManager.default.temporaryDirectory, "ia-duplo"), b = TaskBrowser.shared, p = TaskPeers(folder: dir(base, "ia")), real = Set(TaskPeers.shared.list.map(\.id)), env = ProcessInfo.processInfo.environment
        guard let m = AIModels.look([URL(fileURLWithPath: path).deletingLastPathComponent()]).first(where: { $0.file.path == path }) else { check(false, "modelo não achado"); return }
        say("      \(m.name) \(Formatters.gb(m.bytes)), \(Formatters.gb(m.aside)) fora da memória, família \(m.arch)")
        b.start(); check(await wait(20) { b.macs.contains { $0.pairEndpoint != nil && $0.joins && !real.contains($0.id) } }, "ajudante na rede: \(b.macs.map(\.name))"); var ids: [String] = []
        do { for x in b.macs where x.pairEndpoint != nil && x.joins && !real.contains(x.id) {
            let l = TaskLink(NWConnection(to: x.pairEndpoint!, using: TaskLink.plain())); try await l.open(); let r = try await TaskPairing.ask(l, id: p.myID, name: p.myName); guard try await l.receive(TaskPairing.Verdict.self).ok else { continue }
            p.join(id: r.id, name: r.name, secret: r.secret); try await l.send(json: TaskPairing.Verdict(ok: true)); try? await Task.sleep(for: .milliseconds(500)); l.close(); _ = await wait(12) { b.macs.contains { $0.id == r.id && $0.taskEndpoint != nil && $0.helps } }; ids.append(r.id)
        } } catch { check(false, error.localizedDescription) }
        guard !ids.isEmpty else { return }
        let c = AICluster(peers: p, gate: LaneGate(), api: base.appendingPathComponent("api.json")), t = Date(); c.context = 16384; c.useAll = true; c.start(m, with: ids); var last = ""
        func up(_ s: Double) async { _ = await wait(s) { if case .starting(let x) = c.state, x.prefix(24) != last.prefix(24) { last = x; say("      \(Int(Date().timeIntervalSince(t))) s: \(x)") }; if case .failed = c.state { return true }; return c.isOn } }
        await up(Double(env["ESPERA"] ?? "") ?? 100); check(c.isOn, "ligou em \(Int(Date().timeIntervalSince(t))) s: \(c.state)")
        guard c.isOn else { c.engineLog.suffix(25).forEach { say("      motor: " + $0.prefix(260)) }; c.stop(); return }
        check(c.parts.count == 2, "dois Macs: \(c.parts.map { "\($0.name) [\($0.route?.name ?? "local")] \(Formatters.gb($0.bytes))" })")
        func ask(_ key: String, _ path: String = "chat/completions", _ body: Any? = ["messages": [["role": "user", "content": "oi"]], "max_tokens": 3]) async -> Int { var r = URLRequest(url: URL(string: "http://127.0.0.1:\(c.port)/v1/\(path)")!, timeoutInterval: 20); if let body { r.httpMethod = "POST"; r.httpBody = try? JSONSerialization.data(withJSONObject: body) }; r.setValue("Bearer " + key, forHTTPHeaderField: "Authorization"); return ((try? await URLSession.shared.data(for: r))?.1 as? HTTPURLResponse)?.statusCode ?? 0 }
        let n1 = await ask("errada"), n2 = await ask("errada", "models", nil), n3 = await ask(c.key), n4 = await ask(c.key, "chat/completions", ["model": "outro/modelo", "messages": [["role": "user", "content": "oi"]], "max_tokens": 3] as [String: Any]); check(n1 == 401 && n2 == 401 && n3 == 200 && n4 == 200, "só responde com a chave: \(n1) \(n2) \(n3) \(n4)")
        if let n = Int(env["FICA"] ?? "") { say("api \(c.apiFile.path)"); try? await Task.sleep(for: .seconds(n)) }
        let s = ChatStore(cluster: c, file: base.appendingPathComponent("conversas.json")); s.new(); s.useMac = false; s.useWeb = false
        for (q, has) in [("Em duas frases, para que serve uma laje de cobertura?", "laje"), ("Quanto é 12 vezes 12? Só o número.", "144")] { let t = Date(); s.send(q); check(await wait(60) { !s.writing } && s.conversation?.messages.last?.text.lowercased().contains(has) == true, "respondeu em \(Int(Date().timeIntervalSince(t))) s, \(s.conversation?.messages.last?.note ?? ""): \(s.conversation?.messages.last?.text.prefix(160) ?? "")") }
        s.new(); s.useMac = true; s.send("Consulte este Mac e me diga quanta memória está em uso agora."); _ = await wait(60) { !s.writing || s.asking != nil }; if s.asking != nil { s.decide(false); _ = await wait(40) { !s.writing } }
        let l = s.conversation?.messages.last; check(l?.steps?.isEmpty == false && l?.text.isEmpty == false, "usa as ferramentas: \((l?.steps ?? []).map(\.name)) \(l?.text.prefix(150) ?? "")")
        s.useMac = false; s.send("Conte de 1 até 300 por extenso."); _ = await wait(15) { (s.conversation?.messages.last?.text.count ?? 0) > 30 }; s.stop(); s.send("Quanto é 7 vezes 8? Só o número."); check(await wait(40) { !s.writing } && s.conversation?.messages.last?.text.contains("56") == true, "responde depois de parar no meio")
        if bad > 0 { say("      estado \(c.state), \(s.conversation?.messages.last?.note ?? "")"); c.engineLog.filter { !$0.contains("OMLX_CLUSTER_EVENT") }.suffix(30).forEach { say("      motor: " + $0.prefix(260)) } }
        if env["QUEDA"] == "1" { say("derrube o outro"); let t = Date(); check(await wait(40) { !c.isOn }, "percebeu a queda: \(c.state)"); await up(90); check(c.isOn, "voltou sozinho em \(Int(Date().timeIntervalSince(t))) s"); s.new(); s.send("Quanto é 9 vezes 9? Só o número."); check(await wait(40) { !s.writing } && s.conversation?.messages.last?.text.contains("81") == true, "e responde") }
        let port = c.port; c.stop(); check(await wait(8) { !AIFiles.isOpen(port) } && !FileManager.default.fileExists(atPath: c.apiFile.path), "desligou e apagou a chave")
    }

    /// Um GGUF de mentira: começo certo e o resto qualquer coisa.
    static func fake(_ u: URL, arch: String = "llama", type: UInt32 = 15, mb: Int = 60) {
        func n<T: FixedWidthInteger>(_ x: T) -> Data { withUnsafeBytes(of: x.littleEndian) { Data($0) } }; func s(_ t: String) -> Data { n(UInt64(t.utf8.count)) + Data(t.utf8) }
        AIFiles.make(u.deletingLastPathComponent()); var d = Data("GGUF".utf8) + n(UInt32(3)) + n(UInt64(0)) + n(UInt64(2)) + s("general.architecture") + n(UInt32(8)) + s(arch) + s("general.file_type") + n(UInt32(4)) + n(type)
        d += Data((0..<1_000_000).map { _ in UInt8.random(in: 0...255) }); while d.count < mb * 1_000_000 { d += d.prefix(min(d.count, mb * 1_000_000 - d.count)) }; try? d.write(to: u)
    }

    /// --ia-biblioteca   pasta da rede, modelos de outro Mac, desinstalar, ordem e quantização. Não liga modelo nenhum. Pede MODELOS com uma pasta vazia.
    static func library() async {
        finds()
        for (n, q) in [("Qwen4-35B-A3B-UD-Q4_K_M", "Q4_K_M"), ("Muse-Glimmer-1.5-30B-Q8_0", "Q8_0"), ("Nanbeige4.3-3B-BF16", "BF16"), ("Qwen4-35B-A3B-oQ4e-mtp", "oQ4e"), ("Qwen3.5-9B-MLX-4bit", "4 bits"), ("qwen2.5-coder-14b-instruct-q4_k_m", "Q4_K_M"), ("gpt-oss-20b-MXFP4-Q8", "MXFP4"), ("Modelo-IQ2_XXS", "IQ2_XXS"), ("Devstral-Q6_K", "Q6_K")] { let r = AISize.read(n); check(r == q, "\(n): \(r ?? "nada")") }
        check(AISize.read("Llama-3-8B") == nil && AISize.read(type: 15) == "Q4_K_M" && AISize.read(type: 999) == "", "sem a quantização no nome")
        let p1 = AICluster.pulse([["id": 0, "id_task": 7, "is_processing": false], ["id": 1, "id_task": 3, "is_processing": true]]), p2 = AICluster.pulse(["ocupado": 0, "pedidos": 5]), p3 = AICluster.pulse(["status": "ok", "active_requests": 2, "total_requests": 9] as [String: Any])
        check(p1.busy && p1.mark == "7,3" && !p2.busy && p2.mark == "5" && p3.busy && p3.mark == "9" && AICluster.pulse("x").busy, "percebe uso nos três motores")

        guard let models = ProcessInfo.processInfo.environment["MODELOS"] else { check(false, "falta MODELOS"); return }
        let fm = FileManager.default, d = URL(fileURLWithPath: models).deletingLastPathComponent(), net = d.appendingPathComponent("rede"), mine = d.appendingPathComponent("meus"), far = d.appendingPathComponent("outro"), id = UUID().uuidString.prefix(6); AIFiles.make(AIFiles.models)
        fake(net.appendingPathComponent("Grande-\(id)-Q8_0-00001-of-00002.gguf"), mb: 120); fake(net.appendingPathComponent("Grande-\(id)-Q8_0-00002-of-00002.gguf"), mb: 70); fake(mine.appendingPathComponent("Meu-\(id).gguf")); fake(mine.appendingPathComponent("Outro-\(id)-Q4_0.gguf")); fake(far.appendingPathComponent("Longe-\(id)-Q5_K_M.gguf"), mb: 90)
        let name = "teste-\(id)"; guard let store = UserDefaults(suiteName: name) else { return }; defer { store.removePersistentDomain(forName: name) }
        func has(_ m: AIModels, _ n: String) -> AIModel? { m.list.first { $0.name.hasPrefix(n + "-\(id)") } }

        // pasta da rede
        let ms = AIModels(); ms.more = [mine]; let pa = TaskPeers(folder: dir(d, "a"), name: "Aqui"), po = TaskPeers(folder: dir(d, "o"), name: "Outro"); let w = TaskWorker(peers: po, gate: LaneGate())
        func at(_ p: UInt16?) -> NWEndpoint { .hostPort(host: "127.0.0.1", port: .init(rawValue: p ?? 1)!) }
        let ra = RemoteAI(peers: pa, routes: { _ in [TaskRoute(endpoint: at(w.taskPort), kind: .cable)] }), lib = AILibrary(models: ms, remote: ra, store: store)
        ms.scan(); check(await wait(10) { has(ms, "Meu") != nil }, "acha os daqui"); check(has(ms, "Meu")?.size == "Q4_K_M", "lê a quantização de dentro do arquivo: \(has(ms, "Meu")?.size ?? "")")
        lib.choose(net); check(await wait(10) { has(ms, "Grande") != nil }, "acha os da pasta da rede"); guard let g = has(ms, "Grande") else { return }
        check(g.home?.id == AIHome.folder && g.size == "Q8_0" && g.bytes == 190_000_000 && ms.list.last?.home != nil && AIModels.files(g).count == 2, "na rede: \(g.name), \(g.bytes) bytes, 2 pedaços")
        var said: [String] = []
        do { let t = Date(), c = try await lib.bring(g) { said.append($0) }; check(c.home == nil && c.ours && c.bytes == g.bytes && c.repo == nil, "copiou em \(String(format: "%.2f", Date().timeIntervalSince(t))) s: \(c.file.path.replacingOccurrences(of: d.path, with: ""))"); check((try? TaskLink.sha256(of: c.file)) == (try? TaskLink.sha256(of: g.file)), "igual ao original")
            check(await wait(8) { has(ms, "Grande")?.home == nil && ms.list.filter { $0.name == g.name }.count == 1 }, "a cópia toma o lugar do original na lista") } catch { check(false, "copiar: \(error.localizedDescription)") }

        // outro Mac
        let mo = AIModels(); mo.more = [far]; mo.scan(); _ = await wait(8) { has(mo, "Longe") != nil }; let lo = AILibrary(models: mo, remote: RemoteAI(peers: po, routes: { _ in [] }), store: store)
        w.remembers = false; w.shelf = lo; w.set(visible: true, remember: false); _ = await wait(8) { w.pairPort != nil }
        do { _ = try await pair(pa, w, at(w.pairPort)); _ = await wait(6) { w.taskPort != nil } } catch { check(false, "autorizar: \(error.localizedDescription)"); return }
        await lib.look(now: true); guard let l = has(ms, "Longe") else { check(false, "não viu o modelo do outro Mac: \(ms.list.map(\.name))"); return }
        check(l.home?.id == po.myID && l.size == "Q5_K_M" && !l.file.path.contains(far.path), "vê o modelo do outro Mac, sem a pasta dele: \(l.file.path)")
        do { let c = try await lib.bring(l) { _ in }; check(c.home == nil && (try? TaskLink.sha256(of: c.file)) == (try? TaskLink.sha256(of: has(mo, "Longe")!.file)), "copiou do outro Mac, igual ao original"); check(has(ms, "Longe")?.home == nil && has(ms, "Longe") != nil, "já na lista, como cópia daqui") } catch { check(false, "copiar do outro Mac: \(error.localizedDescription)") }
        func list(_ n: String, _ s: Int64) -> Bool { AIShelf.isSafe([.init(name: n, size: s)], l) }; check(list("\(l.name).gguf", l.bytes) && !list("../\(l.name).gguf", l.bytes) && !list("\(l.name).sh", l.bytes) && !list("\(l.name).gguf", l.bytes + 1) && !list("outro.gguf", l.bytes), "recusa arquivo que não é do modelo")
        do { _ = try await ra.call(po.myID, "pegar", job: "../../etc"); check(false, "aceitou pedido estranho") } catch { check(true, "só manda modelo da lista: \(error.localizedDescription)") }
        lo.joins = false; await lib.look(now: true); let no = try? await ra.call(po.myID, "pegar", job: AIShelf.tag(has(mo, "Longe")!.id)); check(has(ms, "Longe")?.home == nil && no == nil, "desligado lá, não manda mais"); store.removeObject(forKey: "MonitorMac.AILibraryMacs")

        // ordem e desinstalar
        // filtro por data de lançamento e ordem
        struct Toy { let n: String, d: String?, b: Int64 }; let toys = [Toy(n: "b", d: "2026-12-04", b: 5), Toy(n: "a", d: nil, b: 9), Toy(n: "c", d: "2024-11-12", b: 7), Toy(n: "d", d: "2026-10-01", b: 1)], now = ISO8601DateFormatter().date(from: "2027-01-01T15:00:00Z")!
        func sift(_ o: AISieve.Order, _ m: Int) -> String { AISieve(order: o, months: m).apply(toys, today: now) { $0.d } name: { $0.n } bytes: { $0.b }.map(\.n).joined() }
        check(sift(.used, 0) == "bacd" && sift(.new, 0) == "bdca" && sift(.old, 0) == "cdba" && sift(.name, 0) == "abcd" && sift(.size, 0) == "acbd", "ordens da lista"); check(sift(.used, 1) == "b" && sift(.new, 3) == "bd" && sift(.old, 12) == "db" && AISieve(months: 1).start(now) == "2026-12-01", "filtro por data de lançamento: \(sift(.used, 1)) \(sift(.new, 3)) \(sift(.old, 12))")
        let r = ms.ranked { _ in true }.map(\.name); check(r.count == ms.list.count && r.first?.hasPrefix("Grande") == true, "sem uso, o maior primeiro: \(r)")
        if has(ms, "Meu") == nil || has(ms, "Longe") == nil { check(false, "sumiu modelo da lista") } else if let m = has(ms, "Meu"), let c = has(ms, "Longe") {
            do { let a = try ms.remove(m), b = try ms.remove(c); check(a.count == 1 && b.count == 1, "foram para a Lixeira: \((a + b).map(\.lastPathComponent))"); (a + b).forEach { try? fm.removeItem(at: $0) }
                check(await wait(8) { has(ms, "Meu") == nil && has(ms, "Longe") == nil } && has(ms, "Outro") != nil && fm.fileExists(atPath: mine.appendingPathComponent("Outro-\(id)-Q4_0.gguf").path), "só os escolhidos saíram") } catch { check(false, "desinstalar: \(error.localizedDescription)") }
        }
        w.set(visible: false, remember: false); lib.choose(nil); check(await wait(8) { ms.list.allSatisfy { $0.home == nil } }, "sem a pasta, só os daqui")
    }

    /// "Baixado" só no repositório certo, e aceleradores fora da busca.
    static func finds() {
        func repo(_ id: String, _ arch: String, _ files: [(String, Int64)], gguf: String? = nil) -> [AIOffer] {
            AIModels.offers(json: "{\"id\":\"\(id)\",\"sha\":\"a\",\"tags\":[\"\(gguf == nil ? "mlx" : "gguf")\"],\"config\":\(arch.isEmpty ? "{}" : "{\"architectures\":[\"\(arch)\"]}"),\(gguf.map { "\"gguf\":{\"architecture\":\"\($0)\"}," } ?? "")\"siblings\":[\(files.map { "{\"rfilename\":\"\($0.0)\",\"size\":\($0.1)}" }.joined(separator: ","))]}")
        }
        let w: [(String, Int64)] = [("config.json", 900), ("model.safetensors", 17_400_000_000), ("tokenizer.json", 28_000_000)], full = "MuseGlimmerForConditionalGeneration"
        let a = repo("lmstudio-community/Muse-MLX-4bit", full, w), b = repo("mlx-community/Muse-MLX-4bit", full, [w[0], ("model.safetensors", 19_500_000_000), w[2]]); check(a.count == 1 && b.count == 1 && a[0].stem == b[0].stem, "dois repositórios com o mesmo nome")
        guard let x = a.first, let y = b.first else { return }; let got = AIModel(file: x.folder.appendingPathComponent("config.json"), name: x.stem, bytes: 17_400_000_000, arch: "", talk: .unknown), loose = AIModel(file: URL(fileURLWithPath: "/x/Muse-MLX-4bit/config.json"), name: x.stem, bytes: 17_400_000_000, arch: "", talk: .unknown)
        check(x.isSame(got) && !y.isSame(got), "só o que veio dali aparece como baixado"); check(x.isSame(loose) && !y.isSame(loose), "de outra pasta, vale o tamanho")
        check(repo("k/Muse-DFlash2-MLX-4bit", "DFlash2DraftModel", w).isEmpty && repo("k/Sem-Tipo", "", w).count == 1, "acelerador MLX fica fora, e o de tipo desconhecido aparece")
        let g = repo("k/Muse-GGUF", "", [("Muse-DFlash2-Q4_K_M.gguf", 900_000_000), ("dflash2-muse-Q8_0.gguf", 900_000_000), ("Muse-Q4_K_M.gguf", 16_000_000_000)], gguf: "dflash"), h = repo("k/Muse-SFT-DFlash2", "", [("Muse-SFT-DFlash2-Q4_K_M.gguf", 16_000_000_000)], gguf: "muse-glimmer")
        check(g.map(\.name) == ["Muse-Q4_K_M"] && h.count == 1, "acelerador GGUF fica fora, e o modelo inteiro com DFlash no nome aparece: \((g + h).map(\.name))")
        check(AIBorn.known(AIOffer.museMeta)?.day == "2026-12-18" && AIModels.files(.init(file: URL(fileURLWithPath: "/x/model.pte"), name: AIOffer.museMeta, bytes: 1, arch: "", talk: .unknown)).count == 1 && AIShelf.plain(AIOffer.museMeta), "nome novo do Muse da Meta: data e cópia entre Macs")
    }

    /// --ia-varios busca   baixa vários ao mesmo tempo, pausa um, tira outro. Pede MODELOS com uma pasta vazia.
    static func several(_ text: String) async {
        let m = AIModels.shared; m.search("muse", limit: 40_000_000_000, mlx: true); _ = await wait(40) { !m.searching }; check(m.found.count >= 4 && !m.found.contains { $0.repo.lowercased().contains("dflash") && $0.bytes < 5_000_000_000 }, "busca de verdade sem aceleradores: \(m.found.map { "\($0.repo) \($0.bytes / 1_000_000_000) GB" })")
        m.search("https://huggingface.co/kaisers/Muse-Glimmer-1.5-30B-DFlash2-MLX-4bit", limit: 40_000_000_000); _ = await wait(40) { !m.searching }; check(m.found.isEmpty && m.searchNote?.contains("acelerador") == true, "link de acelerador: \(m.searchNote ?? "")")
        m.search("https://huggingface.co/meta-models/Muse-Glimmer-1.5-30B-ExecuTorch", limit: 40_000_000_000); _ = await wait(40) { !m.searching }; check(m.found.map(\.folder) == AIOffer.picks.filter { $0.motor == .meta }.map(\.folder), "link do Muse da Meta vai para a mesma pasta da sugestão"); m.search(text, limit: 200_000_000); _ = await wait(40) { !m.searching }; let l = Array(m.found.sorted { $0.bytes < $1.bytes }.prefix(5)); check(l.count >= 4, "achou \(l.map { "\($0.name) \($0.bytes / 1_000_000) MB" })"); guard l.count >= 4 else { return }
        m.search("qwen", limit: 40_000_000_000, sieve: AISieve(order: .new, months: 2)); _ = await wait(40) { !m.searching }; let sieve = AISieve(order: .new, months: 2), days = sieve.apply(m.found) { m.born($0)?.day } name: { $0.name } bytes: { $0.bytes }.map { m.born($0)?.day ?? "" }, from = AISieve(months: 2).start() ?? "9"; check(!days.isEmpty && days.allSatisfy { $0 >= from } && days == days.sorted(by: >), "busca só os lançados desde \(from), mais novos primeiro: \(Array(Set(days)).sorted(by: >))")
        var most = 0; l.forEach(m.download); m.download(l[0]); check(m.downloads.count == l.count, "pedir de novo não repete"); check(m.downloads.filter { $0.stage == .waiting }.count == l.count - AIModels.together, "\(AIModels.together) por vez, o resto na fila")
        check(await wait(40) { m.downloads.filter { $0.stage == .running && $0.received > 0 }.count >= 2 }, "dois ou mais recebendo juntos: \(m.downloads.map { $0.received / 1_000_000 }) MB")
        let a = l[l.count - 1], b = l[l.count - 2]; m.pause(a.id); m.discard(b.id); check(m.downloads.first { $0.id == a.id }?.stage == .paused && !m.downloads.contains { $0.id == b.id }, "pausou um e tirou outro")
        m.download(a); m.pause(a.id); m.download(a) // clicar várias vezes seguidas não estraga o arquivo
        check(await wait(120) { most = max(most, m.downloads.filter { $0.stage == .running || $0.stage == .checking }.count); return m.downloads.isEmpty }, "todos terminaram e foram conferidos: \(m.downloads.map { "\($0.offer.name) \($0.stage)" })"); check(most <= AIModels.together, "nunca mais de \(AIModels.together) juntos")
        check(m.ready.count == l.count - 1 && !FileManager.default.fileExists(atPath: b.folder.path), "prontos: \(m.ready.map(\.name)), e o que saiu não deixou resto"); check(await wait(8) { m.ready.allSatisfy { r in m.list.contains { $0.name == r.stem } } }, "aparecem em Meus modelos")
    }

    static func fetch(_ text: String) async {
        let m = AIModels.shared; m.search(text, limit: 200_000_000); check(await wait(40) { !m.searching } && !m.found.isEmpty, "achou \(m.found.map(\.name)) \(m.searchNote ?? "")")
        guard let o = m.found.last else { return }; m.download(o); check(await wait(40) { (m.downloads.first?.received ?? 0) > o.bytes / 4 }, "baixando"); m.pause(o.id); let had = m.downloads.first?.received ?? 0; check(m.downloads.first?.stage == .paused && had < o.bytes, "pausou em \(had / 1_000_000) de \(o.bytes / 1_000_000) MB")
        m.download(o); var first: Int64 = 0; _ = await wait(20) { first = m.downloads.first?.received ?? 0; return first > 0 }; check(first >= had, "continuou de \(first / 1_000_000) MB"); check(await wait(60) { m.downloads.isEmpty }, "terminou e conferiu \(m.downloads)")
        check(await wait(8) { m.list.contains { $0.name == o.name } }, "aparece em Meus modelos"); if let x = m.list.first(where: { $0.name == o.name }) {
            let d = FileManager.default.temporaryDirectory.appendingPathComponent("ia-baixa"); try? FileManager.default.removeItem(at: d); AIFiles.make(d)
            let c = AICluster(peers: TaskPeers(folder: d), gate: LaneGate(), api: d.appendingPathComponent("api.json")), s = ChatStore(cluster: c, file: d.appendingPathComponent("conversas.json"))
            s.send("Say hello.", file: "a.txt", attached: "hello"); check(s.queued && s.conversation?.messages.count == 1, "mensagem espera o modelo"); c.start(x, with: [])
            check(await wait(40) { c.isOn && !s.queued && !s.writing && s.conversation?.messages.count == 2 } && s.conversation?.messages.last?.text.isEmpty == false, "ligou e respondeu sozinho: \(s.conversation?.messages.last?.text.prefix(60) ?? "") \(c.state)")
            s.redo(); check(await wait(20) { !s.writing } && s.conversation?.messages.count == 2, "refazer"); say("api \(c.apiFile.path)"); try? await Task.sleep(for: .seconds(12)); c.stop(); try? m.remove(x); check(await wait(8) { !m.list.contains { $0.name == o.name } }, "foi para a Lixeira") }
    }

    /// Mac de mentira para o iPhone do simulador acompanhar.
    static func phoneHost(_ blend: URL, _ base: URL) async {
        let p = TaskPeers(folder: dir(base, "fone"), name: "Mac de teste"), w = TaskWorker(peers: p, gate: LaneGate()), c = TaskCenter(peers: p, gate: LaneGate()); var got: [String] = []
        w.state = { c.state }; w.command = { got.append($1); c.command($0, $1) }; w.onPrompt = { w.answer(true) }; w.set(phone: true, remember: false)
        c.add(scene(blend, TaskQueue.items(frames: 1...30), base, [TaskQueue.localID], width: 960, samples: 600)); c.add(files(.photos, pictures(base, 6), base, [TaskQueue.localID], preset: "heic"))
        check(await wait(45) { p.list.contains(where: \.isPhone) }, "iPhone autorizado"); check(await wait(40) { got.contains("pausar") }, "comando do iPhone chegou: \(got)")
        try? await Task.sleep(for: .seconds(6)); c.stopAll(); _ = await wait(8) { c.jobs.allSatisfy(\.isOver) }; try? await Task.sleep(for: .seconds(4))
    }

    static func network(_ blend: URL, _ base: URL, _ media: [URL]) async {
        let p = TaskPeers(folder: dir(base, "rede")), b = TaskBrowser.shared, c = TaskCenter(peers: p, gate: LaneGate()); b.start()
        let want = Int(ProcessInfo.processInfo.environment["MACS"] ?? "1") ?? 1
        check(await wait(20) { b.macs.filter { $0.pairEndpoint != nil && $0.joins }.count >= want }, "ajudantes na rede: \(b.macs.map(\.name))"); say("      redes daqui: \(LocalNet.advertise(b.nets))")
        do {
            var ids = [TaskQueue.localID]
            for m in b.macs where m.pairEndpoint != nil && m.joins {
                let l = TaskLink(NWConnection(to: m.pairEndpoint!, using: TaskLink.plain())); try await l.open(); let r = try await TaskPairing.ask(l, id: p.myID, name: p.myName)
                check(try await l.receive(TaskPairing.Verdict.self).ok, "\(r.name) autorizou, código \(r.code)"); p.join(id: r.id, name: r.name, secret: r.secret); try await l.send(json: TaskPairing.Verdict(ok: true)); try? await Task.sleep(for: .milliseconds(500)); l.close()
                check(await wait(15) { b.macs.contains { $0.id == r.id && $0.taskEndpoint != nil && $0.port != 0 && $0.helps } }, "\(r.name) aceita tarefas"); say("      caminhos: \(b.routes(r.id).map(\.kind.name))")
                let (v, k) = try await c.measure(r.id); check(k == .thunderbolt, "\(r.name) por \(k?.name ?? "?"): \(String(format: "%.1f", v / 1e9)) Gb/s cifrados"); ids.append(r.id)
            }
            let t = Date()
            c.add(scene(blend, TaskQueue.items(frames: 1...12), base, ids, width: 1920, samples: 1500)); c.add(files(.photos, pictures(base, 60), base, ids, preset: "avif", side: 2000)); c.add(files(.ai, texts(base), base, ids, preset: "resumir"))
            if media.count > 1 { c.add(files(.video, Array(media.dropFirst()), base, ids, preset: "site1080")) }; if let f = media.first { c.add(files(.speech, [f], base, [ids.last!])) }
            check(await wait(150) { c.jobs.allSatisfy(\.isOver) }, "tudo em \(Int(Date().timeIntervalSince(t))) s")
            for q in c.jobs { check(q.phase == .finished, "\(q.job.spec.kind.name) \(q.count(.done))/\(q.job.items.count): \(q.phase) \(q.job.items.compactMap(\.error).first ?? "")"); for k in q.cards { say("      \(k.name) [\(k.route?.name ?? "local")]: \(k.done) em \(Int(k.seconds)) s, \(k.status)") } }
        } catch { check(false, error.localizedDescription) }
    }

    /// O painel de modelos na janela normal, que se redesenha a cada leitura: tem que ficar aberto e deixar escolher. Devolve a escolha da pessoa no fim.
    static func picker(_ out: URL) async {
        _ = NSApplication.shared; NSApp.setActivationPolicy(.accessory); NSApp.appearance = NSAppearance(named: .darkAqua); let key = "MonitorMac.AIModel", was = UserDefaults.standard.string(forKey: key); defer { UserDefaults.standard.set(was, forKey: key) }
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let store = SystemMonitorStore(), all = AIModels.shared; store.start(); TaskBrowser.shared.start(); all.scan(); AICluster.shared.refresh(); try? await Task.sleep(for: .seconds(5))
        let size = NSSize(width: 1280, height: 860), v = NSHostingView(rootView: MainWindowView(section: .ia).environmentObject(store).environmentObject(HoverHelpStore()).preferredColorScheme(.dark).frame(width: size.width, height: size.height))
        let w = NSWindow(contentRect: NSRect(origin: NSPoint(x: 60, y: 60), size: size), styleMask: [.titled], backing: .buffered, defer: false); w.isReleasedWhenClosed = false; w.contentView = v; w.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true); try? await Task.sleep(for: .seconds(2))
        func click(_ w: NSWindow, _ p: NSPoint) { for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] { if let e = NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { w.sendEvent(e) } } }
        func panel() -> NSWindow? { NSApp.windows.first { $0.isVisible && String(describing: type(of: $0)).contains("Popover") } }
        func shot(_ w: NSWindow, _ n: String) { if let v = w.contentView, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) { v.cacheDisplay(in: v.bounds, to: r); try? r.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent(n)) } }
        let b = NSPoint(x: 660, y: 86) // o botão do modelo, na caixa de escrever
        click(w, b); check(await wait(3) { panel() != nil }, "o painel abre na janela normal"); guard let p = panel() else { return }
        try? await Task.sleep(for: .seconds(1)); shot(p, "menu_painel.png"); shot(w, "menu_janela.png"); let y0 = p.frame
        var gone = false; for _ in 0..<60 { try? await Task.sleep(for: .milliseconds(100)); gone = gone || panel() !== p }; check(!gone && p.frame == y0, "fica aberto e parado por 6 s, com os gráficos mudando")
        let names = all.ranked(fits: AICluster.shared.alone), rest = names.dropFirst(ModelPicker.top).map(\.id)
        say("      \(names.map { "\(ChatStore.short($0.name)) [\($0.size), \($0.engine), \(AICluster.shared.place($0).place.rawValue)]" }.joined(separator: "; "))")
        if let s = p.contentView.flatMap({ scroll($0) }), let d = s.documentView, !rest.isEmpty {
            d.scroll(NSPoint(x: 0, y: d.isFlipped ? d.bounds.height : 0)); try? await Task.sleep(for: .milliseconds(600)); shot(p, "menu_outros.png")
            let f = s.convert(s.bounds, to: nil); var y = f.minY + 30 // de baixo para cima, até um que dê para escolher
            while panel() != nil, y < f.maxY - 40 { click(p, NSPoint(x: f.midX, y: y)); try? await Task.sleep(for: .milliseconds(400)); y += 30 }
            let now = UserDefaults.standard.string(forKey: key); check(now.map(rest.contains) == true, "o clique em Outros modelos escolhe: \(names.first { $0.id == now }?.name ?? "nada")"); check(panel() == nil, "e o painel fecha"); check(!AICluster.shared.isBusy, "sem ligar nada sozinho"); shot(w, "menu_depois.png")
        } else { check(false, "lista com Outros modelos") }
        let n = MacName.short, l = ["MacBook Pro de Ana", "MacBook Pro de Eduardo (2)", "MacBook Pro de Eduardo", "Mac mini de Eduardo (3)", "Estúdio"]
        check(n(l[0], l) == l[0] && n(l[1], l) == l[1] && n(l[2], l) == l[2] && n(l[3], l) == "Mac mini" && n(l[4], l) == "Estúdio" && n(l[1], []) == "MacBook Pro", "nomes curtos, e inteiros só quando repetem")
        let tp = TaskPeers(folder: out.appendingPathComponent("pares"), name: "MacBook Pro de Fulano"); for (i, x) in ["Mac mini de Fulano", "MacBook Air de Fulano", "MacBook Pro de Beltrano", "Mac Studio de Fulano", "iMac da sala", "Mac mini de Beltrano"].enumerated() { tp.add(id: "m\(i)", name: x, secret: Data(repeating: 1, count: 32), inbound: false) }
        let mc = AICluster(peers: tp, gate: LaneGate(), api: out.appendingPathComponent("api-macs.json")); mc.useAll = true
        for (file, k) in [("menu_7macs.png", mc), ("menu_3macs.png", AICluster.shared)] { let pv = NSHostingView(rootView: ModelPicker(cluster: k, model: names.first, far: nil, choose: { _ in }, power: {}, openCluster: {}, close: {}).preferredColorScheme(.dark)); pv.appearance = NSApp.appearance; pv.frame = NSRect(origin: .zero, size: pv.fittingSize); let pw = NSWindow(contentRect: pv.frame, styleMask: .borderless, backing: .buffered, defer: false); pw.isReleasedWhenClosed = false; pw.contentView = pv; try? await Task.sleep(for: .milliseconds(700)); shot(pw, file) }
        click(w, b); check(await wait(3) { panel() != nil }, "abre de novo"); panel()?.close(); w.close()
    }
    private static func scroll(_ v: NSView) -> NSScrollView? { (v as? NSScrollView) ?? v.subviews.lazy.compactMap { scroll($0) }.first }

    static func preview(_ out: URL, _ blend: URL?) async {
        _ = NSApplication.shared
        func shot(_ name: String, height: CGFloat = 1000, _ view: AnyView = AnyView(TasksView())) async {
            let v = NSHostingView(rootView: view.environmentObject(HoverHelpStore()).background(AppTheme.bgCanvas).preferredColorScheme(.dark).frame(width: 1180, height: height))
            v.appearance = NSAppearance(named: .darkAqua); v.frame = NSRect(x: 0, y: 0, width: 1180, height: height)
            let win = NSWindow(contentRect: v.frame, styleMask: .borderless, backing: .buffered, defer: false); win.appearance = v.appearance; win.contentView = v
            try? await Task.sleep(for: .milliseconds(900)); v.layoutSubtreeIfNeeded()
            if let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) { v.cacheDisplay(in: v.bounds, to: r); try? r.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent(name)) }
        }
        if ProcessInfo.processInfo.environment["SO_IA"] != nil {
            let p = AIOffer.picks, m = AIModels.shared; m.demo([.init(offer: p[1], stage: .running, received: 7_200_000_000, speed: 61e6), .init(offer: p[6], stage: .running, received: 2_100_000_000, speed: 48e6), .init(offer: p[7], stage: .checking, received: p[7].bytes, speed: 0), .init(offer: p[8]), .init(offer: p[2], stage: .paused, received: 3_000_000_000), .init(offer: p[3], stage: .failed("a internet caiu"), received: 900_000_000)], [p[4]])
            TaskBrowser.shared.start(); m.scan(); try? await Task.sleep(for: .seconds(5)); await shot("ia.png", height: 2600, AnyView(AIView())); let cs = ChatStore(cluster: .shared, file: out.appendingPathComponent("vazia.json")); cs.new(); await shot("chat.png", height: 420, AnyView(HStack(spacing: 20) { AIChatView(chat: cs).frame(width: 760); AIChatView(chat: cs, small: true).frame(width: 380) })); return
        }
        let c = TaskCenter.shared, d = TaskDraft.shared
        ChatPanel.shared.show(); try? await Task.sleep(for: .seconds(1)); let pw = NSApp.windows.first { $0.title == "IA Chat" }; check(pw?.isVisible == true && (pw?.level == .floating) == ChatPanel.shared.front && (pw?.frame.width ?? 0) >= 380, "janela flutuante aberta: \(pw.map { "\($0.frame.size)" } ?? "não")"); pw?.close(); ChatPanel.shared.show(); check(pw?.isVisible == true, "fecha e abre de novo"); pw?.close()
        TaskBrowser.shared.start(); try? await Task.sleep(for: .seconds(4)); await shot("ia.png", height: 1750, AnyView(AIView())); let mc = AICluster(peers: .shared, gate: LaneGate(), api: out.appendingPathComponent("api-mem.json")); mc.refresh(); try? await Task.sleep(for: .seconds(4)); mc.limit(TaskQueue.localID, 12_000_000_000); let mids = TaskPeers.shared.list.filter { !$0.isPhone && $0.outboundSecret != nil }.map(\.id); if let f = mids.first { mc.limit(f, 8_500_000_000) }; await shot("memoria.png", height: 460, AnyView(MemoryCard(cluster: mc, ids: mids).padding(20))); if let p = TaskPeers.shared.list.last(where: { !$0.isPhone }) { PairAsker.shared.added = p.id; await shot("adicionado.png", height: 420, AnyView(AskSheet())); PairAsker.shared.close() }
        let f = out.appendingPathComponent("conversa_exemplo.json"), talk = Conversation(messages: [.init(role: "user", text: "Some os números pares de uma lista em Swift.", file: "lista.swift", attached: "x"), .init(role: "assistant", text: "Use `filter` e **reduce**:\n```swift\nfunc somaDosPares(_ n: [Int]) -> Int {\n    n.filter { $0 % 2 == 0 }.reduce(0, +)\n}\n```\nCom a lista vazia, o resultado é zero.", thinking: "Pedido simples.", note: "17,6 tokens/s, 312 tokens em 17,7 s")])
        try? JSONEncoder().encode([talk]).write(to: f); let cs = ChatStore(cluster: .shared, file: f); await shot("chat_novo.png", height: 760, AnyView(AIChatView(chat: cs))); cs.current = talk.id; AICluster.shared.pace = ChatPace(perSecond: 17.6, tokens: 312); let far = Conversation(messages: [.init(role: "user", text: "Qual a versão mais nova do Node?"), .init(role: "assistant", text: "A versão mais nova é a **26**, segundo o site oficial: https://nodejs.org", steps: [ToolStep(name: WebTools.search, args: "{\"busca\":\"node versão mais nova\"}", output: "x", state: .done), ToolStep(name: WebTools.page, args: "{\"endereco\":\"https://nodejs.org/en/download\"}", output: "x", state: .done)])], home: "air", place: "MacBook Air", rev: 1)
        await shot("chat.png", height: 760, AnyView(AIChatView(chat: cs))); try? JSONEncoder().encode([talk, far]).write(to: f); let cf = ChatStore(cluster: .shared, file: f); cf.current = far.id; await shot("chat_longe.png", height: 620, AnyView(AIChatView(chat: cf))); await shot("chat_mini.png", height: 640, AnyView(HStack(spacing: 30) { AIChatView(chat: cf, small: true).frame(width: 430); AIChatView(chat: cs, small: true).frame(width: 380); Spacer() }))
        let cn = ChatStore(cluster: .shared, file: f); cn.current = nil
        await shot("chat_flutuante.png", height: 640, AnyView(HStack(spacing: 30) { AIChatView(chat: cf, small: true).frame(width: 660); AIChatView(chat: cn, small: true).frame(width: 430) }))
        let st = [ToolStep(name: MacTools.status, args: "{}", output: "Macs", state: .done), ToolStep(id: "x", name: MacTools.terminal, args: "{\"comando\":\"du -sh ~/Downloads/* | sort -h | tail -5\"}", state: .asking)]
        await shot("pedido.png", height: 420, AnyView(VStack { MessageView(m: .init(role: "assistant", text: "", steps: st), writing: true, asking: "x"); Spacer() }.padding(24).frame(width: 800)))
        let ed = [ToolStep(name: "rodar_comando", args: #"{"comando":"npm test"}"#, output: "fail 1", state: .failed), ToolStep(name: "ler_arquivo", args: #"{"caminho":"src/preco.js"}"#, output: "x", state: .done), ToolStep(id: "y", name: "editar_arquivo", args: #"{"caminho":"src/preco.js","mudanca":"  const bruto = area * valor;\n- return bruto - bruto * desconto;\n+ return bruto - bruto * desconto / 100;\n  }"}"#, state: .asking)]
        await shot("pedido_editor.png", height: 560, AnyView(VStack { MessageView(m: .init(role: "assistant", text: "O desconto entra como porcentagem.", steps: ed), writing: true, asking: "y", place: "Antigravity: orcamento"); Spacer() }.padding(24).frame(width: 800)))
        cs.useMac = true; cs.full = true; await shot("full.png", height: 420, AnyView(HStack(spacing: 20) { AIChatView(chat: cs).frame(width: 740); AIChatView(chat: cs, small: true).frame(width: 380) })); await shot("full_largo.png", height: 420, AnyView(AIChatView(chat: cs))); cs.full = false
        for n in ["vozouve", "vozpensa", "vozfala"] { VoiceChat.shared.demo(n); await shot("\(n).png", height: 560, AnyView(HStack(spacing: 20) { AIChatView(chat: cs).frame(width: 760); AIChatView(chat: cs, small: true).frame(width: 400) })) }; VoiceChat.shared.close()
        let usb = devices(); let store = SystemMonitorStore(); store.start(); try? await Task.sleep(for: .seconds(8))
        say("      discos \(store.disks.map { "\($0.id) \($0.title) \($0.bus) \($0.parts.count) partes" })"); say("      redes \(store.networks.map { "\($0.id) \($0.name) \($0.kind) \($0.linkLabel ?? "")" })")
        for (n, v) in [("janela.png", MainWindowView()), ("janela_energia.png", MainWindowView(tab: .thermal)), ("janela_disco.png", MainWindowView(tab: .disk)), ("janela_rede.png", MainWindowView(tab: .network)), ("janela_ia.png", MainWindowView(section: .ia))] { await shot(n, height: 900, AnyView(v.environmentObject(store))) }
        await shot("menu.png", height: 620, AnyView(MenuBarPopoverView().environmentObject(store)))
        if let usb { await shot("janela_usb.png", height: 760, AnyView(DiskUnitView(disk: usb).environmentObject(store))) }
        if let u = store.networks.last { await shot("janela_uma_rede.png", height: 900, AnyView(MainWindowView(unit: u.id).environmentObject(store))) }
        if let blend { d.load(blend); check(await wait(20) { d.info != nil }, "cena lida") }
        await shot("novo_blender.png"); d.kind = .photos; d.add(pictures(out, 6)); await shot("novo_fotos.png"); d.kind = .ai; d.add(texts(out)); d.preset = "livre"; await shot("novo_ia.png")
        if let blend {
            c.add(scene(blend, TaskQueue.items(cameras: ["Frente", "Lado", "Fundos"]), out, [TaskQueue.localID], width: 1280, samples: 1500)); c.add(files(.photos, pictures(out, 6), out, [TaskQueue.localID], preset: "avif", side: 1600)); c.add(files(.photos, pictures(out, 6), out, [TaskQueue.localID], preset: "heic"))
            _ = await wait(40) { c.jobs[0].count(.done) == 1 && (c.jobs[0].cards.first?.progress ?? 0) > 0.1 }; await shot("rodando.png", height: 1300)
            _ = await wait(60) { c.jobs.allSatisfy(\.isOver) }; await shot("pronto.png", height: 1300); c.jobs.forEach(c.remove)
        }
    }
}
#endif
