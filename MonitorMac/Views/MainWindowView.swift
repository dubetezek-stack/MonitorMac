import SwiftUI

enum MainSection: String, CaseIterable {
    case desempenho = "Desempenho"
    case processos = "Processos"
}

enum PerformanceTab: String, CaseIterable, Identifiable {
    case cpu
    case gpu
    case memory
    case thermal
    case disk
    case network

    var id: String { rawValue }
}

struct MainWindowView: View {
    @EnvironmentObject private var store: SystemMonitorStore
    @Environment(\.openWindow) private var openWindow
    @State private var section: MainSection = .desempenho
    @State private var selectedTab: PerformanceTab = .cpu

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle()
                .fill(AppTheme.borderHairline)
                .frame(width: 1)
            detailArea
        }
        .background(AppTheme.bgCanvas)
        .preferredColorScheme(.dark)
    }

    private var sidebar: some View {
        VStack(spacing: 12) {
            // Top segmented switcher
            HStack(spacing: 3) {
                ForEach(MainSection.allCases, id: \.self) { item in
                    Button {
                        section = item
                    } label: {
                        Text(item.rawValue)
                            .font(.system(size: 12, weight: section == item ? .semibold : .medium))
                            .foregroundStyle(section == item ? AppTheme.textPrimary : AppTheme.textSecondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background(section == item ? Color(hex: 0x2B303A) : Color.clear)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(Color(hex: 0x14161B))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(AppTheme.borderHairline, lineWidth: 1)
            )
            .padding(.top, 2)

            if section == .desempenho {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 6) {
                        sidebarCard(
                            tab: .cpu,
                            title: "CPU",
                            subtitle: cpuSubtitle,
                            values: store.cpuTotalHistory,
                            maxValue: 100,
                            accent: AppTheme.cpuPerf
                        )
                        sidebarCard(
                            tab: .gpu,
                            title: "GPU",
                            subtitle: gpuSubtitle,
                            values: store.gpuDeviceHistory,
                            maxValue: 100,
                            accent: AppTheme.gpuDevice
                        )
                        sidebarCard(
                            tab: .memory,
                            title: "Memória",
                            subtitle: memorySubtitle,
                            values: store.memoryHistory,
                            maxValue: 100,
                            accent: AppTheme.memoryPurple
                        )
                        sidebarCard(
                            tab: .thermal,
                            title: "Temperatura",
                            subtitle: thermalSubtitle,
                            values: store.cpuTempHistory,
                            maxValue: 105,
                            minValue: 25,
                            accent: AppTheme.thermalOrange
                        )
                        sidebarCard(
                            tab: .disk,
                            title: "Disco (SSD)",
                            subtitle: diskSubtitle,
                            values: diskCombinedHistory,
                            maxValue: max(diskCombinedHistory.max() ?? 100, 100),
                            accent: AppTheme.diskAmber
                        )
                        sidebarCard(
                            tab: .network,
                            title: "Rede",
                            subtitle: netSubtitle,
                            values: netCombinedHistory,
                            maxValue: max(netCombinedHistory.max() ?? 50, 20),
                            accent: AppTheme.netTeal
                        )
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Resumo Rápido")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(AppTheme.textMuted)
                        .textCase(.uppercase)
                        .padding(.horizontal, 6)
                        .padding(.top, 4)

                    if let snap = store.snapshot {
                        quickMiniRow(label: "Processos", value: Formatters.formatInt(snap.processCount), accent: AppTheme.cpuPerf)
                        quickMiniRow(label: "Threads", value: Formatters.formatInt(snap.threadCount), accent: AppTheme.cpuPerf)
                        quickMiniRow(label: "CPU Total", value: Formatters.formatPercent(snap.cpuTotalPercent), accent: AppTheme.cpuPerf)
                        quickMiniRow(label: "Memória", value: Formatters.formatPercent(snap.memoryUsedPercent), accent: AppTheme.memoryPurple)
                        quickMiniRow(label: "Temp. CPU", value: Formatters.formatTemp(snap.cpuTempC, decimals: 0), accent: AppTheme.temperatureColor(snap.cpuTempC))
                        quickMiniRow(label: "Temp. GPU", value: Formatters.formatTemp(snap.gpuTempC, decimals: 0), accent: AppTheme.temperatureColor(snap.gpuTempC))
                    }
                    Spacer()
                }
            }

            Spacer(minLength: 0)

            // Footer controls
            VStack(spacing: 8) {
                Rectangle()
                    .fill(AppTheme.borderHairline)
                    .frame(height: 1)

                Button {
                    openWindow(id: "floating-widget")
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "macwindow.on.rectangle")
                            .font(.system(size: 12, weight: .semibold))
                        Text("Widget Flutuante")
                            .font(.system(size: 12, weight: .medium))
                        Spacer()
                    }
                    .foregroundStyle(AppTheme.textPrimary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color(hex: 0x232730))
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .stroke(AppTheme.borderHairline, lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)

                HStack(spacing: 6) {
                    Text("Atualização:")
                        .font(.system(size: 10))
                        .foregroundStyle(AppTheme.textMuted)
                    Spacer()
                    ForEach([0.5, 1.0, 2.0], id: \.self) { rate in
                        let label = rate == 0.5 ? "0,5s" : (rate == 1.0 ? "1s" : "2s")
                        let selected = abs(store.refreshInterval - rate) < 0.05
                        Button {
                            store.refreshInterval = rate
                        } label: {
                            Text(label)
                                .font(.system(size: 10, weight: selected ? .semibold : .regular).monospacedDigit())
                                .foregroundStyle(selected ? AppTheme.textPrimary : AppTheme.textSecondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(selected ? Color(hex: 0x2E3440) : Color.clear)
                                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 38)
        .padding(.bottom, 12)
        .frame(width: 242)
        .background(AppTheme.bgSidebar)
    }

    private func sidebarCard(
        tab: PerformanceTab,
        title: String,
        subtitle: String,
        values: [Double],
        maxValue: Double,
        minValue: Double = 0,
        accent: Color
    ) -> some View {
        let isSelected = selectedTab == tab
        return Button {
            selectedTab = tab
        } label: {
            HStack(spacing: 9) {
                SparklineView(values: values, maxValue: maxValue, minValue: minValue, accent: accent)
                    .frame(width: 48, height: 34)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 10.5).monospacedDigit())
                        .foregroundStyle(AppTheme.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? accent.opacity(0.14) : Color.clear)
            )
            .overlay(alignment: .leading) {
                if isSelected {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(accent)
                        .frame(width: 3, height: 34)
                        .padding(.leading, 1)
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(isSelected ? accent.opacity(0.35) : Color.clear, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private func quickMiniRow(label: String, value: String, accent: Color) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(AppTheme.textSecondary)
            Spacer()
            Text(value)
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .foregroundStyle(accent)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(AppTheme.bgChart)
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
    }

    @ViewBuilder
    private var detailArea: some View {
        Group {
            if section == .processos {
                ProcessesView()
            } else {
                switch selectedTab {
                case .cpu:
                    CPUDetailView()
                case .gpu:
                    GPUDetailView()
                case .memory:
                    MemoryDetailView()
                case .thermal:
                    ThermalDetailView()
                case .disk:
                    DiskDetailView()
                case .network:
                    NetworkDetailView()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppTheme.bgCanvas)
    }

    // MARK: - Subtitles
    private var cpuSubtitle: String {
        guard let snap = store.snapshot else { return "Lendo..." }
        let temp = snap.cpuTempC.map { " · \(Int($0.rounded()))°C" } ?? ""
        return "\(Formatters.formatPercent(snap.cpuTotalPercent)) · \(snap.cpuCores.count) Núcl.\(temp)"
    }

    private var gpuSubtitle: String {
        guard let snap = store.snapshot else { return "Lendo..." }
        let temp = snap.gpuTempC.map { " · \(Int($0.rounded()))°C" } ?? ""
        return "\(Formatters.formatPercent(snap.gpuDevicePercent)) · \(snap.gpuCoreCount) Núcl.\(temp)"
    }

    private var memorySubtitle: String {
        guard let snap = store.snapshot else { return "Lendo..." }
        return "\(Formatters.formatGB(snap.memoryUsedBytes)) / \(Formatters.formatGB(snap.memoryTotalBytes, decimals: 0)) (\(Int(snap.memoryUsedPercent.rounded()))%)"
    }

    private var thermalSubtitle: String {
        guard let snap = store.snapshot else { return "Lendo..." }
        let c = Formatters.formatTemp(snap.cpuTempC, decimals: 0)
        let g = Formatters.formatTemp(snap.gpuTempC, decimals: 0)
        return "CPU \(c) · GPU \(g)"
    }

    private var diskSubtitle: String {
        guard let snap = store.snapshot else { return "Lendo..." }
        let speed = Formatters.formatSpeedMBs(snap.diskReadBytesPerSec + snap.diskWriteBytesPerSec)
        let temp = snap.ssdTempC.map { " · \(Int($0.rounded()))°C" } ?? ""
        return "\(speed)\(temp)"
    }

    private var netSubtitle: String {
        guard let snap = store.snapshot else { return "Lendo..." }
        let speed = Formatters.formatMbps(snap.netDownBytesPerSec + snap.netUpBytesPerSec)
        return "\(snap.netInterfaceName) · \(speed)"
    }

    private var diskCombinedHistory: [Double] {
        zip(store.diskReadHistory, store.diskWriteHistory).map { $0 + $1 }
    }

    private var netCombinedHistory: [Double] {
        zip(store.netDownHistory, store.netUpHistory).map { $0 + $1 }
    }
}
