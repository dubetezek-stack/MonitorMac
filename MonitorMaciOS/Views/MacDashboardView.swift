import SwiftUI

private enum IOSTab: String, CaseIterable, Identifiable {
    case overview = "Resumo"
    case cpu = "CPU"
    case gpu = "GPU"
    case memory = "Memória"
    case thermal = "Temp. & Fans"
    case io = "Disco & Rede"
    case processes = "Processos"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .overview: return "square.grid.2x2.fill"
        case .cpu: return "cpu"
        case .gpu: return "display"
        case .memory: return "memorychip"
        case .thermal: return "thermometer.medium"
        case .io: return "internaldrive"
        case .processes: return "list.bullet.rectangle"
        }
    }

    var accent: Color {
        switch self {
        case .overview: return AppTheme.cpuPerf
        case .cpu: return AppTheme.cpuPerf
        case .gpu: return AppTheme.gpuDevice
        case .memory: return AppTheme.memoryPurple
        case .thermal: return AppTheme.thermalOrange
        case .io: return AppTheme.diskAmber
        case .processes: return AppTheme.netTeal
        }
    }
}

struct MacDashboardView: View {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var store: IOSRemoteStore
    @State private var selectedTab: IOSTab = Demo.energy ? .thermal : .overview
    @State private var cpuPerCore = true
    @State private var searchQuery = ""
    @State private var sortMode = 0 // 0=CPU, 1=RAM, 2=Nome
    @State private var pinDraft = ""

    init(target: IOSMacTarget) {
        _store = StateObject(wrappedValue: IOSRemoteStore(target: target))
    }

    var body: some View {
        VStack(spacing: 0) {
            statusHeader
            tabPicker

            if store.connectionState == .unauthorized {
                unauthorizedCard
            } else if let snap = store.snapshot {
                ScrollView {
                    VStack(spacing: 14) {
                        if case .disconnected(let reason) = store.connectionState {
                            HStack(spacing: 8) {
                                Image(systemName: "wifi.exclamationmark")
                                    .foregroundStyle(AppTheme.thermalOrange)
                                Text("Reconectando: \(reason)")
                                    .font(.system(size: 12))
                                    .foregroundStyle(AppTheme.textPrimary)
                                    .lineLimit(1)
                                Spacer()
                            }
                            .padding(10)
                            .background(AppTheme.thermalOrange.opacity(0.14))
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }

                        switch selectedTab {
                        case .overview: overviewSection(snap)
                        case .cpu: cpuSection(snap)
                        case .gpu: gpuSection(snap)
                        case .memory: memorySection(snap)
                        case .thermal: thermalSection(snap)
                        case .io: ioSection(snap)
                        case .processes: processesSection
                        }
                    }
                    .padding(14)
                }
            } else {
                Spacer()
                VStack(spacing: 12) {
                    ProgressView()
                        .tint(AppTheme.netTeal)
                    Text(statusLabel)
                        .font(.system(size: 13.5))
                        .foregroundStyle(AppTheme.textSecondary)
                }
                Spacer()
            }
        }
        .background(AppTheme.bgCanvas.ignoresSafeArea())
        .navigationTitle(store.target.displayName)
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
                        .foregroundStyle(AppTheme.netTeal)
                }
            }
        }
        .onAppear { store.start() }
        .onDisappear { store.stop() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { store.start() }
            else if phase == .background { store.stop() }
        }
    }

    private var statusDotColor: Color {
        switch store.connectionState {
        case .connected: return AppTheme.gpuDevice
        case .connecting: return AppTheme.cpuSuper
        case .unauthorized, .disconnected: return AppTheme.thermalHot
        }
    }

    private var statusLabel: String {
        switch store.connectionState {
        case .connected:
            let lat = store.latencyMs.map { "\($0) ms" } ?? "Ao vivo"
            return "Ao vivo · \(lat)"
        case .connecting: return "Conectando…"
        case .unauthorized: return "PIN inválido"
        case .disconnected(let r): return "Desconectado: \(r)"
        }
    }

    private var statusHeader: some View {
        HStack(spacing: 8) {
            Circle().fill(statusDotColor).frame(width: 7, height: 7)
            Text(statusLabel)
                .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                .foregroundStyle(AppTheme.textSecondary)
                .lineLimit(1)
            Spacer()
            if let snap = store.snapshot {
                Text(snap.chipName)
                    .font(.system(size: 11))
                    .foregroundStyle(AppTheme.textMuted)
                    .lineLimit(1)
            }
            if let ver = store.remoteAppVersion, !ver.isEmpty {
                Text("v\(ver)")
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundStyle(AppTheme.netTeal)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(AppTheme.netTeal.opacity(0.14))
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(AppTheme.bgSidebar)
    }

    private var tabPicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(IOSTab.allCases) { tab in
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

    private var unauthorizedCard: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "lock.fill")
                .font(.system(size: 36))
                .foregroundStyle(AppTheme.cpuSuper)
            Text("PIN obrigatório neste Mac")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(AppTheme.textPrimary)
            TextField("Digite o PIN de 6 dígitos", text: $pinDraft)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.center)
                .font(.system(size: 22, weight: .bold).monospacedDigit())
                .padding(12)
                .background(AppTheme.bgCard)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .padding(.horizontal, 40)
            Button("Conectar") {
                store.updatePIN(pinDraft)
            }
            .buttonStyle(.borderedProminent)
            Spacer()
        }
    }

    // MARK: - Resumo
    private func overviewSection(_ snap: TelemetrySnapshot) -> some View {
        let cols = [GridItem(.flexible(), spacing: 11), GridItem(.flexible(), spacing: 11)]
        return VStack(spacing: 12) {
            LazyVGrid(columns: cols, spacing: 11) {
                glanceCard(
                    title: "CPU",
                    value: Formatters.formatPercent(snap.cpuTotalPercent),
                    sub: "\(snap.cpuCores.count) núcl. · \(Formatters.formatTemp(snap.cpuTempC, decimals: 0))",
                    history: store.cpuTotalHistory,
                    maxVal: 100,
                    accent: AppTheme.cpuPerf
                ) { selectedTab = .cpu }

                glanceCard(
                    title: "GPU",
                    value: Formatters.formatPercent(snap.gpuDevicePercent),
                    sub: "\(snap.gpuCoreCount) núcl. · \(Formatters.formatTemp(snap.gpuTempC, decimals: 0))",
                    history: store.gpuDeviceHistory,
                    maxVal: 100,
                    accent: AppTheme.gpuDevice
                ) { selectedTab = .gpu }

                glanceCard(
                    title: "Memória",
                    value: Formatters.formatPercent(snap.memoryUsedPercent),
                    sub: "\(Formatters.formatGB(snap.memoryUsedBytes)) / \(Formatters.formatGB(snap.memoryTotalBytes, decimals: 0))",
                    history: store.memoryHistory,
                    maxVal: 100,
                    accent: AppTheme.memoryPurple
                ) { selectedTab = .memory }

                glanceCard(
                    title: "Temp. & Watts",
                    value: Formatters.formatTemp(snap.cpuTempC, decimals: 0),
                    sub: "Sistema \(Formatters.formatWatts(snap.systemPowerW))",
                    history: store.cpuTempHistory,
                    maxVal: 105,
                    minVal: 25,
                    accent: AppTheme.thermalOrange
                ) { selectedTab = .thermal }
            }

            if let b = snap.battery { BatteryBar(b: b) }

            // Clocks + Power strip
            HStack(spacing: 9) {
                miniMetric(label: "CPU Clock", value: Formatters.formatClockMHz(snap.cpuTier0ClockMHz), color: AppTheme.cpuSuper)
                miniMetric(label: "GPU Clock", value: Formatters.formatClockMHz(snap.gpuClockMHz), color: AppTheme.gpuRenderer)
                miniMetric(label: "GPU Power", value: Formatters.formatWatts(snap.gpuPowerW), color: AppTheme.gpuDevice)
            }

            // Fans summary
            if !snap.fans.isEmpty {
                cardContainer {
                    HStack {
                        Label("Ventoinhas", systemImage: "fanblades.fill")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(AppTheme.gpuRenderer)
                        Spacer()
                        Button("Ver gráfico") { selectedTab = .thermal }
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(AppTheme.cpuPerf)
                    }
                    ForEach(snap.fans) { fan in
                        fanBarRow(fan)
                    }
                }
            }

            // Disk + Net quick cards
            HStack(spacing: 11) {
                cardContainer {
                    Label("SSD", systemImage: "internaldrive")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(AppTheme.diskAmber)
                    Text(Formatters.formatSpeedMBs(snap.diskReadBytesPerSec + snap.diskWriteBytesPerSec))
                        .font(.system(size: 16, weight: .bold).monospacedDigit())
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("Livre: \(Formatters.formatGB(snap.diskFreeBytes, decimals: 0))")
                        .font(.system(size: 10.5))
                        .foregroundStyle(AppTheme.textMuted)
                }
                .onTapGesture { selectedTab = .io }

                cardContainer {
                    Label(snap.netInterfaceName, systemImage: "wifi")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(AppTheme.netTeal)
                        .lineLimit(1)
                    Text(Formatters.formatMbps(snap.netDownBytesPerSec))
                        .font(.system(size: 16, weight: .bold).monospacedDigit())
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("↑ \(Formatters.formatMbps(snap.netUpBytesPerSec))")
                        .font(.system(size: 10.5).monospacedDigit())
                        .foregroundStyle(AppTheme.textMuted)
                }
                .onTapGesture { selectedTab = .io }
            }
        }
    }

    private func glanceCard(
        title: String,
        value: String,
        sub: String,
        history: [Double],
        maxVal: Double,
        minVal: Double = 0,
        accent: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text(title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(AppTheme.textSecondary)
                    Spacer()
                    Text(value)
                        .font(.system(size: 20, weight: .bold).monospacedDigit())
                        .foregroundStyle(accent)
                }
                SparklineView(values: history, maxValue: maxVal, minValue: minVal, accent: accent)
                    .frame(height: 46)
                Text(sub)
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(AppTheme.textMuted)
                    .lineLimit(1)
            }
            .padding(12)
            .background(AppTheme.bgCard)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(accent.opacity(0.28), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - CPU
    private func cpuSection(_ snap: TelemetrySnapshot) -> some View {
        let cols = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
        return VStack(spacing: 12) {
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
                    Text(Formatters.formatPercent(snap.cpuTotalPercent))
                        .font(.system(size: 15, weight: .bold).monospacedDigit())
                        .foregroundStyle(AppTheme.cpuPerf)
                }
                TaskManagerChart(values: store.cpuTotalHistory, maxValue: 100, accent: AppTheme.cpuPerf, horizontalGridLines: 4, verticalGridLines: 8, topRightLabel: "100%")
                    .frame(height: 150)
            }

            if cpuPerCore {
                LazyVGrid(columns: cols, spacing: 10) {
                    ForEach(Array(snap.cpuCores.enumerated()), id: \.element.id) { idx, core in
                        let accent = core.tierIndex == 0 ? AppTheme.cpuSuper : AppTheme.cpuPerf
                        let vals = idx < store.cpuCoreHistory.count ? store.cpuCoreHistory[idx] : [core.usagePercent]
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(core.label)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(accent)
                                Spacer()
                                Text(Formatters.formatPercent(core.usagePercent))
                                    .font(.system(size: 11.5, weight: .bold).monospacedDigit())
                                    .foregroundStyle(AppTheme.textPrimary)
                            }
                            TaskManagerChart(values: vals, maxValue: 100, accent: accent, horizontalGridLines: 2, verticalGridLines: 4, showLabels: false, lineWidth: 1.4, cornerRadius: 6)
                                .frame(height: 58)
                        }
                        .padding(9)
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
                miniMetric(label: snap.cpuTier0Name, value: Formatters.formatClockMHz(snap.cpuTier0ClockMHz), color: AppTheme.cpuSuper)
                miniMetric(label: snap.cpuTier1Name, value: Formatters.formatClockMHz(snap.cpuTier1ClockMHz), color: AppTheme.cpuPerf)
                miniMetric(label: "Processos / Threads", value: "\(snap.processCount) / \(snap.threadCount)", color: AppTheme.textPrimary)
                miniMetric(label: "Carga Média (1m)", value: String(format: "%.2f", snap.loadAverage1), color: AppTheme.textPrimary)
            }
        }
    }

    // MARK: - GPU
    private func gpuSection(_ snap: TelemetrySnapshot) -> some View {
        let memMaxGB = max(Double(snap.memoryTotalBytes) / 1_073_741_824.0, 1)
        return VStack(spacing: 12) {
            HStack(spacing: 9) {
                miniMetric(label: "Clock GPU", value: Formatters.formatClockMHz(snap.gpuClockMHz), color: AppTheme.gpuRenderer)
                miniMetric(label: "GPU Power", value: Formatters.formatWatts(snap.gpuPowerW), color: AppTheme.powerGold)
                miniMetric(label: "Temp. GPU", value: Formatters.formatTemp(snap.gpuTempC, decimals: 0), color: AppTheme.temperatureColor(snap.gpuTempC))
            }

            chartCard(title: "Uso Total (Device)", value: Formatters.formatPercent(snap.gpuDevicePercent), values: store.gpuDeviceHistory, maxValue: 100, accent: AppTheme.gpuDevice, topLabel: "100%")
            chartCard(title: "Renderer (3D / Compute)", value: Formatters.formatPercent(snap.gpuRendererPercent), values: store.gpuRendererHistory, maxValue: 100, accent: AppTheme.gpuRenderer, topLabel: "100%")
            chartCard(title: "Tiler (Geometria)", value: Formatters.formatPercent(snap.gpuTilerPercent), values: store.gpuTilerHistory, maxValue: 100, accent: AppTheme.gpuTiler, topLabel: "100%")
            chartCard(
                title: "Memória GPU (Unificada)",
                value: "\(Formatters.formatGB(snap.gpuMemoryUsedBytes)) / \(Formatters.formatGB(snap.memoryTotalBytes, decimals: 0))",
                values: store.gpuMemoryHistory,
                maxValue: memMaxGB,
                accent: AppTheme.gpuMemory,
                topLabel: Formatters.formatGB(snap.memoryTotalBytes, decimals: 0)
            )
        }
    }

    // MARK: - Memória
    private func memorySection(_ snap: TelemetrySnapshot) -> some View {
        let pPct = snap.memoryPressurePercent ?? snap.memoryUsedPercent
        return VStack(spacing: 12) {
            chartCard(
                title: "Uso de Memória — 60s",
                value: "\(Formatters.formatGB(snap.memoryUsedBytes)) (\(Int(snap.memoryUsedPercent.rounded()))%)",
                values: store.memoryHistory,
                maxValue: 100,
                accent: AppTheme.memoryPurple,
                topLabel: Formatters.formatGB(snap.memoryTotalBytes)
            )

            // Activity Monitor Pressure Graph
            cardContainer {
                HStack {
                    Text("Pressão da Memória")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Spacer()
                    HStack(spacing: 5) {
                        Circle().fill(AppTheme.pressureColor(snap.memoryPressureLevel)).frame(width: 7, height: 7)
                        Text("\(snap.memoryPressureLabel.components(separatedBy: " ").first ?? "Normal") · \(Int(pPct.rounded()))%")
                            .font(.system(size: 12.5, weight: .bold).monospacedDigit())
                            .foregroundStyle(AppTheme.pressureColor(snap.memoryPressureLevel))
                    }
                }
                IOSMemoryPressureChart(points: store.memoryPressureHistory)
                    .frame(height: 120)
            }

            // Activity Monitor pt-BR Breakdown Card
            IOSActivityMemoryCard(snap: snap)

            // Segmented composition bar
            cardContainer {
                Text("Composição da Memória")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                GeometryReader { geo in
                    let total = max(Double(snap.memoryTotalBytes), 1)
                    HStack(spacing: 1.5) {
                        Rectangle().fill(AppTheme.memoryPurple).frame(width: max(0, geo.size.width * Double(snap.memoryAppBytes) / total))
                        Rectangle().fill(AppTheme.memoryWired).frame(width: max(0, geo.size.width * Double(snap.memoryWiredBytes) / total))
                        Rectangle().fill(AppTheme.memoryCompressed).frame(width: max(0, geo.size.width * Double(snap.memoryCompressedBytes) / total))
                        Rectangle().fill(AppTheme.memoryCached).frame(width: max(0, geo.size.width * Double(snap.memoryCachedBytes) / total))
                        Spacer(minLength: 0)
                    }
                    .background(AppTheme.memoryFree)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .frame(height: 18)
            }
        }
    }

    // MARK: - Energia & Temp. & Fans
    private func thermalSection(_ snap: TelemetrySnapshot) -> some View {
        let cols = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
        return VStack(spacing: 12) {
            if let b = snap.battery { BatteryBar(b: b) }
            LazyVGrid(columns: cols, spacing: 9) {
                miniMetric(label: "Potência Total", value: Formatters.formatWatts(snap.systemPowerW), color: AppTheme.powerGold)
                miniMetric(label: "CPU Power", value: Formatters.formatWatts(snap.cpuPowerW), color: AppTheme.cpuSuper)
                miniMetric(label: "GPU Power", value: Formatters.formatWatts(snap.gpuPowerW), color: AppTheme.gpuDevice)
                miniMetric(label: "Estado Térmico", value: snap.thermalStateLabel, color: snap.thermalStateLevel == 0 ? AppTheme.thermalCool : AppTheme.thermalOrange)
            }

            chartCard(title: "Temperatura da CPU", value: Formatters.formatTemp(snap.cpuTempC), values: store.cpuTempHistory, maxValue: 105, minValue: 25, accent: AppTheme.thermalOrange, topLabel: "105 °C")
            chartCard(title: "Temperatura da GPU", value: Formatters.formatTemp(snap.gpuTempC), values: store.gpuTempHistory, maxValue: 105, minValue: 25, accent: AppTheme.gpuDevice, topLabel: "105 °C")

            LazyVGrid(columns: cols, spacing: 9) {
                miniMetric(label: "CPU Die", value: Formatters.formatTemp(snap.cpuTempC), color: AppTheme.temperatureColor(snap.cpuTempC))
                miniMetric(label: "GPU Die", value: Formatters.formatTemp(snap.gpuTempC), color: AppTheme.temperatureColor(snap.gpuTempC))
                miniMetric(label: "SoC / Memória", value: Formatters.formatTemp(snap.socTempC), color: AppTheme.temperatureColor(snap.socTempC))
                miniMetric(label: "SSD (NAND)", value: Formatters.formatTemp(snap.ssdTempC), color: AppTheme.temperatureColor(snap.ssdTempC))
                miniMetric(label: "Temp. da bateria", value: Formatters.formatTemp(snap.batteryTempC), color: AppTheme.temperatureColor(snap.batteryTempC))
                miniMetric(label: "Chassi", value: Formatters.formatTemp(snap.chassisTempC), color: AppTheme.temperatureColor(snap.chassisTempC))
            }

            if !snap.fans.isEmpty {
                cardContainer {
                    HStack {
                        Label("Ventoinhas", systemImage: "fanblades.fill")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(AppTheme.gpuRenderer)
                        Spacer()
                        if let mode = snap.fanControlMode {
                            Text("Fan: \(mode)")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(AppTheme.gpuRenderer)
                        }
                    }

                    ForEach(Array(snap.fans.enumerated()), id: \.element.id) { idx, fan in
                        let accent: Color = idx == 0 ? AppTheme.gpuRenderer : (idx == 1 ? AppTheme.cpuPerf : AppTheme.netTeal)
                        let vals = idx < store.fanRPMHistory.count ? store.fanRPMHistory[idx] : [fan.rpm]
                        VStack(alignment: .leading, spacing: 6) {
                            fanBarRow(fan)
                            TaskManagerChart(
                                values: vals,
                                maxValue: max(fan.maxRPM, 1000),
                                minValue: 0,
                                accent: accent,
                                horizontalGridLines: 3,
                                verticalGridLines: 8,
                                topRightLabel: "\(Formatters.formatInt(Int(fan.maxRPM))) RPM",
                                lineWidth: 1.8
                            )
                            .frame(height: 112)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Disco & Rede
    private func ioSection(_ snap: TelemetrySnapshot) -> some View {
        let diskMax = max(zip(store.diskReadHistory, store.diskWriteHistory).map { $0 + $1 }.max() ?? 100, 100)
        let netMax = max(zip(store.netDownHistory, store.netUpHistory).map { $0 + $1 }.max() ?? 20, 20)
        return VStack(spacing: 12) {
            chartCard(
                title: "Disco SSD (Leitura)",
                value: Formatters.formatSpeedMBs(snap.diskReadBytesPerSec),
                values: store.diskReadHistory,
                maxValue: diskMax,
                accent: AppTheme.diskAmber,
                topLabel: "\(Int(diskMax.rounded())) MB/s"
            )
            chartCard(
                title: "Disco SSD (Gravação)",
                value: Formatters.formatSpeedMBs(snap.diskWriteBytesPerSec),
                values: store.diskWriteHistory,
                maxValue: diskMax,
                accent: AppTheme.thermalOrange,
                topLabel: "\(Int(diskMax.rounded())) MB/s"
            )
            HStack(spacing: 9) {
                miniMetric(label: "Livre", value: Formatters.formatGB(snap.diskFreeBytes, decimals: 0), color: AppTheme.diskAmber)
                miniMetric(label: "Total", value: Formatters.formatGB(snap.diskTotalBytes, decimals: 0), color: AppTheme.textPrimary)
                if let d = store.diskDetail {
                    miniMetric(label: "IOPS", value: Formatters.formatInt(Int(d.readIOPS + d.writeIOPS)), color: AppTheme.textPrimary)
                }
            }

            chartCard(
                title: "Rede Download (\(snap.netInterfaceName))",
                value: Formatters.formatMbps(snap.netDownBytesPerSec),
                values: store.netDownHistory,
                maxValue: netMax,
                accent: AppTheme.netTeal,
                topLabel: "\(Int(netMax.rounded())) Mbps"
            )
            chartCard(
                title: "Rede Upload",
                value: Formatters.formatMbps(snap.netUpBytesPerSec),
                values: store.netUpHistory,
                maxValue: netMax,
                accent: AppTheme.cpuPerf,
                topLabel: "\(Int(netMax.rounded())) Mbps"
            )
            if let n = store.netDetail {
                HStack(spacing: 9) {
                    miniMetric(label: "IPv4", value: n.ipv4Address, color: AppTheme.netTeal)
                    miniMetric(label: "Sessão ↓", value: Formatters.formatBytes(n.sessionDownBytes), color: AppTheme.textPrimary)
                    miniMetric(label: "Sessão ↑", value: Formatters.formatBytes(n.sessionUpBytes), color: AppTheme.textPrimary)
                }
            }
            if !store.networks.isEmpty {
                group("Redes conectadas") {
                    ForEach(store.networks) { n in
                        HStack(spacing: 10) {
                            Image(systemName: n.icon).foregroundStyle(AppTheme.netTeal).frame(width: 22)
                            VStack(alignment: .leading, spacing: 2) { Text(n.name).font(.system(size: 14, weight: .semibold)); Text([n.ip, n.linkLabel].compactMap { $0 }.joined(separator: " · ")).font(.system(size: 11).monospacedDigit()).foregroundStyle(AppTheme.textSecondary) }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 2) { Text("↓ \(Formatters.formatMbps(n.downBytesPerSec))").foregroundStyle(AppTheme.netTeal); Text("↑ \(Formatters.formatMbps(n.upBytesPerSec))").foregroundStyle(AppTheme.cpuPerf) }.font(.system(size: 12, weight: .medium).monospacedDigit())
                        }
                    }
                }
            }
            ForEach(store.disks) { d in
                group(d.title) {
                    Text("\(d.name) · \(d.bus) · \(Formatters.formatBytes(d.bytes))").font(.system(size: 11)).foregroundStyle(AppTheme.textSecondary)
                    ForEach(d.parts.sorted { $0.bytes > $1.bytes }) { p in
                        VStack(alignment: .leading, spacing: 5) {
                            HStack { Text(p.name).font(.system(size: 13, weight: .medium)); Spacer(); Text(p.usedBytes.map { "\(Formatters.formatBytes($0)) de \(Formatters.formatBytes(p.bytes))" } ?? Formatters.formatBytes(p.bytes)).font(.system(size: 12).monospacedDigit()).foregroundStyle(AppTheme.textSecondary) }
                            if let u = p.usedBytes, p.bytes > 0 { ProgressView(value: min(1, Double(u) / Double(p.bytes))).tint(AppTheme.diskAmber) }
                        }
                    }
                    if let h = d.health { Text("Saúde: \(h)\(d.wearPercent.map { ", \($0)% da vida útil usada" } ?? "")").font(.system(size: 12)).foregroundStyle(h == "Boa" ? AppTheme.gpuDevice : AppTheme.thermalHot) }
                }
            }
        }
    }

    private func group<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 11) { Text(title).font(.system(size: 15, weight: .bold)); content() }
            .foregroundStyle(AppTheme.textPrimary).frame(maxWidth: .infinity, alignment: .leading).padding(14).background(AppTheme.bgCard).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(AppTheme.borderHairline, lineWidth: 1))
    }

    // MARK: - Processos
    private var processesSection: some View {
        let filtered = store.processes
            .filter { searchQuery.isEmpty || $0.name.localizedCaseInsensitiveContains(searchQuery) || "\($0.id)".contains(searchQuery) }
            .sorted { a, b in
                switch sortMode {
                case 1: return a.memoryBytes > b.memoryBytes
                case 2: return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
                default: return a.cpuPercent > b.cpuPercent
                }
            }

        return VStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(AppTheme.textMuted)
                TextField("Buscar processo ou PID…", text: $searchQuery)
                    .font(.system(size: 13.5))
                    .foregroundStyle(AppTheme.textPrimary)
            }
            .padding(10)
            .background(AppTheme.bgCard)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(AppTheme.borderHairline, lineWidth: 1)
            )

            Picker("Ordenar", selection: $sortMode) {
                Text("CPU %").tag(0)
                Text("RAM").tag(1)
                Text("Nome").tag(2)
            }
            .pickerStyle(.segmented)

            ForEach(filtered.prefix(60)) { proc in
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(proc.name)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                            .lineLimit(1)
                        Text("PID \(proc.id) · \(proc.threads) threads")
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(AppTheme.textMuted)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(Formatters.formatPercent(proc.cpuPercent, decimals: 1))
                            .font(.system(size: 13, weight: .bold).monospacedDigit())
                            .foregroundStyle(proc.cpuPercent >= 15 ? AppTheme.cpuSuper : AppTheme.cpuPerf)
                        Text(Formatters.formatBytes(proc.memoryBytes))
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(AppTheme.bgCard)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(AppTheme.borderHairline, lineWidth: 0.8)
                )
            }
        }
    }

    // MARK: - Helpers
    private func cardContainer<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(AppTheme.bgCard)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(AppTheme.borderHairline, lineWidth: 1)
        )
    }

    private func chartCard(title: String, value: String, values: [Double], maxValue: Double, minValue: Double = 0, accent: Color, topLabel: String) -> some View {
        cardContainer {
            HStack {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)
                Spacer()
                Text(value)
                    .font(.system(size: 13, weight: .bold).monospacedDigit())
                    .foregroundStyle(accent)
            }
            TaskManagerChart(
                values: values,
                maxValue: maxValue,
                minValue: minValue,
                accent: accent,
                horizontalGridLines: 4,
                verticalGridLines: 8,
                topRightLabel: topLabel,
                lineWidth: 1.9
            )
            .frame(height: 125)
        }
    }

    private func miniMetric(label: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.system(size: 10.5))
                .foregroundStyle(AppTheme.textMuted)
                .lineLimit(1)
            Text(value)
                .font(.system(size: 13.5, weight: .bold).monospacedDigit())
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(AppTheme.bgCard)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(AppTheme.borderHairline, lineWidth: 0.9)
        )
    }

    private func fanBarRow(_ fan: FanMetric) -> some View {
        let color = fan.percent > 80 ? AppTheme.thermalOrange : AppTheme.gpuRenderer
        return VStack(spacing: 4) {
            HStack {
                Text(fan.name)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                Spacer()
                Text("\(Formatters.formatRPM(fan.rpm)) (\(Int(fan.percent.rounded()))%)")
                    .font(.system(size: 12, weight: .bold).monospacedDigit())
                    .foregroundStyle(color)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3).fill(AppTheme.bgChart)
                    RoundedRectangle(cornerRadius: 3).fill(color)
                        .frame(width: max(0, geo.size.width * (fan.percent / 100.0)))
                }
            }
            .frame(height: 6)
        }
    }
}

private struct IOSMemoryPressureChart: View {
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
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(AppTheme.borderHairline, lineWidth: 1)
        )
    }
}

private struct IOSNotchDivider: Shape {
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

private struct IOSActivityMemoryCard: View {
    let snap: TelemetrySnapshot

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                leftRow("Memória Física:", Formatters.formatGB(snap.memoryTotalBytes, decimals: 2), bold: true, color: AppTheme.textPrimary)
                line
                leftRow("Memória Usada:", Formatters.formatMemoryActivity(snap.memoryUsedBytes), bold: false, color: AppTheme.memoryPurple)
                line
                leftRow("Arquivos em Cache:", Formatters.formatMemoryActivity(snap.memoryCachedBytes), bold: false, color: AppTheme.textPrimary)
                line
                leftRow("Troca Usada:", Formatters.formatMemoryActivity(snap.swapUsedBytes), bold: false, color: AppTheme.textPrimary)
            }
            .padding(.leading, 11)
            .padding(.trailing, 6)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity)

            IOSNotchDivider()
                .stroke(AppTheme.borderHairline, lineWidth: 1)
                .frame(width: 9)
                .padding(.vertical, 4)

            VStack(spacing: 7) {
                rightRow("Memória de App:", Formatters.formatMemoryActivity(snap.memoryAppBytes), dot: AppTheme.memoryPurple)
                rightRow("Memória Residente:", Formatters.formatMemoryActivity(snap.memoryWiredBytes), dot: AppTheme.memoryWired)
                rightRow("Comprimido:", Formatters.formatMemoryActivity(snap.memoryCompressedBytes), dot: AppTheme.memoryCompressed)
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
    }

    private var line: some View {
        Rectangle().fill(AppTheme.borderHairline.opacity(0.8)).frame(height: 0.7)
    }

    private func leftRow(_ label: String, _ value: String, bold: Bool, color: Color) -> some View {
        HStack(spacing: 4) {
            Text(label)
                .font(.system(size: 10.5, weight: bold ? .bold : .medium))
                .foregroundStyle(bold ? AppTheme.textPrimary : AppTheme.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 4)
            Text(value)
                .font(.system(size: 10.5, weight: bold ? .bold : .semibold).monospacedDigit())
                .foregroundStyle(color)
                .lineLimit(1)
        }
        .padding(.vertical, 5)
    }

    private func rightRow(_ label: String, _ value: String, dot: Color) -> some View {
        HStack(spacing: 4) {
            Circle().fill(dot).frame(width: 6, height: 6)
            Text(label)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(AppTheme.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Spacer(minLength: 4)
            Text(value)
                .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(AppTheme.textPrimary)
                .lineLimit(1)
        }
    }
}
