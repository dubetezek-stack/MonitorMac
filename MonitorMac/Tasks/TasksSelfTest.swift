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
        guard let i = a.firstIndex(where: { $0.hasPrefix("--tasks-") }) else { return }
        let mode = a[i], rest = Array(a[(i + 1)...])
        Task { @MainActor in
            switch mode {
            case "--tasks-test": await local(URL(fileURLWithPath: rest[0]), URL(fileURLWithPath: rest[1]), rest.dropFirst(2).map { URL(fileURLWithPath: $0) })
            case "--tasks-worker": await helper(URL(fileURLWithPath: rest[0])); return
            case "--tasks-network": await network(URL(fileURLWithPath: rest[0]), URL(fileURLWithPath: rest[1]), rest.dropFirst(2).map { URL(fileURLWithPath: $0) })
            case "--tasks-preview": await preview(URL(fileURLWithPath: rest[0]), rest.count > 1 ? URL(fileURLWithPath: rest[1]) : nil)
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
        a.add(id: r.id, name: r.name, secret: r.secret, inbound: false); try await l.send(json: TaskPairing.Verdict(ok: true)); try? await Task.sleep(for: .milliseconds(400))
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
        check(TaskWire.safeExt("../x") == nil && TaskWire.safeExt("MP4") == "mp4", "extensão segura")
        check(SpeechRunner.stamp(3661.5) == "01:01:01,500" && SpeechRunner.subtitles([(0, 1, "Oi."), (1, 2, " Tudo"), (2, 3, " bem?")]).count == 2, "legenda no formato certo")
        let long = String(repeating: "palavra ", count: 3000), c = AIRunner.chunks(long); check(c.allSatisfy { $0.count <= 4500 } && c.joined().count >= long.count - 5, "texto longo em \(c.count) partes, sem perder nada")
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
        let w = TaskWorker(peers: pb, gate: gb), c = TaskCenter(peers: pa, gate: ga); w.set(help: true, phone: true, remember: false)
        check(await wait(8) { w.pairPort != nil }, "ajudante no ar"); check(w.taskPort == nil, "sem autorizados, não aceita tarefas")
        func at(_ p: UInt16?) -> NWEndpoint { .hostPort(host: "127.0.0.1", port: .init(rawValue: p ?? 1)!) }
        do { let k = try await pair(pa, w, at(w.pairPort)); check(k.0 == k.1 && k.0.count == 6, "mesmo código nos dois lados") } catch { check(false, "autorização: \(error.localizedDescription)") }
        check(await wait(8) { w.taskPort != nil }, "aceita tarefas depois de autorizar")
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
            for op in ["info", "fazer", "cena", "velocidade", "vigia"] { let r = await phone(op); if r?.ok != false { check(false, "iPhone conseguiu \(op)") } }; check(true, "iPhone não manda trabalho")
            check(await phone("info", as: pa.myID)?.ok == false, "iPhone não se passa pelo Mac")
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
        check(bad.job.items[0].state == .failed && bad.job.items[1].state == .done && bad.job.items[0].error?.contains("camera nao existe") == true, "erro explicado: \(bad.job.items[0].error ?? "")")
        check(bp.job.items[0].state == .failed && bp.job.items[1].state == .done, "foto estragada não atrapalha a boa: \(bp.job.items[0].error ?? "")"); if let o = bp.outputFolder { check(size(o.appendingPathComponent("foto 0.jpg")) == 3000, "não aumenta foto") }
        w.set(help: true, remember: false); _ = await wait(8) { w.taskPort != nil }; w.revoke(pa.myID); try? await Task.sleep(for: .milliseconds(500))
        do { _ = try await raw({ var r = TaskWire.Request("info", from: pa.myID); r.sign(sa!); return r }(), at(w.taskPort), id: pa.myID, secret: sa!); check(false, "removido ainda entra") } catch { check(true, "removido não entra mais") }
    }

    static func helper(_ folder: URL) async {
        let p = TaskPeers(folder: folder), g = LaneGate(); let w = TaskWorker(peers: p, gate: g); w.onPrompt = { say("codigo \(w.prompt?.code ?? "")"); w.answer(true) }; w.set(help: true, remember: false); say("ajudante \(p.myName), uma por vez: \(g.oneAtATime)")
        while true { try? await Task.sleep(for: .seconds(5)); for f in w.working { say("\(f.kind.name) para \(f.name) \(Int(f.progress * 100))%") }; if let e = w.lastError { say(e) } }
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
        check(await wait(20) { b.macs.filter { $0.pairEndpoint != nil && $0.helps }.count >= want }, "ajudantes na rede: \(b.macs.map(\.name))"); say("      redes daqui: \(LocalNet.advertise(b.nets))")
        do {
            var ids = [TaskQueue.localID]
            for m in b.macs where m.pairEndpoint != nil && m.helps {
                let l = TaskLink(NWConnection(to: m.pairEndpoint!, using: TaskLink.plain())); try await l.open(); let r = try await TaskPairing.ask(l, id: p.myID, name: p.myName)
                check(try await l.receive(TaskPairing.Verdict.self).ok, "\(r.name) autorizou, código \(r.code)"); p.add(id: r.id, name: r.name, secret: r.secret, inbound: false); try await l.send(json: TaskPairing.Verdict(ok: true)); try? await Task.sleep(for: .milliseconds(500)); l.close()
                check(await wait(15) { b.macs.contains { $0.id == r.id && $0.taskEndpoint != nil && $0.port != 0 } }, "\(r.name) aceita tarefas"); say("      caminhos: \(b.routes(r.id).map(\.kind.name))")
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
        func shot(_ name: String, height: CGFloat = 1000) async {
            let v = NSHostingView(rootView: TasksView().environmentObject(HoverHelpStore()).background(AppTheme.bgCanvas).preferredColorScheme(.dark).frame(width: 960, height: height))
            v.appearance = NSAppearance(named: .darkAqua); v.frame = NSRect(x: 0, y: 0, width: 960, height: height)
            let win = NSWindow(contentRect: v.frame, styleMask: .borderless, backing: .buffered, defer: false); win.appearance = v.appearance; win.contentView = v
            try? await Task.sleep(for: .milliseconds(900)); v.layoutSubtreeIfNeeded()
            if let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) { v.cacheDisplay(in: v.bounds, to: r); try? r.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent(name)) }
        }
        let c = TaskCenter.shared, d = TaskDraft.shared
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
