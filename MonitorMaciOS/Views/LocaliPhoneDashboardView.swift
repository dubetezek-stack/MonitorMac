import SwiftUI

private enum LocalPhoneTab: String, CaseIterable, Identifiable {
    case overview = "Resumo"
    case cpu = "CPU"
    case memory = "Memória"
    case gpu = "GPU & Tela"
    case thermal = "Térmico & Bateria"
    case io = "Espaço & Rede"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .overview: return "square.grid.2x2.fill"
        case .cpu: return "cpu"
        case .memory: return "memorychip"
        case .gpu: return "display"
        case .thermal: return "thermometer.medium"
        case .io: return "internaldrive"
        }
    }

    var accent: Color {
        switch self {
        case .overview: return AppTheme.cpuPerf
        case .cpu: return AppTheme.cpuPerf
        case .memory: return AppTheme.memoryPurple
        case .gpu: return AppTheme.gpuDevice
        case .thermal: return AppTheme.thermalOrange
        case .io: return AppTheme.netTeal
        }
    }
}

struct LocaliPhoneDashboardView: View {
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var store = LocaliPhoneStore.shared
    @State private var selectedTab: LocalPhoneTab = .overview
    @State private var cpuPerCore = true

    var body: some View {
        VStack(spacing: 0) {
            statusHeader
            tabPicker

            if let snap = store.snapshot {
                ScrollView {
                    VStack(spacing: 14) {
                        switch selectedTab {
                        case .overview: overviewSection(snap)
                        case .cpu: cpuSection(snap)
                        case .memory: memorySection(snap)
                        case .gpu: gpuSection(snap)
                        case .thermal: thermalSection(snap)
                        case .io: ioSection(snap)
                        }
                    }
                    .padding(14)
                }
            } else {
                Spacer()
                ProgressView("Lendo sensores do iPhone…")
                    .tint(AppTheme.cpuPerf)
                Spacer()
            }
        }
        .background(AppTheme.bgCanvas.ignoresSafeArea())
        .navigationTitle(store.snapshot?.deviceName ?? "Este iPhone")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { store.refreshInterval = 0.5 } label: {
                        Label("Atualizar: 0,5s", systemImage: store.refreshInterval == 0.5 ? "checkmark" : "bolt")
                    }
                    Button { store.refreshInterval = 1.0 } label: {
                        Label("Atualizar: 1s", systemImage: store.refreshInterval == 1.0 ? "checkmark" : "clock")
                    }
                    Button { store.refreshInterval = 2.0 } label: {
                        Label("Atualizar: 2s", systemImage: store.refreshInterval == 2.0 ? "checkmark" : "tortoise")
                    }
                } label: {
                    Text(store.refreshInterval == 0.5 ? "0,5s" : (store.refreshInterval == 1.0 ? "1s" : "2s"))
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        .foregroundStyle(AppTheme.cpuPerf)
                }
            }
        }
        .onAppear { store.start() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                store.start()
            } else if phase == .background && !IOSRemoteServer.shared.isEnabled {
                store.stop()
            }
        }
    }

    private var statusHeader: some View {
        HStack(spacing: 8) {
            Circle().fill(AppTheme.gpuDevice).frame(width: 7, height: 7)
            Text(IOSRemoteServer.shared.isRunning ? "Local · Remoto Ativo" : "Local · Ao vivo")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(AppTheme.textSecondary)
            Spacer()
            if let s = store.snapshot {
                Text("\(s.modelName) · \(s.osVersion)")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(AppTheme.textMuted)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(AppTheme.bgSidebar)
    }

    private var tabPicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(LocalPhoneTab.allCases) { tab in
                    let active = selectedTab == tab
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) { selectedTab = tab }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: tab.icon)
                                .font(.system(size: 11, weight: .semibold))
                            Text(tab.rawValue)
                                .font(.system(size: 12.5, weight: active ? .semibold : .medium))
                        }
                        .foregroundStyle(active ? AppTheme.textPrimary : AppTheme.textSecondary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .background(active ? tab.accent.opacity(0.20) : AppTheme.bgCard)
                        .clipShape(Capsule())
                        .overlay(
                            Capsule().stroke(active ? tab.accent.opacity(0.55) : AppTheme.borderHairline, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
        }
        .background(AppTheme.bgSidebar)
        .overlay(alignment: .bottom) {
            Rectangle().fill(AppTheme.borderHairline).frame(height: 1)
        }
    }

    // MARK: - Resumo
    private func overviewSection(_ s: LocaliPhoneSnapshot) -> some View {
        let cols = [GridItem(.flexible(), spacing: 11), GridItem(.flexible(), spacing: 11)]
        let thermalColor = thermalAccent(s.thermalStateLevel)
        return VStack(spacing: 12) {
            LazyVGrid(columns: cols, spacing: 11) {
                glanceCard(
                    title: "CPU",
                    value: Formatters.formatPercent(s.cpuTotalPercent),
                    sub: "\(s.cpuCores.count) núcl. (\(s.tier0Count)P + \(s.tier1Count)E)",
                    history: store.cpuTotalHistory,
                    maxVal: 100,
                    accent: AppTheme.cpuPerf
                ) { selectedTab = .cpu }

                glanceCard(
                    title: "Memória",
                    value: Formatters.formatPercent(s.memoryUsedPercent),
                    sub: "\(Formatters.formatGB(s.memoryUsedBytes)) / \(Formatters.formatGB(s.memoryTotalBytes, decimals: 0))",
                    history: store.memoryHistory,
                    maxVal: 100,
                    accent: AppTheme.memoryPurple
                ) { selectedTab = .memory }

                glanceCard(
                    title: "Bateria",
                    value: s.batteryPercent.map { "\(Int($0.rounded()))%" } ?? "—",
                    sub: s.batteryStateLabel,
                    history: store.batteryHistory,
                    maxVal: 100,
                    accent: AppTheme.gpuDevice
                ) { selectedTab = .thermal }

                glanceCard(
                    title: "Térmico",
                    value: s.thermalStateLabel,
                    sub: s.isLowPowerModeEnabled ? "Pouca Energia ON" : "Modo Normal",
                    history: store.thermalHistory,
                    maxVal: 100,
                    accent: thermalColor
                ) { selectedTab = .thermal }
            }

            HStack(spacing: 11) {
                cardContainer {
                    Label("Armazenamento", systemImage: "internaldrive")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(AppTheme.diskAmber)
                    Text("\(Formatters.formatGB(s.diskFreeBytes, decimals: 1)) livres")
                        .font(.system(size: 15, weight: .bold).monospacedDigit())
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("de \(Formatters.formatGB(s.diskTotalBytes, decimals: 0))")
                        .font(.system(size: 10.5))
                        .foregroundStyle(AppTheme.textMuted)
                }
                .onTapGesture { selectedTab = .io }

                cardContainer {
                    Label(s.netInterfaceName, systemImage: "wifi")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(AppTheme.netTeal)
                    Text(Formatters.formatMbps(s.netDownBytesPerSec))
                        .font(.system(size: 15, weight: .bold).monospacedDigit())
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("↑ \(Formatters.formatMbps(s.netUpBytesPerSec))")
                        .font(.system(size: 10.5).monospacedDigit())
                        .foregroundStyle(AppTheme.textMuted)
                }
                .onTapGesture { selectedTab = .io }
            }

            cardContainer {
                HStack {
                    Label(s.gpuName, systemImage: "display")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(AppTheme.gpuDevice)
                    Spacer()
                    Text("\(s.maxFPS) Hz")
                        .font(.system(size: 12, weight: .bold).monospacedDigit())
                        .foregroundStyle(AppTheme.gpuRenderer)
                }
                Text("Memória Unificada · Alocada Metal: \(Formatters.formatBytes(s.gpuAllocatedBytes))")
                    .font(.system(size: 11.5))
                    .foregroundStyle(AppTheme.textSecondary)
            }
            .onTapGesture { selectedTab = .gpu }
        }
    }

    // MARK: - CPU
    private func cpuSection(_ s: LocaliPhoneSnapshot) -> some View {
        let cols = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
        return VStack(spacing: 12) {
            cardContainer {
                HStack(spacing: 10) {
                    Image(systemName: "cpu")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(AppTheme.cpuPerf)
                        .frame(width: 36, height: 36)
                        .background(AppTheme.cpuPerf.opacity(0.14))
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.cpuModelName)
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(AppTheme.textPrimary)
                        Text("\(s.cpuCores.count) Núcleos (\(s.tier0Count)P + \(s.tier1Count)E) · \(s.modelName)")
                            .font(.system(size: 11.5).monospacedDigit())
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                    Spacer()
                }
            }

            Picker("", selection: $cpuPerCore) {
                Text("Por Núcleo").tag(true)
                Text("Geral").tag(false)
            }
            .pickerStyle(.segmented)

            cardContainer {
                HStack {
                    Text("CPU Total — 60s")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Spacer()
                    Text(Formatters.formatPercent(s.cpuTotalPercent))
                        .font(.system(size: 15, weight: .bold).monospacedDigit())
                        .foregroundStyle(AppTheme.cpuPerf)
                }
                TaskManagerChart(values: store.cpuTotalHistory, maxValue: 100, accent: AppTheme.cpuPerf, horizontalGridLines: 4, verticalGridLines: 8, topRightLabel: "100%")
                    .frame(height: 150)
            }

            if cpuPerCore {
                LazyVGrid(columns: cols, spacing: 10) {
                    ForEach(Array(s.cpuCores.enumerated()), id: \.element.id) { idx, core in
                        let accent = core.tierIndex == 0 ? AppTheme.cpuSuper : AppTheme.cpuPerf
                        let vals = idx < store.cpuCoreHistory.count ? store.cpuCoreHistory[idx] : [core.usagePercent]
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(core.label)
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(accent)
                                Spacer()
                                Text(Formatters.formatPercent(core.usagePercent))
                                    .font(.system(size: 11.5, weight: .bold).monospacedDigit())
                                    .foregroundStyle(AppTheme.textPrimary)
                            }
                            TaskManagerChart(values: vals, maxValue: 100, accent: accent, horizontalGridLines: 2, verticalGridLines: 4, showLabels: false, lineWidth: 1.5, cornerRadius: 6)
                                .frame(height: 62)
                        }
                        .padding(10)
                        .background(AppTheme.bgCard)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(AppTheme.borderHairline, lineWidth: 0.9)
                        )
                    }
                }
            }

            LazyVGrid(columns: cols, spacing: 9) {
                miniMetric(label: "Performance", value: "\(s.tier0Count) núcleos", color: AppTheme.cpuSuper)
                miniMetric(label: "Eficiência", value: "\(s.tier1Count) núcleos", color: AppTheme.cpuPerf)
                miniMetric(label: "Carga Média (1m)", value: String(format: "%.2f", s.loadAverage1), color: AppTheme.textPrimary)
                miniMetric(label: "Tempo Ativo", value: formatUptime(s.uptimeSeconds), color: AppTheme.textPrimary)
            }
        }
    }

    // MARK: - Memória
    private func memorySection(_ s: LocaliPhoneSnapshot) -> some View {
        VStack(spacing: 12) {
            cardContainer {
                HStack {
                    Text("Uso de Memória — 60s")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Spacer()
                    Text("\(Formatters.formatGB(s.memoryUsedBytes)) (\(Int(s.memoryUsedPercent.rounded()))%)")
                        .font(.system(size: 13, weight: .bold).monospacedDigit())
                        .foregroundStyle(AppTheme.memoryPurple)
                }
                TaskManagerChart(values: store.memoryHistory, maxValue: 100, accent: AppTheme.memoryPurple, horizontalGridLines: 4, verticalGridLines: 8, topRightLabel: Formatters.formatGB(s.memoryTotalBytes))
                    .frame(height: 125)
            }

            cardContainer {
                HStack {
                    Text("Pressão da Memória")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Spacer()
                    HStack(spacing: 5) {
                        Circle().fill(AppTheme.pressureColor(s.memoryPressureLevel)).frame(width: 7, height: 7)
                        Text("\(Int(s.memoryPressurePercent.rounded()))%")
                            .font(.system(size: 12.5, weight: .bold).monospacedDigit())
                            .foregroundStyle(AppTheme.pressureColor(s.memoryPressureLevel))
                    }
                }
                PhonePressureChart(points: store.memoryPressureHistory)
                    .frame(height: 115)
            }

            // Activity Monitor-style pt-BR breakdown card
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    leftMemRow("Memória Física:", Formatters.formatGB(s.memoryTotalBytes, decimals: 2), bold: true, color: AppTheme.textPrimary)
                    divider
                    leftMemRow("Memória Usada:", Formatters.formatMemoryActivity(s.memoryUsedBytes), bold: false, color: AppTheme.memoryPurple)
                    divider
                    leftMemRow("Arquivos em Cache:", Formatters.formatMemoryActivity(s.memoryCachedBytes), bold: false, color: AppTheme.textPrimary)
                    divider
                    leftMemRow("Disponível p/ App:", Formatters.formatMemoryActivity(s.appAvailableBytes), bold: false, color: AppTheme.gpuDevice)
                }
                .padding(.leading, 11)
                .padding(.trailing, 6)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity)

                PhoneNotchDivider()
                    .stroke(AppTheme.borderHairline, lineWidth: 1)
                    .frame(width: 9)
                    .padding(.vertical, 4)

                VStack(spacing: 7) {
                    rightMemRow("Memória de App:", Formatters.formatMemoryActivity(s.memoryAppBytes), dot: AppTheme.memoryPurple)
                    rightMemRow("Memória Residente:", Formatters.formatMemoryActivity(s.memoryWiredBytes), dot: AppTheme.memoryWired)
                    rightMemRow("Comprimido:", Formatters.formatMemoryActivity(s.memoryCompressedBytes), dot: AppTheme.memoryCompressed)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity)
            }
            .background(AppTheme.bgCard)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(AppTheme.borderHairline, lineWidth: 1)
            )

            cardContainer {
                Text("Composição da Memória")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                GeometryReader { geo in
                    let total = max(Double(s.memoryTotalBytes), 1)
                    HStack(spacing: 1.5) {
                        Rectangle().fill(AppTheme.memoryPurple).frame(width: max(0, geo.size.width * Double(s.memoryAppBytes) / total))
                        Rectangle().fill(AppTheme.memoryWired).frame(width: max(0, geo.size.width * Double(s.memoryWiredBytes) / total))
                        Rectangle().fill(AppTheme.memoryCompressed).frame(width: max(0, geo.size.width * Double(s.memoryCompressedBytes) / total))
                        Rectangle().fill(AppTheme.memoryCached).frame(width: max(0, geo.size.width * Double(s.memoryCachedBytes) / total))
                        Spacer(minLength: 0)
                    }
                    .background(AppTheme.memoryFree)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .frame(height: 18)
            }
        }
    }

    // MARK: - GPU & Tela
    private func gpuSection(_ s: LocaliPhoneSnapshot) -> some View {
        let cols = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
        return VStack(spacing: 12) {
            cardContainer {
                HStack {
                    Label(s.gpuName, systemImage: "display")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(AppTheme.gpuDevice)
                    Spacer()
                    Text(s.gpuCoreCount > 0 ? "\(s.gpuCoreCount) Núcleos · Metal" : "Metal")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(AppTheme.gpuRenderer)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(AppTheme.gpuRenderer.opacity(0.14))
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
                Text("\(s.modelName) · Memória Unificada: \(s.gpuHasUnifiedMemory ? "Sim" : "Não")")
                    .font(.system(size: 12))
                    .foregroundStyle(AppTheme.textSecondary)
            }

            LazyVGrid(columns: cols, spacing: 10) {
                miniMetric(label: "Limite Recomendado", value: Formatters.formatBytes(s.gpuRecommendedMaxBytes), color: AppTheme.gpuMemory)
                miniMetric(label: "Alocada (App)", value: Formatters.formatBytes(s.gpuAllocatedBytes), color: AppTheme.gpuDevice)
                miniMetric(label: "Taxa Máx. Tela", value: "\(s.maxFPS) Hz", color: AppTheme.gpuRenderer)
                miniMetric(label: "Resolução Nativa", value: "\(Int(UIScreen.main.nativeBounds.width))×\(Int(UIScreen.main.nativeBounds.height))", color: AppTheme.textPrimary)
            }

            cardContainer {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(AppTheme.textMuted)
                    Text("Por segurança do sandbox do iOS, a Apple não expõe a porcentagem global de uso da GPU entre outros apps nem clocks ao vivo — exibimos os dados reais disponíveis via Metal e UIScreen.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }
        }
    }

    // MARK: - Térmico & Bateria
    private func thermalSection(_ s: LocaliPhoneSnapshot) -> some View {
        let color = thermalAccent(s.thermalStateLevel)
        let cols = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
        return VStack(spacing: 12) {
            cardContainer {
                HStack {
                    Label("Estado Térmico: \(s.thermalStateLabel)", systemImage: "thermometer.medium")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(color)
                    Spacer()
                }
                TaskManagerChart(values: store.thermalHistory, maxValue: 100, minValue: 0, accent: color, horizontalGridLines: 3, verticalGridLines: 8, topRightLabel: "Crítico")
                    .frame(height: 120)
            }

            LazyVGrid(columns: cols, spacing: 10) {
                miniMetric(label: "Bateria", value: s.batteryPercent.map { "\(Int($0.rounded()))%" } ?? "—", color: AppTheme.gpuDevice)
                miniMetric(label: "Status", value: s.batteryStateLabel, color: AppTheme.textPrimary)
                miniMetric(label: "Pouca Energia", value: s.isLowPowerModeEnabled ? "Ativado" : "Desativado", color: s.isLowPowerModeEnabled ? AppTheme.cpuSuper : AppTheme.gpuDevice)
                miniMetric(label: "Ventoinhas", value: "Passivo (sem fan)", color: AppTheme.textMuted)
            }

            cardContainer {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(AppTheme.textMuted)
                    Text("O iOS não libera leitura direta de °C internos (die) para apps de terceiros; o gráfico acompanha em tempo real o estado térmico oficial do sistema (`ProcessInfo.thermalState`).")
                        .font(.system(size: 11.5))
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }
        }
    }

    // MARK: - Espaço & Rede
    private func ioSection(_ s: LocaliPhoneSnapshot) -> some View {
        let netMax = max(zip(store.netDownHistory, store.netUpHistory).map { $0 + $1 }.max() ?? 20, 20)
        return VStack(spacing: 12) {
            cardContainer {
                HStack {
                    Label("Armazenamento Interno", systemImage: "internaldrive")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(AppTheme.diskAmber)
                    Spacer()
                    Text("\(Int(s.diskUsedPercent.rounded()))% usado")
                        .font(.system(size: 12.5, weight: .bold).monospacedDigit())
                        .foregroundStyle(AppTheme.diskAmber)
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 5).fill(AppTheme.bgChart)
                        RoundedRectangle(cornerRadius: 5).fill(AppTheme.diskAmber)
                            .frame(width: max(0, geo.size.width * s.diskUsedPercent / 100.0))
                    }
                }
                .frame(height: 12)
                HStack {
                    Text("Usado: \(Formatters.formatGB(s.diskUsedBytes))")
                    Spacer()
                    Text("Livre: \(Formatters.formatGB(s.diskFreeBytes))")
                    Spacer()
                    Text("Total: \(Formatters.formatGB(s.diskTotalBytes, decimals: 0))")
                }
                .font(.system(size: 10.5).monospacedDigit())
                .foregroundStyle(AppTheme.textSecondary)
            }

            cardContainer {
                HStack {
                    Text("Rede Download (\(s.netInterfaceName))")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Spacer()
                    Text(Formatters.formatMbps(s.netDownBytesPerSec))
                        .font(.system(size: 13, weight: .bold).monospacedDigit())
                        .foregroundStyle(AppTheme.netTeal)
                }
                TaskManagerChart(values: store.netDownHistory, maxValue: netMax, accent: AppTheme.netTeal, horizontalGridLines: 4, verticalGridLines: 8, topRightLabel: "\(Int(netMax.rounded())) Mbps")
                    .frame(height: 120)
            }

            cardContainer {
                HStack {
                    Text("Rede Upload")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Spacer()
                    Text(Formatters.formatMbps(s.netUpBytesPerSec))
                        .font(.system(size: 13, weight: .bold).monospacedDigit())
                        .foregroundStyle(AppTheme.cpuPerf)
                }
                TaskManagerChart(values: store.netUpHistory, maxValue: netMax, accent: AppTheme.cpuPerf, horizontalGridLines: 4, verticalGridLines: 8, topRightLabel: "\(Int(netMax.rounded())) Mbps")
                    .frame(height: 120)
            }

            HStack(spacing: 9) {
                miniMetric(label: "IPv4", value: s.ipv4Address, color: AppTheme.netTeal)
                miniMetric(label: "Sessão ↓", value: Formatters.formatBytes(s.sessionDownBytes), color: AppTheme.textPrimary)
                miniMetric(label: "Sessão ↑", value: Formatters.formatBytes(s.sessionUpBytes), color: AppTheme.textPrimary)
            }
        }
    }

    // MARK: - Helpers
    private func thermalAccent(_ level: Int) -> Color {
        switch level {
        case 0: return AppTheme.thermalCool
        case 1: return AppTheme.cpuSuper
        case 2: return AppTheme.thermalOrange
        default: return AppTheme.thermalHot
        }
    }

    private func formatUptime(_ secs: TimeInterval) -> String {
        let total = Int(secs)
        let d = total / 86400
        let h = (total % 86400) / 3600
        let m = (total % 3600) / 60
        if d > 0 { return "\(d)d \(h)h \(m)m" }
        return "\(h)h \(m)m"
    }

    private func cardContainer<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 9) { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(AppTheme.bgCard)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(AppTheme.borderHairline, lineWidth: 1))
    }

    private func glanceCard(title: String, value: String, sub: String, history: [Double], maxVal: Double, accent: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text(title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(AppTheme.textSecondary)
                    Spacer()
                    Text(value).font(.system(size: 18, weight: .bold).monospacedDigit()).foregroundStyle(accent).lineLimit(1).minimumScaleFactor(0.75)
                }
                SparklineView(values: history, maxValue: maxVal, accent: accent).frame(height: 44)
                Text(sub).font(.system(size: 10.5).monospacedDigit()).foregroundStyle(AppTheme.textMuted).lineLimit(1)
            }
            .padding(12)
            .background(AppTheme.bgCard)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(accent.opacity(0.28), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func miniMetric(label: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.system(size: 10.5)).foregroundStyle(AppTheme.textMuted).lineLimit(1)
            Text(value).font(.system(size: 13.5, weight: .bold).monospacedDigit()).foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(AppTheme.bgCard)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(AppTheme.borderHairline, lineWidth: 0.9))
    }

    private var divider: some View {
        Rectangle().fill(AppTheme.borderHairline.opacity(0.8)).frame(height: 0.7)
    }

    private func leftMemRow(_ label: String, _ value: String, bold: Bool, color: Color) -> some View {
        HStack(spacing: 4) {
            Text(label).font(.system(size: 10.5, weight: bold ? .bold : .medium)).foregroundStyle(bold ? AppTheme.textPrimary : AppTheme.textSecondary).lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 4)
            Text(value).font(.system(size: 10.5, weight: bold ? .bold : .semibold).monospacedDigit()).foregroundStyle(color).lineLimit(1)
        }
        .padding(.vertical, 5)
    }

    private func rightMemRow(_ label: String, _ value: String, dot: Color) -> some View {
        HStack(spacing: 4) {
            Circle().fill(dot).frame(width: 6, height: 6)
            Text(label).font(.system(size: 10.5, weight: .medium)).foregroundStyle(AppTheme.textSecondary).lineLimit(1).minimumScaleFactor(0.75)
            Spacer(minLength: 4)
            Text(value).font(.system(size: 10.5, weight: .semibold).monospacedDigit()).foregroundStyle(AppTheme.textPrimary).lineLimit(1)
        }
    }
}

private struct PhonePressureChart: View {
    let points: [MemoryPressurePoint]

    private static func colors(for level: Int) -> (stroke: Color, fill: Color) {
        switch level {
        case 2: return (Color(hex: 0xEAB308), Color(hex: 0xA16207, alpha: 0.62))
        case 4...: return (Color(hex: 0xEF4444), Color(hex: 0x991B1B, alpha: 0.65))
        default: return (Color(hex: 0x22C55E), Color(hex: 0x15803D, alpha: 0.58))
        }
    }

    var body: some View {
        Canvas { context, size in
            let w = size.width
            let h = size.height
            guard w > 4, h > 4 else { return }
            var grid = Path()
            for i in 1..<4 {
                let y = h * CGFloat(i) / 4.0
                grid.move(to: CGPoint(x: 0, y: y))
                grid.addLine(to: CGPoint(x: w, y: y))
            }
            context.stroke(grid, with: .color(AppTheme.gridLine), lineWidth: 0.7)
            guard points.count >= 2 else { return }
            let stepX = w / CGFloat(points.count - 1)
            for i in 0..<(points.count - 1) {
                let p0 = points[i]
                let p1 = points[i + 1]
                let x0 = CGFloat(i) * stepX
                let x1 = CGFloat(i + 1) * stepX
                let y0 = h - CGFloat(min(max(p0.percent / 100.0, 0), 1)) * (h - 3) - 1
                let y1 = h - CGFloat(min(max(p1.percent / 100.0, 0), 1)) * (h - 3) - 1
                let pal = Self.colors(for: p1.level)
                var band = Path()
                band.move(to: CGPoint(x: x0, y: h))
                band.addLine(to: CGPoint(x: x0, y: y0))
                band.addLine(to: CGPoint(x: x1, y: y1))
                band.addLine(to: CGPoint(x: x1, y: h))
                band.closeSubpath()
                context.fill(band, with: .color(pal.fill))
                var topLine = Path()
                topLine.move(to: CGPoint(x: x0, y: y0))
                topLine.addLine(to: CGPoint(x: x1, y: y1))
                context.stroke(topLine, with: .color(pal.stroke), lineWidth: 1.6)
            }
        }
        .background(AppTheme.bgChart)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(AppTheme.borderHairline, lineWidth: 1))
    }
}

private struct PhoneNotchDivider: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let x = rect.maxX - 0.5
        let notchY = rect.height * 0.375
        p.move(to: CGPoint(x: x, y: rect.minY))
        p.addLine(to: CGPoint(x: x, y: notchY - 6))
        p.addLine(to: CGPoint(x: x - 6, y: notchY))
        p.addLine(to: CGPoint(x: x, y: notchY + 6))
        p.addLine(to: CGPoint(x: x, y: rect.maxY))
        return p
    }
}
