import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Aba IA Cluster: os Macs, os modelos e os downloads.
struct AIView: View {
    var openChat: () -> Void = {}
    @ObservedObject var cluster = AICluster.shared
    @ObservedObject var models = AIModels.shared
    @ObservedObject var worker = TaskWorker.shared
    @ObservedObject var peers = TaskPeers.shared
    @AppStorage("MonitorMac.AIModel") private var picked = ""
    @AppStorage("MonitorMac.AIMembers") private var saved = ""
    @State private var query = ""

    private var members: Binding<Set<String>> { Binding(get: { Set(saved.split(separator: ",").map(String.init)) }, set: { saved = $0.sorted().joined(separator: ",") }) }
    private var model: AIModel? { models.list.first { $0.id == picked } ?? models.list.first }
    private var chosen: [String] { members.wrappedValue.filter { id in peers.list.contains { $0.id == id && $0.outboundSecret != nil } }.sorted() }
    private var capacity: Int64 { chosen.compactMap { cluster.memory[$0] }.reduce(AIFiles.gpuBytes - AICluster.margin) { $0 + $1 - AICluster.margin } }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView { VStack(alignment: .leading, spacing: 16) { if let p = worker.prompt { PromptCard(p: p) }; ClusterCard(chosen: members, forAI: true); mine; online }.padding(22) }
        }
        .onAppear { models.scan() }
        .onDrop(of: [.fileURL], isTargeted: nil) { items in for p in items { _ = p.loadObject(ofClass: URL.self) { u, _ in if let u { Task { @MainActor in models.add(u) } } } }; return true }
    }

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("IA Cluster").font(.system(size: 22, weight: .bold)).foregroundStyle(AppTheme.textPrimary)
                Text(status).font(.system(size: 12)).foregroundStyle(statusColor).lineLimit(3).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if case .starting = cluster.state { ProgressView().controlSize(.small) }
            if cluster.isOn { Button("Conversar", action: openChat).buttonStyle(.borderedProminent) }
            if cluster.isBusy { Button("Desligar") { cluster.stop() } }
            else { Button("Ligar") { if let m = model { cluster.start(m, with: chosen) } }.buttonStyle(.borderedProminent).tint(AppTheme.cpuPerf).disabled(model == nil || AIFiles.engineVersion == nil) }
        }.padding(.horizontal, 22).padding(.vertical, 14).background(AppTheme.bgCard)
    }
    private var status: String {
        switch cluster.state {
        case .off: return model.map { "Desligado. Modelo escolhido: \($0.name)" } ?? "Escolha ou baixe um modelo para começar"
        case .starting(let s): return s
        case .on: return "\(cluster.model?.name ?? "") em \(cluster.parts.count) \(cluster.parts.count == 1 ? "Mac" : "Macs"): \(cluster.parts.map { $0.name + ($0.route.map { " (\($0.name))" } ?? "") }.joined(separator: ", "))"
        case .failed(let s): return s
        }
    }
    private var statusColor: Color { switch cluster.state { case .on: return AppTheme.gpuDevice; case .failed: return AppTheme.thermalOrange; default: return AppTheme.textSecondary } }

    // MARK: - Modelos

    private var mine: some View {
        TaskCard("Meus modelos") {
            if models.list.isEmpty { TaskNote("Nenhum modelo encontrado neste Mac. Baixe um logo abaixo ou escolha uma pasta com arquivos .gguf.", AppTheme.textSecondary) }
            ForEach(models.list) { m in
                Button { picked = m.id } label: {
                    HStack(spacing: 10) {
                        Image(systemName: model == m ? "largecircle.fill.circle" : "circle").foregroundStyle(model == m ? AppTheme.cpuPerf : AppTheme.textMuted)
                        VStack(alignment: .leading, spacing: 2) { Text(m.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle); Text(m.file.deletingLastPathComponent().path.replacingOccurrences(of: NSHomeDirectory(), with: "~")).font(.system(size: 10.5)).foregroundStyle(AppTheme.textMuted).lineLimit(1).truncationMode(.middle) }
                        Spacer(); fit(AICluster.need(m, context: cluster.context)); Text(Formatters.gb(m.bytes)).monospacedDigit().foregroundStyle(AppTheme.textSecondary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).contextMenu { Button("Mostrar no Finder") { NSWorkspace.shared.activateFileViewerSelecting([m.file]) }; if m.ours { Button("Mover para a Lixeira", role: .destructive) { models.remove(m) }.disabled(cluster.model == m && cluster.isBusy) } }
            }
            HStack(spacing: 14) {
                Button("Escolher pasta de modelos") { pickFolder() }
                Picker("Conversa máxima", selection: $cluster.context) { Text("curta").tag(8192); Text("média").tag(16384); Text("longa").tag(32768); Text("muito longa").tag(65536) }.fixedSize()
                Toggle("Usar todos os Macs marcados, mesmo se couber em menos", isOn: $cluster.useAll).toggleStyle(.checkbox)
            }.disabled(cluster.isBusy)
            TaskNote("Juntar Macs soma memória, para rodar modelos maiores. Não deixa mais rápido um modelo que já cabe em um Mac só; por isso o app usa só os necessários. Em conversas divididas, modelos do tipo MoE (nome com A3B, por exemplo) respondem bem mais rápido.", AppTheme.textSecondary)
        }
    }

    @ViewBuilder private func fit(_ need: Int64) -> some View {
        let one = need <= AIFiles.gpuBytes - AICluster.margin, all = need <= capacity
        Text(one ? "Cabe neste Mac" : all ? "Usa o cluster" : "Precisa de mais Macs").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(one ? AppTheme.gpuDevice : all ? AppTheme.cpuPerf : AppTheme.thermalOrange)
            .padding(.horizontal, 7).padding(.vertical, 2.5).background((one ? AppTheme.gpuDevice : all ? AppTheme.cpuPerf : AppTheme.thermalOrange).opacity(0.13)).clipShape(Capsule()).fixedSize()
    }

    private var online: some View {
        TaskCard("Baixar da internet") {
            if let d = models.downloading {
                VStack(alignment: .leading, spacing: 5) {
                    HStack { Text("\(models.stage) \(d.name)").fontWeight(.medium); Spacer(); Text("\(Formatters.gb(models.received)) de \(Formatters.gb(d.bytes))\(models.speed > 0 && d.bytes > 0 ? ", falta \(TasksView.time(Double(d.bytes - models.received) / models.speed))" : "")").monospacedDigit().foregroundStyle(AppTheme.textSecondary); Button("Pausar") { models.cancelDownload() } }
                    ProgressView(value: min(1, Double(models.received) / Double(max(1, d.bytes)))).tint(AppTheme.cpuPerf)
                }
            }
            if let e = models.error { TaskNote(e, AppTheme.thermalOrange) }
            Text("Sugestões").foregroundStyle(AppTheme.textSecondary)
            ForEach(AIOffer.picks) { offer($0) }
            HStack { TextField("Procurar na Hugging Face, ex.: qwen coder", text: $query).textFieldStyle(.roundedBorder).onSubmit { find() }; Button("Procurar") { find() }.disabled(query.isEmpty || models.searching); if models.searching { ProgressView().controlSize(.small) } }
            if let n = models.searchNote { TaskNote(n, AppTheme.textSecondary) }
            ForEach(models.found) { offer($0) }
            TaskNote("Os modelos vêm da Hugging Face, um site público. O app confere se o arquivo chegou igual ao original e roda o modelo isolado, sem internet e sem acesso às suas pastas.", AppTheme.textSecondary)
        }
    }
    private func find() { models.search(query, limit: max(capacity, AIFiles.gpuBytes)) }

    private func offer(_ o: AIOffer) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) { Text(o.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle); Text(o.note.isEmpty ? o.repo : o.note).font(.system(size: 11)).foregroundStyle(AppTheme.textSecondary).lineLimit(1) }
            Spacer()
            if o.bytes > 0 { fit(AICluster.need(bytes: o.bytes, onDisk: o.repo.lowercased().contains("qwen4"), context: cluster.context)); Text(Formatters.gb(o.bytes)).monospacedDigit().foregroundStyle(AppTheme.textSecondary) }
            if models.list.contains(where: { $0.name == o.files[0].path.split(separator: "/").last.map { String($0).replacingOccurrences(of: #"-\d{5}-of-\d{5}\.gguf$|\.gguf$"#, with: "", options: .regularExpression) } }) { Label("Baixado", systemImage: "checkmark").foregroundStyle(AppTheme.gpuDevice) }
            else { Button("Baixar") { models.download(o) }.disabled(models.downloading != nil) }
        }
    }
    private func pickFolder() { let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = true; p.allowedContentTypes = [UTType(filenameExtension: "gguf") ?? .data, .folder]; if p.runModal() == .OK, let u = p.url { models.add(u) } }
}
