import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Aba IA Config: os Macs, os modelos e os downloads.
struct AIView: View {
    var openChat: () -> Void = {}
    @ObservedObject var cluster = AICluster.shared
    @ObservedObject var models = AIModels.shared
    @ObservedObject var omlx = OMLX.shared
    @ObservedObject var worker = TaskWorker.shared
    @ObservedObject var peers = TaskPeers.shared
    @AppStorage("MonitorMac.AIModel") private var picked = ""
    @AppStorage("MonitorMac.AIMembers") private var saved = ""
    @AppStorage(AICluster.shareKey) private var shares = true
    @AppStorage(ChatSync.key) private var talks = true
    @AppStorage("MonitorMac.AIRemoteShell") private var farShell = false
    @State private var query = ""
    @State private var wantsMLX = false

    private var members: Binding<Set<String>> { Binding(get: { Set(saved.split(separator: ",").map(String.init)) }, set: { let x = $0.subtracting([AICluster.onlyHere]); saved = x.isEmpty ? AICluster.onlyHere : x.sorted().joined(separator: ",") }) }
    private var model: AIModel? { models.list.first { $0.id == picked } ?? models.list.first }
    private var chosen: [String] { members.wrappedValue.filter { id in peers.list.contains { $0.id == id && $0.outboundSecret != nil } }.sorted() }
    private var capacity: Int64 { chosen.compactMap { cluster.most($0) }.reduce(alone) { $0 + $1 - AICluster.margin } }

    /// Este Mac e o maior dos outros: é até onde vai um modelo MLX dividido.
    private var pair: Int64 { alone + max(0, (chosen.compactMap { cluster.most($0) }.max() ?? 0) - AICluster.margin) }
    private var alone: Int64 { (cluster.most(TaskQueue.localID) ?? 0) - AICluster.margin }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView { VStack(alignment: .leading, spacing: 16) { if let p = worker.prompt { PromptCard(p: p) }; ClusterCard(chosen: members, forAI: true); MemoryCard(cluster: cluster, ids: chosen, model: cluster.isBusy ? cluster.model : model); mine; EnginesCard(engine: omlx, cluster: cluster); online }.padding(22) }
        }
        .onAppear { models.scan(); omlx.look() }
        .onDrop(of: [.fileURL], isTargeted: nil) { items in for p in items { _ = p.loadObject(ofClass: URL.self) { u, _ in if let u { Task { @MainActor in models.add(u) } } } }; return true }
    }

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("IA Config").font(.system(size: 22, weight: .bold)).foregroundStyle(AppTheme.textPrimary)
                Text(status).font(.system(size: 12)).foregroundStyle(statusColor).lineLimit(3).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if case .starting = cluster.state { ProgressView().controlSize(.small) }
            if cluster.isOn { Button("Conversar", action: openChat).buttonStyle(.borderedProminent) }
            if cluster.isBusy { Button("Desligar") { cluster.stop() } }
            else { Button("Ligar") { if let m = model { cluster.start(m, with: chosen) } }.buttonStyle(.borderedProminent).tint(AppTheme.cpuPerf).disabled(model.map { $0.mlx ? !omlx.ready : AIFiles.engineVersion == nil } ?? true) }
        }.padding(.horizontal, 22).padding(.vertical, 14).background(AppTheme.bgCard)
    }
    private var status: String {
        switch cluster.state {
        case .off: return model.map { $0.mlx && !omlx.ready ? "\($0.name) precisa do motor oMLX. Instale em Motores, logo abaixo" : "Desligado. Modelo escolhido: \($0.name)" } ?? "Escolha ou baixe um modelo para começar"
        case .starting(let s): return s
        case .on: return "\(cluster.model?.name ?? "") em \(cluster.parts.count) \(cluster.parts.count == 1 ? "Mac" : "Macs")\(cluster.model?.mlx == true ? ", no oMLX" : ""): \(cluster.parts.map { $0.name + ($0.route.map { " (\($0.name))" } ?? "") }.joined(separator: ", "))" + (cluster.pace.map { ". Escrita: \($0.short)" } ?? "")
        case .failed(let s): return s
        }
    }
    private var statusColor: Color { switch cluster.state { case .on: return AppTheme.gpuDevice; case .failed: return AppTheme.thermalOrange; default: return AppTheme.textSecondary } }

    // MARK: - Modelos

    private var mine: some View {
        TaskCard("Meus modelos") {
            if models.list.isEmpty { TaskNote("Nenhum modelo encontrado neste Mac. Baixe um logo abaixo ou escolha uma pasta com modelos GGUF ou MLX.", AppTheme.textSecondary) }
            ForEach(models.list) { m in
                Button { picked = m.id } label: {
                    HStack(spacing: 10) {
                        Image(systemName: model == m ? "largecircle.fill.circle" : "circle").foregroundStyle(model == m ? AppTheme.cpuPerf : AppTheme.textMuted)
                        VStack(alignment: .leading, spacing: 2) { HStack(spacing: 6) { Text(m.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle); if m.mlx { Self.tag } }; Text(m.file.deletingLastPathComponent().path.replacingOccurrences(of: NSHomeDirectory(), with: "~")).font(.system(size: 10.5)).foregroundStyle(AppTheme.textMuted).lineLimit(1).truncationMode(.middle) }
                        Spacer(); fit(AICluster.need(m, context: cluster.context), split: m.mlx ? (m.splits ? AICluster.need(split: m, context: cluster.context) : nil) : AICluster.need(m, context: cluster.context), mlx: m.mlx); Text(Formatters.gb(m.bytes)).monospacedDigit().foregroundStyle(AppTheme.textSecondary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).contextMenu { Button("Mostrar no Finder") { NSWorkspace.shared.activateFileViewerSelecting([m.file]) }; if m.ours { Button("Mover para a Lixeira", role: .destructive) { models.remove(m) }.disabled(cluster.model == m && cluster.isBusy) } }
            }
            HStack(spacing: 14) {
                Button("Escolher pasta de modelos") { pickFolder() }
                Picker("Conversa máxima", selection: $cluster.context) { Text("curta").tag(8192); Text("média").tag(16384); Text("longa").tag(32768); Text("muito longa").tag(65536) }.fixedSize()
                Picker("Macs", selection: $cluster.useAll) { Text("automático").tag(false); Text("todos os marcados").tag(true) }.fixedSize()
            }.disabled(cluster.isBusy)
            Toggle("Deixar os Macs do cluster e o iPhone conversarem com o modelo ligado aqui", isOn: $shares).toggleStyle(.checkbox)
            Toggle("Mostrar as conversas do IA Chat em todos os aparelhos autorizados, e continuar em qualquer um", isOn: $talks).toggleStyle(.checkbox)
            Toggle("Deixar outro aparelho autorizar comandos de terminal que rodam neste Mac", isOn: $farShell).toggleStyle(.checkbox).disabled(!talks)
            TaskNote("Juntar Macs soma memória, para rodar modelos maiores. Não deixa mais rápido um modelo que já cabe em um Mac só; por isso, no automático, o app usa só os necessários. A opção todos os marcados usa cada Mac que você escolheu acima, com resposta mais lenta. Em conversas divididas, modelos do tipo MoE (nome com A3B, por exemplo) respondem bem mais rápido. Modelos MLX das famílias Qwen4 e Qwen3.5 podem ser divididos em dois Macs; os outros rodam em um só. Na primeira vez, o app instala o oMLX e copia o modelo para o segundo Mac.", AppTheme.textSecondary)
        }
    }

    @ViewBuilder private func fit(_ need: Int64, split: Int64?, mlx: Bool) -> some View {
        let one = need <= alone, all = split.map { $0 <= (mlx ? pair : capacity) } ?? false
        Text(one ? "Cabe neste Mac" : all ? (mlx ? "Usa dois Macs" : "Usa o cluster") : split == nil ? "Não cabe neste Mac" : "Precisa de mais Macs").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(one ? AppTheme.gpuDevice : all ? AppTheme.cpuPerf : AppTheme.thermalOrange)
            .padding(.horizontal, 7).padding(.vertical, 2.5).background((one ? AppTheme.gpuDevice : all ? AppTheme.cpuPerf : AppTheme.thermalOrange).opacity(0.13)).clipShape(Capsule()).fixedSize()
    }

    private var online: some View {
        TaskCard("Baixar da internet") {
            if let d = models.downloading {
                VStack(alignment: .leading, spacing: 5) {
                    HStack { Text("\(models.stage) \(d.name)").fontWeight(.medium).foregroundStyle(AppTheme.textPrimary); Spacer(); Text("\(Formatters.gb(models.received)) de \(Formatters.gb(d.bytes))\(models.speed > 0 && d.bytes > 0 ? ", falta \(TasksView.time(Double(d.bytes - models.received) / models.speed))" : "")").monospacedDigit().foregroundStyle(AppTheme.textSecondary); Button("Pausar") { models.cancelDownload() } }
                    ProgressView(value: min(1, Double(models.received) / Double(max(1, d.bytes)))).tint(AppTheme.cpuPerf)
                    HStack(spacing: 6) { Text("De"); Link(d.page.absoluteString.replacingOccurrences(of: "https://", with: ""), destination: d.page).foregroundStyle(AppTheme.cpuPerf).lineLimit(1).truncationMode(.middle); if models.speed > 0 { Text("a \(String(format: "%.0f", locale: Locale(identifier: "pt_BR"), models.speed / 1e6)) MB/s") } }
                    HStack(spacing: 6) { Text("Para \(short(d.folder))").lineLimit(1).truncationMode(.middle).textSelection(.enabled); Spacer(); Button("Mostrar no Finder") { NSWorkspace.shared.activateFileViewerSelecting([d.folder]) }.buttonStyle(.link) }
                }.font(.system(size: 12)).foregroundStyle(AppTheme.textSecondary).padding(12).background(Color.white.opacity(0.04)).clipShape(RoundedRectangle(cornerRadius: 10))
            }
            if let e = models.error { TaskNote(e, AppTheme.thermalOrange) }
            if let r = models.ready, models.downloading == nil { HStack { Label("\(r.name) está pronto em Meus modelos", systemImage: "checkmark.circle.fill").foregroundStyle(AppTheme.gpuDevice); Spacer(); Button("Mostrar no Finder") { NSWorkspace.shared.activateFileViewerSelecting([r.folder]) } } }
            HStack { TextField("Procure pelo nome ou cole um link da Hugging Face", text: $query).textFieldStyle(.roundedBorder).onSubmit { find() }; Picker("Formato", selection: $wantsMLX) { Text("GGUF").tag(false); Text("MLX").tag(true) }.pickerStyle(.segmented).labelsHidden().fixedSize().help("GGUF pode ser dividido entre os Macs. MLX usa o oMLX, em um Mac ou, no Qwen4 e no Qwen3.5, em dois."); Button("Procurar") { find() }.disabled(query.isEmpty || models.searching); if models.searching { ProgressView().controlSize(.small) } }
            if let n = models.searchNote { TaskNote(n, AppTheme.textSecondary) }
            ForEach(repos, id: \.self) { r in
                HStack(spacing: 8) { Link(r, destination: URL(string: "https://huggingface.co/" + r)!).foregroundStyle(AppTheme.cpuPerf).font(.system(size: 12, weight: .semibold)).lineLimit(1); if let n = models.counts[r], n > 0 { Text("\(n.formatted(.number.notation(.compactName).locale(Locale(identifier: "pt_BR")))) downloads").font(.system(size: 11)).foregroundStyle(AppTheme.textMuted) } }.padding(.top, 4)
                ForEach(models.found.filter { $0.repo == r }) { offer($0) }
            }
            ForEach([AIOffer.coding, AIOffer.general, AIOffer.single], id: \.self) { use in
                Text(use).fontWeight(.semibold).foregroundStyle(AppTheme.textSecondary).padding(.top, 4)
                ForEach(AIOffer.picks.filter { $0.use == use }) { offer($0) }
            }
            Divider()
            HStack(spacing: 8) { Text("Os downloads ficam em \(short(AIFiles.models))").font(.system(size: 11)).foregroundStyle(AppTheme.textSecondary).lineLimit(1).truncationMode(.middle).textSelection(.enabled); Spacer(); Button("Abrir a pasta") { AIFiles.make(AIFiles.models); NSWorkspace.shared.open(AIFiles.models) } }
            TaskNote("Os modelos vêm da Hugging Face, um site público. O app confere se o arquivo chegou igual ao original e roda o modelo isolado, sem internet e sem acesso às suas pastas.", AppTheme.textSecondary)
        }
    }
    private var repos: [String] { models.found.map(\.repo).reduce(into: []) { if !$0.contains($1) { $0.append($1) } } }
    private func short(_ u: URL) -> String { u.path.replacingOccurrences(of: NSHomeDirectory(), with: "~") }
    private func find() { models.search(query, limit: wantsMLX ? max(pair, alone) : max(capacity, alone), mlx: wantsMLX) }

    private func fitOffer(_ o: AIOffer) -> some View {
        let whole = o.mlx ? AICluster.need(mlx: o.bytes, talk: o.talk, context: cluster.context) : AICluster.need(bytes: o.bytes, onDisk: o.repo.lowercased().contains("qwen4"), talk: o.talk, context: cluster.context)
        return fit(whole, split: !o.mlx ? whole : o.splits ? AICluster.need(split: AIModel(file: URL(fileURLWithPath: "/config.json"), name: "", bytes: o.inMemory, arch: "", talk: o.talk), context: cluster.context) : nil, mlx: o.mlx)
    }
    private func offer(_ o: AIOffer) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) { Text(o.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle); if o.mlx { Self.tag } }
                if !o.note.isEmpty { HStack(spacing: 6) { Text(o.note).foregroundStyle(AppTheme.textSecondary); Link("Ver página", destination: o.page).foregroundStyle(AppTheme.cpuPerf).help(o.page.absoluteString) }.font(.system(size: 11)).lineLimit(1) }
            }
            Spacer()
            if o.bytes > 0 { fitOffer(o); Text(Formatters.gb(o.bytes)).monospacedDigit().foregroundStyle(AppTheme.textSecondary) }
            if models.list.contains(where: { $0.name == o.stem }) { Label("Baixado", systemImage: "checkmark").foregroundStyle(AppTheme.gpuDevice) }
            else { Button("Baixar") { models.download(o) }.disabled(models.downloading != nil) }
        }.contextMenu { Button("Copiar o link") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(o.page.absoluteString, forType: .string) } }
    }
    private static var tag: some View { Text("oMLX").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(AppTheme.memoryPurple).padding(.horizontal, 5).padding(.vertical, 1.5).background(AppTheme.memoryPurple.opacity(0.15)).clipShape(Capsule()).fixedSize() }
    private func pickFolder() { let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = true; p.allowedContentTypes = [UTType(filenameExtension: "gguf") ?? .data, .folder]; if p.runModal() == .OK, let u = p.url { models.add(u) } }
}

/// Os dois motores. O app escolhe pelo formato do modelo.
struct EnginesCard: View {
    @ObservedObject var engine: OMLX
    @ObservedObject var cluster: AICluster
    private var using: Bool { cluster.isBusy && cluster.model?.mlx == true }

    var body: some View {
        TaskCard("Motores") {
            row("llama.cpp", "Modelos GGUF, em um Mac ou divididos entre vários. Já vem com o app.") { Label("Instalado", systemImage: "checkmark").foregroundStyle(AppTheme.gpuDevice) }
            Divider()
            row("oMLX", "Modelos MLX, em um Mac ou divididos em dois. É o mais rápido para escrever.") {
                switch engine.stage {
                case .downloading(let p): ProgressView(value: p).frame(width: 110); Text("\(Int(p * 100))%").monospacedDigit().foregroundStyle(AppTheme.textSecondary); Button("Pausar") { engine.cancel() }
                case .checking: ProgressView().controlSize(.small); Text("Conferindo").foregroundStyle(AppTheme.textSecondary)
                case .opening: ProgressView().controlSize(.small); Text("Instalando").foregroundStyle(AppTheme.textSecondary)
                default:
                    if engine.ready { Label("Instalado", systemImage: "checkmark").foregroundStyle(AppTheme.gpuDevice); Button("Remover") { engine.remove() }.disabled(using) }
                    else if let p = OMLX.package { Button("Instalar (\(p.bytes / 1_000_000) MB)") { engine.install() } } else { Text("Precisa do macOS 15").foregroundStyle(AppTheme.textMuted) }
                }
            }
            if case .failed(let s) = engine.stage { TaskNote(s, AppTheme.thermalOrange) }
            if engine.ready, engine.kept > 1_000_000 {
                HStack { Text("Leituras guardadas no disco: \(Formatters.gb(engine.kept))").foregroundStyle(AppTheme.textSecondary); Spacer(); Button("Apagar") { engine.forget() }.disabled(using) }
            }
            HStack(spacing: 4) { Text("O app escolhe o motor pelo formato do modelo."); Link("Página do oMLX", destination: OMLX.home).foregroundStyle(AppTheme.cpuPerf) }.font(.system(size: 11.5)).foregroundStyle(AppTheme.textSecondary)
            if engine.ready { TaskNote("Para voltar rápido a uma conversa, o oMLX guarda no disco deste Mac o que já leu dela, até 10 GB. Ocupa 1,7 GB instalado e roda isolado, sem internet.", AppTheme.textSecondary) }
        }.onChange(of: cluster.state) { _, s in if s == .off { engine.look() } }
    }
    private func row<V: View>(_ n: String, _ about: String, @ViewBuilder _ end: () -> V) -> some View {
        HStack(spacing: 10) { Image(systemName: "gearshape.2").foregroundStyle(AppTheme.cpuPerf); VStack(alignment: .leading, spacing: 2) { Text(n).fontWeight(.medium); Text(about).font(.system(size: 11)).foregroundStyle(AppTheme.textSecondary).fixedSize(horizontal: false, vertical: true) }; Spacer(); end() }
    }
}

/// Quanto de memória a IA pode usar em cada Mac: automático ou escolhido à mão.
struct MemoryCard: View {
    @ObservedObject var cluster: AICluster
    let ids: [String]
    var model: AIModel?
    /// Ligado: o que o motor pegou de verdade. Desligado: a previsão.
    private var shares: [String: Int64]? { cluster.isBusy ? (cluster.loads.isEmpty ? nil : cluster.loads) : model.flatMap { cluster.plan($0, ids) } }

    var body: some View {
        TaskCard("Memória para a IA em cada Mac") {
            if let model { summary(model) ; Divider() }
            row(TaskQueue.localID, cluster.peers.myName, free: AIFiles.room())
            ForEach(ids, id: \.self) { id in Divider(); row(id, cluster.peers.list.first { $0.id == id }?.name ?? "Mac", free: cluster.rooms[id]) }
            Divider()
            HStack { Text("Total para a IA").fontWeight(.semibold); Spacer(); Text(Formatters.gb(([TaskQueue.localID] + ids).compactMap { cluster.most($0) }.reduce(0, +))).fontWeight(.semibold).monospacedDigit() }
            TaskNote(cluster.isBusy ? "Para mudar, desligue o modelo." : "Automático: o app usa o mínimo de Macs e dá a parte maior ao mais forte, que responde mais rápido assim. Manual: a IA usa no máximo o valor escolhido. Cada Mac guarda \(Formatters.gb(AICluster.margin)) desse valor como folga.", AppTheme.textSecondary)
        }
    }

    @ViewBuilder private func summary(_ m: AIModel) -> some View {
        let s = shares, order = [TaskQueue.localID] + ids, total = s?.values.reduce(0, +) ?? 0, colors = [AppTheme.cpuPerf, AppTheme.gpuDevice, AppTheme.cpuSuper, AppTheme.netTeal]
        VStack(alignment: .leading, spacing: 8) {
            HStack { Text(cluster.isOn ? "\(m.name) ocupa agora" : "\(m.name) vai ocupar").fontWeight(.semibold).lineLimit(1).truncationMode(.middle); Spacer(); if total > 0 { Text(Formatters.gb(total)).fontWeight(.semibold).monospacedDigit() } }
            if let s, total > 0 {
                GeometryReader { g in HStack(spacing: 2) { ForEach(Array(order.enumerated()), id: \.element) { i, id in if let b = s[id] { RoundedRectangle(cornerRadius: 3).fill(colors[i % colors.count]).frame(width: max(4, (g.size.width - 6) * Double(b) / Double(total))) } } } }.frame(height: 10)
                HStack(spacing: 16) { ForEach(Array(order.enumerated()), id: \.element) { i, id in if let b = s[id] { HStack(spacing: 6) { Circle().fill(colors[i % colors.count]).frame(width: 8, height: 8); Text(name(id)).lineLimit(1); Text(Formatters.gb(b)).fontWeight(.semibold).monospacedDigit() } } } }.font(.system(size: 12))
                if !cluster.isOn { Text("Previsão com a conversa máxima escolhida. Quem não aparece não é necessário para este modelo.").font(.system(size: 11)).foregroundStyle(AppTheme.textMuted) }
            } else { Text(cluster.isBusy ? "Calculando a divisão" : "Não cabe na memória dos Macs que estão no ar.").font(.system(size: 12)).foregroundStyle(cluster.isBusy ? AppTheme.textSecondary : AppTheme.thermalOrange) }
        }
    }
    private func name(_ id: String) -> String { id == TaskQueue.localID ? cluster.peers.myName : cluster.peers.list.first { $0.id == id }?.name ?? "Mac" }

    @ViewBuilder private func row(_ id: String, _ name: String, free: Int64?) -> some View {
        let top = cluster.ceiling(id), manual = cluster.limits[id] != nil, now = cluster.most(id) ?? 0
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 10) {
                Image(systemName: "memorychip").foregroundStyle(AppTheme.cpuPerf)
                Text(name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Spacer()
                Text(top == nil ? "Fora do ar" : manual ? Formatters.gb(now) : "Até \(Formatters.gb(now))").monospacedDigit().foregroundStyle(manual ? AppTheme.textPrimary : AppTheme.textSecondary)
                Picker("Memória em \(name)", selection: Binding(get: { manual }, set: { on in cluster.limit(id, on ? Self.start(top: top ?? 0, free: free) : nil) })) { Text("Automático").tag(false); Text("Manual").tag(true) }.pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            if manual, let top, top > AICluster.least {
                Slider(value: Binding(get: { Double(now) / 1e9 }, set: { cluster.limit(id, Int64(($0 * 2).rounded() * 500_000_000)) }), in: Double(AICluster.least) / 1e9...Double(top) / 1e9) { Text("Memória em \(name)") } minimumValueLabel: { Text(Formatters.gb(AICluster.least)) } maximumValueLabel: { Text(Formatters.gb(top)) }
                    .labelsHidden().font(.system(size: 11)).foregroundStyle(AppTheme.textSecondary)
                if let free, now > free + 500_000_000 { TaskNote("Agora há \(Formatters.gb(free)) livres neste Mac. Acima disso ele pode ficar lento.", AppTheme.thermalOrange) }
            }
        }.disabled(cluster.isBusy || top == nil)
    }
    /// O manual começa no que está livre, em passos de meio GB.
    static func start(top: Int64, free: Int64?) -> Int64 { min(top, free ?? top) / 500_000_000 * 500_000_000 }
}
