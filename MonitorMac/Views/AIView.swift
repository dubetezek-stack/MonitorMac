import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Aba IA Config: os Macs, os modelos e os downloads.
struct AIView: View {
    var openChat: () -> Void = {}
    @ObservedObject var cluster = AICluster.shared
    @ObservedObject var models = AIModels.shared
    @ObservedObject var omlx = OMLX.shared
    @ObservedObject var meta = MetaMotor.shared
    @ObservedObject var worker = TaskWorker.shared
    @ObservedObject var peers = TaskPeers.shared
    @ObservedObject var chat = ChatStore.shared
    @AppStorage("MonitorMac.AIModel") private var picked = ""
    @AppStorage("MonitorMac.AIMembers") private var saved = ""
    @AppStorage(AICluster.shareKey) private var shares = true
    @AppStorage(ChatSync.key) private var talks = true
    @AppStorage("MonitorMac.AIRemoteShell") private var farShell = false
    @ObservedObject var library = AILibrary.shared
    @State private var query = ""
    @State private var leaving: AIModel? // esperando a pessoa confirmar a desinstalação
    @State private var trouble: String?
    @State private var wantsMLX = false
    @AppStorage("MonitorMac.AIOrder") private var order = AISieve.Order.used // de Meus modelos
    @AppStorage("MonitorMac.AISpan") private var span = 0
    @AppStorage("MonitorMac.AIStoreOrder") private var storeOrder = AISieve.Order.used // de Baixar da internet: "mais usados" ali é mais baixados
    @AppStorage("MonitorMac.AIStoreSpan") private var storeSpan = 0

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
            ScrollView { VStack(alignment: .leading, spacing: 16) { if let p = worker.prompt { PromptCard(p: p) }; ClusterCard(chosen: members, forAI: true); MemoryCard(cluster: cluster, ids: chosen, model: cluster.isBusy ? cluster.model : model); mine; shelf; EnginesCard(engine: omlx, meta: meta, cluster: cluster); online }.padding(22) }
        }
        .onAppear { models.scan(); omlx.look(); meta.look() }
        .task { while !Task.isCancelled { await library.look(); try? await Task.sleep(for: .seconds(20)) } }
        .confirmationDialog("Desinstalar \(leaving?.name ?? "")?", isPresented: Binding(get: { leaving != nil }, set: { if !$0 { leaving = nil } }), presenting: leaving) { m in
            Button("Mover para a Lixeira", role: .destructive) { do { if cluster.resting?.id == m.id { cluster.stop() }; try models.remove(m); trouble = nil } catch { trouble = "Não consegui desinstalar \(m.name): \(error.localizedDescription)" } }
            Button("Cancelar", role: .cancel) {}
        } message: { m in Text("\(Formatters.gb(m.bytes)) vão para a Lixeira, e dá para recuperar de lá. O espaço no disco só volta quando você esvaziar a Lixeira.") }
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
            else { Button("Ligar") { if let m = model { cluster.start(m, with: chosen) } }.buttonStyle(.borderedProminent).tint(AppTheme.cpuPerf).disabled(model.map { !has($0) } ?? true) }
        }.padding(.horizontal, 22).padding(.vertical, 14).background(AppTheme.bgCard)
    }
    private var status: String {
        switch cluster.state {
        case .off: if let r = cluster.resting { return "\(r.name) está em descanso: a memória dos Macs está livre, e ele volta sozinho na próxima mensagem" }
            return model.map { $0.motor != .llama && !has($0) ? "\($0.name) precisa do motor \($0.motor == .meta ? "da Meta" : "oMLX"). \($0.motor == .meta && !MetaMotor.fits ? "Ele pede o macOS 26.2" : "Instale em Motores, logo abaixo")" : "Desligado. Modelo escolhido: \($0.name), no \($0.engine)" } ?? "Escolha ou baixe um modelo para começar"
        case .starting(let s): return s
        case .on: return "\(cluster.model?.name ?? "") em \(cluster.parts.count) \(cluster.parts.count == 1 ? "Mac" : "Macs")\(cluster.model.map { ", no \($0.engine)" } ?? ""): \(cluster.parts.map { $0.name + ($0.route.map { " (\($0.name))" } ?? "") }.joined(separator: ", "))" + (cluster.pace.map { ". Escrita: \($0.short)" } ?? "")
        case .failed(let s): return s
        }
    }
    private var statusColor: Color { switch cluster.state { case .on: return AppTheme.gpuDevice; case .failed: return AppTheme.thermalOrange; default: return AppTheme.textSecondary } }

    // MARK: - Modelos

    private var shown: [AIModel] { AISieve(order: order, months: span).apply(models.ranked(fits: cluster.alone)) { models.born($0)?.day } name: { $0.name } bytes: { $0.bytes } }
    private func shown(_ all: [AIOffer]) -> [AIOffer] { AISieve(order: storeOrder, months: storeSpan).apply(all) { models.born($0)?.day } name: { $0.name } bytes: { $0.bytes } }
    /// Ordem e data de lançamento. Diz quantos ficaram de fora, para ninguém achar que o modelo sumiu.
    private func sieve(_ order: Binding<AISieve.Order>, _ span: Binding<Int>, _ orders: [AISieve.Order], first: String = AISieve.Order.used.rawValue, hidden: Int) -> some View {
        HStack(spacing: 14) {
            Picker("Lançamento", selection: span) { ForEach(AISieve.spans, id: \.0) { Text($0.1).tag($0.0) } }.fixedSize()
            Picker("Ordem", selection: order) { ForEach(orders) { Text($0 == .used ? first : $0.rawValue).tag($0) } }.fixedSize()
            Spacer()
            if hidden > 0 { Text("\(hidden) fora desta data").font(.system(size: 11)).foregroundStyle(AppTheme.textSecondary); Button("Ver todos") { span.wrappedValue = 0 }.buttonStyle(.link).font(.system(size: 11)) }
        }.controlSize(.small)
    }

    private var mine: some View {
        TaskCard("Meus modelos") {
            if models.list.isEmpty { TaskNote("Nenhum modelo encontrado neste Mac. Baixe um logo abaixo ou escolha uma pasta com modelos GGUF ou MLX.", AppTheme.textSecondary) }
            if let trouble { TaskNote(trouble, AppTheme.thermalOrange) }
            if models.list.count > 1 { sieve($order, $span, AISieve.Order.allCases, hidden: models.list.count - shown.count) }
            ForEach(shown) { m in
                HStack(spacing: 12) { Button { picked = m.id } label: {
                    HStack(spacing: 10) {
                        Image(systemName: model == m ? "largecircle.fill.circle" : "circle").foregroundStyle(model == m ? AppTheme.cpuPerf : AppTheme.textMuted)
                        VStack(alignment: .leading, spacing: 2) { HStack(spacing: 6) { Text(m.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle); Self.tag(m.motor); if !m.size.isEmpty { Self.tag(m.size, AppTheme.textSecondary) }; if m.quick { Image(systemName: "bolt.fill").font(.system(size: 9.5)).foregroundStyle(AppTheme.cpuSuper).help("Acelerado: uma parte pequena adianta as próximas palavras e o modelo confere") } }; Text(m.home.map { "Em \($0.name). Ao ligar, o app copia para este Mac" } ?? short(m.file.deletingLastPathComponent())).font(.system(size: 10.5)).foregroundStyle(AppTheme.textMuted).lineLimit(1).truncationMode(.middle); Self.birth(models.born(m)) }
                        Spacer(); fit(AICluster.need(m, context: cluster.context), split: !m.splits ? nil : m.mlx ? AICluster.need(split: m, context: cluster.context) : AICluster.need(m, context: cluster.context), m.motor); Text(Formatters.gb(m.bytes)).monospacedDigit().foregroundStyle(AppTheme.textSecondary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                    if let o = AIDraft.offer(for: m), !models.downloads.contains(where: { $0.id == o.id }) { Button("Acelerar") { models.download(o) }.controlSize(.small).help("Baixa um arquivo de \(Formatters.gb(o.bytes)) que adianta as próximas palavras. A resposta é a mesma. Medido no Muse 1.5: uns 40% mais rápido em código, e pouca diferença em texto") }
                    if m.home == nil { Button { leaving = m } label: { Image(systemName: "trash").frame(width: 24, height: 24).contentShape(Rectangle()) }.buttonStyle(.plain).foregroundStyle(AppTheme.textMuted).disabled(inUse(m)).help(inUse(m) ? "Desligue o modelo antes de desinstalar" : "Desinstalar \(m.name)").accessibilityLabel("Desinstalar \(m.name)") }
                    else { Image(systemName: m.home?.id == AIHome.folder ? "externaldrive.connected.to.line.below" : "laptopcomputer.and.arrow.down").frame(width: 24).foregroundStyle(AppTheme.textMuted).help("Mora em \(m.home?.name ?? "")") }
                }.contextMenu {
                    if m.home == nil { Button("Mostrar no Finder") { NSWorkspace.shared.activateFileViewerSelecting([m.file]) }; if library.folder != nil { Button("Guardar na pasta da rede") { library.put(m) }.disabled(library.busy != nil) }; Button("Desinstalar", role: .destructive) { leaving = m }.disabled(inUse(m)) }
                }
            }
            HStack(spacing: 14) {
                Button("Escolher pasta de modelos") { pickFolder() }
                Picker("Conversa máxima", selection: $cluster.context) { Text("curta").tag(8192); Text("média").tag(16384); Text("longa").tag(32768); Text("muito longa").tag(65536) }.fixedSize()
                Picker("Macs", selection: $cluster.useAll) { Text("automático").tag(false); Text("todos os marcados").tag(true) }.fixedSize()
            }.disabled(cluster.isBusy)
            HStack(spacing: 10) {
                Picker("Liberar a memória depois de", selection: $cluster.rest) { Text("5 min sem uso").tag(5); Text("10 min sem uso").tag(10); Text("30 min sem uso").tag(30); Text("1 hora sem uso").tag(60); Text("nunca").tag(0) }.fixedSize()
                Text(cluster.rest == 0 ? "O modelo ocupa a memória até você desligar" : "Ele volta sozinho na próxima mensagem. Em descanso, o Mac pode dormir").font(.system(size: 11.5)).foregroundStyle(AppTheme.textSecondary)
            }
            Toggle("Deixar os Macs do cluster e o iPhone conversarem com o modelo ligado aqui", isOn: $shares).toggleStyle(.checkbox)
            Toggle("Mostrar as conversas do IA Chat em todos os aparelhos autorizados, e continuar em qualquer um", isOn: $talks).toggleStyle(.checkbox)
            Toggle("Deixar outro aparelho autorizar comandos de terminal que rodam neste Mac", isOn: $farShell).toggleStyle(.checkbox).disabled(!talks).help("Com o modo Full ligado no IA Chat, os pedidos feitos do iPhone ou de outro Mac também rodam aqui sem perguntar.")
            ForEach(peers.list.filter { chat.right($0.id) > .mac }) { p in let all = chat.right(p.id) == .full
                HStack(spacing: 8) { Image(systemName: all ? "bolt.fill" : "iphone").foregroundStyle(all ? AppTheme.thermalOrange : AppTheme.cpuPerf); Text(all ? "\(p.name) está no modo Full: o que for pedido dele roda neste Mac sem perguntar" : "\(p.name) pode autorizar comandos neste Mac, um por um").fixedSize(horizontal: false, vertical: true); Spacer(); Button("Desligar") { try? chat.grant(phone: p.id, .mac) } }
            }
            TaskNote("Juntar Macs soma memória, para rodar modelos maiores. Não deixa mais rápido um modelo que já cabe em um Mac só; por isso, no automático, o app usa só os necessários. A opção todos os marcados usa cada Mac que você escolheu acima, com resposta mais lenta. Em conversas divididas, modelos do tipo MoE (nome com A3B, por exemplo) respondem bem mais rápido. Modelos MLX das famílias Qwen4 e Qwen3.5 podem ser divididos em dois Macs; os outros rodam em um só. Na primeira vez, o app instala o oMLX e copia o modelo para o segundo Mac.", AppTheme.textSecondary)
        }
    }

    private func inUse(_ m: AIModel) -> Bool { cluster.isBusy && cluster.model?.id == m.id }

    /// De onde vêm os modelos que não estão neste Mac.
    private var shelf: some View {
        TaskCard("Biblioteca na rede") {
            HStack(spacing: 10) {
                Image(systemName: "externaldrive.connected.to.line.below").foregroundStyle(AppTheme.cpuPerf)
                Text(library.folder.map { "Pasta da rede: \(short($0))" } ?? "Nenhuma pasta da rede escolhida").lineLimit(1).truncationMode(.middle).textSelection(.enabled); Spacer()
                if let f = library.folder { Button("Abrir") { NSWorkspace.shared.open(f) }; Button("Tirar") { library.choose(nil) } }
                Button(library.folder == nil ? "Escolher pasta" : "Trocar") { pickShelf() }
            }
            if let b = library.busy { HStack { ProgressView().controlSize(.small); Text(b).monospacedDigit().foregroundStyle(AppTheme.textSecondary); Spacer(); Button("Parar") { library.stop() } } }
            if let p = library.problem { TaskNote(p, AppTheme.thermalOrange) }
            Toggle("Juntar os modelos de todos os Macs do cluster: cada um vê e copia os dos outros", isOn: $library.joins).toggleStyle(.checkbox)
            TaskNote("Ao ligar um modelo que está na rede, o app copia para este Mac e abre a cópia. Das próximas vezes ele abre direto do disco daqui, bem mais rápido. Faltando espaço, o app apaga as cópias usadas há mais tempo; os originais, nunca. Para mandar um modelo daqui para a pasta da rede, clique nele com o botão direito.", AppTheme.textSecondary)
        }
    }
    private func pickShelf() { let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true; p.prompt = "Usar esta pasta"; p.message = "Escolha a pasta da rede onde ficam os modelos: num servidor, num disco ligado ao roteador ou numa pasta compartilhada de outro Mac"; if p.runModal() == .OK, let u = p.url { library.choose(u) } }

    @ViewBuilder private func fit(_ need: Int64, split: Int64?, _ motor: AIMotor) -> some View {
        let mlx = motor == .mlx, one = need <= (cluster.most(TaskQueue.localID) ?? 0) - AICluster.margin(motor), all = split.map { $0 <= (mlx ? pair : capacity) } ?? false
        Text(one ? "Cabe neste Mac" : all ? (mlx ? "Usa dois Macs" : "Usa o cluster") : split == nil ? "Não cabe neste Mac" : "Precisa de mais Macs").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(one ? AppTheme.gpuDevice : all ? AppTheme.cpuPerf : AppTheme.thermalOrange)
            .padding(.horizontal, 7).padding(.vertical, 2.5).background((one ? AppTheme.gpuDevice : all ? AppTheme.cpuPerf : AppTheme.thermalOrange).opacity(0.13)).clipShape(Capsule()).fixedSize()
    }

    private var online: some View {
        TaskCard("Baixar da internet") {
            ForEach(models.downloads) { download($0) }
            if models.downloads.filter(\.isActive).count > AIModels.together { TaskNote("Baixam \(AIModels.together) por vez. Os outros começam sozinhos, na ordem.", AppTheme.textSecondary) }
            ForEach(models.ready) { r in HStack { Label(AIDraft.store.contains { $0.offer.id == r.id } ? "\(r.name) está pronto. Vale na próxima vez que o modelo ligar" : "\(r.name) está pronto em Meus modelos", systemImage: "checkmark.circle.fill").foregroundStyle(AppTheme.gpuDevice); Spacer(); Button("Mostrar no Finder") { NSWorkspace.shared.activateFileViewerSelecting([r.folder]) } } }
            HStack { TextField("Procure pelo nome ou cole um link da Hugging Face", text: $query).textFieldStyle(.roundedBorder).onSubmit { find() }; Picker("Formato", selection: $wantsMLX) { Text("GGUF").tag(false); Text("MLX").tag(true) }.pickerStyle(.segmented).labelsHidden().fixedSize().help("GGUF pode ser dividido entre os Macs. MLX usa o oMLX, em um Mac ou, no Qwen4 e no Qwen3.5, em dois."); Button("Procurar") { find() }.disabled(query.isEmpty || models.searching); if models.searching { ProgressView().controlSize(.small) } }
            if let n = models.searchNote { TaskNote(n, AppTheme.textSecondary) }
            sieve($storeOrder, $storeSpan, AISieve.Order.allCases, first: "Mais baixados", hidden: models.found.count + AIOffer.picks.count - shown(models.found).count - shown(AIOffer.picks).count).onChange(of: storeSpan) { again() }.onChange(of: storeOrder) { again() }
            ForEach(repos, id: \.self) { r in
                HStack(spacing: 8) { Link(r, destination: URL(string: "https://huggingface.co/" + r)!).foregroundStyle(AppTheme.cpuPerf).font(.system(size: 12, weight: .semibold)).lineLimit(1); if let n = models.counts[r], n > 0 { Text("\(n.formatted(.number.notation(.compactName).locale(Locale(identifier: "pt_BR")))) downloads").font(.system(size: 11)).foregroundStyle(AppTheme.textMuted) } }.padding(.top, 4)
                ForEach(shown(models.found).filter { $0.repo == r }) { offer($0) }
            }
            ForEach([AIOffer.coding, AIOffer.general, AIOffer.single, AIOffer.meta], id: \.self) { use in
                let list = shown(AIOffer.picks).filter { $0.use == use }
                if !list.isEmpty { Text(use).fontWeight(.semibold).foregroundStyle(AppTheme.textSecondary).padding(.top, 4); ForEach(list) { offer($0) } }
            }
            Divider()
            HStack(spacing: 8) { Text("Os downloads ficam em \(short(AIFiles.models))").font(.system(size: 11)).foregroundStyle(AppTheme.textSecondary).lineLimit(1).truncationMode(.middle).textSelection(.enabled); Spacer(); Button("Abrir a pasta") { AIFiles.make(AIFiles.models); NSWorkspace.shared.open(AIFiles.models) } }
            TaskNote("Os modelos vêm da Hugging Face, um site público. O app confere se o arquivo chegou igual ao original e roda o modelo isolado, sem internet e sem acesso às suas pastas.", AppTheme.textSecondary)
        }
    }
    private func download(_ d: AIDownload) -> some View {
        let o = d.offer
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text(title(d)).fontWeight(.medium).foregroundStyle(AppTheme.textPrimary).lineLimit(1).truncationMode(.middle); Spacer()
                Text("\(Formatters.gb(d.received)) de \(Formatters.gb(o.bytes))\(d.stage == .running && d.speed > 0 ? ", falta \(TasksView.time(Double(max(0, o.bytes - d.received)) / d.speed))" : "")").monospacedDigit().fixedSize()
                if d.isActive { Button("Pausar") { models.pause(d.id) } } else { Button("Continuar") { models.download(o) }; Button("Apagar") { models.discard(d.id) }.help("Tira da lista e apaga o que já tinha vindo") }
            }
            ProgressView(value: d.part).tint(d.isActive ? AppTheme.cpuPerf : AppTheme.textMuted)
            if case .failed(let e) = d.stage { Text("Parou: \(e). Continuar retoma de onde estava.").foregroundStyle(AppTheme.thermalOrange).fixedSize(horizontal: false, vertical: true) }
            HStack(spacing: 6) { Text("De"); Link(o.page.absoluteString.replacingOccurrences(of: "https://", with: ""), destination: o.page).foregroundStyle(AppTheme.cpuPerf).lineLimit(1).truncationMode(.middle); if d.stage == .running, d.speed > 0 { Text("a \(String(format: "%.0f", locale: Locale(identifier: "pt_BR"), d.speed / 1e6)) MB/s").fixedSize() }; Spacer(); Button("Mostrar no Finder") { NSWorkspace.shared.activateFileViewerSelecting([o.folder]) }.buttonStyle(.link).help(short(o.folder)) }
        }.font(.system(size: 12)).foregroundStyle(AppTheme.textSecondary).padding(12).background(Color.white.opacity(0.04)).clipShape(RoundedRectangle(cornerRadius: 10))
    }
    private func title(_ d: AIDownload) -> String { switch d.stage { case .waiting: return "Na fila: \(d.offer.name)"; case .running: return "Baixando \(d.offer.name)"; case .checking: return "Conferindo \(d.offer.name)"; case .paused: return "Pausado: \(d.offer.name)"; case .failed: return d.offer.name } }
    private var repos: [String] { shown(models.found).map(\.repo).reduce(into: []) { if !$0.contains($1) { $0.append($1) } } }
    private func short(_ u: URL) -> String { u.path.replacingOccurrences(of: NSHomeDirectory(), with: "~") }
    private func find() { models.search(query, limit: wantsMLX ? max(pair, alone) : max(capacity, alone), mlx: wantsMLX, sieve: AISieve(order: storeOrder, months: storeSpan)) }
    private func again() { if !query.isEmpty, !models.found.isEmpty || models.searchNote != nil { find() } } // mudou a data ou a ordem com uma busca na tela

    private func fitOffer(_ o: AIOffer) -> some View {
        let whole = o.motor == .meta ? AICluster.need(meta: o.bytes, talk: o.talk, context: cluster.context) : o.mlx ? AICluster.need(mlx: o.bytes, talk: o.talk, context: cluster.context) : AICluster.need(bytes: o.bytes, onDisk: o.repo.lowercased().contains("qwen4"), talk: o.talk, context: cluster.context)
        return fit(whole, split: !o.splits ? nil : !o.mlx ? whole : AICluster.need(split: AIModel(file: URL(fileURLWithPath: "/config.json"), name: "", bytes: o.inMemory, arch: "", talk: o.talk), context: cluster.context), o.motor)
    }
    private func offer(_ o: AIOffer) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) { Text(o.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle); Self.tag(o.motor) }
                if !o.note.isEmpty { HStack(spacing: 6) { Text(o.note).foregroundStyle(AppTheme.textSecondary); Link("Ver página", destination: o.page).foregroundStyle(AppTheme.cpuPerf).help(o.page.absoluteString) }.font(.system(size: 11)).lineLimit(1) }
                Self.birth(models.born(o))
            }
            Spacer()
            if o.bytes > 0 { fitOffer(o); Text(Formatters.gb(o.bytes)).monospacedDigit().foregroundStyle(AppTheme.textSecondary) }
            if models.has(o) { Label("Baixado", systemImage: "checkmark").foregroundStyle(AppTheme.gpuDevice) }
            else if let d = models.downloads.first(where: { $0.id == o.id }) { Text(d.stage == .waiting ? "Na fila" : d.isActive ? "\(Int(d.part * 100))%" : "Pausado").monospacedDigit().foregroundStyle(AppTheme.cpuPerf) }
            else { Button("Baixar") { models.download(o) } }
        }.contextMenu { Button("Copiar o link") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(o.page.absoluteString, forType: .string) } }
    }
    @ViewBuilder private static func birth(_ b: AIBorn?) -> some View { if let b { Text(b.text).font(.system(size: 10.5)).foregroundStyle(AppTheme.textSecondary).lineLimit(1) } }
    private static func tag(_ m: AIMotor) -> some View { tag(m.rawValue, m == .mlx ? AppTheme.memoryPurple : m == .meta ? AppTheme.gpuDevice : AppTheme.cpuPerf).help(m == .meta ? "Motor da Meta" : "Motor \(m.rawValue)") }
    /// O motor deste modelo está instalado?
    private func has(_ m: AIModel) -> Bool { switch m.motor { case .llama: return AIFiles.engineVersion != nil; case .mlx: return omlx.ready; case .meta: return meta.ready && MetaMotor.fits } }
    private static func tag(_ t: String, _ c: Color) -> some View { Text(t).font(.system(size: 9.5, weight: .semibold)).foregroundStyle(c).padding(.horizontal, 5).padding(.vertical, 1.5).background(c.opacity(0.15)).clipShape(Capsule()).fixedSize() }
    private func pickFolder() { let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = true; p.allowedContentTypes = [UTType(filenameExtension: "gguf") ?? .data, .folder]; if p.runModal() == .OK, let u = p.url { models.add(u) } }
}

/// Os motores. O app escolhe pelo formato do modelo.
struct EnginesCard: View {
    @ObservedObject var engine: OMLX
    @ObservedObject var meta: MetaMotor
    @ObservedObject var cluster: AICluster
    private var using: Bool { cluster.isBusy && cluster.model?.mlx == true }
    @State private var told: Int64 = 0
    private func measure() { Task { told = await Task.detached { AIFiles.size(AIFiles.told) }.value } }

    var body: some View {
        TaskCard("Motores") {
            row("llama.cpp", "Modelos GGUF, em um Mac ou divididos entre vários. Já vem com o app.") { Label("Instalado", systemImage: "checkmark").foregroundStyle(AppTheme.gpuDevice) }
            if told > 1_000_000 { HStack { Text("Conversas guardadas no disco: \(Formatters.gb(told))").foregroundStyle(AppTheme.textSecondary); Spacer(); Button("Apagar") { try? FileManager.default.removeItem(at: AIFiles.told); told = 0 }.disabled(cluster.isBusy).help("São os textos já lidos pelo modelo. Sem eles, a próxima resposta de cada conversa demora mais para começar") } }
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
            Divider()
            row("Meta", "Só o Muse 1.5 30B no formato da Meta, em um Mac. Lê textos longos mais rápido que o llama.cpp.") {
                switch meta.stage {
                case .downloading(let p): ProgressView(value: p).frame(width: 110); Text("\(Int(p * 100))%").monospacedDigit().foregroundStyle(AppTheme.textSecondary); Button("Pausar") { meta.cancel() }
                case .checking, .opening: ProgressView().controlSize(.small); Text("Instalando").foregroundStyle(AppTheme.textSecondary)
                default:
                    if meta.ready { Label("Instalado", systemImage: "checkmark").foregroundStyle(AppTheme.gpuDevice); Button("Remover") { meta.remove() }.disabled(cluster.isBusy && cluster.model?.motor == .meta) }
                    else if MetaMotor.fits { Button("Instalar (\(MetaMotor.bytes / 1_000_000) MB)") { meta.install() }.disabled(MetaMotor.pieces.isEmpty) } else { Text("Precisa do macOS 26.2").foregroundStyle(AppTheme.textMuted) }
                }
            }
            if case .failed(let s) = meta.stage { TaskNote(s, AppTheme.thermalOrange) }
            HStack(spacing: 4) { Text("O app escolhe o motor pelo formato do modelo."); Link("Página do oMLX", destination: OMLX.home).foregroundStyle(AppTheme.cpuPerf); Link("Página do motor da Meta", destination: MetaMotor.home).foregroundStyle(AppTheme.cpuPerf) }.font(.system(size: 11.5)).foregroundStyle(AppTheme.textSecondary)
            TaskNote("Para voltar rápido a uma conversa, o llama.cpp e o oMLX guardam no disco deste Mac o que já leram dela, até 10 GB, e só você tem acesso. O da Meta guarda só na memória, enquanto está ligado.\(engine.ready ? " O oMLX ocupa 1,7 GB instalado e roda isolado, sem internet." : "")", AppTheme.textSecondary)
        }.onChange(of: cluster.state) { _, s in if s == .off { engine.look(); measure() } }.onAppear(perform: measure)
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
