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
    @State private var engine: String? // só os deste motor
    @State private var open = Set<String>() // Macs com os que não rodam à mostra
    @Environment(\.dismiss) private var dismiss
    private struct Wish: Identifiable { let mac: TaskPeer; let item: AIMenu.Item?; let now: String; let busy: Bool; var id: String { mac.id + (item?.id ?? "") } }
    private var macs: [TaskPeer] { peers.list.filter { $0.outboundSecret != nil && !$0.isPhone && (only == nil || $0.id == only) } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if engines.count > 1 { filter }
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
                let on = m.items.first { $0.id == m.model }, l = m.items.filter { $0.id != m.model && (engine == nil || $0.engine == engine) }, can = l.filter(runs), no = l.filter { !runs($0) }
                if let on { now(on, m, p) }
                if !can.isEmpty { list(can, m, p) }
                if !no.isEmpty {
                    let show = open.contains(p.id)
                    Button { withAnimation(.snappy) { if show { open.remove(p.id) } else { open.insert(p.id) } } } label: { HStack { Text(no.count == 1 ? "1 não roda neste Mac agora" : "\(no.count) não rodam neste Mac agora"); Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold)).rotationEffect(.degrees(show ? 180 : 0)) }.font(.system(size: 14, weight: .medium)).foregroundStyle(AppTheme.textSecondary).padding(.horizontal, 6).frame(minHeight: 32).contentShape(Rectangle()) }.buttonStyle(.plain)
                    if show { list(no, m, p) }
                }
                if on == nil, l.isEmpty, let engine { Text("Nenhum modelo do \(engine == "Meta" ? "motor da Meta" : engine) neste Mac").font(.system(size: 14)).foregroundStyle(AppTheme.textSecondary).padding(.leading, 6) }
            }
        }
    }
    private func status(_ m: AIMenu?, _ e: String?) -> String {
        if let e { return e }; guard let m else { return "Procurando" }
        switch m.state { case "ligando": return m.text ?? "Ligando"; case "falhou": return m.text ?? "Não ligou"; case "ligado": return "Modelo ligado"; default: if let r = m.rests, let i = m.items.first(where: { $0.id == r }) { return "\(ChatStore.short(i.name)) em descanso. Acorda com uma mensagem" }; return m.items.isEmpty ? "Nenhum modelo neste Mac" : "Nenhum modelo ligado" }
    }
    private func runs(_ i: AIMenu.Item) -> Bool { i.place != "nao" && i.why == nil }

    // MARK: - Motores

    private var engines: [String] { let have = Set(macs.flatMap { all.menus[$0.id]?.items.map(\.engine) ?? [] }); return ["llama.cpp", "oMLX", "Meta"].filter(have.contains) }
    private var filter: some View {
        ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 8) { pill("Todos", nil, AppTheme.textPrimary); ForEach(engines, id: \.self) { pill($0, $0, AppTheme.engine($0)) } } }.scrollClipDisabled()
    }
    private func pill(_ t: String, _ e: String?, _ c: Color) -> some View {
        let on = engine == e
        return Button { withAnimation(.snappy) { engine = e } } label: { HStack(spacing: 7) { if e != nil { Circle().fill(c).frame(width: 8, height: 8) }; Text(t) }.font(.system(size: 14.5, weight: .semibold)).foregroundStyle(on ? c : AppTheme.textSecondary).padding(.horizontal, 15).frame(height: 36).background(on ? c.opacity(0.18) : AppTheme.bgCard).clipShape(Capsule()).overlay(Capsule().stroke(on ? c.opacity(0.45) : .clear)) }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: - Modelos

    private func tags(_ i: AIMenu.Item, _ s: CGFloat) -> some View {
        HStack(spacing: 6) { ModelTag(engine: i.engine, size: s); if let z = i.size, !z.isEmpty { ModelTag(z, size: s) }; if i.quick == true { Image(systemName: "bolt.fill").font(.system(size: s)).foregroundStyle(AppTheme.cpuSuper).accessibilityLabel("Acelerado") } }
    }
    private func place(_ i: AIMenu.Item) -> String { i.why ?? (i.place == "nao" ? "Precisa de mais memória" : i.macs.isEmpty ? i.place == "cluster" ? "Usa o cluster" : "Cabe neste Mac" : i.macs.map(Look.short).joined(separator: " + ")) }
    private func weight(_ i: AIMenu.Item) -> String { Formatters.gb(i.bytes).replacingOccurrences(of: " ", with: "\u{a0}") }

    /// O que está ligado, em destaque e na cor do motor dele.
    private func now(_ i: AIMenu.Item, _ m: AIMenu, _ p: TaskPeer) -> some View {
        let c = AppTheme.engine(i.engine), going = m.state == "ligando", off = all.asked[p.id] == ""
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) { if going { ProgressView().controlSize(.small).tint(c) } else { Circle().fill(AppTheme.gpuDevice).frame(width: 9, height: 9) }; Text(going ? m.text ?? "Ligando" : m.busy ? "Respondendo" : "Ligado agora").font(.system(size: 13.5, weight: .semibold)).foregroundStyle(going ? AppTheme.textSecondary : AppTheme.gpuDevice).lineLimit(2); Spacer(); tags(i, 12) }
            Text(ChatStore.short(i.name)).font(.system(size: 22, weight: .bold)).fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 3) { Label(place(i), systemImage: i.macs.count > 1 ? "point.3.connected.trianglepath.dotted" : "laptopcomputer").labelStyle(.titleAndIcon); Text([weight(i), i.born ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")) }.font(.system(size: 13.5)).foregroundStyle(AppTheme.textSecondary)
                Spacer(minLength: 8)
                Button { wanted = Wish(mac: p, item: nil, now: ChatStore.short(i.name), busy: m.busy) } label: { if off { ProgressView() } else { Text("Desligar") } }.buttonStyle(.bordered).tint(AppTheme.thermalOrange).buttonBorderShape(.capsule).font(.system(size: 15, weight: .semibold)).disabled(all.asked[p.id] != nil)
            }
        }.padding(18).background(LinearGradient(colors: [c.opacity(0.30), c.opacity(0.07)], startPoint: .topLeading, endPoint: .bottomTrailing)).background(AppTheme.bgCard).clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(c.opacity(0.35)))
    }
    private func list(_ l: [AIMenu.Item], _ m: AIMenu, _ p: TaskPeer) -> some View {
        VStack(spacing: 0) { ForEach(l) { i in row(i, m, p); if i.id != l.last?.id { Divider().padding(.leading, 62) } } }.background(AppTheme.bgCard).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
    private func row(_ i: AIMenu.Item, _ m: AIMenu, _ p: TaskPeer) -> some View {
        let no = !runs(i), c = AppTheme.engine(i.engine), going = all.asked[p.id] == i.id
        return HStack(spacing: 12) {
            Image(systemName: m.rests == i.id ? "moon.fill" : "sparkle").font(.system(size: 16, weight: .semibold)).foregroundStyle(c).frame(width: 36, height: 36).background(c.opacity(0.16)).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(ChatStore.short(i.name)).font(.system(size: 16, weight: .semibold)).lineLimit(2)
                tags(i, 11)
                Text("\(m.rests == i.id ? "Em descanso" : place(i)), \(weight(i))").foregroundStyle(no ? AppTheme.cpuSuper : AppTheme.textSecondary).fixedSize(horizontal: false, vertical: true)
                if let b = i.born, !b.isEmpty { Text(b).foregroundStyle(AppTheme.textMuted) }
            }.font(.system(size: 13)).frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
            if going { ProgressView() }
            else if !no { Button("Ligar") { if let now = m.items.first(where: { $0.id == m.model }) { wanted = Wish(mac: p, item: i, now: ChatStore.short(now.name), busy: m.busy) } else { all.power(i, on: p.id) } }.buttonStyle(.bordered).tint(c).accessibilityLabel("Ligar \(ChatStore.short(i.name))") }
        }.buttonBorderShape(.capsule).font(.system(size: 15, weight: .semibold)).disabled(all.asked[p.id] != nil).padding(.horizontal, 14).padding(.vertical, 13).opacity(no ? 0.75 : 1)
    }
}
