import SwiftUI

struct CPUDetailView: View {
    @EnvironmentObject private var store: SystemMonitorStore
    @State private var showPerCore = true

    var body: some View {
        let snap = store.snapshot
        VStack(alignment: .leading, spacing: 16) {
            // Header
            HStack(alignment: .center, spacing: 12) {
                Text("CPU")
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(AppTheme.textPrimary)

                Spacer()

                if let snap {
                    TempBadge(label: "CPU", celsius: snap.cpuTempC)
                        .hoverHelp(
                            id: "cpu-temp-badge",
                            title: "Temperatura da CPU",
                            detail: "Média dos sensores térmicos do die da CPU lidos em tempo real diretamente do AppleSMC (sem precisar de sudo).",
                            accent: AppTheme.temperatureColor(snap.cpuTempC)
                        )

                    Text("\(snap.chipName) · \(snap.cpuCores.count) Núcleos")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(AppTheme.textSecondary)
                }

                // Segmented [ Geral | Por Núcleo ]
                HStack(spacing: 2) {
                    modeButton(title: "Geral", active: !showPerCore) {
                        showPerCore = false
                    }
                    .hoverHelp(
                        id: "cpu-mode-overall",
                        title: "Visão Geral",
                        detail: "Mostra o gráfico combinado de toda a CPU, médias por cluster e carga média (load average).",
                        accent: AppTheme.cpuPerf
                    )
                    modeButton(title: "Por Núcleo", active: showPerCore) {
                        showPerCore = true
                    }
                    .hoverHelp(
                        id: "cpu-mode-percore",
                        title: "Visão Por Núcleo",
                        detail: "Mostra individualmente a utilização de cada núcleo físico em tempo real via host_processor_info.",
                        accent: AppTheme.cpuSuper
                    )
                }
                .padding(3)
                .background(Color(hex: 0x1A1D24))
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(AppTheme.borderHairline, lineWidth: 1)
                )
            }

            if let snap {
                if showPerCore {
                    perCoreContent(snap: snap)
                } else {
                    overallContent(snap: snap)
                }

                // Bottom metrics strip
                MetricsStrip {
                    MetricStatItem(label: "Utilização", value: Formatters.formatPercent(snap.cpuTotalPercent))
                        .hoverHelp(
                            id: "cpu-stat-util",
                            title: "Utilização Total",
                            detail: "Percentual médio de tempo ativo (user + system + nice) somando todos os \(snap.cpuCores.count) núcleos.",
                            formula: "(Δuser + Δsys + Δnice) / Δtotal × 100%",
                            accent: AppTheme.cpuPerf
                        )
                    MetricStatItem(label: "Temp. CPU", value: Formatters.formatTemp(snap.cpuTempC), valueColor: AppTheme.temperatureColor(snap.cpuTempC))
                        .hoverHelp(
                            id: "cpu-stat-temp",
                            title: "Temperatura Média CPU",
                            detail: "Média dos sensores térmicos Tp* do chip no AppleSMC. Abaixo de 60°C é fria; 60–82°C normal sob carga; acima de 82°C quente.",
                            accent: AppTheme.temperatureColor(snap.cpuTempC)
                        )
                    MetricStatItem(label: "Pico CPU", value: Formatters.formatTemp(snap.cpuPeakTempC), valueColor: AppTheme.temperatureColor(snap.cpuPeakTempC))
                        .hoverHelp(
                            id: "cpu-stat-peak",
                            title: "Pico Térmico CPU",
                            detail: "Ponto mais quente detectado entre todos os núcleos da CPU neste instante.",
                            accent: AppTheme.temperatureColor(snap.cpuPeakTempC)
                        )
                    MetricStatItem(label: "Processos", value: Formatters.formatInt(snap.processCount))
                        .hoverHelp(
                            id: "cpu-stat-procs",
                            title: "Processos Ativos",
                            detail: "Quantidade de aplicativos, daemons e serviços em execução no macOS neste momento.",
                            accent: AppTheme.cpuPerf
                        )
                    MetricStatItem(label: "Threads", value: Formatters.formatInt(snap.threadCount))
                        .hoverHelp(
                            id: "cpu-stat-threads",
                            title: "Threads Totais",
                            detail: "Total de fluxos de execução simultâneos distribuídos entre todos os processos ativos.",
                            accent: AppTheme.cpuPerf
                        )
                    MetricStatItem(label: "Tempo ativo", value: Formatters.formatUptime(snap.uptimeSeconds))
                        .hoverHelp(
                            id: "cpu-stat-uptime",
                            title: "Tempo Ativo (Uptime)",
                            detail: "Tempo decorrido desde a última reinicialização completa do macOS (kern.boottime).",
                            accent: AppTheme.textSecondary
                        )
                    MetricStatItem(label: "Núcleos \(snap.cpuTier0Name)", value: "\(snap.cpuTier0Count)", valueColor: AppTheme.cpuSuper)
                        .hoverHelp(
                            id: "cpu-stat-t0",
                            title: "Núcleos \(snap.cpuTier0Name)",
                            detail: "Núcleos de máximo desempenho usados em tarefas pesadas, compilação, renderização e apps em primeiro plano.",
                            accent: AppTheme.cpuSuper
                        )
                    if snap.cpuTier1Count > 0 {
                        MetricStatItem(label: "Núcleos \(snap.cpuTier1Name)", value: "\(snap.cpuTier1Count)", valueColor: AppTheme.cpuPerf)
                            .hoverHelp(
                                id: "cpu-stat-t1",
                                title: "Núcleos \(snap.cpuTier1Name)",
                                detail: "Núcleos otimizados para alta eficiência energética e multitarefa contínua.",
                                accent: AppTheme.cpuPerf
                            )
                    }
                }
            } else {
                Spacer()
                ProgressView("Lendo sensores da CPU...")
                    .frame(maxWidth: .infinity)
                Spacer()
            }
        }
        .padding(22)
    }

    private func modeButton(title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? AppTheme.textPrimary : AppTheme.textSecondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(active ? Color(hex: 0x313744) : Color.clear)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func perCoreContent(snap: TelemetrySnapshot) -> some View {
        let tier0 = snap.cpuCores.enumerated().filter { $0.element.tierIndex == 0 }
        let tier1 = snap.cpuCores.enumerated().filter { $0.element.tierIndex == 1 }

        return ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                if !tier0.isEmpty {
                    let cols = min(max(tier0.count, 1), 5)
                    coreSection(
                        title: snap.cpuTier0Name.uppercased(),
                        tierName: snap.cpuTier0Name,
                        tierDescription: "Núcleo de pico para tarefas intensas e resposta rápida em single-core.",
                        items: tier0,
                        columns: cols,
                        accent: AppTheme.cpuSuper
                    )
                }

                if !tier1.isEmpty {
                    let cols = min(max(tier1.count, 1), 5)
                    coreSection(
                        title: snap.cpuTier1Name.uppercased(),
                        tierName: snap.cpuTier1Name,
                        tierDescription: "Núcleo equilibrado para multitarefa paralela com menor consumo de energia.",
                        items: tier1,
                        columns: cols,
                        accent: AppTheme.cpuPerf
                    )
                }
            }
            .frame(maxHeight: .infinity)
        }
    }

    private func coreSection(
        title: String,
        tierName: String,
        tierDescription: String,
        items: [(offset: Int, element: CoreMetric)],
        columns: Int,
        accent: Color
    ) -> some View {
        let gridCols = Array(repeating: GridItem(.flexible(), spacing: 10), count: columns)
        let avg = items.map { $0.element.usagePercent }.reduce(0, +) / Double(max(items.count, 1))

        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                HStack(spacing: 6) {
                    Circle()
                        .fill(accent)
                        .frame(width: 6, height: 6)
                    Text(title)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(AppTheme.textSecondary)
                        .tracking(0.8)
                }
                Spacer()
                Text("Média: \(Formatters.formatPercent(avg))")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(AppTheme.textMuted)
            }

            LazyVGrid(columns: gridCols, spacing: 10) {
                ForEach(items, id: \.element.id) { item in
                    let history = item.offset < store.cpuCoreHistory.count
                        ? store.cpuCoreHistory[item.offset]
                        : Array(repeating: 0.0, count: SystemMonitorStore.historyLength)

                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(item.element.label)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(AppTheme.textPrimary)
                            Spacer()
                            Text(Formatters.formatPercent(item.element.usagePercent))
                                .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                                .foregroundStyle(accent)
                        }

                        TaskManagerChart(
                            values: history,
                            maxValue: 100,
                            accent: accent,
                            horizontalGridLines: 4,
                            verticalGridLines: 6,
                            showLabels: false,
                            lineWidth: 1.5,
                            cornerRadius: 6
                        )
                        .frame(height: 92)
                    }
                    .padding(9)
                    .background(AppTheme.bgCard)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .stroke(AppTheme.borderHairline, lineWidth: 1)
                    )
                    .hoverHelp(
                        id: "core-\(item.element.id)",
                        title: "\(item.element.label) (\(tierName))",
                        detail: "\(tierDescription) Uso atual: \(Formatters.formatPercent(item.element.usagePercent, decimals: 1)).",
                        formula: "índice Mach #\(item.element.rawIndex)",
                        accent: accent
                    )
                }
            }
        }
    }

    private func overallContent(snap: TelemetrySnapshot) -> some View {
        let tier0Avg = averageForTier(0, in: snap.cpuCores)
        let tier1Avg = averageForTier(1, in: snap.cpuCores)

        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Utilização Total da CPU — 60 segundos")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Spacer()
                    Text(Formatters.formatPercent(snap.cpuTotalPercent))
                        .font(.system(size: 15, weight: .bold).monospacedDigit())
                        .foregroundStyle(AppTheme.cpuPerf)
                }

                TaskManagerChart(
                    values: store.cpuTotalHistory,
                    maxValue: 100,
                    accent: AppTheme.cpuPerf,
                    horizontalGridLines: 4,
                    verticalGridLines: 12,
                    topRightLabel: "100%",
                    lineWidth: 2.0
                )
                .frame(maxHeight: .infinity)
            }
            .hoverHelp(
                id: "cpu-overall-chart",
                title: "Utilização Total da CPU",
                detail: "Média ponderada de carga de todos os \(snap.cpuCores.count) núcleos nos últimos 60 segundos.",
                accent: AppTheme.cpuPerf
            )

            HStack(spacing: 12) {
                tierSummaryCard(
                    title: "Núcleos \(snap.cpuTier0Name) (\(snap.cpuTier0Count))",
                    percent: tier0Avg,
                    accent: AppTheme.cpuSuper
                )
                .hoverHelp(
                    id: "cpu-summary-t0",
                    title: "Média \(snap.cpuTier0Name)",
                    detail: "Uso médio dos \(snap.cpuTier0Count) núcleos de máximo desempenho.",
                    accent: AppTheme.cpuSuper
                )
                if snap.cpuTier1Count > 0 {
                    tierSummaryCard(
                        title: "Núcleos \(snap.cpuTier1Name) (\(snap.cpuTier1Count))",
                        percent: tier1Avg,
                        accent: AppTheme.cpuPerf
                    )
                    .hoverHelp(
                        id: "cpu-summary-t1",
                        title: "Média \(snap.cpuTier1Name)",
                        detail: "Uso médio dos \(snap.cpuTier1Count) núcleos de alta eficiência.",
                        accent: AppTheme.cpuPerf
                    )
                }
                tierSummaryCard(
                    title: "Carga Média (1 / 5 / 15m)",
                    customValue: String(format: "%.2f · %.2f · %.2f", snap.loadAverage1, snap.loadAverage5, snap.loadAverage15),
                    percent: min(snap.loadAverage1 / Double(max(snap.cpuCores.count, 1)) * 100.0, 100),
                    accent: AppTheme.gpuRenderer
                )
                .hoverHelp(
                    id: "cpu-summary-load",
                    title: "Carga Média (Load Average)",
                    detail: "Média de tarefas aguardando ou usando a CPU nos últimos 1, 5 e 15 minutos. Abaixo de \(snap.cpuCores.count) significa que há folga.",
                    accent: AppTheme.gpuRenderer
                )
            }
        }
    }

    private func tierSummaryCard(title: String, customValue: String? = nil, percent: Double, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(AppTheme.textSecondary)
                Spacer()
                Text(customValue ?? Formatters.formatPercent(percent))
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .foregroundStyle(accent)
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(AppTheme.bgChart)
                    RoundedRectangle(cornerRadius: 4)
                        .fill(accent)
                        .frame(width: max(0, geo.size.width * min(max(percent / 100.0, 0), 1)))
                }
            }
            .frame(height: 8)
        }
        .padding(12)
        .background(AppTheme.bgCard)
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(AppTheme.borderHairline, lineWidth: 1)
        )
    }

    private func averageForTier(_ tier: Int, in cores: [CoreMetric]) -> Double {
        let filtered = cores.filter { $0.tierIndex == tier }
        guard !filtered.isEmpty else { return 0 }
        return filtered.map(\.usagePercent).reduce(0, +) / Double(filtered.count)
    }
}
