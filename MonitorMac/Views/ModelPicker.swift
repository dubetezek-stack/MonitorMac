import SwiftUI

/// Painel de modelos do chat. Não é um menu do sistema: ele refazia o menu a cada leitura dos Macs, e a lista fechava na mão da pessoa.
struct ModelPicker: View {
    @ObservedObject var cluster: AICluster
    @ObservedObject var models = AIModels.shared
    @ObservedObject var peers: TaskPeers
    @ObservedObject var remote = RemoteAI.shared
    @ObservedObject var chat = ChatStore.shared
    @ObservedObject private var omlx = OMLX.shared
    @ObservedObject private var meta = MetaMotor.shared
    /// O modelo que vale agora: o ligado ou, com tudo desligado, o escolhido.
    var model: AIModel?
    var far: String?
    var choose: (AIModel) -> Void
    var power: () -> Void
    var openCluster: () -> Void
    var close: () -> Void
    /// A ordem de quando o painel abriu. Nada muda de lugar embaixo do cursor.
    @State private var order: [String]
    @State private var size: Int?
    static let top = 5

    init(cluster: AICluster = .shared, model: AIModel?, far: String?, choose: @escaping (AIModel) -> Void, power: @escaping () -> Void, openCluster: @escaping () -> Void, close: @escaping () -> Void) {
        self.cluster = cluster; peers = cluster.peers; self.model = model; self.far = far; self.choose = choose; self.power = power; self.openCluster = openCluster; self.close = close
        let l = AIModels.shared.ranked(fits: cluster.alone).map(\.id), on = cluster.isBusy ? model?.id : nil
        _order = State(initialValue: l.filter { $0 == on } + l.filter { $0 != on })
    }
    private var list: [AIModel] { let l = models.list; return order.compactMap { id in l.first { $0.id == id } } + l.filter { !order.contains($0.id) } }

    var body: some View {
        let all = list, first = Array(all.prefix(Self.top)), rest = Array(all.dropFirst(Self.top))
        VStack(alignment: .leading, spacing: 8) {
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    if !remote.order.isEmpty { head("Já ligado em outro Mac"); ForEach(remote.order, id: \.self, content: distant) }
                    head(rest.isEmpty ? "Modelos" : "Mais usados", status)
                    if case .failed(let e) = cluster.state { TaskNote(e, AppTheme.thermalOrange).padding(.horizontal, 8).padding(.bottom, 4) }
                    if all.isEmpty { Text("Nenhum modelo neste Mac. Baixe um em IA Config.").foregroundStyle(AppTheme.textSecondary).padding(8) }
                    ForEach(first, content: row)
                    if !rest.isEmpty { head("Outros modelos", "\(rest.count)").padding(.top, 6); ForEach(rest, content: row) }
                }.padding(.trailing, 2)
            }.frame(maxHeight: 372).fixedSize(horizontal: false, vertical: true)
            macs
            talk
            if model != nil { card { Toggle(isOn: Binding(get: { cluster.isBusy }, set: { on in if on { power() } else { chat.unqueue(); cluster.stop() } })) { Text(going ? "Ligando o modelo" : "Modelo ligado").frame(maxWidth: .infinity, alignment: .leading); Text(going ? "Desligue para cancelar" : cluster.isBusy ? "Desligue para liberar a memória dos Macs" : "A primeira mensagem também liga").font(.system(size: 11)).foregroundStyle(AppTheme.textSecondary) }.toggleStyle(.switch).controlSize(.small) } }
            Button { close(); openCluster() } label: { HStack { Text("Baixar modelos e ajustar os Macs"); Spacer(); Image(systemName: "arrow.up.forward").font(.system(size: 10, weight: .semibold)) }.padding(.horizontal, 10).padding(.vertical, 3).contentShape(Rectangle()) }.buttonStyle(.plain).foregroundStyle(AppTheme.textSecondary)
        }
        .font(.system(size: 12.5)).foregroundStyle(AppTheme.textPrimary).padding(10).frame(width: 452)
        .background(AppTheme.bgCard.scaleEffect(1.5)) // passa da borda para pintar também a seta do painel
    }

    private var going: Bool { if case .starting = cluster.state { return true }; return false }
    private var status: String { switch cluster.state { case .on: return "ligado"; case .starting: return "ligando"; case .failed: return "não ligou"; case .off: return cluster.resting != nil ? "em descanso" : "desligado" } }
    private func head(_ t: String, _ more: String = "") -> some View { HStack { Text(t).fontWeight(.semibold); Spacer(); Text(more) }.font(.system(size: 11)).foregroundStyle(AppTheme.textSecondary).padding(.horizontal, 8).padding(.vertical, 4) }
    private func card<V: View>(@ViewBuilder _ v: () -> V) -> some View { VStack(alignment: .leading, spacing: 8, content: v).frame(maxWidth: .infinity, alignment: .leading).padding(10).background(Color.white.opacity(0.045)).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous)) }

    // MARK: - Modelos

    private func row(_ m: AIModel) -> some View {
        let busy = cluster.isBusy && cluster.model?.id == m.id, mine = far == nil && model?.id == m.id, w = cluster.place(m), off = !m.motor.ready, no = w.place == .no && !busy
        return PickRow(icon: "sparkle", tint: busy ? (going ? AppTheme.cpuSuper : AppTheme.gpuDevice) : mine ? AppTheme.cpuPerf : AppTheme.textMuted, on: mine, help: m.name + (m.size.isEmpty ? "" : "\nQuantização \(m.size): quanto menor o número, menor e mais rápido o modelo, e um pouco menos preciso")) { close(); if off { openCluster() } else { choose(m) } } content: {
            HStack(spacing: 6) { Text(ChatStore.short(m.name)).fontWeight(.medium).lineLimit(1).truncationMode(.middle); if !m.size.isEmpty { AIView.tag(m.size, AppTheme.textSecondary) }; AIView.tag(m.motor); if m.quick { Image(systemName: "bolt.fill").font(.system(size: 9)).foregroundStyle(AppTheme.cpuSuper).help("Acelerado: uma parte pequena adianta as próximas palavras e o modelo confere") } }
            Text(about(m, w.shares.map(\.id), w.place, busy)).foregroundStyle(off || no ? AppTheme.thermalOrange : AppTheme.textSecondary).font(.system(size: 11)).lineLimit(1)
            if let b = models.born(m) { Text(b.text).font(.system(size: 11)).foregroundStyle(AppTheme.textMuted).lineLimit(1) }
        }.disabled(no && !off).opacity(no && !off ? 0.72 : 1)
    }
    /// Onde roda e quanto pesa.
    private func about(_ m: AIModel, _ ids: [String], _ place: AICluster.Place, _ busy: Bool) -> String {
        let b = Formatters.gb(m.bytes)
        if busy { if case .starting(let s) = cluster.state { return s }; return together(cluster.parts.map { mac($0.name) }) + ", \(b)" }
        if !m.motor.ready { return m.motor == .meta && !MetaMotor.fits ? "O motor da Meta pede o macOS 26.2" : "Falta instalar o motor \(m.motor == .meta ? "da Meta" : m.engine). Toque para abrir IA Config" }
        if place == .no { return m.splits ? "Precisa de mais memória, \(b)" : "Não cabe neste Mac, e este formato não divide, \(b)" }
        if cluster.resting?.id == m.id { return "Em descanso: volta quando você escrever, \(b)" }
        if let h = m.home { return "Em \(mac(h.name)). Copia para este Mac ao ligar, \(b)" }
        return (ids.isEmpty ? place == .here ? "Neste Mac" : "Usa o cluster" : together(ids.map(name))) + ", \(b)"
    }
    private func distant(_ id: String) -> some View {
        let o = remote.offers[id]
        return PickRow(icon: "laptopcomputer", tint: AppTheme.gpuDevice, on: far == id, help: o?.model ?? "") { close(); if cluster.isBusy || cluster.resting != nil { cluster.stop() }; remote.picked = id } content: {
            HStack(spacing: 6) { Text(ChatStore.short(o?.model ?? "")).fontWeight(.medium).lineLimit(1).truncationMode(.middle); if let m = o?.engine.flatMap(AIMotor.init(rawValue:)) { AIView.tag(m) } }
            Text("No \(mac(remote.name(id))), pronto para responder").font(.system(size: 11)).foregroundStyle(AppTheme.textSecondary).lineLimit(1)
        }
    }
    private func name(_ id: String) -> String { mac(id == TaskQueue.localID ? peers.myName : peers.list.first { $0.id == id }?.name ?? "Mac") }
    private func mac(_ n: String) -> String { MacName.short(n, among: peers.list.filter { !$0.isPhone }.map(\.name) + [peers.myName]) }
    /// Até três Macs pelo nome. Com mais, a conta cabe na linha e os nomes ficam marcados embaixo.
    private func together(_ l: [String]) -> String { l.count > 3 ? "\(l.count) Macs" : l.joined(separator: " + ") }

    // MARK: - Macs e conversa

    /// Quantos Macs usar: o app escolhe, ou a pessoa.
    @ViewBuilder private var macs: some View {
        let known = peers.list.filter { $0.outboundSecret != nil && !$0.isPhone }, use = cluster.chosen
        if !known.isEmpty {
            card {
                HStack { Text("Macs"); Spacer(); Picker("Macs", selection: Binding(get: { cluster.useAll }, set: { cluster.gather(all: $0) })) { Text("Automático").tag(false); Text("Escolher").tag(true) }.pickerStyle(.segmented).labelsHidden().fixedSize() }
                if cluster.useAll {
                    let all = [name(TaskQueue.localID)] + known.map { mac($0.name) } // nomes compridos pedem colunas mais largas
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: all.contains { $0.count > 14 } ? 195 : 125), spacing: 8, alignment: .leading)], alignment: .leading, spacing: 7) {
                        Toggle(all[0], isOn: .constant(true)).disabled(true).help("Este Mac sempre participa")
                        ForEach(known) { p in Toggle(mac(p.name), isOn: Binding(get: { use.contains(p.id) }, set: { on in cluster.gather(all: true, on ? use + [p.id] : use.filter { $0 != p.id }) })).help(p.name) }
                    }.toggleStyle(.checkbox).font(.system(size: 12)).lineLimit(1)
                } else { Text("Usa o mínimo de Macs, que é o mais rápido").font(.system(size: 11)).foregroundStyle(AppTheme.textSecondary) }
            }.disabled(chat.working)
        }
    }
    private var talk: some View {
        let now = size ?? cluster.context
        return card {
            HStack { Text("Conversa máxima"); Spacer(); if cluster.isBusy, now != cluster.context { Button("Religar com essa") { cluster.context = now; size = nil; if let m = cluster.model { cluster.power(m) } }.controlSize(.small).disabled(chat.working) } }
            Picker("Conversa máxima", selection: Binding(get: { now }, set: { if cluster.isBusy { size = $0 } else { cluster.context = $0 } })) { ForEach(AIControl.sizes, id: \.0) { Text($0.1).tag($0.0) } }.pickerStyle(.segmented).labelsHidden()
        }
    }
}

/// Uma linha que se escolhe, com destaque embaixo do cursor.
private struct PickRow<V: View>: View {
    var icon: String, tint: Color, on: Bool, help: String
    var go: () -> Void
    @ViewBuilder var content: V
    @State private var over = false
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        Button(action: go) {
            HStack(spacing: 10) { Image(systemName: icon).font(.system(size: 13)).foregroundStyle(tint).frame(width: 18); VStack(alignment: .leading, spacing: 2) { content }; Spacer(minLength: 4); if on { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(AppTheme.cpuPerf) } }
                .padding(.horizontal, 8).padding(.vertical, 6).background(Color.white.opacity(over && enabled ? 0.10 : on ? 0.055 : 0)).clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous)).contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { over = $0 }.help(help).accessibilityAddTraits(on ? .isSelected : [])
    }
}
