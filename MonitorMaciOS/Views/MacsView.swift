import SwiftUI

/// Os Macs autorizados, ao vivo, e os que estão na rede esperando autorização.
struct MacsView: View {
    @ObservedObject private var tasks = PhoneTasks.shared
    @ObservedObject private var peers = TaskPeers.shared
    @ObservedObject private var found = TaskBrowser.shared
    @ObservedObject private var browser = IOSMacBrowser.shared
    @State private var adding = false
    @State private var target = Demo.graph
    @State private var pin: IOSMacTarget?
    @State private var typed = ""
    @State private var forget: TaskPeer?
    @State private var page = Demo.page

    var body: some View {
        let known = peers.list.filter { $0.outboundSecret != nil }, new = found.macs.filter { m in m.phone && m.pairEndpoint != nil && !known.contains { $0.id == m.id } }
        let rest = (browser.discoveredMacs + browser.savedMacs.filter { s in !browser.discoveredMacs.contains { $0.hostPortKey == s.hostPortKey } }).filter { t in !known.contains { MacPage.target($0)?.hostPortKey == t.hostPortKey } }
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(known) { p in Button { page = p } label: { MacCard(peer: p) }.buttonStyle(.plain).contextMenu { Button(role: .destructive) { forget = p } label: { Label("Esquecer este Mac", systemImage: "trash") } } }
                    if !new.isEmpty {
                        title("Disponíveis")
                        ForEach(new) { m in HStack(spacing: 13) { DeviceFace(name: m.name, size: 46); VStack(alignment: .leading, spacing: 2) { Text(Look.short(m.name)).font(.system(size: 16.5, weight: .semibold)); Text("Autorize para conversar e acompanhar").font(.system(size: 13.5)).foregroundStyle(AppTheme.textSecondary) }; Spacer(minLength: 4); Button("Autorizar") { tasks.ask(m) }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule) }.card(14) }
                    }
                    if !rest.isEmpty {
                        title("Só gráficos")
                        ForEach(rest) { t in Button { go(t) } label: { HStack(spacing: 13) { DeviceFace(name: t.deviceKind == "iphone" ? "iPhone" : t.displayName, size: 46); VStack(alignment: .leading, spacing: 2) { HStack(spacing: 6) { Text(Look.short(t.displayName)).font(.system(size: 16.5, weight: .semibold)); if t.pinRequired { Image(systemName: "lock.fill").font(.system(size: 11)).foregroundStyle(AppTheme.cpuSuper) } }; Text(t.chipName).font(.system(size: 13.5)).foregroundStyle(AppTheme.textSecondary) }; Spacer(); Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(AppTheme.textMuted) }.card(14).contentShape(Rectangle()) }.buttonStyle(.plain).contextMenu { if browser.savedMacs.contains(where: { $0.id == t.id }) { Button(role: .destructive) { browser.removeSaved(id: t.id) } label: { Label("Remover", systemImage: "trash") } } } }
                    }
                    if known.isEmpty, new.isEmpty, rest.isEmpty { ContentUnavailableView { Label("Nenhum Mac por perto", systemImage: "laptopcomputer.slash") } description: { Text("No Mac, abra o MonitorMac, vá em Cluster MAC e ligue \"Acompanhar e controlar pelo iPhone\". Os dois precisam estar na mesma rede.") } actions: { Button("Adicionar pelo IP") { adding = true }.buttonStyle(.bordered) }.padding(.top, 60) }
                }.padding(.horizontal, 16).padding(.bottom, 24).foregroundStyle(AppTheme.textPrimary)
            }
            .background(AppTheme.bgCanvas).navigationTitle("Macs")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button { adding = true } label: { Image(systemName: "plus") }.accessibilityLabel("Adicionar pelo IP") } }
            .refreshable { browser.restart(); try? await Task.sleep(for: .seconds(1)) }
            .navigationDestination(item: $page) { MacPage(peer: $0) }
            .navigationDestination(item: $target) { MacDashboardView(target: $0) }
            .sheet(isPresented: $adding) { AddMacSheet { t in browser.addOrUpdateSaved(t); target = t } }
            .sheet(item: $pin) { m in PINPromptSheet(mac: m, pinInput: $typed) { v in var t = m; t.pin = v; browser.savePIN(v, forHostKey: m.hostPortKey); pin = nil; typed = ""; target = t } }
            .sheet(isPresented: Binding(get: { tasks.asking != nil }, set: { if !$0 { tasks.close() } })) { PairSheet().presentationDetents([.medium]) }
            .confirmationDialog("Esquecer \(forget.map { Look.short($0.name) } ?? "")?", isPresented: Binding(get: { forget != nil }, set: { if !$0 { forget = nil } }), titleVisibility: .visible) { Button("Esquecer", role: .destructive) { if let f = forget { tasks.forget(f.id) }; forget = nil } } message: { Text("Para voltar a usar, será preciso autorizar de novo no Mac.") }
        }
    }
    private func title(_ t: String) -> some View { Text(t).font(.system(size: 18, weight: .bold)).padding(.top, 8).padding(.leading, 4) }
    private func go(_ t: IOSMacTarget) { var t = t; t.pin = t.pin ?? browser.savedPIN(forHostKey: t.hostPortKey); if t.pinRequired, (t.pin ?? "").isEmpty { typed = ""; pin = t } else { target = t } }
}

/// Resumo de um Mac: uso agora, modelo ligado e tarefas.
struct MacCard: View {
    let peer: TaskPeer
    @ObservedObject private var tasks = PhoneTasks.shared
    @ObservedObject private var remote = RemoteAI.shared
    var body: some View {
        let s = tasks.states[peer.id], l = s?.load
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 13) {
                DeviceFace(name: peer.name, size: 48).saturation(s == nil ? 0 : 1).opacity(s == nil ? 0.55 : 1)
                VStack(alignment: .leading, spacing: 2) { Text(Look.short(peer.name)).font(.system(size: 18, weight: .bold)); HStack(spacing: 6) { Circle().fill(s == nil ? AppTheme.textMuted : AppTheme.gpuDevice).frame(width: 7, height: 7); Text(s == nil ? "Fora do ar" : s?.chip ?? "No ar").foregroundStyle(AppTheme.textSecondary) }.font(.system(size: 13.5)) }
                Spacer(); if let b = s?.battery { BatteryTag(b: b) }; Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(AppTheme.textMuted)
            }
            if let l {
                HStack(spacing: 0) {
                    MacGauge(name: "CPU", value: l.cpu, color: AppTheme.cpuPerf); MacGauge(name: "GPU", value: l.gpu, color: AppTheme.gpuDevice)
                    MacGauge(name: "Memória", value: l.memTotal > 0 ? Double(l.memUsed) / Double(l.memTotal) * 100 : 0, color: AppTheme.pressureColor(l.level) == AppTheme.gpuDevice ? AppTheme.memoryPurple : AppTheme.pressureColor(l.level))
                    if let t = s?.temp { MacGauge(name: "Calor", value: t, color: AppTheme.temperatureColor(t), text: "\(Int(t.rounded()))°") }
                }
            }
            if let o = remote.offers[peer.id] { Label { Text(o.rests == true ? "\(ChatStore.short(o.model)) em descanso" : "\(ChatStore.short(o.model)) ligado, \(o.macs.count) \(o.macs.count == 1 ? "Mac" : "Macs")").lineLimit(1); if let e = o.engine { ModelTag(engine: e, size: 11) } } icon: { Image(systemName: "sparkle").foregroundStyle(AppTheme.engine(o.engine ?? "")) }.font(.system(size: 14, weight: .medium)) }
            ForEach(s?.jobs.filter { ["rodando", "pausado"].contains($0.phase) } ?? []) { j in VStack(alignment: .leading, spacing: 6) { HStack { Image(systemName: j.kind.icon).foregroundStyle(AppTheme.thermalOrange); Text(j.name).lineLimit(1); Spacer(); Text("\(j.done) de \(j.total)").foregroundStyle(AppTheme.textSecondary).monospacedDigit() }.font(.system(size: 14, weight: .medium)); ProgressView(value: Double(min(j.done, j.total)), total: Double(max(1, j.total))).tint(AppTheme.thermalOrange) } }
        }.card().foregroundStyle(AppTheme.textPrimary).contentShape(Rectangle()).accessibilityElement(children: .combine)
    }
}
struct MacGauge: View {
    let name: String, value: Double, color: Color; var text: String?
    var body: some View { VStack(spacing: 6) { ZStack { Ring(value: value, color: color, width: 5); Text(text ?? "\(Int(value.rounded()))%").font(.system(size: 13.5, weight: .bold, design: .rounded)).monospacedDigit() }.frame(width: 54, height: 54); Text(name).font(.system(size: 12)).foregroundStyle(AppTheme.textSecondary) }.frame(maxWidth: .infinity) }
}

/// Um Mac: resumo, tarefas e os gráficos completos, se ele estiver com o Remoto ligado.
struct MacPage: View {
    let peer: TaskPeer
    @ObservedObject private var tasks = PhoneTasks.shared
    @ObservedObject private var browser = IOSMacBrowser.shared
    @ObservedObject private var found = TaskBrowser.shared
    @State private var pin = false
    @State private var typed = ""
    @State private var target: IOSMacTarget?
    @State private var choosing = false

    /// O mesmo Mac na busca dos gráficos: pelo endereço de rede; sem ele, pelo nome.
    static func target(_ p: TaskPeer) -> IOSMacTarget? {
        let ips = Set((TaskBrowser.shared.macs.first { $0.id == p.id }?.addresses ?? "").split(separator: ",").map { String($0.dropFirst()) }), b = IOSMacBrowser.shared, all = b.discoveredMacs + b.savedMacs
        return all.first { ips.contains($0.host) } ?? all.first { $0.displayName == p.name }
    }
    var body: some View {
        let s = tasks.states[peer.id], t = Self.target(peer)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 14) { DeviceFace(name: peer.name, size: 60); VStack(alignment: .leading, spacing: 3) { Text(Look.short(peer.name)).font(.system(size: 22, weight: .bold)); Text(s?.chip ?? (s == nil ? tasks.errors[peer.id] ?? "Fora do ar" : "No ar")).font(.system(size: 14.5)).foregroundStyle(AppTheme.textSecondary) }; Spacer() }.card(18)
                if let b = s?.battery { HStack { VStack(alignment: .leading, spacing: 3) { Text("Bateria").font(.system(size: 16, weight: .semibold)); Text(b.text).font(.system(size: 14)).foregroundStyle(AppTheme.textSecondary) }; Spacer(); BatteryTag(b: b, size: 19) }.card() }
                if let l = s?.load {
                    VStack(spacing: 16) {
                        HStack(spacing: 0) { MacGauge(name: "CPU", value: l.cpu, color: AppTheme.cpuPerf); MacGauge(name: "GPU", value: l.gpu, color: AppTheme.gpuDevice); MacGauge(name: "Memória", value: l.memTotal > 0 ? Double(l.memUsed) / Double(l.memTotal) * 100 : 0, color: AppTheme.memoryPurple); if let c = s?.temp { MacGauge(name: "Calor", value: c, color: AppTheme.temperatureColor(c), text: "\(Int(c.rounded()))°") } }
                        VStack(spacing: 9) { row("Memória em uso", "\(Formatters.formatGB(UInt64(max(0, l.memUsed)))) de \(Formatters.formatGB(UInt64(max(0, l.memTotal)), decimals: 0))"); row("Memória virtual", Formatters.formatGB(UInt64(max(0, l.swap)))); row("Espaço livre", Formatters.formatGB(UInt64(max(0, l.diskFree)), decimals: 0)) }
                    }.card()
                } else if s != nil { Text("Atualize o MonitorMac neste Mac para ver o uso ao vivo aqui.").font(.system(size: 14)).foregroundStyle(AppTheme.textSecondary).card() }
                if s != nil { Button { choosing = true } label: { HStack { Label("Modelos de IA", systemImage: "sparkles").font(.system(size: 16, weight: .medium)); Spacer(); Text(s?.ai.map { ChatStore.short($0.model) } ?? "desligado").font(.system(size: 14)).foregroundStyle(AppTheme.textSecondary).lineLimit(1); if let e = s?.ai?.engine { ModelTag(engine: e, size: 11) }; Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(AppTheme.textMuted) }.card().contentShape(Rectangle()) }.buttonStyle(.plain) }
                if let t { Button { if t.pinRequired, (t.pin ?? browser.savedPIN(forHostKey: t.hostPortKey) ?? "").isEmpty { pin = true } else { var x = t; x.pin = t.pin ?? browser.savedPIN(forHostKey: t.hostPortKey); target = x } } label: { HStack { Label("Gráficos e processos", systemImage: "chart.xyaxis.line").font(.system(size: 16, weight: .medium)); Spacer(); Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(AppTheme.textMuted) }.card().contentShape(Rectangle()) }.buttonStyle(.plain) }
                else if s != nil { Text("Para ver gráficos e processos, ligue Remoto no rodapé da barra lateral do MonitorMac neste Mac.").font(.system(size: 14)).foregroundStyle(AppTheme.textSecondary).card() }
                if let jobs = s?.jobs, !jobs.isEmpty { Text("Tarefas").font(.system(size: 18, weight: .bold)).padding(.top, 6).padding(.leading, 4); ForEach(jobs) { TaskCard(j: $0, mac: peer.id) } }
            }.padding(16).foregroundStyle(AppTheme.textPrimary)
        }
        .background(AppTheme.bgCanvas).navigationBarTitleDisplayMode(.inline).navigationDestination(item: $target) { MacDashboardView(target: $0) }
        .sheet(isPresented: $choosing) { PhoneModelsView(only: peer.id) }
        .sheet(isPresented: $pin) { if let t { PINPromptSheet(mac: t, pinInput: $typed) { v in browser.savePIN(v, forHostKey: t.hostPortKey); var x = t; x.pin = v; pin = false; typed = ""; target = x } } }
    }
    private func row(_ a: String, _ b: String) -> some View { HStack { Text(a); Spacer(); Text(b).foregroundStyle(AppTheme.textSecondary).monospacedDigit() }.font(.system(size: 15)) }
}
