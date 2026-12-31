import SwiftUI

/// Tela inicial: os aparelhos em cima e todas as conversas embaixo, de onde quer que elas sejam.
struct ChatsView: View {
    @Binding var tab: Tab
    @ObservedObject private var chat = ChatStore.shared
    @ObservedObject private var seen = ChatSeen.shared
    @ObservedObject private var tasks = PhoneTasks.shared
    @ObservedObject private var peers = TaskPeers.shared
    @ObservedObject private var remote = RemoteAI.shared
    @ObservedObject private var phone = LocaliPhoneStore.shared
    @ObservedObject private var sync = ChatSync.shared
    @State private var open = Demo.chat
    @State private var find = ""
    @State private var only: String? // "novas" ou a identificação do aparelho
    @State private var erase: Conversation?
    @State private var mac: TaskPeer? = Demo.page

    private var known: [TaskPeer] { peers.list.filter { $0.outboundSecret != nil } }
    private var shown: [Conversation] {
        let words = find.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).split(separator: " ")
        return chat.all.filter { c in
            (only == nil || (only == "novas" ? seen.unread(c) || chat.isAsking(c.id) : (c.home ?? chat.me) == only)) && (words.isEmpty || { let t = ([c.title, c.place ?? ""] + c.messages.map(\.text)).joined(separator: "\n").folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil); return words.allSatisfy { t.contains($0) } }())
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if find.isEmpty { faces.listRowInsets(EdgeInsets()).listRowSeparator(.hidden).listRowBackground(Color.clear) }
                filters.listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 6, trailing: 0)).listRowSeparator(.hidden).listRowBackground(Color.clear)
                ForEach(shown) { c in
                    Button { go(c.id) } label: { ChatRow(c: c, unread: seen.unread(c)) }.buttonStyle(.plain)
                        .listRowBackground(Color.clear).listRowInsets(EdgeInsets(top: 9, leading: 16, bottom: 9, trailing: 16)).listRowSeparatorTint(AppTheme.borderHairline).alignmentGuide(.listRowSeparatorLeading) { _ in 66 }
                        .swipeActions(edge: .trailing) { Button { erase = c } label: { Label("Apagar", systemImage: "trash") }.tint(AppTheme.thermalHot) }
                        .swipeActions(edge: .leading) { if seen.unread(c) { Button { seen.mark(c) } label: { Label("Lida", systemImage: "checkmark.message") }.tint(AppTheme.cpuPerf) } }
                }
                if shown.isEmpty { empty.listRowSeparator(.hidden).listRowBackground(Color.clear) }
                late.listRowSeparator(.hidden).listRowBackground(Color.clear)
            }
            .listStyle(.plain).scrollContentBackground(.hidden).background(AppTheme.bgCanvas).environment(\.defaultMinListRowHeight, 1)
            .navigationTitle("Conversas").searchable(text: $find, prompt: "Procurar nas conversas")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button { go(nil) } label: { Image(systemName: "square.and.pencil") }.accessibilityLabel("Conversa nova") } }
            .navigationDestination(isPresented: $open) { PhoneChatView() }
            .navigationDestination(item: $mac) { MacPage(peer: $0) }
            .onChange(of: open) { if !open { if let c = chat.conversation { seen.mark(c) }; chat.current = nil } }
            .confirmationDialog("Apagar esta conversa de todos os aparelhos?", isPresented: Binding(get: { erase != nil }, set: { if !$0 { erase = nil } }), titleVisibility: .visible) { Button("Apagar", role: .destructive) { if let e = erase { withAnimation { chat.remove(e.id) } }; erase = nil } }
        }
    }
    private func go(_ id: UUID?) { chat.current = id; open = true }

    /// Um círculo por aparelho: o anel é o uso do processador agora.
    private var faces: some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 18) {
                Button { tab = .phone } label: { face("iPhone", "Este iPhone", phone.snapshot?.cpuTotalPercent, true) }
                ForEach(known) { p in Button { mac = p } label: { face(p.name, Look.short(p.name), tasks.states[p.id]?.load?.cpu, tasks.states[p.id] != nil, remote.offers[p.id] != nil, tasks.states[p.id]?.jobs.contains { $0.phase == "rodando" } == true) } }
                if known.isEmpty { Button { tab = .macs } label: { VStack(spacing: 7) { Image(systemName: "plus").font(.system(size: 22, weight: .medium)).foregroundStyle(AppTheme.cpuPerf).frame(width: 66, height: 66).background(AppTheme.bgCard).clipShape(Circle()); Text("Adicionar Mac").font(.caption).foregroundStyle(AppTheme.textSecondary) } } }
            }.buttonStyle(.plain).padding(.horizontal, 16).padding(.vertical, 6)
        }.scrollIndicators(.hidden)
    }
    private func face(_ name: String, _ label: String, _ cpu: Double?, _ on: Bool, _ model: Bool = false, _ work: Bool = false) -> some View {
        VStack(spacing: 7) {
            ZStack {
                if on { Ring(value: cpu ?? 0, color: (cpu ?? 0) > 85 ? AppTheme.thermalOrange : AppTheme.gpuDevice, width: 3) } else { Circle().stroke(AppTheme.textMuted.opacity(0.35), lineWidth: 2) }
                DeviceFace(name: name, size: 54).saturation(on ? 1 : 0).opacity(on ? 1 : 0.55)
            }.frame(width: 66, height: 66)
            .overlay(alignment: .bottomTrailing) { if on, model || work { Image(systemName: model ? "sparkle" : "hammer.fill").font(.system(size: 10, weight: .bold)).foregroundStyle(.white).frame(width: 22, height: 22).background(model ? AppTheme.cpuPerf : AppTheme.thermalOrange).clipShape(Circle()).overlay(Circle().stroke(AppTheme.bgCanvas, lineWidth: 2.5)) } }
            Text(label).font(.caption).foregroundStyle(on ? AppTheme.textPrimary : AppTheme.textMuted).lineLimit(1)
        }.frame(width: 78).accessibilityElement(children: .ignore).accessibilityLabel("\(label), \(on ? cpu.map { "no ar, processador em \(Int($0))%" } ?? "no ar" : "fora do ar")\(model ? ", com modelo ligado" : "")")
    }

    private var filters: some View {
        let homes = chat.all.reduce(into: [(String, String)]()) { l, c in let h = c.home ?? chat.me; if !l.contains(where: { $0.0 == h }) { l.append((h, h == chat.me ? "Este iPhone" : Look.short(c.place ?? "Aparelho"))) } }.sorted { ($0.0 == chat.me ? 0 : 1, $0.1) < ($1.0 == chat.me ? 0 : 1, $1.1) }
        return ScrollView(.horizontal) { HStack(spacing: 8) { chip("Todas", nil); chip("Não lidas", "novas"); if homes.count > 1 { ForEach(homes, id: \.0) { chip($0.1, $0.0) } } }.padding(.horizontal, 16) }.scrollIndicators(.hidden)
    }
    private func chip(_ t: String, _ k: String?) -> some View {
        let on = only == k
        return Button { withAnimation(.snappy) { only = on ? nil : k } } label: { Text(t).font(.system(size: 14, weight: .medium)).foregroundStyle(on ? AppTheme.gpuDevice : AppTheme.textSecondary).padding(.horizontal, 14).frame(height: 34).background(on ? AppTheme.gpuDevice.opacity(0.17) : Color.white.opacity(0.07)).clipShape(Capsule()) }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }

    @ViewBuilder private var empty: some View {
        if !find.isEmpty { ContentUnavailableView.search(text: find) }
        else if only != nil { ContentUnavailableView(only == "novas" ? "Tudo lido" : "Nada aqui", systemImage: "checkmark.message") }
        else { ContentUnavailableView { Label("Nenhuma conversa", systemImage: "bubble.left.and.bubble.right") } description: { Text("As conversas dos seus Macs aparecem aqui. Você também pode começar uma.") } actions: { Button("Conversa nova") { go(nil) }.buttonStyle(.borderedProminent) } }
    }
    @ViewBuilder private var late: some View { let l = peers.list.filter { sync.old.contains($0.id) }.map { Look.short($0.name) }; if !l.isEmpty { Text("Atualize o MonitorMac em \(l.joined(separator: " e ")) para ver as conversas de lá.").font(.footnote).foregroundStyle(AppTheme.textSecondary) } }
}

struct ChatRow: View {
    let c: Conversation, unread: Bool
    @ObservedObject private var chat = ChatStore.shared
    private var place: String { chat.isMine(c) ? "iPhone" : c.place ?? "Mac" }
    private var line: (String, Color) {
        if chat.isAsking(c.id) { return ("Quer rodar um comando", AppTheme.cpuSuper) }; if chat.isWriting(c.id) { return ("respondendo", AppTheme.gpuDevice) }; if chat.isQueued(c.id) { return ("esperando um modelo", AppTheme.textSecondary) }
        guard let m = c.messages.last(where: { !$0.text.isEmpty }) else { return ("", AppTheme.textSecondary) }
        return ((m.role == "user" ? "Você: " : "") + Self.plain(m.text).replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression), unread ? AppTheme.textPrimary : AppTheme.textSecondary)
    }
    /// Sem marcas de formatação nem blocos de código.
    static func plain(_ t: String) -> String { let b = MessageView.blocks(String(t.prefix(600))), x = b.filter { !$0.code }.map(\.text).joined(separator: " "); return x.isEmpty ? (b.isEmpty ? "" : "Código") : String(MessageView.rich(String(x.prefix(240))).characters) }
    static func when(_ d: Date) -> String {
        let l = Locale(identifier: "pt_BR"), k = Calendar.current; if k.isDateInToday(d) { return d.formatted(.dateTime.hour().minute().locale(l)) }; if k.isDateInYesterday(d) { return "Ontem" }
        return Date().timeIntervalSince(d) < 6 * 86400 ? d.formatted(.dateTime.weekday(.wide).locale(l)).replacingOccurrences(of: "-feira", with: "") : d.formatted(.dateTime.day(.twoDigits).month(.twoDigits).year(.twoDigits).locale(l))
    }
    var body: some View {
        HStack(spacing: 13) {
            DeviceFace(name: place, size: 52)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) { Text(c.title).font(.system(size: 16.5, weight: .semibold)).foregroundStyle(AppTheme.textPrimary).lineLimit(1); Spacer(minLength: 8); Text(Self.when(c.last)).font(.system(size: 13)).foregroundStyle(unread ? AppTheme.gpuDevice : AppTheme.textMuted) }
                HStack(alignment: .top, spacing: 8) {
                    Text(line.0).font(.system(size: 14.5)).foregroundStyle(line.1).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                    if chat.isWriting(c.id) { TypingDots() } else if chat.isAsking(c.id) { Circle().fill(AppTheme.cpuSuper).frame(width: 11, height: 11).padding(.top, 4) } else if unread { Circle().fill(AppTheme.gpuDevice).frame(width: 11, height: 11).padding(.top, 4).accessibilityLabel("Não lida") }
                }
            }
        }.contentShape(Rectangle())
    }
}

struct TypingDots: View {
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        TimelineView(.animation(minimumInterval: 0.08, paused: still)) { t in
            HStack(spacing: 3.5) { ForEach(0..<3) { i in Circle().fill(AppTheme.gpuDevice).frame(width: 6, height: 6).opacity(still ? 0.8 : 0.3 + 0.7 * max(0, sin(t.date.timeIntervalSinceReferenceDate * 5 - Double(i) * 0.9))) } }.frame(height: 18)
        }.accessibilityLabel("Respondendo")
    }
}
