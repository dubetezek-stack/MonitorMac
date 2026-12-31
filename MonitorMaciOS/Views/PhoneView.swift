import SwiftUI

/// Este iPhone: o essencial de relance, os apps abertos e o que o sistema deixa ler.
struct PhoneView: View {
    @ObservedObject private var store = LocaliPhoneStore.shared
    @ObservedObject private var extras = PhoneExtras.shared
    @ObservedObject private var apps = PhoneApps.shared
    @Environment(\.scenePhase) private var phase
    @State private var every = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    if let s = store.snapshot { hero(s); quick(s) } else { ProgressView().frame(height: 200) }
                    open
                    now
                    if let s = store.snapshot { about(s) }
                }.padding(.horizontal, 16).padding(.bottom, 24)
            }
            .background(AppTheme.bgCanvas).navigationTitle(store.snapshot?.modelName ?? "iPhone")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { NavigationLink { LocaliPhoneDashboardView() } label: { Image(systemName: "chart.xyaxis.line") }.accessibilityLabel("Gráficos detalhados") } }
            .refreshable { await apps.refresh() }
            .navigationDestination(isPresented: $every) { AppsView() }
        }
        .onAppear { store.start(); extras.start() }.onDisappear { extras.stop() }
        .task(id: phase) { while phase == .active, !Task.isCancelled { await apps.refresh(); try? await Task.sleep(for: .seconds(15)) } }
    }

    private func hero(_ s: LocaliPhoneSnapshot) -> some View {
        let b = s.batteryPercent ?? 0, charging = s.batteryStateLabel != "Na bateria" && s.batteryStateLabel != "—", color = charging ? AppTheme.gpuDevice : b <= 20 ? AppTheme.thermalHot : s.isLowPowerModeEnabled ? AppTheme.cpuSuper : AppTheme.gpuDevice
        return HStack(spacing: 20) {
            ZStack { Ring(value: b, color: color, width: 11); VStack(spacing: 0) { if charging { Image(systemName: "bolt.fill").font(.system(size: 14)).foregroundStyle(color) }; Text(s.batteryPercent == nil ? "–" : "\(Int(b.rounded()))%").font(.system(size: 29, weight: .bold, design: .rounded)).monospacedDigit() } }.frame(width: 112, height: 112)
            VStack(alignment: .leading, spacing: 7) {
                Text(s.batteryStateLabel == "—" ? "Bateria" : s.batteryStateLabel).font(.system(size: 20, weight: .bold))
                Text(s.isLowPowerModeEnabled ? "Pouca Energia ligado" : "Energia normal").foregroundStyle(AppTheme.textSecondary)
                Label(["Temperatura normal", "Um pouco quente", "Quente", "Muito quente"][min(3, max(0, s.thermalStateLevel))], systemImage: "thermometer.medium").foregroundStyle([AppTheme.gpuDevice, AppTheme.cpuSuper, AppTheme.thermalOrange, AppTheme.thermalHot][min(3, max(0, s.thermalStateLevel))])
            }.font(.system(size: 15)); Spacer(minLength: 0)
        }.card(20).foregroundStyle(AppTheme.textPrimary)
    }
    private func quick(_ s: LocaliPhoneSnapshot) -> some View {
        HStack(spacing: 0) { gauge("Processador", s.cpuTotalPercent, AppTheme.cpuPerf, "\(s.cpuCores.count) núcleos"); gauge("Memória", s.memoryUsedPercent, AppTheme.memoryPurple, "\(Formatters.formatGB(s.memoryUsedBytes)) em uso"); gauge("Espaço", s.diskUsedPercent, AppTheme.netTeal, "\(Formatters.formatGB(s.diskFreeBytes, decimals: 0)) livres") }.card(16)
    }
    private func gauge(_ n: String, _ v: Double, _ c: Color, _ sub: String) -> some View {
        VStack(spacing: 7) { ZStack { Ring(value: v, color: c, width: 6); Text("\(Int(v.rounded()))%").font(.system(size: 16, weight: .bold, design: .rounded)).monospacedDigit() }.frame(width: 64, height: 64); Text(n).font(.system(size: 13, weight: .semibold)); Text(sub).font(.system(size: 12)).foregroundStyle(AppTheme.textSecondary).lineLimit(1).minimumScaleFactor(0.8) }.frame(maxWidth: .infinity).foregroundStyle(AppTheme.textPrimary).accessibilityElement(children: .combine)
    }

    private var open: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack { Text("Apps abertos").font(.system(size: 18, weight: .bold)); if !apps.list.isEmpty { Text("\(apps.list.count)").font(.system(size: 14, weight: .semibold)).foregroundStyle(AppTheme.textSecondary) }; Spacer(); if apps.list.count > 8 { Button("Ver todos") { every = true }.font(.system(size: 15)) } }
            if apps.list.isEmpty {
                if let w = apps.why { Text(w).font(.system(size: 14)).foregroundStyle(AppTheme.textSecondary); Text("O iOS não deixa um app ver os outros. Quem lê é um Mac seu com o Xcode, que já tenha este iPhone pareado.").font(.system(size: 13)).foregroundStyle(AppTheme.textMuted) } else { HStack(spacing: 9) { ProgressView(); Text("Perguntando ao Mac").font(.system(size: 14)).foregroundStyle(AppTheme.textSecondary) } }
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 14) { ForEach(apps.list.prefix(8)) { a in VStack(spacing: 6) { AppFace(app: a, size: 58); Text(a.name).font(.system(size: 11.5)).foregroundStyle(AppTheme.textSecondary).lineLimit(1) } } }
                if let f = apps.from { Text("Lidos por \(Look.short(f)). O aberto por último vem primeiro.").font(.system(size: 12.5)).foregroundStyle(AppTheme.textMuted) }
            }
        }.card().foregroundStyle(AppTheme.textPrimary)
    }
    private var now: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Agora").font(.system(size: 18, weight: .bold)).padding(.bottom, 6)
            ForEach(extras.rows) { r in
                HStack(spacing: 12) { Image(systemName: r.icon).font(.system(size: 15)).foregroundStyle(r.on ? AppTheme.gpuDevice : AppTheme.textMuted).frame(width: 24); Text(r.name); Spacer(); Text(r.value).foregroundStyle(r.on ? AppTheme.textPrimary : AppTheme.textSecondary).lineLimit(1) }.font(.system(size: 15.5)).padding(.vertical, 10).accessibilityElement(children: .combine)
                if r != extras.rows.last { Divider().overlay(AppTheme.borderHairline).padding(.leading, 36) }
            }
        }.card().foregroundStyle(AppTheme.textPrimary)
    }
    private func about(_ s: LocaliPhoneSnapshot) -> some View {
        let up = Int(s.uptimeSeconds), rows = [("Sistema", s.osVersion), ("Chip", s.cpuModelName.replacingOccurrences(of: "Apple ", with: "")), ("Tela", "até \(s.maxFPS) Hz"), ("Ligado há", up >= 86400 ? "\(up / 86400) d \(up % 86400 / 3600) h" : "\(up / 3600) h \(up % 3600 / 60) min"), ("Baixado agora", Formatters.formatMbps(s.netDownBytesPerSec)), ("Enviado agora", Formatters.formatMbps(s.netUpBytesPerSec))]
        return VStack(spacing: 0) { ForEach(rows, id: \.0) { r in HStack { Text(r.0); Spacer(); Text(r.1).foregroundStyle(AppTheme.textSecondary).monospacedDigit() }.font(.system(size: 15.5)).padding(.vertical, 9) } }.card().foregroundStyle(AppTheme.textPrimary)
    }
}

struct AppFace: View {
    let app: PhoneApp; var size: CGFloat = 40
    @ObservedObject private var apps = PhoneApps.shared
    var body: some View {
        Group { if let i = apps.icons[app.id] { Image(uiImage: i).resizable() } else { Text(app.name.prefix(1)).font(.system(size: size * 0.42, weight: .semibold, design: .rounded)).foregroundStyle(.white).frame(width: size, height: size).background(Look.tint(app.id)) } }
            .frame(width: size, height: size).clipShape(RoundedRectangle(cornerRadius: size * 0.235, style: .continuous)).accessibilityHidden(true)
    }
}

struct AppsView: View {
    @ObservedObject private var apps = PhoneApps.shared
    @State private var find = ""
    var body: some View {
        List {
            Section { ForEach(apps.list.filter { find.isEmpty || $0.name.localizedStandardContains(find) }) { a in HStack(spacing: 13) { AppFace(app: a); VStack(alignment: .leading, spacing: 2) { Text(a.name).font(.system(size: 16, weight: .medium)); if let v = a.version { Text("Versão \(v)").font(.system(size: 13)).foregroundStyle(AppTheme.textSecondary) } } }.listRowBackground(AppTheme.bgCard) } } footer: { Text("Abertos quer dizer guardados na memória, prontos para voltar. O iOS fecha sozinho os que precisar; não é preciso fechar à mão.") }
        }.scrollContentBackground(.hidden).background(AppTheme.bgCanvas).navigationTitle("Apps abertos").navigationBarTitleDisplayMode(.inline).searchable(text: $find, prompt: "Procurar app")
    }
}
