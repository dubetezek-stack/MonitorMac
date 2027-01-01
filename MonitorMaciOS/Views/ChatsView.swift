import SwiftUI

/// Tela inicial: os aparelhos em cima e todas as conversas embaixo, de onde quer que elas sejam.
struct ChatsView: View {
    @Binding var tab: Tab
    @ObservedObject private var chat = ChatStore.shared
    @ObservedObject private var seen = ChatSeen.shared
    @ObservedObject private var tasks = PhoneTasks.shared
    @ObservedObject private var peers = TaskPeers.shared
    @ObservedObject private var sync = ChatSync.shared
    @State private var open = Demo.chat
    @State private var find = ""
    @State private var device = Demo.device // só as conversas deste aparelho
    @State private var news = false // só as não lidas
    @State private var erase: Conversation?

    private var known: [TaskPeer] { peers.list.filter { $0.outboundSecret != nil } }
    private var shown: [Conversation] {
        let words = find.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).split(separator: " ")
        return chat.all.filter { c in
            (device == nil || home(c) == device) && (!news || fresh(c)) && (words.isEmpty || { let t = ([c.title, c.place ?? ""] + c.messages.map(\.text)).joined(separator: "\n").folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil); return words.allSatisfy { t.contains($0) } }())
        }
    }

    private func home(_ c: Conversation) -> String { c.home ?? chat.me }
    private func fresh(_ c: Conversation) -> Bool { seen.unread(c) || chat.isAsking(c.id) }

    var body: some View {
        NavigationStack {
            List {
                if find.isEmpty || device != nil { faces.listRowInsets(EdgeInsets()).listRowSeparator(.hidden).listRowBackground(Color.clear) }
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
            .onChange(of: open) { if !open { if let c = chat.conversation { seen.mark(c) }; chat.current = nil } }
            .confirmationDialog("Apagar esta conversa de todos os aparelhos?", isPresented: Binding(get: { erase != nil }, set: { if !$0 { erase = nil } }), titleVisibility: .visible) { Button("Apagar", role: .destructive) { if let e = erase { withAnimation { chat.remove(e.id) } }; erase = nil } }
        }
    }
    private func go(_ id: UUID?) { if id == nil, device != chat.me { device = nil }; chat.current = id; open = true } // a conversa nova nasce neste iPhone

    /// Um círculo por aparelho: tocar mostra só as conversas dele; tocar de novo volta a mostrar todas.
    private var faces: some View {
        let count = chat.all.reduce(into: [String: Int]()) { if fresh($1) { $0[home($1), default: 0] += 1 } }
        return ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 18) {
                face(chat.me, "iPhone", "Este iPhone", true, count[chat.me] ?? 0)
                ForEach(known) { p in face(p.id, p.name, Look.short(p.name), tasks.states[p.id] != nil, count[p.id] ?? 0) }
                if known.isEmpty { Button { tab = .macs } label: { VStack(spacing: 7) { Image(systemName: "plus").font(.system(size: 22, weight: .medium)).foregroundStyle(AppTheme.cpuPerf).frame(width: 66, height: 66).background(AppTheme.bgCard).clipShape(Circle()); Text("Adicionar Mac").font(.caption).foregroundStyle(AppTheme.textSecondary) } } }
            }.buttonStyle(.plain).padding(.horizontal, 16).padding(.vertical, 6)
        }.scrollIndicators(.hidden)
    }
    private func face(_ id: String, _ name: String, _ label: String, _ on: Bool, _ new: Int) -> some View {
        let picked = device == id
        return Button { withAnimation(.snappy) { device = picked ? nil : id } } label: {
            VStack(spacing: 7) {
                DeviceFace(name: name, size: 56).saturation(on ? 1 : 0).opacity(on ? 1 : 0.55).frame(width: 66, height: 66)
                    .overlay { if picked { Circle().strokeBorder(AppTheme.gpuDevice, lineWidth: 3) } }
                    .overlay(alignment: .topTrailing) { if new > 0 { Text("\(min(new, 99))").font(.system(size: 12, weight: .bold)).monospacedDigit().foregroundStyle(.black).padding(.horizontal, 6).frame(minWidth: 22, minHeight: 22).background(AppTheme.gpuDevice).clipShape(Capsule()).overlay(Capsule().stroke(AppTheme.bgCanvas, lineWidth: 2.5)) } }
                Text(label).font(.caption.weight(picked ? .semibold : .regular)).foregroundStyle(picked ? AppTheme.gpuDevice : on ? AppTheme.textPrimary : AppTheme.textMuted).lineLimit(1)
            }.frame(width: 78).opacity(device == nil || picked ? 1 : 0.5).contentShape(Rectangle())
        }.accessibilityElement(children: .ignore).accessibilityLabel("Conversas de \(label), \(on ? "no ar" : "fora do ar")\(new > 0 ? ", \(new) não lidas" : "")").accessibilityAddTraits(picked ? [.isButton, .isSelected] : .isButton)
    }

    /// Aparelhos sem círculo em cima (esquecidos, mas com conversas guardadas) ganham um filtro aqui.
    private var filters: some View {
        let others = chat.all.reduce(into: [(String, String)]()) { l, c in let h = home(c); if h != chat.me, !known.contains(where: { $0.id == h }), !l.contains(where: { $0.0 == h }) { l.append((h, Look.short(c.place ?? "Aparelho"))) } }.sorted { $0.1 < $1.1 }
        return ScrollView(.horizontal) { HStack(spacing: 8) { chip("Todas", device == nil && !news) { device = nil; news = false }; chip("Não lidas", news) { news.toggle() }; ForEach(others, id: \.0) { o in chip(o.1, device == o.0) { device = device == o.0 ? nil : o.0 } } }.padding(.horizontal, 16) }.scrollIndicators(.hidden)
    }
    private func chip(_ t: String, _ on: Bool, _ tap: @escaping () -> Void) -> some View {
        Button { withAnimation(.snappy, tap) } label: { Text(t).font(.system(size: 14, weight: .medium)).foregroundStyle(on ? AppTheme.gpuDevice : AppTheme.textSecondary).padding(.horizontal, 14).frame(height: 34).background(on ? AppTheme.gpuDevice.opacity(0.17) : Color.white.opacity(0.07)).clipShape(Capsule()) }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }

    @ViewBuilder private var empty: some View {
        if !find.isEmpty { ContentUnavailableView.search(text: find) }
        else if news { ContentUnavailableView("Tudo lido", systemImage: "checkmark.message") }
        else if device != nil { ContentUnavailableView("Nenhuma conversa neste aparelho", systemImage: "bubble.left.and.bubble.right") }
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
