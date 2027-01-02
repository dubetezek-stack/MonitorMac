import SwiftUI

/// Os modelos de cada Mac autorizado. O iPhone pede, e quem liga é o Mac.
@MainActor
final class PhoneModels: ObservableObject {
    static let shared = PhoneModels()
    @Published private(set) var menus: [String: AIMenu] = [:]
    @Published private(set) var errors: [String: String] = [:]
    /// O Mac não aceitou o último pedido. Fica na tela até o próximo.
    @Published private(set) var notes: [String: String] = [:]
    /// Pedido a caminho, por Mac: o modelo escolhido, ou "" para desligar.
    @Published private(set) var asked: [String: String] = [:]
    private var order: [String: Int] = [:]
    private var fixed = false

    func refresh(_ only: String?) async {
        guard !fixed else { return }; let all = TaskPeers.shared.list.filter { $0.outboundSecret != nil && !$0.isPhone && (only == nil || $0.id == only) }.map(\.id)
        await withTaskGroup(of: Void.self) { g in for id in all where asked[id] == nil { g.addTask { await self.ask(id, "modelos", nil) } } }
    }
    func power(_ item: AIMenu.Item?, on id: String) {
        guard asked[id] == nil, !fixed else { return }; asked[id] = item?.id ?? ""; notes[id] = nil
        Task { await ask(id, item == nil ? "modelo-desligar" : "modelo-ligar", item?.id); asked[id] = nil; if item != nil, notes[id] == nil { RemoteAI.shared.picked = id } }
    }
    /// Só vale a resposta do último pedido: uma consulta antiga não desfaz o que a pessoa acabou de mandar.
    private func ask(_ id: String, _ op: String, _ job: String?) async {
        let n = (order[id] ?? 0) + 1; order[id] = n
        do {
            guard let m = try await RemoteAI.shared.call(id, op, job: job, timeout: 10).menu else { throw TaskError(.refused, "Atualize o MonitorMac neste Mac") }
            guard order[id] == n else { return }; let was = menus[id]?.state; menus[id] = m; errors[id] = nil
            if m.state != was || op != "modelos" { await RemoteAI.shared.refresh() } // a conversa já pode usar o modelo novo
        } catch { guard order[id] == n else { return }; if op == "modelos" { errors[id] = error.localizedDescription; menus[id] = nil } else { notes[id] = error.localizedDescription } }
    }
    #if DEBUG
    func demo(_ m: [String: AIMenu], errors e: [String: String]) { fixed = true; menus = m; errors = e }
    #endif
}

struct PhoneModelsView: View {
    var only: String?
    @ObservedObject private var all = PhoneModels.shared
    @ObservedObject private var peers = TaskPeers.shared
    @ObservedObject private var remote = RemoteAI.shared
    @State private var wanted: Wish?
    @Environment(\.dismiss) private var dismiss
    private struct Wish: Identifiable { let mac: TaskPeer; let item: AIMenu.Item?; let now: String; let busy: Bool; var id: String { mac.id + (item?.id ?? "") } }
    private var macs: [TaskPeer] { peers.list.filter { $0.outboundSecret != nil && !$0.isPhone && (only == nil || $0.id == only) } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    ForEach(macs) { section($0) }
                    if macs.isEmpty { ContentUnavailableView("Nenhum Mac autorizado", systemImage: "laptopcomputer.slash", description: Text("Autorize um Mac na aba Macs.")).padding(.top, 60) }
                }.padding(16).foregroundStyle(AppTheme.textPrimary)
            }
            .background(AppTheme.bgCanvas).navigationTitle("Modelos").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Pronto") { dismiss() } } }
            .task { while !Task.isCancelled { await all.refresh(only); try? await Task.sleep(for: .seconds(all.menus.values.contains { $0.state == "ligando" } ? 1 : 4)) } }
            .confirmationDialog(question, isPresented: Binding(get: { wanted != nil }, set: { if !$0 { wanted = nil } }), titleVisibility: .visible, presenting: wanted) { w in
                Button(w.item == nil ? "Desligar" : "Trocar", role: w.item == nil ? .destructive : nil) { all.power(w.item, on: w.mac.id) }
            } message: { w in Text(w.busy ? "Ele está respondendo agora, e a resposta vai parar no meio." : w.item == nil ? "A memória volta a ficar livre." : "O \(w.now) vai ser desligado.") }
        }
    }
    private var question: String { wanted.map { w in w.item.map { "Trocar para \(ChatStore.short($0.name))?" } ?? "Desligar o \(w.now)?" } ?? "" }

    @ViewBuilder private func section(_ p: TaskPeer) -> some View {
        let m = all.menus[p.id], e = all.errors[p.id]
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 11) {
                DeviceFace(name: p.name, size: 38)
                VStack(alignment: .leading, spacing: 1) { Text(Look.short(p.name)).font(.system(size: 17, weight: .semibold)); Text(status(m, e)).font(.system(size: 13)).foregroundStyle(m?.state == "ligado" ? AppTheme.gpuDevice : e != nil || m?.state == "falhou" ? AppTheme.cpuSuper : AppTheme.textSecondary).fixedSize(horizontal: false, vertical: true) }
                Spacer()
                if m == nil, e == nil { ProgressView() }
            }.padding(.leading, 4)
            if let n = all.notes[p.id] { Text(n).font(.system(size: 13.5)).foregroundStyle(AppTheme.cpuSuper).fixedSize(horizontal: false, vertical: true).padding(.leading, 4) }
            if let m, !m.items.isEmpty {
                VStack(spacing: 0) { let l = sorted(m); ForEach(l) { i in row(i, m, p); if i.id != l.last?.id { Divider().padding(.leading, 16) } } }.background(AppTheme.bgCard).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
        }
    }
    private func status(_ m: AIMenu?, _ e: String?) -> String {
        if let e { return e }; guard let m else { return "Procurando" }
        switch m.state { case "ligando": return m.text ?? "Ligando"; case "falhou": return m.text ?? "Não ligou"; case "ligado": return "Modelo ligado"; default: if let r = m.rests, let i = m.items.first(where: { $0.id == r }) { return "\(ChatStore.short(i.name)) em descanso. Acorda com uma mensagem" }; return m.items.isEmpty ? "Nenhum modelo neste Mac" : "Nenhum modelo ligado" }
    }
    private func sorted(_ m: AIMenu) -> [AIMenu.Item] { m.items.filter { $0.id == m.model } + m.items.filter { $0.id != m.model && $0.place != "nao" } + m.items.filter { $0.id != m.model && $0.place == "nao" } }

    private func row(_ i: AIMenu.Item, _ m: AIMenu, _ p: TaskPeer) -> some View {
        let mine = i.id == m.model, no = i.place == "nao" && !mine, going = all.asked[p.id] == i.id || (mine && m.state == "ligando")
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(i.name).font(.system(size: 15.5, weight: .medium)).lineLimit(2).truncationMode(.middle)
                Text(no ? "Precisa de mais memória, \(Formatters.gb(i.bytes))" : [i.macs.isEmpty ? i.place == "cluster" ? "Usa o cluster" : "Cabe neste Mac" : i.macs.map(Look.short).joined(separator: " + "), Formatters.gb(i.bytes).replacingOccurrences(of: " ", with: "\u{a0}"), i.engine].filter { !$0.isEmpty }.joined(separator: ", ")).font(.system(size: 13)).foregroundStyle(AppTheme.textSecondary)
                if let b = i.born, !b.isEmpty { Text(b).font(.system(size: 13)).foregroundStyle(AppTheme.textSecondary) }
            }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
            if going { ProgressView() }
            if mine { Button("Desligar") { wanted = Wish(mac: p, item: nil, now: ChatStore.short(i.name), busy: m.busy) }.buttonStyle(.bordered).tint(AppTheme.thermalOrange) }
            else if !no, !going { Button("Ligar") { if let now = m.items.first(where: { $0.id == m.model }) { wanted = Wish(mac: p, item: i, now: ChatStore.short(now.name), busy: m.busy) } else { all.power(i, on: p.id) } }.buttonStyle(.borderedProminent) }
        }.buttonBorderShape(.capsule).font(.system(size: 14.5, weight: .medium)).disabled(all.asked[p.id] != nil).padding(.horizontal, 16).padding(.vertical, 13).opacity(no ? 0.55 : 1)
    }
}
