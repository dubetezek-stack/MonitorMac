import SwiftUI
import LocalAuthentication

/// Comandos que a IA roda nos Macs, decididos pelo iPhone: em cada Mac, autorizar um por um daqui ou liberar tudo (Full).
struct PhoneCommandsView: View {
    @ObservedObject private var sync = ChatSync.shared
    @ObservedObject private var peers = TaskPeers.shared
    @State private var wanted: TaskPeer? // esperando confirmar o Full
    @State private var busy: String?
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss
    private var macs: [TaskPeer] { peers.list.filter { $0.outboundSecret != nil && !$0.isPhone } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if macs.isEmpty { ContentUnavailableView("Nenhum Mac autorizado", systemImage: "laptopcomputer.slash", description: Text("Autorize um Mac na aba Macs.")).padding(.top, 40) }
                    else {
                        Text("Quem decide os comandos que a IA pede em cada Mac, no que você perguntar deste iPhone. Vale também para as conversas do editor de código aberto nele.").font(.system(size: 15)).foregroundStyle(AppTheme.textSecondary).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
                        VStack(spacing: 0) { ForEach(macs) { p in row(p); if p.id != macs.last?.id { Divider().padding(.leading, 66) } } }.background(AppTheme.bgCard).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                        if let problem { Text(problem).font(.system(size: 14)).foregroundStyle(AppTheme.cpuSuper).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4) }
                        Text("Mesmo no Full, ela pergunta antes de apagar o disco ou a sua pasta pessoal inteira. Para tirar a permissão pelo Mac, abra IA Config.").font(.system(size: 13)).foregroundStyle(AppTheme.textSecondary).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
                    }
                }.padding(16).foregroundStyle(AppTheme.textPrimary)
            }
            .background(AppTheme.bgCanvas).navigationTitle("Comandos no Mac").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Pronto") { dismiss() } } }
            .alert("Ligar o Full em \(Look.short(wanted?.name ?? ""))?", isPresented: Binding(get: { wanted != nil }, set: { if !$0 { wanted = nil } }), presenting: wanted) { p in
                Button("Ligar o Full") { Task { await raise(p, .full) } }; Button("Cancelar", role: .cancel) {}
            } message: { _ in Text("A IA roda comandos sem perguntar, com as mesmas permissões que você tem no Terminal. Um erro dela pode mudar ou apagar arquivos, e isso não tem desfazer.") }
        }
    }

    private func row(_ p: TaskPeer) -> some View {
        let now = sync.rights[p.id]
        return HStack(spacing: 12) {
            DeviceFace(name: p.name, size: 38)
            VStack(alignment: .leading, spacing: 2) {
                Text(Look.short(p.name)).font(.system(size: 16.5, weight: .semibold))
                Text(now.map(Self.about) ?? (sync.near.contains(p.id) ? "Atualize o MonitorMac neste Mac" : "Fora do ar")).font(.system(size: 13)).foregroundStyle(now == .full ? AppTheme.thermalOrange : AppTheme.textSecondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 6)
            if busy == p.id { ProgressView() } else if let now {
                Menu {
                    Picker("Comandos", selection: Binding(get: { now }, set: { choose(p, $0, now) })) { Label("Só no Mac", systemImage: "laptopcomputer").tag(AIRight.mac); Label("Autorizar daqui", systemImage: "hand.tap").tag(AIRight.each); Label("Full, sem perguntar", systemImage: "bolt").tag(AIRight.full) }
                } label: { HStack(spacing: 5) { Text(now == .full ? "Full" : now == .each ? "Daqui" : "Só no Mac").font(.system(size: 15, weight: .medium)); Image(systemName: "chevron.up.chevron.down").font(.system(size: 11, weight: .semibold)) }.foregroundStyle(now == .full ? AppTheme.thermalOrange : AppTheme.cpuPerf).frame(minHeight: 44).contentShape(Rectangle()) }
                .accessibilityLabel("Comandos em \(Look.short(p.name))").accessibilityValue(Self.about(now))
            }
        }.padding(.horizontal, 16).padding(.vertical, 10).disabled(busy != nil)
    }
    private static func about(_ r: AIRight) -> String { switch r { case .mac: return "Cada comando é autorizado no Mac"; case .each: return "Cada comando aparece aqui para você autorizar"; case .full: return "Roda comandos sem perguntar" } }

    private func choose(_ p: TaskPeer, _ r: AIRight, _ now: AIRight) { guard r != now else { return }; if r == .full { wanted = p } else { Task { if r > now { await raise(p, r) } else { await set(p, r) } } } }
    /// Dar mais permissão pede o Face ID ou o código do iPhone, para valer só com a pessoa presente.
    private func raise(_ p: TaskPeer, _ r: AIRight) async {
        problem = nil; let c = LAContext(); var e: NSError?
        guard c.canEvaluatePolicy(.deviceOwnerAuthentication, error: &e) else { problem = "Crie um código de bloqueio no iPhone para poder autorizar comandos daqui."; return }
        guard (try? await c.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: r == .full ? "Liberar a IA para rodar comandos em \(Look.short(p.name))" : "Autorizar por aqui os comandos em \(Look.short(p.name))")) == true else { return }
        await set(p, r)
    }
    private func set(_ p: TaskPeer, _ r: AIRight) async { problem = nil; busy = p.id; defer { busy = nil }; do { try await sync.grant(p.id, r) } catch { problem = error.localizedDescription } }
}
