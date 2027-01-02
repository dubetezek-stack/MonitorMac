import SwiftUI

enum Tab: String, Hashable { case chats, macs, phone, settings }

/// As quatro partes do app: conversas, Macs, este iPhone e ajustes.
struct RootView: View {
    @ObservedObject private var chat = ChatStore.shared
    @ObservedObject private var seen = ChatSeen.shared
    @ObservedObject private var updates = IOSUpdateManager.shared
    @State private var tab: Tab = Demo.tab ?? .chats
    private var hasUpdate: Bool { if case .available = updates.status { return true }; return false }

    var body: some View {
        TabView(selection: $tab) {
            ChatsView(tab: $tab).tabItem { Label("Conversas", systemImage: "bubble.left.and.bubble.right.fill") }.tag(Tab.chats).badge(chat.all.filter { seen.unread($0) || chat.isAsking($0.id) }.count)
            MacsView().tabItem { Label("Macs", systemImage: "macbook.and.iphone") }.tag(Tab.macs)
            PhoneView().tabItem { Label("iPhone", systemImage: "iphone") }.tag(Tab.phone)
            SettingsView().tabItem { Label("Ajustes", systemImage: "gearshape.fill") }.tag(Tab.settings).badge(hasUpdate ? 1 : 0)
        }
        .onAppear { LocaliPhoneStore.shared.start() }
    }
}

// MARK: - Peças usadas em várias telas

/// Desenho e cor de cada aparelho, iguais em todo o app.
enum Look {
    static func icon(_ name: String) -> String { let n = name.lowercased(); return n.contains(": ") ? "chevron.left.forwardslash.chevron.right" : n.contains("iphone") ? "iphone" : n.contains("mini") ? "macmini.fill" : n.contains("studio") ? "macstudio.fill" : n.contains("imac") ? "desktopcomputer" : "laptopcomputer" }
    /// "MacBook Pro de Fulano" → "MacBook Pro". O projeto aberto no editor, "Antigravity: pasta", fica inteiro.
    static func short(_ name: String) -> String { if name.contains(": ") { return name }; let s = name.replacingOccurrences(of: #" (de|do|da) .+$"#, with: "", options: .regularExpression); return s.isEmpty ? name : s }
    private static let colors: [[UInt32]] = [[0x3B9EFF, 0x2563EB], [0xA855F7, 0x7C3AED], [0x2DD4BF, 0x0D9488], [0xFF7A2F, 0xDB2777], [0x30D158, 0x15803D]]
    static func tint(_ name: String) -> LinearGradient {
        let n = name.lowercased(), i = n.contains("iphone") ? 4 : n.contains("mini") ? 2 : n.contains("air") ? 1 : n.contains("pro") ? 0 : n.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF } % 5
        return LinearGradient(colors: colors[i].map { Color(hex: $0) }, startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

struct DeviceFace: View {
    let name: String; var size: CGFloat = 52
    var body: some View { Image(systemName: Look.icon(name)).font(.system(size: size * 0.4, weight: .medium)).foregroundStyle(.white).frame(width: size, height: size).background(Look.tint(name)).clipShape(Circle()).accessibilityHidden(true) }
}

/// Medida em anel, com o número no meio.
struct Ring: View {
    let value: Double, color: Color; var width: CGFloat = 5
    var body: some View {
        ZStack { Circle().stroke(color.opacity(0.18), lineWidth: width); Circle().trim(from: 0, to: min(1, max(0.004, value / 100))).stroke(color, style: .init(lineWidth: width, lineCap: .round)).rotationEffect(.degrees(-90)) }.animation(.smooth(duration: 0.8), value: value)
    }
}

extension View {
    func card(_ pad: CGFloat = 16) -> some View { padding(pad).frame(maxWidth: .infinity, alignment: .leading).background(AppTheme.bgCard).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous)) }
    /// Vidro do iOS 26 em diante; antes disso, material translúcido.
    @ViewBuilder func glass<S: Shape>(_ s: S) -> some View { if #available(iOS 26, *) { glassEffect(.regular.interactive(), in: s) } else { background(.ultraThinMaterial, in: s) } }
}

/// O que a pessoa já leu, só neste iPhone.
@MainActor
final class ChatSeen: ObservableObject {
    static let shared = ChatSeen()
    @Published private var dates: [String: Double]
    private let since: Double
    private init() {
        let d = UserDefaults.standard; dates = d.dictionary(forKey: "Conversas.vistas") as? [String: Double] ?? [:]
        since = d.object(forKey: "Conversas.desde") as? Double ?? Date().timeIntervalSince1970; d.set(since, forKey: "Conversas.desde")
    }
    func unread(_ c: Conversation) -> Bool { c.messages.last?.role == "assistant" && ChatStore.shared.current != c.id && !ChatStore.shared.isWriting(c.id) && c.last.timeIntervalSince1970 > (dates[c.id.uuidString] ?? since) + 0.5 }
    func mark(_ c: Conversation) {
        let t = c.last.timeIntervalSince1970; guard dates[c.id.uuidString] != t else { return }; dates[c.id.uuidString] = t
        if dates.count > 700 { let live = Set(ChatStore.shared.all.map(\.id.uuidString)); dates = dates.filter { live.contains($0.key) } }; UserDefaults.standard.set(dates, forKey: "Conversas.vistas")
    }
}
