import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Aba IA: a conversa. Se o modelo estiver desligado, a primeira mensagem já liga.
struct AIChatView: View {
    @ObservedObject var cluster = AICluster.shared
    @ObservedObject var models = AIModels.shared
    @ObservedObject var peers = TaskPeers.shared
    @ObservedObject var chat = ChatStore.shared
    @ObservedObject var remote = RemoteAI.shared
    var openCluster: () -> Void = {}
    @AppStorage("MonitorMac.AIModel") private var picked = ""
    @AppStorage("MonitorMac.AIMembers") private var saved = ""
    @AppStorage("MonitorMac.AIHistory") private var showHistory = true
    @State private var text = ""
    @State private var file: (name: String, text: String)?
    @State private var note: String?
    @FocusState private var typing: Bool

    private var model: AIModel? { cluster.isBusy ? cluster.model : models.list.first { $0.id == picked } ?? models.list.first { alone($0) } ?? models.list.first }
    private func alone(_ m: AIModel) -> Bool { AICluster.need(m, context: cluster.context) <= (cluster.most(TaskQueue.localID) ?? 0) - AICluster.margin }
    private var messages: [ChatMessage] { chat.conversation?.messages ?? [] }

    var body: some View {
        HStack(spacing: 0) {
            if showHistory && !chat.all.isEmpty { history.frame(width: 196); Rectangle().fill(AppTheme.borderHairline).frame(width: 1) }
            VStack(spacing: 0) {
                top
                if messages.isEmpty { welcome } else { talk }
                composer
            }
        }
        .foregroundStyle(AppTheme.textPrimary)
        .onAppear { models.scan(); typing = true }
        .task { TaskBrowser.shared.start(); while !Task.isCancelled { if !cluster.isBusy { await remote.refresh() }; try? await Task.sleep(for: .seconds(4)) } }
        .onDrop(of: [.fileURL], isTargeted: nil) { items in for p in items { _ = p.loadObject(ofClass: URL.self) { u, _ in if let u { Task { @MainActor in attach(u) } } } }; return true }
    }

    // MARK: - Partes

    private var top: some View {
        HStack(spacing: 10) {
            if !chat.all.isEmpty { Button { showHistory.toggle() } label: { Image(systemName: "sidebar.left") }.buttonStyle(.borderless).help("Mostrar ou esconder as conversas").accessibilityLabel("Mostrar ou esconder as conversas") }
            Text(chat.conversation?.title ?? "Conversa nova").font(.system(size: 13, weight: .semibold)).lineLimit(1)
            Spacer()
            Button { chat.new(); typing = true } label: { Label("Conversa nova", systemImage: "square.and.pencil") }.disabled(messages.isEmpty)
        }.padding(.horizontal, 18).frame(height: 46).overlay(alignment: .bottom) { Rectangle().fill(AppTheme.borderHairline).frame(height: 1) }
    }

    private var history: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                Text("Conversas").font(.system(size: 11, weight: .semibold)).foregroundStyle(AppTheme.textMuted).padding(.horizontal, 10).padding(.top, 15).padding(.bottom, 6)
                ForEach(chat.all.prefix(80)) { c in
                    Button { chat.stop(); chat.current = c.id } label: {
                        VStack(alignment: .leading, spacing: 2) { Text(c.title).font(.system(size: 12.5, weight: chat.current == c.id ? .semibold : .regular)).lineLimit(1); Text(c.date.formatted(.relative(presentation: .named).locale(Locale(identifier: "pt_BR")))).font(.system(size: 10)).foregroundStyle(AppTheme.textMuted) }
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10).padding(.vertical, 7)
                            .background(chat.current == c.id ? AppTheme.cpuPerf.opacity(0.14) : .clear).clipShape(RoundedRectangle(cornerRadius: 8)).contentShape(Rectangle())
                    }.buttonStyle(.plain).contextMenu { Button("Apagar conversa", role: .destructive) { chat.remove(c.id) } }
                }
            }.padding(.horizontal, 8).padding(.bottom, 12)
        }.background(AppTheme.bgSidebar.opacity(0.6))
    }

    private static let ideas = [("curlybraces", "Explicar um código", "Explique este código passo a passo: "), ("checkmark.seal", "Revisar um texto", "Revise este texto e mostre o que mudou: "), ("envelope", "Escrever uma mensagem", "Escreva uma mensagem curta e educada para "), ("memorychip", "Ver como estão os Macs", "Como está a memória dos Macs e qual modelo está em uso?")]

    private var welcome: some View {
        ScrollView {
            VStack(spacing: 20) {
                Image(systemName: "point.3.filled.connected.trianglepath.dotted").font(.system(size: 30, weight: .medium)).foregroundStyle(.white).frame(width: 68, height: 68)
                    .background(LinearGradient(colors: [AppTheme.cpuPerf, AppTheme.gpuTiler], startPoint: .topLeading, endPoint: .bottomTrailing)).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                VStack(spacing: 6) {
                    Text("Como posso ajudar?").font(.system(size: 27, weight: .bold))
                    Text("Roda nos seus Macs. A conversa não sai daqui.").font(.system(size: 13.5)).foregroundStyle(AppTheme.textSecondary)
                }
                if model == nil && chat.brain == nil { download } else {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        ForEach(Self.ideas, id: \.1) { icon, name, start in
                            Button { text = start; typing = true } label: { HStack(spacing: 10) { Image(systemName: icon).foregroundStyle(AppTheme.cpuPerf).frame(width: 18); Text(name).font(.system(size: 13, weight: .medium)); Spacer() }.padding(13).background(AppTheme.bgCard).clipShape(RoundedRectangle(cornerRadius: 11)).overlay(RoundedRectangle(cornerRadius: 11).stroke(AppTheme.borderHairline)).contentShape(Rectangle()) }.buttonStyle(.plain)
                        }
                    }.frame(maxWidth: 520)
                }
            }.padding(24).frame(maxWidth: .infinity).padding(.top, 60)
        }
    }

    private var download: some View {
        VStack(spacing: 10) {
            if let d = models.downloading { Text("\(models.stage) \(d.name)"); ProgressView(value: min(1, Double(models.received) / Double(max(1, d.bytes)))).frame(width: 300) }
            else { Button("Baixar \(AIOffer.picks[1].name)") { models.download(AIOffer.picks[1]) }.buttonStyle(.borderedProminent); Button("Ver outros modelos", action: openCluster).buttonStyle(.link) }
            if let e = models.error { TaskNote(e, AppTheme.thermalOrange) }
        }
    }

    private var talk: some View {
        ScrollViewReader { s in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 22) {
                    ForEach(messages) { m in MessageView(m: m, writing: chat.writing && m.id == messages.last?.id, redo: m.id == messages.last?.id && m.role == "assistant" && !chat.writing && chat.brain != nil ? { chat.redo() } : nil, asking: chat.asking, decide: chat.decide) }
                    if chat.queued, let s = startNote { HStack(spacing: 9) { ProgressView().controlSize(.small); Text(s).font(.system(size: 12.5)).foregroundStyle(AppTheme.textSecondary) } }
                    if chat.queued, case .failed(let e) = cluster.state { HStack { TaskNote(e, AppTheme.thermalOrange); Button("Tentar de novo") { power() }; Button("Trocar modelo", action: openCluster) } }
                    Color.clear.frame(height: 1).id("fim")
                }.padding(.horizontal, 24).padding(.vertical, 22).frame(maxWidth: 800).frame(maxWidth: .infinity)
            }
            .onChange(of: messages.last?.text) { s.scrollTo("fim", anchor: .bottom) }
            .onChange(of: messages.last?.steps) { s.scrollTo("fim", anchor: .bottom) }
            .onChange(of: messages.count) { s.scrollTo("fim", anchor: .bottom) }
            .onAppear { s.scrollTo("fim", anchor: .bottom) }
        }
    }
    private var startNote: String? { if case .starting(let s) = cluster.state { return "Ligando o modelo. \(s)" }; return nil }

    // MARK: - Caixa de escrever

    private var composer: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let f = file { HStack(spacing: 7) { Image(systemName: "doc.text"); Text(f.name).lineLimit(1); Button { file = nil } label: { Image(systemName: "xmark") }.buttonStyle(.plain).accessibilityLabel("Tirar o arquivo") }.font(.system(size: 12)).padding(.horizontal, 10).padding(.vertical, 6).background(AppTheme.cpuPerf.opacity(0.14)).clipShape(Capsule()) }
            if let n = note { TaskNote(n, AppTheme.thermalOrange) }
            TextField("Pergunte alguma coisa", text: $text, axis: .vertical).textFieldStyle(.plain).font(.system(size: 14.5)).lineLimit(1...9).focused($typing).onSubmit(send)
            HStack(spacing: 8) {
                Button { pick() } label: { Image(systemName: "paperclip").frame(width: 28, height: 26) }.buttonStyle(.plain).foregroundStyle(AppTheme.textSecondary).help("Anexar um arquivo de texto ou código").accessibilityLabel("Anexar arquivo")
                modelMenu
                Button { chat.think.toggle() } label: { chip("Pensar antes", icon: "brain", on: chat.think) }.buttonStyle(.plain).help("Mais devagar, melhor para problemas difíceis")
                Button { chat.useMac.toggle() } label: { chip("Usar o Mac", icon: "terminal", on: chat.useMac) }.buttonStyle(.plain).help("A IA vê a memória e o estado dos Macs. No terminal, cada comando só roda depois do seu clique.").disabled(chat.writing)
                Spacer()
                if let p = chat.pace { Label(p.short, systemImage: "speedometer").font(.system(size: 12, weight: .semibold)).monospacedDigit().foregroundStyle(chat.writing ? AppTheme.gpuDevice : AppTheme.textSecondary).fixedSize().help("Velocidade da escrita: \(p.full)") }
                if chat.writing { round("stop.fill", "Parar", AppTheme.thermalOrange) { chat.stop() } }
                else { round("arrow.up", "Enviar", ready ? AppTheme.cpuPerf : AppTheme.textMuted.opacity(0.4), send).disabled(!ready) }
            }
        }
        .padding(13).background(AppTheme.bgCard).clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 17, style: .continuous).stroke(typing ? AppTheme.cpuPerf.opacity(0.55) : AppTheme.borderHairline, lineWidth: 1))
        .padding(.horizontal, 24).padding(.bottom, 18).padding(.top, 6).frame(maxWidth: 848)
    }
    private var far: String? { cluster.isBusy ? nil : remote.chosen }
    private var ready: Bool { (model != nil || chat.brain != nil) && !chat.queued && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private var modelMenu: some View {
        Menu {
            if !remote.order.isEmpty { Section("Já ligado em outro Mac") { ForEach(remote.order, id: \.self) { id in Button { if cluster.isBusy { cluster.stop() }; remote.picked = id } label: { Text("\(ChatStore.short(remote.offers[id]?.model ?? "")) no \(remote.name(id))"); if far == id { Image(systemName: "checkmark") } } } } }
            ForEach(models.list) { m in Button { choose(m) } label: { Text("\(m.name)  (\(alone(m) ? "neste Mac" : "no cluster"))"); if m == model && far == nil { Image(systemName: "checkmark") } } }
            Divider()
            if cluster.isBusy { Button("Desligar o modelo e liberar memória") { chat.queued = false; cluster.stop() } } else if model != nil { Button("Ligar agora") { power() } }
            Button("Modelos e Macs", action: openCluster)
        } label: {
            HStack(spacing: 6) { Circle().fill(cluster.isOn || far != nil ? AppTheme.gpuDevice : cluster.isBusy ? AppTheme.cpuSuper : AppTheme.textMuted).frame(width: 7, height: 7); Text(far.flatMap { remote.offers[$0] }.map { ChatStore.short($0.model) } ?? model.map { ChatStore.short($0.name) } ?? "Nenhum modelo").lineLimit(1); if let far { Text("no \(remote.name(far))").foregroundStyle(AppTheme.cpuPerf).lineLimit(1) }; if cluster.isOn && cluster.parts.count > 1 { Text("\(cluster.parts.count) Macs").foregroundStyle(AppTheme.cpuPerf) }; Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)) }
                .font(.system(size: 12, weight: .medium)).padding(.horizontal, 10).frame(height: 26).background(Color.white.opacity(0.06)).clipShape(Capsule()).contentShape(Capsule())
        }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().foregroundStyle(AppTheme.textPrimary)
    }
    private func chip(_ t: String, icon: String, on: Bool) -> some View { HStack(spacing: 5) { Image(systemName: icon); Text(t) }.font(.system(size: 12, weight: .medium)).foregroundStyle(on ? AppTheme.cpuPerf : AppTheme.textSecondary).padding(.horizontal, 10).frame(height: 26).background(on ? AppTheme.cpuPerf.opacity(0.16) : Color.white.opacity(0.06)).clipShape(Capsule()).contentShape(Capsule()) }
    private func round(_ icon: String, _ label: String, _ c: Color, _ go: @escaping () -> Void) -> some View { Button(action: go) { Image(systemName: icon).font(.system(size: 13, weight: .bold)).foregroundStyle(.white).frame(width: 30, height: 30).background(c).clipShape(Circle()) }.buttonStyle(.plain).accessibilityLabel(label) }

    // MARK: - Ações

    private func choose(_ m: AIModel) { let was = cluster.isBusy || far != nil; picked = m.id; if was && cluster.model != m { power(m) } }
    private func power(_ m: AIModel? = nil) {
        guard let m = m ?? model else { return }
        let marked = Set(saved.split(separator: ",").map(String.init)), known = peers.list.filter { $0.outboundSecret != nil && !$0.isPhone }.map(\.id), use = known.filter(marked.contains)
        cluster.start(m, with: alone(m) ? [] : use.isEmpty ? known : use)
    }
    private func send() {
        guard ready, !chat.writing else { return }
        let t = text, f = file; text = ""; file = nil; note = nil
        chat.send(t, file: f?.name, attached: f?.text); if chat.queued && !cluster.isBusy { power() }
    }
    private func pick() { let p = NSOpenPanel(); p.allowsMultipleSelection = false; if p.runModal() == .OK, let u = p.url { attach(u) } }
    private func attach(_ u: URL) {
        guard let n = try? TaskLink.size(of: u), n < 2_000_000, let s = try? String(contentsOf: u, encoding: .utf8) else { note = "Só dá para anexar arquivos de texto ou código, de até 2 MB."; return }
        let most = (chat.brain?.context ?? cluster.context) * 3 / 2; note = s.count > most ? "O arquivo é longo: só o começo vai na pergunta." : nil; file = (u.lastPathComponent, String(s.prefix(most)))
    }
}
