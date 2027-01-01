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
        guard let i = a.firstIndex(where: { $0.hasPrefix("--tasks-") || $0 == "--ia-test" || $0 == "--ia-mac" || $0 == "--ia-rede" || $0 == "--ia-conversas" || $0 == "--ia-web" || $0 == "--ia-baixa" || $0 == "--ia-mlx" || $0 == "--ia-duplo" }) else { return }
        let mode = a[i], rest = Array(a[(i + 1)...])
        Task { @MainActor in
            switch mode {
            case "--tasks-test": await local(URL(fileURLWithPath: rest[0]), URL(fileURLWithPath: rest[1]), rest.dropFirst(2).map { URL(fileURLWithPath: $0) })
            case "--tasks-worker": await helper(URL(fileURLWithPath: rest[0])); return
            case "--tasks-network": await network(URL(fileURLWithPath: rest[0]), URL(fileURLWithPath: rest[1]), rest.dropFirst(2).map { URL(fileURLWithPath: $0) })
            case "--tasks-preview": await preview(URL(fileURLWithPath: rest[0]), rest.count > 1 ? URL(fileURLWithPath: rest[1]) : nil)
            case "--ia-test": await ai(rest)
            case "--ia-mac": await macTools(rest.first)
            case "--ia-rede": await sharedChat(rest[0])
            case "--ia-conversas": await everywhere()
            case "--ia-web": await web()
            case "--tasks-iphone": await iphone(rest.first)
            case "--ia-baixa": await fetch(rest[0])
            case "--ia-mlx": await mlx(rest)
            case "--ia-duplo": await twoMacs(rest)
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
        let took = AICluster.loads(c.engineLog, doors: Dictionary((c.engineLog.compactMap { $0.firstMatch(of: /127\.0\.0\.1:(\d+)\]/).map { String($0.1) } }).map { ($0, $0) }, uniquingKeysWith: { a, _ in a }), here: "x").values.reduce(0, +), plan = AICluster.need(m, context: c.context); check(took > 0 && c.loads.count == helpers + 1 && abs(c.loads.values.reduce(0, +) - took) < 2_000_000 && abs(Double(plan - took)) < 0.08 * Double(took), "GB por Mac do motor: \(c.parts.map { "\($0.name) \(Formatters.gb(c.loads[$0.id] ?? 0))" }), soma \(Formatters.gb(took)), previsão \(Formatters.gb(plan))")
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
        await ra.refresh(); check(ra.offers.isEmpty, "modelo desligado não aparece"); k.start(m, with: []); check(await wait(60) { k.isOn }, "ligou: \(k.state)"); guard k.isOn else { return }
        await ra.refresh(); await rf.refresh(); check(ra.offers[ph.myID]?.model == m.name && rf.offers.count == 1, "os dois veem \(m.name)")
        let off = AICluster(peers: pa, gate: LaneGate(), api: d.appendingPathComponent("api2.json")), a = ChatStore(cluster: off, file: d.appendingPathComponent("a.json"), remote: ra), f = ChatStore(cluster: AICluster(peers: pf, gate: LaneGate(), api: d.appendingPathComponent("api3.json")), file: d.appendingPathComponent("f.json"), remote: rf); a.new(); f.new(); a.useMac = false; f.useMac = false
        a.send("Quanto é 12 vezes 12? Só o número."); f.send("Escreva uma frase curta sobre o mar."); check(a.writing && f.writing && !a.queued, "os dois conversando ao mesmo tempo"); check(await wait(60) { !a.writing && !f.writing }, "os dois terminaram")
        let ta = a.conversation?.messages.last, tf = f.conversation?.messages.last; check(ta?.text.contains("144") == true, "outro Mac: \(ta?.text.prefix(80) ?? "") | \(ta?.note ?? "")"); check((tf?.text.count ?? 0) > 10 && tf?.note?.contains("tokens/s") == true, "iPhone: \(tf?.text.prefix(120) ?? "") | \(tf?.note ?? "")")
        let rep = try? await rf.call(ph.myID, "chat-relatorio"); check(rep?.text?.contains(m.name) == true, "iPhone lê o estado dos Macs: \(rep?.text?.prefix(200) ?? "")")
        // acentos partidos e texto grande
        a.send("Resuma em uma frase.", file: "a.txt", attached: String(repeating: "A concretagem da laje ficou para terça-feira. ", count: 200)); check(await wait(60) { !a.writing } && (a.conversation?.messages.last?.text.count ?? 0) > 10, "arquivo anexado: \(a.conversation?.messages.last?.text.prefix(120) ?? "")")
        // parar de um lado para o motor do outro
        f.send("Conte de 1 até 500 por extenso, sem pular nenhum."); _ = await wait(20) { (f.conversation?.messages.last?.text.count ?? 0) > 40 }; f.stop()
        func busy() async -> Int {
            var r = URLRequest(url: URL(string: "http://127.0.0.1:\(k.port)" + (m.mlx ? "/admin/api/activity" : "/slots"))!); r.setValue("Bearer \(k.key)", forHTTPHeaderField: "Authorization"); guard let (d, _) = try? await URLSession.shared.data(for: r), let o = try? JSONSerialization.jsonObject(with: d) else { return -1 }
            if m.mlx { return ((o as? [String: Any])?["active_models"] as? [String: Any])?["total_active_requests"] as? Int ?? -1 }; return (o as? [[String: Any]])?.filter { $0["is_processing"] as? Bool == true }.count ?? -1
        }
        var n = 9; for _ in 0..<30 { n = await busy(); if n == 0 { break }; try? await Task.sleep(for: .milliseconds(200)) }; check(n == 0, "Parar no iPhone libera o modelo (\(n) ocupados)")
        // o que não pode
        do { let l = try await rf.open(ph.myID, "chat"); try await l.send(json: ChatAsk(body: Data("{\"prompt\":\"x\"}".utf8))); let r = try await l.receive(ChatLine.self, timeout: 5); check(r.error == "Pedido inválido", "pedido estranho é recusado"); l.close() } catch { check(false, "pedido estranho: \(error.localizedDescription)") }
        let r1 = try? await rf.call(ph.myID, "ia"), r2 = try? await rf.call(ph.myID, "info"); check(r1 == nil && r2 == nil, "iPhone continua sem mandar trabalho")
        w.set(phone: false, remember: false); check((try? await rf.call(ph.myID, "chat-estado")) == nil, "controle pelo iPhone desligado bloqueia o chat"); await ra.refresh(); check(ra.offers.count == 1, "e o outro Mac continua"); w.set(phone: true, remember: false)
        share = false; await ra.refresh(); check(ra.offers.isEmpty, "sem compartilhar, some"); a.new(); a.send("oi"); check(a.queued, "e a mensagem espera"); a.stop(); share = true; await ra.refresh()
        a.new(); a.send("Conte de 1 até 500 por extenso."); _ = await wait(20) { (a.conversation?.messages.last?.text.count ?? 0) > 40 }; k.stop(); check(await wait(10) { !a.writing } && a.conversation?.messages.last?.note != nil, "modelo desligado no meio: \(a.conversation?.messages.last?.note ?? "")"); a.stop(); f.stop()
    }

    /// Modelo de mentira: responde devagar, e pede um comando quando a pergunta fala em terminal.
    private final class Echo: ChatBrain {
        var context = 16384, direct: [String: Any] = [:], words = 6
        func report() async -> String { "tudo bem" }
        func lines(_ body: Data) -> AsyncThrowingStream<String, Error> {
            let all = ((try? JSONSerialization.jsonObject(with: body)) as? [String: Any])?["messages"] as? [[String: Any]] ?? [], last = all.last?["content"] as? String ?? "", tool = all.last?["role"] as? String == "tool", n = words
            return AsyncThrowingStream { k in
                let t = Task {
                    func out(_ d: [String: Any]) { k.yield(String(decoding: try! JSONSerialization.data(withJSONObject: ["choices": [["delta": d]]]), as: UTF8.self)) }
                    if last.contains("terminal"), !tool { out(["tool_calls": [["index": 0, "function": ["name": MacTools.terminal, "arguments": "{\"comando\":\"echo feito\"}"]]]]) }
                    else { for i in 1...n { try? await Task.sleep(for: .milliseconds(120)); if Task.isCancelled { return }; out(["content": tool ? "saida \(last.prefix(5)) " : "p\(i) "]) } }
                    k.finish()
                }; k.onTermination = { _ in t.cancel() }
            }
        }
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
        e.words = 2; a.current = c1; a.send("use o terminal"); check(await wait(4) { a.asking != nil && f.asking != nil }, "pedido de comando aparece em todos"); check(!a.mayAllow, "mas só o Mac dele autoriza"); a.decide(true); check(await wait(4) { a.notice?.contains("Autorize em Outro") == true } && b.all.first { $0.id == c1 }?.messages.last?.steps?.first?.output == nil, "autorizar de longe é recusado: \(a.notice ?? "")")
        a.decide(false); check(await wait(5) { !a.writing && a.conversation?.messages.last?.steps?.first?.state == .denied }, "recusar de longe pode")
        far = true; a.send("terminal de novo"); check(await wait(4) { a.asking != nil && a.mayAllow }, "com a opção ligada, autoriza de longe"); a.decide(true); check(await wait(8) { !a.writing && text(a, c1).contains("feito") }, "rodou lá e respondeu: \(text(a, c1))")
        // o outro sai da rede: a conversa passa para quem continuar
        sy[1].stop(); check(await wait(6) { !sy[0].near.contains(ps[1].myID) && !sy[2].near.contains(ps[1].myID) }, "saída percebida"); check(!a.reachable && a.canAsk, "avisa que está fora")
        b.current = c1; b.send("escrevi sozinho"); _ = await wait(5) { !b.writing }; a.send("sigo daqui"); check(await wait(5) { !a.writing } && a.isMine(a.conversation!), "passou para o Dono"); a.send("mais uma"); _ = await wait(5) { !a.writing }
        let kept = Set((a.all + b.all).flatMap(\.messages).filter { $0.role == "user" }.map(\.text)); sy[1].start(); check(await wait(20) { sy[1].near.count == 2 }, "voltou")
        check(await wait(6) { Set(a.all.map(\.id)) == Set(b.all.map(\.id)) && Set(a.all.map(\.id)) == Set(f.all.map(\.id)) && a.all.allSatisfy { x in b.all.contains { $0 == x } } }, "as listas ficam iguais: \(st.map(\.all.count))"); check(Set(b.all.flatMap(\.messages).filter { $0.role == "user" }.map(\.text)) == kept, "nada escrito nos dois lados se perdeu")
        a.remove(before); check(await wait(4) { !b.all.contains { $0.id == before } && !f.all.contains { $0.id == before } }, "apagar vale em todos"); sy[2].stop(); f.remove(c1); sy[2].start(); check(await wait(12) { !a.all.contains { $0.id == c1 } && !b.all.contains { $0.id == c1 } }, "até o que foi apagado sem rede")
        // sem autorização, nada passa
        w.set(phone: false, remember: false); let g = a.all.count; check(await wait(12) { !sy[2].near.contains(ps[0].myID) }, "sem controle pelo iPhone, ele sai"); a.new(); a.send("segredo"); _ = await wait(4) { !a.writing }; try? await Task.sleep(for: .seconds(1)); check(a.all.count == g + 1 && !f.all.contains { $0.messages.first?.text == "segredo" }, "e não recebe conversa nova"); w.set(phone: true, remember: false)
        w.revoke(ps[1].myID); check(await wait(8) { !sy[1].near.contains(ps[0].myID) }, "Mac desautorizado sai"); sy.forEach { $0.stop() }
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
        var p = OMLXPace(); let t0 = Date(); var out = ""; for i in 0..<5 { out = p.add(#"{"choices":[{"delta":{"content":"a"}}]}"#, now: t0.addingTimeInterval(Double(i) * 0.1)) }; check(out.contains("predicted_n") && p.add("[DONE]") == "[DONE]", "mede a velocidade: \(out.suffix(90))")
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

    static func fetch(_ text: String) async {
        let m = AIModels.shared; m.search(text, limit: 200_000_000); check(await wait(40) { !m.searching } && !m.found.isEmpty, "achou \(m.found.map(\.name)) \(m.searchNote ?? "")")
        guard let o = m.found.last else { return }; m.download(o); check(await wait(40) { m.received > o.bytes / 4 }, "baixando"); m.cancelDownload(); _ = await wait(5) { m.downloading == nil }; let had = m.received; check(m.downloading == nil && m.error == nil && had < o.bytes, "pausou em \(had / 1_000_000) de \(o.bytes / 1_000_000) MB")
        m.download(o); var first: Int64 = 0; _ = await wait(20) { first = m.received; return first > 0 }; check(first >= had, "continuou de \(first / 1_000_000) MB"); check(await wait(60) { m.downloading == nil } && m.error == nil, "terminou e conferiu \(m.error ?? "")")
        check(await wait(8) { m.list.contains { $0.name == o.name } }, "aparece em Meus modelos"); if let x = m.list.first(where: { $0.name == o.name }) {
            let d = FileManager.default.temporaryDirectory.appendingPathComponent("ia-baixa"); try? FileManager.default.removeItem(at: d); AIFiles.make(d)
            let c = AICluster(peers: TaskPeers(folder: d), gate: LaneGate(), api: d.appendingPathComponent("api.json")), s = ChatStore(cluster: c, file: d.appendingPathComponent("conversas.json"))
            s.send("Say hello.", file: "a.txt", attached: "hello"); check(s.queued && s.conversation?.messages.count == 1, "mensagem espera o modelo"); c.start(x, with: [])
            check(await wait(40) { c.isOn && !s.queued && !s.writing && s.conversation?.messages.count == 2 } && s.conversation?.messages.last?.text.isEmpty == false, "ligou e respondeu sozinho: \(s.conversation?.messages.last?.text.prefix(60) ?? "") \(c.state)")
            s.redo(); check(await wait(20) { !s.writing } && s.conversation?.messages.count == 2, "refazer"); say("api \(c.apiFile.path)"); try? await Task.sleep(for: .seconds(12)); c.stop(); m.remove(x); check(await wait(8) { !m.list.contains { $0.name == o.name } }, "foi para a Lixeira") }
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

    static func preview(_ out: URL, _ blend: URL?) async {
        _ = NSApplication.shared
        func shot(_ name: String, height: CGFloat = 1000, _ view: AnyView = AnyView(TasksView())) async {
            let v = NSHostingView(rootView: view.environmentObject(HoverHelpStore()).background(AppTheme.bgCanvas).preferredColorScheme(.dark).frame(width: 1180, height: height))
            v.appearance = NSAppearance(named: .darkAqua); v.frame = NSRect(x: 0, y: 0, width: 1180, height: height)
            let win = NSWindow(contentRect: v.frame, styleMask: .borderless, backing: .buffered, defer: false); win.appearance = v.appearance; win.contentView = v
            try? await Task.sleep(for: .milliseconds(900)); v.layoutSubtreeIfNeeded()
            if let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) { v.cacheDisplay(in: v.bounds, to: r); try? r.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent(name)) }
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
