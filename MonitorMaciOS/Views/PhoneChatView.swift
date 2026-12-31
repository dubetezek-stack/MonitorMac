import SwiftUI
import UniformTypeIdentifiers

/// Entrada do chat na tela inicial.
struct PhoneChatCard: View {
    @ObservedObject private var remote = RemoteAI.shared
    var body: some View {
        NavigationLink { PhoneChatView() } label: {
            HStack(spacing: 12) {
                Image(systemName: "bubble.left.and.text.bubble.right.fill").font(.system(size: 18)).foregroundStyle(.white).frame(width: 42, height: 42).background(LinearGradient(colors: [AppTheme.cpuPerf, AppTheme.gpuTiler], startPoint: .topLeading, endPoint: .bottomTrailing)).clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("IA Chat").font(.system(size: 16, weight: .bold)).foregroundStyle(AppTheme.textPrimary)
                    if let id = remote.chosen, let o = remote.offers[id] { Text("\(ChatStore.short(o.model)) no \(remote.name(id))").font(.system(size: 13)).foregroundStyle(AppTheme.gpuDevice).lineLimit(1) } else { Text("Nenhum modelo ligado nos Macs").font(.system(size: 13)).foregroundStyle(AppTheme.textSecondary) }
                }
                Spacer(); Image(systemName: "chevron.right").foregroundStyle(AppTheme.textMuted)
            }.padding(14).background(AppTheme.bgCard).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous)).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

/// O mesmo chat do Mac, com as conversas de todos os aparelhos. O modelo roda nos Macs.
struct PhoneChatView: View {
    @ObservedObject var chat = ChatStore.shared
    @ObservedObject var remote = RemoteAI.shared
    @State private var text = ""
    @State private var file: (name: String, text: String)?
    @State private var note: String?
    @State private var picking = false
    @State private var history = false
    @State private var only: String?
    @State private var erase: [UUID] = []
    @ObservedObject private var sync = ChatSync.shared
    @FocusState private var typing: Bool
    private var messages: [ChatMessage] { chat.conversation?.messages ?? [] }
    private var ready: Bool { chat.canAsk && !chat.queued && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(spacing: 0) { place; if messages.isEmpty { welcome } else { talk }; composer }
            .foregroundStyle(AppTheme.textPrimary).background(AppTheme.bgCanvas)
            .navigationTitle("IA Chat").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { history = true } label: { Image(systemName: "clock.arrow.circlepath") }.accessibilityLabel("Conversas").disabled(chat.all.isEmpty)
                    Button { chat.new() } label: { Image(systemName: "square.and.pencil") }.accessibilityLabel("Conversa nova").disabled(messages.isEmpty)
                }
            }
            .sheet(isPresented: $history) { list }
            .onChange(of: chat.bounced) { if let b = chat.bounced { if text.isEmpty { text = b }; chat.bounced = nil } }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.text, .sourceCode, .json, .data]) { if case .success(let u) = $0 { attach(u) } }
    }

    @ViewBuilder private var place: some View {
        if let p = chat.farPlace {
            Text(chat.reachable ? "Conversa de \(p). O que você escrever é respondido lá." : "\(p) está fora do ar. Se você continuar, a conversa passa para este iPhone.").font(.system(size: 13)).foregroundStyle(chat.reachable ? AppTheme.gpuDevice : AppTheme.cpuSuper).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.vertical, 8).background(AppTheme.bgCard)
        }
    }

    private var welcome: some View {
        ScrollView {
            VStack(spacing: 14) {
                Text("Como posso ajudar?").font(.system(size: 25, weight: .bold)).padding(.top, 60)
                if chat.brain != nil {
                    Text(chat.useWeb ? "Roda nos seus Macs. Só o que ele procurar vai para a internet." : "Roda nos seus Macs. A conversa não sai da sua rede.").font(.system(size: 14)).foregroundStyle(AppTheme.textSecondary).multilineTextAlignment(.center)
                    ForEach([("checkmark.seal", "Revisar um texto", "Revise este texto e mostre o que mudou: "), ("envelope", "Escrever uma mensagem", "Escreva uma mensagem curta e educada para "), ("memorychip", "Ver como estão os Macs", "Como está a memória dos Macs e qual modelo está em uso?")], id: \.1) { icon, name, start in
                        Button { text = start; typing = true } label: { HStack(spacing: 12) { Image(systemName: icon).foregroundStyle(AppTheme.cpuPerf).frame(width: 22); Text(name).font(.system(size: 15, weight: .medium)); Spacer() }.padding(14).background(AppTheme.bgCard).clipShape(RoundedRectangle(cornerRadius: 12)).contentShape(Rectangle()) }.buttonStyle(.plain)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 9) {
                        Text("Nenhum modelo ligado").font(.system(size: 16, weight: .semibold))
                        Text("1. No Mac, abra IA Config e clique em Ligar.\n2. Este iPhone precisa estar autorizado em Cluster MAC, na tela inicial.\n3. O iPhone e o Mac precisam estar na mesma rede.").font(.system(size: 14)).foregroundStyle(AppTheme.textSecondary).lineSpacing(5)
                    }.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(AppTheme.bgCard).clipShape(RoundedRectangle(cornerRadius: 14))
                }
            }.padding(20)
        }.scrollDismissesKeyboard(.interactively)
    }

    private var talk: some View {
        ScrollViewReader { s in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 20) {
                    ForEach(messages) { m in MessageView(m: m, writing: chat.writing && m.id == messages.last?.id, redo: m.id == messages.last?.id && m.role == "assistant" && !chat.writing && !chat.queued && chat.canAsk ? { chat.redo() } : nil, asking: chat.asking, decide: chat.decide, place: chat.farPlace, mayAllow: chat.mayAllow) }
                    if chat.queued { HStack(spacing: 9) { ProgressView(); Text(chat.farStatus ?? "Esperando um modelo").font(.system(size: 13)).foregroundStyle(AppTheme.textSecondary) } }
                    Color.clear.frame(height: 1).id("fim")
                }.padding(16)
            }.scrollDismissesKeyboard(.interactively)
            .onChange(of: messages.last?.text) { s.scrollTo("fim", anchor: .bottom) }
            .onChange(of: messages.last?.steps) { s.scrollTo("fim", anchor: .bottom) }
            .onChange(of: chat.current) { s.scrollTo("fim", anchor: .bottom) }
            .onChange(of: messages.count) { s.scrollTo("fim", anchor: .bottom) }
            .onAppear { s.scrollTo("fim", anchor: .bottom) }
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let f = file { HStack(spacing: 7) { Image(systemName: "doc.text"); Text(f.name).lineLimit(1); Button { file = nil } label: { Image(systemName: "xmark").frame(width: 30, height: 30) }.accessibilityLabel("Tirar o arquivo") }.font(.system(size: 13)) }
            if let note = note ?? chat.notice { TaskNote(note, AppTheme.thermalOrange) }
            HStack(alignment: .bottom, spacing: 8) {
                TextField("Pergunte alguma coisa", text: $text, axis: .vertical).font(.system(size: 16)).lineLimit(1...6).focused($typing).padding(.vertical, 8)
                Button { if chat.writing { chat.stop() } else { send() } } label: { Image(systemName: chat.writing ? "stop.fill" : "arrow.up").font(.system(size: 15, weight: .bold)).foregroundStyle(.white).frame(width: 38, height: 38).background(chat.writing ? AppTheme.thermalOrange : ready ? AppTheme.cpuPerf : AppTheme.textMuted.opacity(0.4)).clipShape(Circle()) }.accessibilityLabel(chat.writing ? "Parar" : "Enviar").disabled(!chat.writing && !ready)
            }
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    Button { picking = true } label: { chip("Anexar", "paperclip", false) }
                    Button { chat.think.toggle() } label: { chip("Pensar antes", "brain", chat.think) }
                    Button { chat.useWeb.toggle() } label: { chip("Internet", "globe", chat.useWeb) }
                    Button { chat.useMac.toggle() } label: { chip("Ver os Macs", "memorychip", chat.useMac) }.disabled(chat.writing)
                    if remote.order.count > 1 { Menu { ForEach(remote.order, id: \.self) { id in Button("\(ChatStore.short(remote.offers[id]?.model ?? "")) no \(remote.name(id))") { remote.picked = id } } } label: { chip("Trocar modelo", "cpu", false) } }
                }
            }.scrollIndicators(.hidden)
            HStack { if let id = remote.chosen, let o = remote.offers[id] { Circle().fill(AppTheme.gpuDevice).frame(width: 7, height: 7); Text("\(ChatStore.short(o.model)), \(o.macs.count) \(o.macs.count == 1 ? "Mac" : "Macs")").lineLimit(1) } else { Text("Nenhum modelo ligado") }; Spacer(); if let p = chat.pace { Text(p.short).fontWeight(.semibold).monospacedDigit().foregroundStyle(chat.writing ? AppTheme.gpuDevice : AppTheme.textSecondary) } }.font(.system(size: 12)).foregroundStyle(AppTheme.textSecondary)
        }.padding(13).background(AppTheme.bgCard).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous)).padding(.horizontal, 12).padding(.bottom, 8)
    }
    private func chip(_ t: String, _ icon: String, _ on: Bool) -> some View { HStack(spacing: 5) { Image(systemName: icon); Text(t) }.font(.system(size: 13, weight: .medium)).foregroundStyle(on ? AppTheme.cpuPerf : AppTheme.textSecondary).padding(.horizontal, 11).frame(height: 34).background(on ? AppTheme.cpuPerf.opacity(0.16) : Color.white.opacity(0.06)).clipShape(Capsule()) }

    private var list: some View {
        let homes = chat.all.reduce(into: [String]()) { let h = $1.home ?? chat.me; if !$0.contains(h) { $0.append(h) } }.sorted { ($0 == chat.me ? 0 : 1, $0) < ($1 == chat.me ? 0 : 1, $1) }
        return NavigationStack {
            List {
                if homes.count > 1 { Picker("Aparelho", selection: $only) { Text("Todos").tag(String?.none); ForEach(homes, id: \.self) { h in Text(h == chat.me ? "Este iPhone" : chat.all.first { $0.home == h }?.place ?? "Aparelho").tag(String?.some(h)) } } }
                let shown = chat.all.filter { only == nil || ($0.home ?? chat.me) == only }
                Section { ForEach(shown) { c in Button { chat.current = c.id; history = false } label: { VStack(alignment: .leading, spacing: 3) { HStack { Text(c.title).foregroundStyle(AppTheme.textPrimary).lineLimit(1); if chat.isWriting(c.id) { Circle().fill(AppTheme.gpuDevice).frame(width: 7, height: 7).accessibilityLabel("Respondendo agora") } }; Text((chat.isMine(c) ? "Este iPhone, " : "\(c.place ?? "Outro aparelho"), ") + c.last.formatted(.relative(presentation: .named).locale(Locale(identifier: "pt_BR")))).font(.caption).foregroundStyle(AppTheme.textSecondary) } } }
                    .onDelete { i in erase = i.map { shown[$0].id } } } footer: { let late = remote.peers.list.filter { sync.old.contains($0.id) }.map(\.name); if !late.isEmpty { Text("Atualize o MonitorMac em \(late.joined(separator: " e ")) para ver as conversas de lá.") } }
            }.navigationTitle("Conversas").navigationBarTitleDisplayMode(.inline).toolbar { Button("Fechar") { history = false } }
                .confirmationDialog("Apagar em todos os aparelhos?", isPresented: Binding(get: { !erase.isEmpty }, set: { if !$0 { erase = [] } }), titleVisibility: .visible) { Button("Apagar", role: .destructive) { erase.forEach(chat.remove); erase = [] } }
        }.preferredColorScheme(.dark)
    }

    private func send() { guard ready, !chat.writing else { return }; let t = text, f = file; text = ""; file = nil; note = nil; chat.send(t, file: f?.name, attached: f?.text) }
    private func attach(_ u: URL) {
        let on = u.startAccessingSecurityScopedResource(); defer { if on { u.stopAccessingSecurityScopedResource() } }
        guard let n = try? TaskLink.size(of: u), n < 2_000_000, let s = try? String(contentsOf: u, encoding: .utf8) else { note = "Só dá para anexar arquivos de texto ou código, de até 2 MB."; return }
        let most = (chat.brain?.context ?? 8192) * 3 / 2; note = s.count > most ? "O arquivo é longo: só o começo vai na pergunta." : nil; file = (u.lastPathComponent, String(s.prefix(most)))
    }
}
