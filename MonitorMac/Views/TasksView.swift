import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Rascunho do próximo trabalho.
@MainActor
final class TaskDraft: ObservableObject {
    static let shared = TaskDraft()
    @Published var kind = TaskKind.blender { didSet { if kind != oldValue { files = files.filter(accepts); preset = presets.first?.id ?? "" } } }
    // Blender
    @Published var scene: URL?
    @Published var info: SceneInfo?
    @Published var reading = false
    @Published var error: String?
    @Published var animation = false
    @Published var cameras: Set<String> = []
    @Published var from = 1
    @Published var to = 1
    @Published var width = 0
    @Published var samples = 0
    // Arquivos
    @Published var files: [URL] = []
    @Published var preset = ""
    @Published var side = 2560
    @Published var quality = 0.82
    @Published var language = "pt_BR"
    @Published var prompt = ""
    @Published var output: URL = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0]
    @Published var workers: Set<String> = [TaskQueue.localID]

    var presets: [(id: String, name: String)] {
        switch kind { case .video: return VideoRunner.presets; case .photos: return PhotoRunner.formats; case .speech: return SpeechRunner.languages; case .ai: return AIRunner.actions; case .blender: return [] }
    }

    func accepts(_ u: URL) -> Bool {
        guard let t = UTType(filenameExtension: u.pathExtension) else { return false }
        return kind != .blender && TaskRunners.inputs(kind).contains { t.conforms(to: $0) }
    }

    /// Aceita arquivos e pastas.
    func add(_ urls: [URL]) {
        if let b = urls.first(where: { $0.pathExtension.lowercased() == "blend" }) { kind = .blender; load(b); return }
        if kind == .blender, let u = urls.first, let k = [TaskKind.video, .photos, .speech, .ai].first(where: { k in UTType(filenameExtension: u.pathExtension).map { t in TaskRunners.inputs(k).contains { t.conforms(to: $0) } } ?? false }) { kind = k }
        var all = files
        for u in urls {
            let inside = u.hasDirectoryPath ? (FileManager.default.enumerator(at: u, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants])?.allObjects as? [URL] ?? []) : [u]
            for f in inside.prefix(5000) where accepts(f) && !all.contains(f) { all.append(f) }
        }
        files = all
    }

    func load(_ url: URL) {
        scene = url; info = nil; error = nil; reading = true
        Task {
            do {
                let i = try await BlenderRunner().inspect(url)
                guard scene == url else { return }
                info = i; cameras = Set(i.cameras); from = i.frameStart; to = i.frameEnd; width = i.width; samples = i.samples ?? 0; animation = i.cameras.isEmpty
            } catch { if scene == url { self.error = error.localizedDescription } }
            if scene == url { reading = false }
        }
    }

    var items: [TaskItem] {
        guard kind == .blender else { return files.isEmpty ? [] : TaskQueue.items(files: files) }
        guard let info else { return [] }
        if animation { return to >= from && to - from < 20000 ? TaskQueue.items(frames: from...to) : [] }
        return TaskQueue.items(cameras: info.cameras.filter(cameras.contains))
    }
    var count: Int { kind == .blender ? items.count : files.count }

    func job(_ workers: [String]) -> TaskJob? {
        var s = TaskSpec(kind: kind), name: String
        if kind == .blender {
            guard let scene, let i = info else { return nil }
            name = scene.deletingPathExtension().lastPathComponent
            if width > 0, width <= 16384, width != i.width { s.width = width }
            if samples > 0, samples != i.samples { s.samples = samples }
        } else {
            name = files.count == 1 ? files[0].deletingPathExtension().lastPathComponent : kind.name
            if kind == .speech { s.language = preset } else { s.preset = preset }
            if kind == .photos { s.size = side; s.quality = quality }
            if kind == .ai, preset == "livre" { s.prompt = prompt }
        }
        return TaskJob(name: name.replacingOccurrences(of: "/", with: "_"), spec: s, scene: kind == .blender ? scene?.path : nil, output: output.path, workers: workers, items: items)
    }
}

/// Lado de quem pede autorização.
@MainActor
final class PairAsker: ObservableObject {
    static let shared = PairAsker()
    @Published var name: String?
    @Published var code: String?
    @Published var message: String?
    private var answer: CheckedContinuation<Bool, Never>?
    private var link: TaskLink?

    func ask(_ mac: FoundMac) {
        guard name == nil, let e = mac.pairEndpoint else { return }
        name = mac.name; code = nil; message = nil
        Task {
            let l = TaskLink(.init(to: e, using: TaskLink.plain())); link = l; defer { l.close(); link = nil }
            do {
                try await l.open()
                let r = try await TaskPairing.ask(l, id: TaskPeers.shared.myID, name: TaskPeers.shared.myName)
                guard r.id == mac.id else { throw TaskError(.refused, "Quem respondeu não foi esse Mac") }
                code = r.code
                async let verdict = l.receive(TaskPairing.Verdict.self, timeout: 130)
                let mine = await withCheckedContinuation { answer = $0 }
                guard mine else { l.close(); _ = try? await verdict; close(); return }
                message = "Esperando a confirmação em \(mac.name)…"
                guard try await verdict.ok else { throw TaskError(.refused, "\(mac.name) recusou") }
                TaskPeers.shared.add(id: r.id, name: r.name, secret: r.secret, inbound: false)
                try await l.send(json: TaskPairing.Verdict(ok: true)); try? await Task.sleep(for: .milliseconds(300))
                TaskDraft.shared.workers.insert(r.id); close()
            } catch { answer = nil; code = nil; message = error.localizedDescription }
        }
    }
    func confirm(_ ok: Bool) { answer?.resume(returning: ok); answer = nil }
    func close() { confirm(false); link?.close(); name = nil; code = nil; message = nil }
}

struct TasksView: View {
    @ObservedObject var center = TaskCenter.shared
    @ObservedObject var worker = TaskWorker.shared
    @ObservedObject var peers = TaskPeers.shared
    @ObservedObject var browser = TaskBrowser.shared
    @ObservedObject var draft = TaskDraft.shared
    @ObservedObject var asker = PairAsker.shared
    @ObservedObject var gate = LaneGate.shared
    @State private var dropping = false
    @State private var speeds: [String: String] = [:]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("Tarefas").font(.system(size: 26, weight: .bold)).foregroundStyle(AppTheme.textPrimary)
                    Spacer()
                    Text("Seus Macs trabalhando juntos").font(.system(size: 13, weight: .medium)).foregroundStyle(AppTheme.textSecondary)
                }
                if let p = worker.prompt { promptCard(p) }
                ForEach(center.jobs) { JobCard(queue: $0) }
                newJob
                help
            }
            .padding(22)
        }
        .onAppear { browser.start(); if draft.preset.isEmpty { draft.preset = draft.presets.first?.id ?? "" } }
        .onDrop(of: [.fileURL], isTargeted: $dropping) { items in
            for p in items { _ = p.loadObject(ofClass: URL.self) { u, _ in if let u { Task { @MainActor in draft.add([u]) } } } }
            return !items.isEmpty
        }
        .overlay { if dropping { RoundedRectangle(cornerRadius: 12).stroke(AppTheme.cpuPerf, lineWidth: 2).padding(6).allowsHitTesting(false) } }
        .sheet(isPresented: Binding(get: { asker.name != nil }, set: { if !$0 { asker.close() } })) { askSheet }
    }

    // MARK: - Novo trabalho

    private var newJob: some View {
        TaskCard("Novo trabalho") {
            HStack(spacing: 8) {
                ForEach(TaskKind.allCases) { k in
                    Button { draft.kind = k } label: {
                        VStack(spacing: 5) { Image(systemName: k.icon).font(.system(size: 17)); Text(k.name).font(.system(size: 11.5, weight: .medium)) }
                            .frame(maxWidth: .infinity).padding(.vertical, 9).foregroundStyle(draft.kind == k ? AppTheme.cpuPerf : AppTheme.textSecondary)
                            .background(draft.kind == k ? AppTheme.cpuPerf.opacity(0.14) : AppTheme.bgChart).clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous)).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
            if draft.kind == .blender { blender } else { fileJob }
            if draft.count > 0 {
                HStack { Text("Salvar em"); Text(draft.output.path(percentEncoded: false)).foregroundStyle(AppTheme.textSecondary).lineLimit(1).truncationMode(.middle); Button("Trocar pasta") { pickOutput() } }
                note("Tudo sai em uma pasta nova. Os originais não são alterados.", AppTheme.textSecondary)
            }
            Divider()
            macs
            HStack {
                Spacer()
                Button { if let j = draft.job(chosen) { center.add(j); draft.files = [] } } label: { Text(draft.count == 0 ? "Começar" : "Começar \(draft.count) \(draft.kind.units(draft.count))").padding(.horizontal, 10) }
                    .buttonStyle(.borderedProminent).tint(AppTheme.cpuPerf).controlSize(.large)
                    .disabled(draft.count == 0 || chosen.isEmpty || (draft.kind == .blender && BlenderRunner.locate() == nil) || (draft.preset == "livre" && draft.kind == .ai && draft.prompt.isEmpty))
            }
        }
    }

    @ViewBuilder private var blender: some View {
        HStack(spacing: 10) {
            Button(draft.scene == nil ? "Escolher arquivo .blend" : "Trocar arquivo") { pickFiles() }
            Text(draft.scene?.lastPathComponent ?? "ou arraste o arquivo até aqui").foregroundStyle(draft.scene == nil ? AppTheme.textSecondary : AppTheme.textPrimary).lineLimit(1)
            if draft.reading { ProgressView().controlSize(.small); Text("Lendo a cena").foregroundStyle(AppTheme.textSecondary) }
        }
        if BlenderRunner.locate() == nil {
            HStack { note("O Blender não foi encontrado neste Mac.", AppTheme.thermalOrange); Button("Mostrar onde está") { pickBlender() } }
        }
        if let e = draft.error { note(e, AppTheme.thermalHot) }
        if let info = draft.info {
            Picker("", selection: $draft.animation) { Text("Fotos por câmera").tag(false); Text("Animação").tag(true) }.pickerStyle(.segmented).labelsHidden().fixedSize()
            if draft.animation {
                HStack(spacing: 8) { Text("Do quadro"); number($draft.from); Text("ao"); number($draft.to) }
                if info.physics { note("Esta cena tem simulação (física, fluido ou partículas). Se ela não estiver gravada na cena, os quadros podem sair diferentes em cada Mac.", AppTheme.thermalOrange) }
            } else if info.cameras.isEmpty { note("Esta cena não tem câmera.", AppTheme.thermalOrange) } else {
                HStack { Text("\(draft.cameras.count) de \(info.cameras.count) câmeras").foregroundStyle(AppTheme.textSecondary); Button("Todas") { draft.cameras = Set(info.cameras) }; Button("Nenhuma") { draft.cameras = [] } }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), alignment: .leading)], alignment: .leading, spacing: 6) {
                    ForEach(info.cameras, id: \.self) { c in
                        Toggle(c, isOn: Binding(get: { draft.cameras.contains(c) }, set: { if $0 { draft.cameras.insert(c) } else { draft.cameras.remove(c) } })).toggleStyle(.checkbox).lineLimit(1)
                    }
                }
            }
            HStack(spacing: 8) {
                Text("Largura"); number($draft.width); Text("px").foregroundStyle(AppTheme.textSecondary)
                if info.samples != nil { Text("Amostras").padding(.leading, 14); number($draft.samples) }
            }
            if info.scripts { note("Esta cena tem scripts próprios. Por segurança eles não rodam aqui, e a foto pode sair diferente.", AppTheme.thermalOrange) }
        }
    }

    @ViewBuilder private var fileJob: some View {
        HStack(spacing: 10) {
            Button("Escolher arquivos ou pasta") { pickFiles() }
            Text(draft.files.isEmpty ? "ou arraste até aqui" : "\(draft.files.count) \(draft.kind.units(draft.files.count))").foregroundStyle(AppTheme.textSecondary)
            if !draft.files.isEmpty { Button("Limpar") { draft.files = [] } }
        }
        if !draft.files.isEmpty { note(draft.files.prefix(4).map(\.lastPathComponent).joined(separator: ", ") + (draft.files.count > 4 ? " e mais \(draft.files.count - 4)" : ""), AppTheme.textSecondary) }
        HStack(spacing: 10) {
            Text(draft.kind == .speech ? "Idioma falado" : draft.kind == .ai ? "O que fazer" : "Formato")
            Picker("", selection: $draft.preset) { ForEach(draft.presets, id: \.id) { Text($0.name).tag($0.id) } }.labelsHidden().fixedSize()
            if draft.kind == .photos {
                Text("Lado maior").padding(.leading, 10); number($draft.side); Text("px").foregroundStyle(AppTheme.textSecondary)
                if draft.preset != "png" { Text("Qualidade \(Int(draft.quality * 100))%").monospacedDigit().padding(.leading, 10); Slider(value: $draft.quality, in: 0.4...1).frame(width: 110) }
            }
        }
        if draft.kind == .ai, draft.preset == "livre" { TextField("Ex.: tire uma lista de tarefas deste texto", text: $draft.prompt, axis: .vertical).textFieldStyle(.roundedBorder).lineLimit(1...4) }
        switch draft.kind {
        case .photos: note("Nunca aumenta a foto e tira os dados de local e câmera.", AppTheme.textSecondary)
        case .speech: note("Sai o texto e a legenda (.srt) de cada áudio ou vídeo. É feito nos Macs, sem internet. Precisa do macOS 26 ou mais novo.", AppTheme.textSecondary)
        case .ai: note("Usa a IA da Apple dentro dos Macs, sem internet. É boa para resumir e traduzir, mas pode errar: confira o resultado.", AppTheme.textSecondary)
        default: EmptyView()
        }
    }

    // MARK: - Macs

    @ViewBuilder private var macs: some View {
        Text("Quem vai trabalhar").font(.system(size: 13, weight: .semibold))
        macRow(TaskQueue.localID, peers.myName, "Este Mac", nil, enabled: true)
        ForEach(peers.list.filter { $0.outboundSecret != nil }) { p in
            let on = online(p.id), route = on ? browser.best(p.id) : nil
            HStack {
                macRow(p.id, p.name, on ? speeds[p.id] ?? "Pronto" : p.macs != nil ? "Fora do ar, tento acordar" : "Fora do ar ou sem ajuda ligada", route, enabled: on || p.macs != nil)
                if on { Button("Testar rede") { test(p.id) }.disabled(speeds[p.id] == "Medindo…") }
                Button("Remover") { peers.remove(p.id, inbound: false); draft.workers.remove(p.id) }
            }
        }
        ForEach(browser.macs.filter { m in m.helps && m.pairEndpoint != nil && !peers.list.contains { $0.id == m.id && $0.outboundSecret != nil } }) { m in
            HStack { Image(systemName: "desktopcomputer").foregroundStyle(AppTheme.netTeal); Text(m.name); Text("Ainda não autorizado").foregroundStyle(AppTheme.textSecondary); Spacer(); Button("Autorizar") { asker.ask(m) } }
        }
        note("Para outro Mac aparecer aqui, abra o MonitorMac nele e ligue \"Ajudar outros Macs\". O app usa sozinho o caminho mais rápido: Thunderbolt, depois cabo, depois Wi-Fi.", AppTheme.textSecondary)
    }

    private func online(_ id: String) -> Bool { browser.macs.contains { $0.id == id && $0.taskEndpoint != nil && $0.helps } }
    private var chosen: [String] {
        draft.workers.filter { id in id == TaskQueue.localID || peers.list.contains { $0.id == id && $0.outboundSecret != nil && (online(id) || $0.macs != nil) } }.sorted()
    }

    private func test(_ id: String) {
        speeds[id] = "Medindo…"
        Task { do { let (v, _) = try await center.measure(id); speeds[id] = String(format: "%.1f Gb/s", locale: Locale(identifier: "pt_BR"), v / 1e9) } catch { speeds[id] = error.localizedDescription } }
    }

    private func macRow(_ id: String, _ name: String, _ detail: String, _ route: TaskRoute.Kind?, enabled: Bool) -> some View {
        HStack {
            Toggle(isOn: Binding(get: { draft.workers.contains(id) && enabled }, set: { if $0 { draft.workers.insert(id) } else { draft.workers.remove(id) } })) { Text(name).fontWeight(.medium) }.toggleStyle(.checkbox).disabled(!enabled)
            if let route { RouteTag(kind: route) }
            Text(detail).foregroundStyle(AppTheme.textSecondary).lineLimit(1); Spacer()
        }
    }

    // MARK: - Este Mac

    private func promptCard(_ p: PairPrompt) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(p.phone ? "\(p.name) quer acompanhar e controlar as tarefas deste Mac." : "\(p.name) quer mandar trabalhos para este Mac.").fontWeight(.semibold)
            Text(Self.spaced(p.code)).font(.system(size: 30, weight: .bold).monospacedDigit()).foregroundStyle(AppTheme.cpuSuper)
            Text("Só autorize se este código for igual ao que aparece \(p.phone ? "no iPhone" : "no outro Mac").").foregroundStyle(AppTheme.textSecondary)
            HStack { Button("O código é igual, autorizar") { worker.answer(true) }.buttonStyle(.borderedProminent); Button("Recusar") { worker.answer(false) } }
        }
        .foregroundStyle(AppTheme.textPrimary).frame(maxWidth: .infinity, alignment: .leading).padding(16).background(AppTheme.cpuSuper.opacity(0.12)).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var help: some View {
        TaskCard("Este Mac") {
            Toggle(isOn: Binding(get: { worker.helps }, set: { worker.set(help: $0) })) { Text("Ajudar outros Macs autorizados") }.toggleStyle(.switch)
            Toggle(isOn: Binding(get: { worker.phone }, set: { worker.set(phone: $0) })) { Text("Acompanhar e controlar pelo iPhone") }.toggleStyle(.switch)
            if let e = worker.lastError { note(e, AppTheme.thermalHot) }
            if worker.helps {
                Text("O que os outros Macs podem usar aqui").foregroundStyle(AppTheme.textSecondary).padding(.top, 4)
                HStack(spacing: 16) { lane("GPU", \.gpu); lane("CPU", \.cpu); lane("Chip de vídeo", \.media); lane("Chip de IA", \.neural) }
                Toggle("Só quando ninguém estiver usando este Mac (5 minutos parado)", isOn: $gate.settings.idleOnly).toggleStyle(.checkbox)
            }
            HStack { Text("Pausar para esfriar aos \(Int(gate.settings.maxTemp)) °C").monospacedDigit(); Slider(value: $gate.settings.maxTemp, in: 70...105, step: 1).frame(width: 170); if gate.hot { Text("Esfriando").foregroundStyle(AppTheme.thermalOrange) } }
            ForEach(worker.working) { w in HStack { ProgressView(value: w.progress).frame(width: 160); Text("\(w.kind.name) para \(w.name)"); Spacer() } }
            if !worker.working.isEmpty { Button("Parar de ajudar") { worker.set(help: false) } }
            ForEach(peers.list.filter { $0.inboundSecret != nil }) { p in
                HStack { Image(systemName: p.isPhone ? "iphone" : "checkmark.shield").foregroundStyle(AppTheme.gpuDevice); Text(p.name); Text(p.isPhone ? "Pode acompanhar e controlar" : "Pode mandar trabalhos").foregroundStyle(AppTheme.textSecondary); Spacer(); Button("Remover") { worker.revoke(p.id) } }
            }
        }
    }
    private func lane(_ n: String, _ k: WritableKeyPath<LaneGate.Settings, Bool>) -> some View { Toggle(n, isOn: Binding(get: { gate.settings[keyPath: k] }, set: { gate.settings[keyPath: k] = $0 })).toggleStyle(.checkbox) }

    private var askSheet: some View {
        VStack(spacing: 14) {
            Text("Autorizar \(asker.name ?? "")").font(.system(size: 17, weight: .bold))
            if let c = asker.code {
                Text(Self.spaced(c)).font(.system(size: 38, weight: .bold).monospacedDigit()).foregroundStyle(AppTheme.cpuSuper)
                Text("Confira se o mesmo código aparece na aba Tarefas do outro Mac e autorize nos dois.").multilineTextAlignment(.center)
            }
            if let m = asker.message { Text(m).foregroundStyle(AppTheme.textSecondary) } else if asker.code == nil { ProgressView() }
            HStack { Button("Fechar") { asker.close() }; if asker.code != nil && asker.message == nil { Button("O código é igual") { asker.confirm(true); } .buttonStyle(.borderedProminent) } }
        }.padding(26).frame(width: 380).preferredColorScheme(.dark)
    }

    // MARK: - Peças

    private func note(_ s: String, _ c: Color) -> some View { TaskNote(s, c) }
    private func number(_ v: Binding<Int>) -> some View { TextField("", value: v, format: .number.grouping(.never)).textFieldStyle(.roundedBorder).frame(width: 72).labelsHidden() }
    static func spaced(_ c: String) -> String { "\(c.prefix(3)) \(c.suffix(3))" }
    static func time(_ s: Double) -> String { let n = Int(s.rounded()); return n < 60 ? "\(n) s" : n < 3600 ? "\(n / 60) min" + (n < 600 && n % 60 > 0 ? " \(n % 60) s" : "") : "\(n / 3600) h \(n % 3600 / 60) min" }

    private func pickFiles() {
        let p = NSOpenPanel(); p.allowedContentTypes = TaskRunners.inputs(draft.kind); p.allowsMultipleSelection = draft.kind != .blender; p.canChooseDirectories = draft.kind != .blender
        if p.runModal() == .OK { draft.add(p.urls) }
    }
    private func pickOutput() {
        let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
        if p.runModal() == .OK, let u = p.url { draft.output = u }
    }
    private func pickBlender() {
        let p = NSOpenPanel(); p.allowedContentTypes = [.application]; p.directoryURL = URL(fileURLWithPath: "/Applications")
        if p.runModal() == .OK, let u = p.url { UserDefaults.standard.set(u.path, forKey: BlenderRunner.pathKey); draft.objectWillChange.send() }
    }
}

struct TaskCard<C: View>: View {
    let title: String
    let content: C
    init(_ title: String, @ViewBuilder _ content: () -> C) { self.title = title; self.content = content() }
    var body: some View {
        VStack(alignment: .leading, spacing: 11) { Text(title).font(.system(size: 14, weight: .semibold)); content }
            .font(.system(size: 12.5)).foregroundStyle(AppTheme.textPrimary).frame(maxWidth: .infinity, alignment: .leading).padding(16).background(AppTheme.bgCard)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(AppTheme.borderHairline, lineWidth: 1))
    }
}

struct TaskNote: View {
    let text: String, color: Color
    init(_ t: String, _ c: Color) { text = t; color = c }
    var body: some View { Text(text).font(.system(size: 11.5)).foregroundStyle(color).fixedSize(horizontal: false, vertical: true) }
}

struct RouteTag: View {
    let kind: TaskRoute.Kind
    var body: some View {
        let c = kind == .thunderbolt ? AppTheme.cpuSuper : kind == .wifi ? AppTheme.netTeal : AppTheme.gpuDevice
        Label(kind.name, systemImage: kind == .thunderbolt ? "bolt.fill" : kind == .wifi ? "wifi" : "cable.connector").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(c)
            .padding(.horizontal, 7).padding(.vertical, 2.5).background(c.opacity(0.13)).clipShape(Capsule()).fixedSize()
    }
}

/// Um trabalho na lista.
struct JobCard: View {
    @ObservedObject var queue: TaskQueue

    var body: some View {
        let total = queue.job.items.count, done = queue.count(.done), kind = queue.job.spec.kind
        TaskCard(queue.job.name) {
            HStack {
                Image(systemName: kind.icon).foregroundStyle(AppTheme.cpuPerf)
                Text(headline).font(.system(size: 14, weight: .semibold)).foregroundStyle(headColor)
                Spacer()
                Text("\(done) de \(total) \(kind.units(total))").monospacedDigit()
                TimelineView(.periodic(from: .now, by: 5)) { _ in if let r = queue.remaining, r > 0 { Text("Faltam cerca de \(TasksView.time(r))").foregroundStyle(AppTheme.textSecondary) } }
            }
            ProgressView(value: Double(done), total: Double(max(1, total))).tint(AppTheme.gpuDevice)
            let w = queue.job.warnings
            if !w.isEmpty { TaskNote("Ficaram fora da cópia e podem faltar nos outros Macs: \(w.prefix(6).joined(separator: ", "))\(w.count > 6 ? " e mais \(w.count - 6)" : "")", AppTheme.thermalOrange) }
            if queue.phase != .waiting { ForEach(queue.cards) { mac($0) } }
            if !queue.cards.isEmpty {
                let shown = total <= 24 ? queue.job.items : Array(queue.job.items.filter { $0.state == .running || $0.state == .failed }.prefix(24))
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), alignment: .leading)], alignment: .leading, spacing: 5) {
                    ForEach(shown) { i in
                        HStack(spacing: 5) {
                            Image(systemName: icon(i.state)).foregroundStyle(color(i.state)); Text(i.title).lineLimit(1).truncationMode(.middle)
                            if let s = i.seconds { Text(TasksView.time(s)).foregroundStyle(AppTheme.textMuted) }
                        }.font(.system(size: 11.5)).help(i.error ?? i.worker ?? "")
                    }
                }
                if let e = queue.job.items.first(where: { $0.state == .failed })?.error { TaskNote(e, AppTheme.thermalHot) }
            }
            HStack {
                if queue.phase == .running { Button("Pausar") { queue.setPaused(true) } }
                if queue.phase == .paused { Button("Continuar") { queue.setPaused(false) } }
                if queue.isActive || queue.phase == .waiting { Button("Cancelar", role: .destructive) { queue.cancel() } }
                if case .stopped = queue.phase, done < total { Button("Fazer o que falta") { TaskCenter.shared.retry(queue) }.buttonStyle(.borderedProminent) }
                Spacer()
                if let o = queue.outputFolder { Button("Abrir a pasta") { NSWorkspace.shared.open(o) } }
                if queue.isOver { Button("Tirar da lista") { TaskCenter.shared.remove(queue) } }
            }
        }
    }

    private func mac(_ c: WorkerCard) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(c.name).fontWeight(.semibold)
                if let r = c.route { RouteTag(kind: r) }
                Text(c.running.keys.sorted().prefix(2).map { queue.job.items[$0].title }.joined(separator: ", ") + (c.running.count > 2 ? " e mais \(c.running.count - 2)" : "")).foregroundStyle(AppTheme.cpuPerf).lineLimit(1).truncationMode(.middle)
                Spacer()
                if let t = c.temp { Text(Formatters.formatTemp(t, decimals: 0)).foregroundStyle(AppTheme.temperatureColor(t)) }
                Text("\(c.done) \(queue.job.spec.kind.units(c.done))").foregroundStyle(AppTheme.textSecondary).monospacedDigit()
            }
            if !c.running.isEmpty || queue.isActive { ProgressView(value: min(1, max(0, c.progress))).tint(c.out ? AppTheme.thermalHot : AppTheme.cpuPerf) }
            Text(c.status).font(.system(size: 11)).foregroundStyle(c.out ? AppTheme.thermalHot : AppTheme.textSecondary).lineLimit(2)
        }
        .padding(10).background(AppTheme.bgChart).clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var headline: String {
        switch queue.phase {
        case .waiting: return "Na fila: começa quando a tarefa anterior terminar"
        case .preparing(let s): return s
        case .running: return "Trabalhando"
        case .paused: return "Pausado: o que já começou vai terminar"
        case .finished: return "Pronto"
        case .stopped(let s): return s
        }
    }
    private var headColor: Color { switch queue.phase { case .finished: return AppTheme.gpuDevice; case .stopped, .paused: return AppTheme.thermalOrange; default: return AppTheme.textPrimary } }
    private func icon(_ s: TaskItem.State) -> String { switch s { case .waiting: return "circle"; case .running: return "circle.dotted"; case .done: return "checkmark.circle.fill"; case .failed: return "xmark.circle.fill" } }
    private func color(_ s: TaskItem.State) -> Color { switch s { case .waiting: return AppTheme.textMuted; case .running: return AppTheme.cpuPerf; case .done: return AppTheme.gpuDevice; case .failed: return AppTheme.thermalHot } }
}
