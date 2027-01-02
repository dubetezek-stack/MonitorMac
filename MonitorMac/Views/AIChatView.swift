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
    @ObservedObject var sync = ChatSync.shared
    @ObservedObject private var panel = ChatPanel.shared
    @ObservedObject var voice = VoiceChat.shared
    /// Dentro da janela flutuante: tudo mais estreito
    var small = false
    var openCluster: () -> Void = {}
    @AppStorage("MonitorMac.AIModel") private var picked = ""
    @AppStorage("MonitorMac.AIHistory") private var showHistory = true
    @State private var text = ""
    @State private var file: (name: String, text: String)?
    @State private var note: String?
    @State private var only: String? // mostrar só as conversas deste aparelho
    @State private var erase: UUID?
    @State private var askFull = false
    @AppStorage("MonitorMac.AIFullOK") private var fullOK = false
    /// Janela flutuante: larga, a lista fica ao lado; estreita, a lista e a conversa se revezam.
    @AppStorage("MonitorMac.ChatPanelList") private var beside = true
    @State private var width: CGFloat = ChatPanel.size.width
    @State private var listing = false
    @FocusState private var typing: Bool

    private var model: AIModel? { cluster.isBusy ? cluster.model : models.list.first { $0.id == picked } ?? models.list.first { alone($0) } ?? models.list.first }
    private func alone(_ m: AIModel) -> Bool { cluster.alone(m) }
    private var messages: [ChatMessage] { chat.conversation?.messages ?? [] }

    var body: some View {
        // A medida vem de fora: o conteúdo largo demais não pode dizer que a janela é larga.
        if small { GeometryReader { g in content.frame(width: g.size.width, height: g.size.height).onChange(of: g.size.width, initial: true) { width = g.size.width } } } else { content }
    }
    private var content: some View {
        HStack(spacing: 0) {
            if (small ? wide && beside : showHistory) && !chat.all.isEmpty { history.frame(width: small ? 190 : 206); Rectangle().fill(AppTheme.borderHairline).frame(width: 1) }
            VStack(spacing: 0) {
                top
                if onList { history } else { if messages.isEmpty { welcome } else { talk }; if voice.on { VoiceBar(voice: voice, small: small) } else { composer } }
            }
        }
        .foregroundStyle(AppTheme.textPrimary)
        .onAppear { models.scan(); typing = true; listing = chat.current == nil }
        .onChange(of: text.isEmpty) { if !text.isEmpty, chat.farPlace == nil, cluster.resting?.id == model?.id { cluster.wake() } } // começou a escrever: o modelo já vai voltando
        .onChange(of: chat.bounced) { if let b = chat.bounced { if text.isEmpty { text = b }; chat.bounced = nil } }
        .confirmationDialog("Apagar esta conversa em todos os aparelhos?", isPresented: Binding(get: { erase != nil }, set: { if !$0 { erase = nil } })) { Button("Apagar", role: .destructive) { if let e = erase { chat.remove(e) }; erase = nil } }
        .confirmationDialog("Ativar o modo Full neste Mac?", isPresented: $askFull) { Button("Ativar o Full") { fullOK = true; chat.useMac = true; chat.full = true }; Button("Cancelar", role: .cancel) {} } message: { Text("A IA roda comandos sem perguntar, com as mesmas permissões que você tem no Terminal. Um erro dela pode mudar ou apagar arquivos, e isso não tem desfazer. Só continua perguntando antes de apagar o disco ou a sua pasta pessoal inteira.") }
        .task { TaskBrowser.shared.start(); while !Task.isCancelled { if !cluster.isBusy { await remote.refresh() }; try? await Task.sleep(for: .seconds(4)) } }
        .onDrop(of: [.fileURL], isTargeted: nil) { items in for p in items { _ = p.loadObject(ofClass: URL.self) { u, _ in if let u { Task { @MainActor in attach(u) } } } }; return true }
    }

    // MARK: - Partes

    private var wide: Bool { !small || width >= 560 }
    /// Só a lista na tela, na janela flutuante estreita.
    private var onList: Bool { !wide && listing && !chat.all.isEmpty }

    private var top: some View {
        HStack(spacing: 10) {
            if !wide { if !onList && !chat.all.isEmpty { Button { listing = true } label: { Image(systemName: "chevron.left") }.buttonStyle(.borderless).help("Ver todas as conversas").accessibilityLabel("Ver todas as conversas") } }
            else if small { if !chat.all.isEmpty { Button { beside.toggle() } label: { Image(systemName: "sidebar.left") }.buttonStyle(.borderless).help("Mostrar ou esconder as conversas").accessibilityLabel("Mostrar ou esconder as conversas") } }
            else if !chat.all.isEmpty { Button { showHistory.toggle() } label: { Image(systemName: "sidebar.left") }.buttonStyle(.borderless).help("Mostrar ou esconder as conversas").accessibilityLabel("Mostrar ou esconder as conversas") }
            VStack(alignment: .leading, spacing: 1) {
                Text(onList ? "Conversas" : chat.conversation?.title ?? "Conversa nova").font(.system(size: 13, weight: .semibold)).lineLimit(1)
                if !onList, let p = chat.farPlace { Text(chat.reachable ? "Em \(p). O que você escrever é respondido lá." : "\(p) está fora do ar. Se você continuar, a conversa passa para este Mac.").font(.system(size: 11)).foregroundStyle(chat.reachable ? AppTheme.gpuDevice : AppTheme.cpuSuper).lineLimit(small ? 2 : 1) }
            }
            Spacer(minLength: 4)
            if small {
                Button { chat.new(); listing = false; typing = true } label: { Image(systemName: "square.and.pencil") }.buttonStyle(.borderless).disabled(messages.isEmpty && !onList).help("Conversa nova").accessibilityLabel("Conversa nova")
                Button { panel.front.toggle() } label: { Image(systemName: panel.front ? "pin.fill" : "pin").foregroundStyle(panel.front ? AppTheme.cpuPerf : AppTheme.textSecondary) }.buttonStyle(.borderless).help(panel.front ? "Sempre na frente das outras janelas" : "Deixar sempre na frente").accessibilityLabel("Sempre na frente")
            } else {
                Button { panel.show() } label: { Label("Janela flutuante", systemImage: "macwindow.on.rectangle") }.help("Abre o chat em uma janela pequena, para usar junto com as outras telas")
                Button { chat.new(); typing = true } label: { Label("Conversa nova", systemImage: "square.and.pencil") }.disabled(messages.isEmpty)
            }
        }.padding(.horizontal, small ? 12 : 18).padding(.vertical, small ? 5 : 0).frame(minHeight: 46).overlay(alignment: .bottom) { Rectangle().fill(AppTheme.borderHairline).frame(height: 1) }
    }

    /// Os aparelhos que têm conversa, este primeiro.
    private var places: [(id: String, name: String)] {
        var out: [(id: String, name: String)] = []; for c in chat.all { let h = c.home ?? chat.me; if !out.contains(where: { $0.id == h }) { out.append((h, c.place ?? "Aparelho")) } }
        return out.sorted { ($0.id == chat.me ? 0 : 1, $0.name) < ($1.id == chat.me ? 0 : 1, $1.name) }
    }
    private func when(_ c: Conversation) -> String { c.last.formatted(.relative(presentation: .named).locale(Locale(identifier: "pt_BR"))) }

    private var history: some View {
        let shown = chat.all.filter { only == nil || ($0.home ?? chat.me) == only }
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                Group {
                    if places.count > 1 {
                        Menu { Button("Todos os aparelhos") { only = nil }; Divider(); ForEach(places, id: \.id) { p in Button(p.id == chat.me ? "Este Mac" : p.name) { only = p.id } } } label: { HStack(spacing: 5) { Text(only.flatMap { o in places.first { $0.id == o } }.map { $0.id == chat.me ? "Este Mac" : $0.name } ?? "Todos os aparelhos").lineLimit(1); Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)) } }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                    } else { Text("Conversas") }
                }.font(.system(size: 11, weight: .semibold)).foregroundStyle(AppTheme.textSecondary).padding(.horizontal, 10).padding(.top, 15).padding(.bottom, 6)
                ForEach(shown.prefix(200)) { c in
                    Button { chat.current = c.id; listing = false } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) { Text(c.title).font(.system(size: 12.5, weight: chat.current == c.id ? .semibold : .regular)).lineLimit(1); if chat.isWriting(c.id) { Circle().fill(AppTheme.gpuDevice).frame(width: 6, height: 6).accessibilityLabel("Respondendo agora") } }
                            Text((chat.isMine(c) ? "" : "\(c.place ?? "Outro aparelho"), ") + when(c)).font(.system(size: 10)).foregroundStyle(AppTheme.textMuted).lineLimit(1)
                        }
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10).padding(.vertical, 7)
                            .background(chat.current == c.id ? AppTheme.cpuPerf.opacity(0.14) : .clear).clipShape(RoundedRectangle(cornerRadius: 8)).contentShape(Rectangle())
                    }.buttonStyle(.plain).contextMenu { Button("Apagar em todos os aparelhos", role: .destructive) { erase = c.id } }
                }
                let late = peers.list.filter { sync.old.contains($0.id) }.map(\.name)
                if !late.isEmpty { TaskNote("Atualize o MonitorMac em \(late.joined(separator: " e ")) para ver as conversas de lá.", AppTheme.textMuted).padding(10) }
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
                    Text("Como posso ajudar?").font(.system(size: small ? 21 : 27, weight: .bold))
                    Text(chat.useWeb ? "Roda nos seus Macs. Só o que ele procurar vai para a internet." : "Roda nos seus Macs. A conversa não sai deles.").font(.system(size: 13.5)).foregroundStyle(AppTheme.textSecondary)
                }
                if model == nil && chat.brain == nil { download } else {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: small ? 1 : 2), spacing: 10) {
                        ForEach(Self.ideas, id: \.1) { icon, name, start in
                            Button { text = start; typing = true } label: { HStack(spacing: 10) { Image(systemName: icon).foregroundStyle(AppTheme.cpuPerf).frame(width: 18); Text(name).font(.system(size: 13, weight: .medium)); Spacer() }.padding(13).background(AppTheme.bgCard).clipShape(RoundedRectangle(cornerRadius: 11)).overlay(RoundedRectangle(cornerRadius: 11).stroke(AppTheme.borderHairline)).contentShape(Rectangle()) }.buttonStyle(.plain)
                        }
                    }.frame(maxWidth: 520)
                }
            }.padding(24).frame(maxWidth: .infinity).padding(.top, small ? 10 : 60)
        }
    }

    private var download: some View {
        VStack(spacing: 10) {
            if models.isDownloading { ForEach(models.downloads.filter(\.isActive)) { d in Text("Baixando \(d.offer.name)"); ProgressView(value: d.part).frame(width: 300) } }
            else { Button("Baixar \(AIOffer.picks[1].name)") { models.download(AIOffer.picks[1]) }.buttonStyle(.borderedProminent); Button("Ver outros modelos", action: openCluster).buttonStyle(.link) }
            ForEach(models.downloads) { if case .failed(let e) = $0.stage { TaskNote("\($0.offer.name) parou: \(e). Clique de novo para continuar.", AppTheme.thermalOrange) } }
        }
    }

    private var talk: some View {
        ScrollViewReader { s in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 22) {
                    ForEach(messages) { m in MessageView(m: m, writing: chat.writing && m.id == messages.last?.id, redo: m.id == messages.last?.id && m.role == "assistant" && !chat.writing && !chat.queued && chat.canAsk && !chat.inEditor ? { chat.redo() } : nil, asking: chat.asking, decide: chat.decide, place: chat.farPlace, mayAllow: chat.mayAllow) }
                    if chat.queued, let s = startNote { HStack(spacing: 9) { ProgressView().controlSize(.small); Text(s).font(.system(size: 12.5)).foregroundStyle(AppTheme.textSecondary) } }
                    if chat.queued, chat.farPlace == nil, case .failed(let e) = cluster.state { HStack { TaskNote(e, AppTheme.thermalOrange); Button("Tentar de novo") { power() }; Button("Trocar modelo", action: openCluster) } }
                    Color.clear.frame(height: 1).id("fim")
                }.padding(.horizontal, small ? 14 : 24).padding(.vertical, small ? 14 : 22).frame(maxWidth: 800).frame(maxWidth: .infinity)
            }
            .onChange(of: messages.last?.text) { s.scrollTo("fim", anchor: .bottom) }
            .onChange(of: messages.last?.steps) { s.scrollTo("fim", anchor: .bottom) }
            .onChange(of: chat.current) { s.scrollTo("fim", anchor: .bottom) }
            .onChange(of: messages.count) { s.scrollTo("fim", anchor: .bottom) }
            .onAppear { s.scrollTo("fim", anchor: .bottom) }
        }
    }
    private var startNote: String? { if chat.farPlace != nil { return chat.farStatus }; if case .starting(let s) = cluster.state { return "Ligando o modelo. \(s)" }; return nil }

    // MARK: - Caixa de escrever

    private var composer: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let f = file { HStack(spacing: 7) { Image(systemName: "doc.text"); Text(f.name).lineLimit(1); Button { file = nil } label: { Image(systemName: "xmark") }.buttonStyle(.plain).accessibilityLabel("Tirar o arquivo") }.font(.system(size: 12)).padding(.horizontal, 10).padding(.vertical, 6).background(AppTheme.cpuPerf.opacity(0.14)).clipShape(Capsule()) }
            if let n = note ?? chat.notice ?? voice.problem { TaskNote(n, AppTheme.thermalOrange) }
            TextField("Pergunte alguma coisa", text: $text, axis: .vertical).textFieldStyle(.plain).font(.system(size: 14.5)).lineLimit(1...9).focused($typing).onSubmit(send)
            ViewThatFits(in: .horizontal) { if !small { controls(names: true) }; controls(names: false); controls(names: false, tight: true) }
        }
        .padding(13).background(AppTheme.bgCard).clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 17, style: .continuous).stroke(typing ? AppTheme.cpuPerf.opacity(0.55) : AppTheme.borderHairline, lineWidth: 1))
        .padding(.horizontal, small ? 10 : 24).padding(.bottom, small ? 10 : 18).padding(.top, 6).frame(maxWidth: 848)
    }
    /// Os botões da caixa. Os nomes aparecem só quando cabem.
    private func controls(names: Bool, tight: Bool = false) -> some View {
        HStack(spacing: tight ? 5 : 8) {
            Button { pick() } label: { Image(systemName: "paperclip").frame(width: 28, height: 26) }.buttonStyle(.plain).foregroundStyle(AppTheme.textSecondary).help("Anexar um arquivo de texto ou código").accessibilityLabel("Anexar arquivo")
            modelMenu(tight)
            Button { chat.think.toggle() } label: { chip("Pensar antes", icon: "brain", on: chat.think, names: names, tight: tight) }.buttonStyle(.plain).help("Mais devagar, melhor para problemas difíceis")
            Button { chat.useWeb.toggle() } label: { chip("Internet", icon: "globe", on: chat.useWeb, names: names, tight: tight) }.buttonStyle(.plain).help("A IA pode procurar na internet e ler páginas. O que ela procurar vai para o buscador DuckDuckGo.")
            Button { chat.useMac.toggle() } label: { chip("Usar o Mac", icon: "terminal", on: chat.useMac, names: names, tight: tight) }.buttonStyle(.plain).help("A IA vê a memória e o estado dos Macs. No terminal, cada comando só roda depois do seu clique, ou na hora, no modo Full.").disabled(chat.writing)
            if chat.useMac { Button { if chat.full { chat.full = false } else if fullOK { chat.full = true } else { askFull = true } } label: { chip("Full", icon: chat.full ? "bolt.fill" : "bolt", on: chat.full, tint: AppTheme.thermalOrange, names: names, tight: tight) }.buttonStyle(.plain).help(chat.full ? "Full ligado: a IA roda comandos neste Mac sem perguntar. Clique para voltar a perguntar." : "Full: a IA roda comandos neste Mac sem perguntar") }
            Spacer(minLength: 0)
            if !tight, let p = chat.pace { Label(!names ? String(p.short.prefix { $0 != " " }) : p.short, systemImage: "speedometer").font(.system(size: 12, weight: .semibold)).lineLimit(1).monospacedDigit().foregroundStyle(chat.writing ? AppTheme.gpuDevice : AppTheme.textSecondary).fixedSize().help("Velocidade da escrita: \(p.full)") }
            if chat.writing { round("stop.fill", "Parar", AppTheme.thermalOrange) { chat.stop() } }
            else if VoiceChat.supported, text.isEmpty, file == nil, model != nil || chat.canAsk { round("waveform", "Conversar por voz", AppTheme.gpuTiler) { voice.start() }.disabled(chat.queued).help("Conversar por voz. Atalho em qualquer programa: \(VoiceKey.name)") }
            else { round("arrow.up", "Enviar", ready ? AppTheme.cpuPerf : AppTheme.textMuted.opacity(0.4), send).disabled(!ready) }
        }
    }
    private var far: String? { cluster.isBusy || cluster.resting != nil ? nil : remote.chosen }
    private var rests: Bool { cluster.resting != nil }
    private var ready: Bool { (model != nil || chat.canAsk) && !chat.queued && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func modelMenu(_ tight: Bool) -> some View {
        Menu {
            if !remote.order.isEmpty { Section("Já ligado em outro Mac") { ForEach(remote.order, id: \.self) { id in Button { if cluster.isBusy || rests { cluster.stop() }; remote.picked = id } label: { Text("\(ChatStore.short(remote.offers[id]?.model ?? "")) no \(remote.name(id))"); if far == id { Image(systemName: "checkmark") } } } } }
            let order = models.ranked(fits: alone), first = order.prefix(5), others = order.dropFirst(5)
            ForEach(first) { item($0) }
            if !others.isEmpty { Menu("Outros modelos") { ForEach(Array(others)) { item($0) } } }
            Divider()
            if cluster.isBusy { Button("Desligar o modelo e liberar memória") { chat.unqueue(); cluster.stop() } } else if model != nil { Button("Ligar agora") { power() } }
            macsMenu
            Button("Modelos e Macs", action: openCluster)
        } label: {
            HStack(spacing: 6) { Circle().fill(cluster.isOn || far != nil ? AppTheme.gpuDevice : cluster.isBusy ? AppTheme.cpuSuper : rests ? AppTheme.cpuPerf : AppTheme.textMuted).frame(width: 7, height: 7).help(rests ? "Em descanso: a memória está livre, e o modelo volta quando você escrever" : ""); Text(far.flatMap { remote.offers[$0] }.map { ChatStore.short($0.model) } ?? model.map { ChatStore.short($0.name) } ?? "Nenhum modelo").lineLimit(1).frame(maxWidth: tight ? 84 : nil); if !tight, let e = far.map({ remote.offers[$0]?.engine }) ?? model?.engine { Text(e).font(.system(size: 9.5, weight: .semibold)).foregroundStyle(e == "oMLX" ? AppTheme.memoryPurple : AppTheme.cpuPerf).padding(.horizontal, 5).padding(.vertical, 1.5).background((e == "oMLX" ? AppTheme.memoryPurple : AppTheme.cpuPerf).opacity(0.15)).clipShape(Capsule()).help("Motor \(e)") }; if let far, !small { Text("no \(remote.name(far))").foregroundStyle(AppTheme.cpuPerf).lineLimit(1) }; if !tight, cluster.isOn && cluster.parts.count > 1 { Text("\(cluster.parts.count) Macs").foregroundStyle(AppTheme.cpuPerf) }; Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)) }
                .font(.system(size: 12, weight: .medium)).padding(.horizontal, 10).frame(height: 26).background(Color.white.opacity(0.06)).clipShape(Capsule()).contentShape(Capsule())
        }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().foregroundStyle(AppTheme.textPrimary)
    }
    private func item(_ m: AIModel) -> some View { Button { choose(m) } label: { Text("\(m.name)  (\(m.home.map { "copia de \($0.name)" } ?? (alone(m) ? "neste Mac" : "no cluster")), \(m.engine))"); if m == model && far == nil { Image(systemName: "checkmark") } } }
    /// Quantos Macs usar: o app escolhe, ou a pessoa.
    @ViewBuilder private var macsMenu: some View {
        let known = peers.list.filter { $0.outboundSecret != nil && !$0.isPhone }, use = cluster.chosen
        if !known.isEmpty {
            Menu(cluster.useAll ? "Macs: \(use.count + 1) escolhidos" : "Macs: automático") {
                Button { cluster.gather(all: false) } label: { Text("Automático: o mínimo, mais rápido"); if !cluster.useAll { Image(systemName: "checkmark") } }
                Button { cluster.gather(all: true, known.map(\.id)) } label: { Text("Todos os \(known.count + 1): soma mais memória, responde mais devagar"); if cluster.useAll && use.count == known.count { Image(systemName: "checkmark") } }
                Section("Escolher") { ForEach(known) { p in Button { let on = use.contains(p.id); cluster.gather(all: true, cluster.useAll ? (on ? use.filter { $0 != p.id } : use + [p.id]) : [p.id]) } label: { Text("Este Mac e \(p.name)"); if cluster.useAll && use.contains(p.id) { Image(systemName: "checkmark") } } } }
            }.disabled(chat.working)
        }
    }
    private func chip(_ t: String, icon: String, on: Bool, tint: Color = AppTheme.cpuPerf, names: Bool, tight: Bool) -> some View { HStack(spacing: 5) { Image(systemName: icon); if names { Text(t).lineLimit(1).fixedSize() } }.font(.system(size: 12, weight: .medium)).foregroundStyle(on ? tint : AppTheme.textSecondary).padding(.horizontal, tight ? 7 : 10).frame(height: 26).background(on ? tint.opacity(0.16) : Color.white.opacity(0.06)).clipShape(Capsule()).contentShape(Capsule()).accessibilityLabel(t).accessibilityAddTraits(on ? .isSelected : []) }
    private func round(_ icon: String, _ label: String, _ c: Color, _ go: @escaping () -> Void) -> some View { Button(action: go) { Image(systemName: icon).font(.system(size: 13, weight: .bold)).foregroundStyle(.white).frame(width: 30, height: 30).background(c).clipShape(Circle()) }.buttonStyle(.plain).accessibilityLabel(label) }

    // MARK: - Ações

    private func choose(_ m: AIModel) { let was = cluster.isBusy || far != nil; picked = m.id; if was && cluster.model != m { power(m) } }
    private func power(_ m: AIModel? = nil) {
        if let m = m ?? model { cluster.power(m) }
    }
    private func send() {
        guard ready, !chat.writing else { return }
        let t = text, f = file; text = ""; file = nil; note = nil; voice.forgive()
        chat.send(t, file: f?.name, attached: f?.text); if chat.queued, chat.farPlace == nil, !cluster.isBusy { power() }
    }
    private func pick() { let p = NSOpenPanel(); p.allowsMultipleSelection = false; if p.runModal() == .OK, let u = p.url { attach(u) } }
    private func attach(_ u: URL) {
        guard let n = try? TaskLink.size(of: u), n < 2_000_000, let s = try? String(contentsOf: u, encoding: .utf8) else { note = "Só dá para anexar arquivos de texto ou código, de até 2 MB."; return }
        let most = (chat.brain?.context ?? cluster.context) * 3 / 2; note = s.count > most ? "O arquivo é longo: só o começo vai na pergunta." : nil; file = (u.lastPathComponent, String(s.prefix(most)))
    }
}

/// O chat em uma janela pequena, que pode ficar na frente das outras telas do app e do Mac.
@MainActor
final class ChatPanel: ObservableObject {
    static let shared = ChatPanel()
    private final class Panel: NSPanel { override var canBecomeKey: Bool { true }; override var canBecomeMain: Bool { false }; override func cancelOperation(_ s: Any?) {} } // Esc não fecha a conversa
    enum Place { case config }
    /// Aba que a janela pequena pediu para abrir no app.
    @Published var pending: Place?
    @Published var front: Bool { didSet { UserDefaults.standard.set(front, forKey: "MonitorMac.ChatFront"); layer() } }
    var openMain: () -> Void = {}
    private var panel: Panel?
    static let size = NSSize(width: 660, height: 640)

    private init() { front = UserDefaults.standard.object(forKey: "MonitorMac.ChatFront") as? Bool ?? true }

    func show() {
        if panel == nil {
            let p = Panel(contentRect: NSRect(origin: .zero, size: Self.size), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            p.title = "IA Chat"; p.isReleasedWhenClosed = false; p.hidesOnDeactivate = false; p.minSize = NSSize(width: 380, height: 420); p.appearance = NSAppearance(named: .darkAqua); p.collectionBehavior = [.fullScreenAuxiliary]
            p.contentView = NSHostingView(rootView: AIChatView(small: true, openCluster: { [weak self] in self?.pending = .config; self?.openMain() }).background(AppTheme.bgCanvas).frame(minWidth: 380, minHeight: 390))
            if !p.setFrameUsingName("MonitorMac.ChatPanel"), let s = NSScreen.main?.visibleFrame { p.setFrameOrigin(NSPoint(x: s.maxX - Self.size.width - 20, y: s.minY + 40)) }
            // Quem já tinha a janela estreita de antes ganha, uma vez, espaço para a lista ao lado.
            if !UserDefaults.standard.bool(forKey: "MonitorMac.ChatPanelWide") {
                UserDefaults.standard.set(true, forKey: "MonitorMac.ChatPanelWide"); var f = p.frame
                if f.width < Self.size.width { f.origin.x = max((p.screen ?? .main)?.visibleFrame.minX ?? 0, f.maxX - Self.size.width); f.size.width = Self.size.width; p.setFrame(f, display: false) }
            }
            p.setFrameAutosaveName("MonitorMac.ChatPanel"); panel = p; layer()
        }
        NSApp.activate(ignoringOtherApps: true); panel?.makeKeyAndOrderFront(nil)
    }
    private func layer() { panel?.level = front ? .floating : .normal }
}
