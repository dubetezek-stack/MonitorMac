import SwiftUI
import UniformTypeIdentifiers

/// Uma conversa, em balões. Vale para as daqui e para as que moram nos Macs.
struct PhoneChatView: View {
    @ObservedObject var chat = ChatStore.shared
    @ObservedObject var remote = RemoteAI.shared
    @ObservedObject private var sync = ChatSync.shared
    @StateObject private var voice = Dictation()
    @State private var text = ""
    @State private var before = ""
    @State private var file: (name: String, text: String)?
    @State private var note: String?
    @State private var picking = false
    @State private var erase = false
    @State private var aloud = Demo.voice
    @State private var choosing = Demo.models
    @State private var freeing = Demo.full
    @FocusState private var typing: Bool
    @Environment(\.dismiss) private var dismiss
    private var messages: [ChatMessage] { chat.conversation?.messages ?? [] }
    private var filled: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    /// O que este iPhone decide no Mac em que os comandos desta conversa rodam.
    private var right: AIRight { sync.right(at: chat.farPlace == nil ? sync.handy(remote.chosen) : chat.conversation?.home) }
    private var ready: Bool { chat.canAsk && !chat.queued && filled }

    var body: some View {
        Group { if messages.isEmpty { welcome } else { talk } }
            .frame(maxWidth: .infinity, maxHeight: .infinity).foregroundStyle(AppTheme.textPrimary).background { Wall() }
            .safeAreaInset(edge: .bottom, spacing: 0) { composer }
            .navigationBarTitleDisplayMode(.inline).toolbar(.hidden, for: .tabBar)
            .toolbar { ToolbarItem(placement: .principal) { Button { typing = false; choosing = true } label: { header }.buttonStyle(.plain).accessibilityHint("Escolher o modelo") }; ToolbarItem(placement: .topBarTrailing) { options } }
            .onChange(of: chat.bounced) { if let b = chat.bounced { if text.isEmpty { text = b }; chat.bounced = nil } }
            .onChange(of: voice.text) { if voice.on { text = before + voice.text } }
            .onDisappear { voice.stop() }
            .fullScreenCover(isPresented: $aloud) { PhoneVoiceView() }
            .sheet(isPresented: $choosing) { PhoneModelsView() }
            .sheet(isPresented: $freeing) { PhoneCommandsView().presentationDetents([.medium, .large]) }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.text, .sourceCode, .json, .data]) { if case .success(let u) = $0 { attach(u) } }
            .confirmationDialog("Apagar esta conversa de todos os aparelhos?", isPresented: $erase, titleVisibility: .visible) { Button("Apagar", role: .destructive) { if let c = chat.current { chat.remove(c); dismiss() } } }
    }

    // MARK: - Topo

    private var status: (String, Color) {
        if chat.asking != nil { return ("esperando a sua resposta", AppTheme.cpuSuper) }; if chat.writing { return (chat.pace.map { "respondendo, \($0.short)" } ?? "respondendo", AppTheme.gpuDevice) }; if chat.queued { return (chat.farStatus ?? "esperando um modelo", AppTheme.textSecondary) }
        if let p = chat.farPlace { return chat.reachable ? ("no \(Look.short(p)), no ar", AppTheme.textSecondary) : ("\(Look.short(p)) está fora do ar", AppTheme.cpuSuper) }
        if let id = remote.chosen, let o = remote.offers[id] { return (o.rests == true ? "\(ChatStore.short(o.model)), em descanso" : ChatStore.short(o.model), AppTheme.textSecondary) }; return ("nenhum modelo ligado", AppTheme.textSecondary)
    }
    /// O motor de quem vai responder, quando é isso que o cabeçalho mostra.
    private var engine: String? { chat.asking == nil && !chat.writing && !chat.queued && chat.farPlace == nil ? remote.chosen.flatMap { remote.offers[$0]?.engine } : nil }
    private var header: some View {
        HStack(spacing: 10) {
            DeviceFace(name: chat.farPlace ?? "iPhone", size: 34)
            VStack(alignment: .leading, spacing: 0) { Text(chat.conversation?.title ?? "Conversa nova").font(.system(size: 16, weight: .semibold)).foregroundStyle(AppTheme.textPrimary); HStack(spacing: 5) { Text(status.0).font(.system(size: 12.5)).foregroundStyle(status.1).contentTransition(.opacity); if let e = engine { ModelTag(engine: e, size: 10) } } }.lineLimit(1)
        }.frame(maxWidth: 250, alignment: .leading).accessibilityElement(children: .combine)
    }
    private var options: some View {
        Menu {
            Button { typing = false; choosing = true } label: { Label("Escolher modelo", systemImage: "sparkles") }
            if remote.order.count > 1, chat.farPlace == nil { Picker("Responder com", selection: Binding(get: { remote.chosen ?? "" }, set: { remote.picked = $0 })) { ForEach(remote.order, id: \.self) { id in Text("\(ChatStore.short(remote.offers[id]?.model ?? "")) no \(Look.short(remote.name(id)))").tag(id) } } }
            Button { chat.new(); text = "" } label: { Label("Conversa nova", systemImage: "square.and.pencil") }.disabled(messages.isEmpty)
            if !messages.isEmpty { ShareLink(item: messages.filter { !$0.text.isEmpty }.map { ($0.role == "user" ? "Você: " : "IA: ") + $0.text }.joined(separator: "\n\n")) { Label("Compartilhar", systemImage: "square.and.arrow.up") }; Button(role: .destructive) { erase = true } label: { Label("Apagar", systemImage: "trash") } }
        } label: { Image(systemName: "ellipsis") }.accessibilityLabel("Opções da conversa")
    }

    private var welcome: some View {
        ScrollView {
            VStack(spacing: 14) {
                Text("Como posso ajudar?").font(.system(size: 26, weight: .bold)).padding(.top, 50)
                if chat.brain != nil {
                    Text(chat.useWeb ? "Roda nos seus Macs. Só o que ele procurar vai para a internet." : "Roda nos seus Macs. A conversa não sai da sua rede.").font(.system(size: 14)).foregroundStyle(AppTheme.textSecondary).multilineTextAlignment(.center)
                    ForEach([("checkmark.seal", "Revisar um texto", "Revise este texto e mostre o que mudou: "), ("envelope", "Escrever uma mensagem", "Escreva uma mensagem curta e educada para "), ("memorychip", "Ver como estão os Macs", "Como está a memória dos Macs e qual modelo está em uso?")], id: \.1) { icon, name, start in
                        Button { text = start; typing = true } label: { HStack(spacing: 12) { Image(systemName: icon).foregroundStyle(AppTheme.cpuPerf).frame(width: 22); Text(name).font(.system(size: 15, weight: .medium)); Spacer() }.padding(14).background(AppTheme.bgCard).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous)).contentShape(Rectangle()) }.buttonStyle(.plain)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 9) {
                        Text("Nenhum modelo ligado").font(.system(size: 16, weight: .semibold))
                        Text("Escolha um modelo e ele liga no Mac. O Mac precisa estar autorizado, na aba Macs, e na mesma rede que o iPhone.").font(.system(size: 14)).foregroundStyle(AppTheme.textSecondary).lineSpacing(3)
                        Button("Escolher modelo") { choosing = true }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule).padding(.top, 4)
                    }.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(AppTheme.bgCard).clipShape(RoundedRectangle(cornerRadius: 14))
                }
            }.padding(20)
        }.scrollDismissesKeyboard(.interactively)
    }

    private var talk: some View {
        ScrollViewReader { s in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(messages) { m in MessageView(m: m, writing: chat.writing && m.id == messages.last?.id, redo: m.id == messages.last?.id && m.role == "assistant" && !chat.writing && !chat.queued && chat.canAsk && !chat.inEditor ? { chat.redo() } : nil, asking: chat.asking, decide: chat.decide, place: chat.farPlace, mayAllow: chat.mayAllow, unlock: !sync.frees(chat.conversation?.home) ? nil : { freeing = true }) }
                    if chat.queued { HStack(spacing: 9) { ProgressView(); Text(chat.farStatus ?? "Esperando um modelo").font(.system(size: 13)).foregroundStyle(AppTheme.textSecondary) } }
                    Color.clear.frame(height: 1).id("fim")
                }.padding(.horizontal, 12).padding(.vertical, 14)
            }.scrollDismissesKeyboard(.interactively)
            .onChange(of: messages.last?.text) { s.scrollTo("fim", anchor: .bottom) }
            .onChange(of: messages.last?.steps) { s.scrollTo("fim", anchor: .bottom) }
            .onChange(of: chat.current) { s.scrollTo("fim", anchor: .bottom) }
            .onChange(of: messages.count) { s.scrollTo("fim", anchor: .bottom) }
            .onAppear { s.scrollTo("fim", anchor: .bottom) }
        }
    }

    // MARK: - Escrever

    private var composer: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let p = chat.farPlace, !chat.reachable { hint("\(Look.short(p)) está fora do ar. Se você continuar, a conversa passa para este iPhone.") }
            if let n = note ?? chat.notice ?? voice.problem { hint(n) }
            if let f = file { HStack(spacing: 8) { Image(systemName: "doc.text.fill").foregroundStyle(AppTheme.cpuPerf); Text(f.name).lineLimit(1); Button { file = nil } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(AppTheme.textMuted) }.accessibilityLabel("Tirar o arquivo") }.font(.system(size: 14)).padding(.horizontal, 13).frame(height: 36).glass(Capsule()) }
            HStack(alignment: .bottom, spacing: 8) {
                Menu {
                    Button { picking = true } label: { Label("Arquivo de texto ou código", systemImage: "doc") }
                    Toggle(isOn: $chat.think) { Label("Pensar antes de responder", systemImage: "brain") }
                    Toggle(isOn: $chat.useWeb) { Label("Buscar na internet", systemImage: "globe") }
                    Toggle(isOn: $chat.useMac) { Label(right > .mac ? "Usar o Mac" : "Ver o estado dos Macs", systemImage: right > .mac ? "terminal" : "memorychip") }.disabled(chat.writing)
                    Button { typing = false; freeing = true } label: { Label(right == .full ? "Comandos no Mac: Full" : right == .each ? "Comandos no Mac: autorizar daqui" : "Comandos no Mac", systemImage: right == .full ? "bolt.fill" : "hand.tap") }
                } label: { Image(systemName: "plus").font(.system(size: 20, weight: .medium)).foregroundStyle(AppTheme.textPrimary).frame(width: 44, height: 44).glass(Circle()) }.accessibilityLabel("Anexar e opções")
                HStack(alignment: .bottom, spacing: 4) {
                    TextField(voice.on ? "Pode falar" : "Mensagem", text: $text, axis: .vertical).font(.system(size: 16.5)).lineLimit(1...6).focused($typing).padding(.vertical, 11)
                    if right > .mac, chat.useMac { Button { typing = false; freeing = true } label: { Image(systemName: right == .full ? "bolt.fill" : "terminal").font(.system(size: 15)).foregroundStyle(right == .full ? AppTheme.thermalOrange : AppTheme.cpuPerf).frame(width: 26, height: 44).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel(right == .full ? "Modo Full ligado" : "Comandos autorizados daqui") }
                    if chat.think { Image(systemName: "brain").font(.system(size: 14)).foregroundStyle(AppTheme.cpuPerf).frame(height: 44).accessibilityLabel("Vai pensar antes") }
                    if VoiceChat.supported, !filled, !voice.on, !chat.writing, !chat.queued, chat.canAsk { Button { typing = false; voice.stop(); aloud = true } label: { Image(systemName: "waveform").font(.system(size: 19, weight: .semibold)).foregroundStyle(AppTheme.gpuTiler).frame(width: 34, height: 44).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel("Conversar por voz") }
                }.padding(.leading, 16).padding(.trailing, 10).glass(RoundedRectangle(cornerRadius: 22, style: .continuous))
                action
            }
        }.padding(.horizontal, 12).padding(.top, 6).padding(.bottom, 8)
    }
    /// Um botão só: parar, enviar ou falar.
    private var action: some View {
        let stop = chat.writing || chat.queued, talk = !stop && (voice.on || !filled)
        return Button { if stop { chat.stop() } else if voice.on { voice.stop() } else if filled { send() } else { before = text; typing = false; Task { await voice.start() } } } label: {
            Image(systemName: stop ? "stop.fill" : voice.on ? "checkmark" : talk ? "mic.fill" : "arrow.up").font(.system(size: 17, weight: .bold)).contentTransition(.symbolEffect(.replace)).foregroundStyle(.white).frame(width: 44, height: 44).background(stop ? AppTheme.thermalOrange : voice.on ? AppTheme.thermalHot : talk || ready ? AppTheme.cpuPerf : AppTheme.textMuted.opacity(0.5)).clipShape(Circle())
        }.disabled(!stop && !talk && !ready).accessibilityLabel(stop ? "Parar" : voice.on ? "Terminar de falar" : talk ? "Falar" : "Enviar").sensoryFeedback(.impact(weight: .light), trigger: messages.count)
    }
    private func hint(_ t: String) -> some View { Text(t).font(.system(size: 13)).foregroundStyle(AppTheme.cpuSuper).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 13).padding(.vertical, 8).background(AppTheme.bgCard).clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous)) }

    private func send() { guard ready, !chat.writing else { return }; voice.stop(); let t = text, f = file; text = ""; file = nil; note = nil; chat.send(t, file: f?.name, attached: f?.text) }
    private func attach(_ u: URL) {
        let on = u.startAccessingSecurityScopedResource(); defer { if on { u.stopAccessingSecurityScopedResource() } }
        guard let n = try? TaskLink.size(of: u), n < 2_000_000, let s = try? String(contentsOf: u, encoding: .utf8) else { note = "Só dá para anexar arquivos de texto ou código, de até 2 MB."; return }
        let most = (chat.brain?.context ?? 8192) * 3 / 2; note = s.count > most ? "O arquivo é longo: só o começo vai na pergunta." : nil; file = (u.lastPathComponent, String(s.prefix(most)))
    }
}

/// Fundo da conversa: uma luz bem fraca, para os balões se destacarem.
private struct Wall: View {
    var body: some View { ZStack { Color(hex: 0x0B0D11); RadialGradient(colors: [AppTheme.cpuPerf.opacity(0.13), .clear], center: .topTrailing, startRadius: 10, endRadius: 520); RadialGradient(colors: [AppTheme.gpuTiler.opacity(0.10), .clear], center: .bottomLeading, startRadius: 10, endRadius: 480) }.ignoresSafeArea() }
}
