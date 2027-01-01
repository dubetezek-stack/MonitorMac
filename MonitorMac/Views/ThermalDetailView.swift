import SwiftUI

struct ThermalDetailView: View {
    @EnvironmentObject private var store: SystemMonitorStore

    var body: some View {
        let snap = store.snapshot
        let thermal = store.thermalDetail

        ScrollView(.vertical, showsIndicators: false) {
        VStack(alignment: .leading, spacing: 14) {
            // Header
            HStack(alignment: .center, spacing: 12) {
                Text("Temperatura, Energia e Ventoinhas")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(AppTheme.textPrimary)

                Spacer()

                if let snap {
                    let stateColor: Color = {
                        switch snap.thermalStateLevel {
                        case 0: return AppTheme.thermalCool
                        case 1: return AppTheme.cpuSuper
                        case 2: return AppTheme.thermalOrange
                        default: return AppTheme.thermalHot
                        }
                    }()

                    HStack(spacing: 6) {
                        Circle().fill(stateColor).frame(width: 8, height: 8)
                        Text("Estado Térmico: \(snap.thermalStateLabel)")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .background(stateColor.opacity(0.14))
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .stroke(stateColor.opacity(0.35), lineWidth: 1)
                    )
                    .hoverHelp(
                        id: "thermal-state",
                        title: "Estado Térmico do macOS",
                        detail: "Classificação oficial da Apple (Normal / Moderado / Alto / Crítico). Acima de Moderado o macOS acelera as ventoinhas ou reduz o clock para proteger o chip.",
                        accent: stateColor
                    )
                }
            }

            if let snap {
                if let b = snap.battery { BatteryBar(b: b).hoverHelp(id: "battery", title: "Bateria", detail: "Carga que o macOS informa. O tempo leva alguns minutos para aparecer depois de ligar ou tirar da tomada.", accent: AppTheme.gpuDevice) }

                // Power & Clocks 4-card strip
                HStack(spacing: 12) {
                    powerClockTile(
                        title: "Potência Total",
                        value: Formatters.formatWatts(snap.systemPowerW),
                        subtitle: "Sistema (SMC PSTR)",
                        icon: "bolt.circle.fill",
                        accent: AppTheme.powerGold
                    )
                    .hoverHelp(
                        id: "pwr-total",
                        title: "Potência Total do Sistema",
                        detail: "Consumo elétrico total do Mac medido pelo sensor PSTR do AppleSMC (inclui chip, tela e periféricos).",
                        accent: AppTheme.powerGold
                    )
                    powerClockTile(
                        title: "CPU Power",
                        value: Formatters.formatWatts(snap.cpuPowerW),
                        subtitle: "Cluster CPU / SoC",
                        icon: "cpu",
                        accent: AppTheme.cpuSuper
                    )
                    .hoverHelp(
                        id: "pwr-cpu",
                        title: "Potência da CPU",
                        detail: "Consumo elétrico do bloco de CPU/SoC. Fonte: \(snap.powerSource ?? "IOReport + AppleSMC").",
                        accent: AppTheme.cpuSuper
                    )
                    powerClockTile(
                        title: "GPU Power",
                        value: Formatters.formatWatts(snap.gpuPowerW),
                        subtitle: "IOReport GPU Energy",
                        icon: "display",
                        accent: AppTheme.gpuDevice
                    )
                    .hoverHelp(
                        id: "pwr-gpu",
                        title: "Potência da GPU",
                        detail: "Consumo real instantâneo dos núcleos gráficos medido em joules/segundo via IOReport.",
                        accent: AppTheme.gpuDevice
                    )
                    powerClockTile(
                        title: "Clocks Atuais",
                        value: "GPU \(Formatters.formatClockMHz(snap.gpuClockMHz))",
                        subtitle: "CPU \(Formatters.formatClockMHz(snap.cpuTier0ClockMHz)) / \(Formatters.formatClockMHz(snap.cpuTier1ClockMHz))",
                        icon: "gauge.with.dots.needle.67percent",
                        accent: AppTheme.gpuRenderer
                    )
                    .hoverHelp(
                        id: "pwr-clocks",
                        title: "Clocks de CPU e GPU",
                        detail: "Frequências efetivas ponderadas pelo tempo em cada P-state (IOReport + tabela DVFS do pmgr).",
                        formula: "GPU máx: \(Formatters.formatClockMHz(snap.gpuMaxClockMHz))",
                        accent: AppTheme.gpuRenderer
                    )
                }

                // 2 side-by-side 60s temperature history charts
                HStack(spacing: 14) {
                    tempChartCard(
                        title: "Temperatura da CPU",
                        temp: snap.cpuTempC,
                        peak: snap.cpuPeakTempC,
                        history: store.cpuTempHistory,
                        accent: AppTheme.thermalOrange
                    )
                    .hoverHelp(
                        id: "thermal-cpu-chart",
                        title: "Histórico Térmico CPU",
                        detail: "Variação da temperatura média dos núcleos da CPU (sensores Tp*) nos últimos 60 segundos.",
                        accent: AppTheme.thermalOrange
                    )
                    tempChartCard(
                        title: "Temperatura da GPU",
                        temp: snap.gpuTempC,
                        peak: snap.gpuPeakTempC,
                        history: store.gpuTempHistory,
                        accent: AppTheme.gpuDevice
                    )
                    .hoverHelp(
                        id: "thermal-gpu-chart",
                        title: "Histórico Térmico GPU",
                        detail: "Variação da temperatura média dos blocos da GPU (sensores Tg*) nos últimos 60 segundos.",
                        accent: AppTheme.gpuDevice
                    )
                }
                .frame(minHeight: 145, maxHeight: 205)

                // Sensor cards grid
                let cols = Array(repeating: GridItem(.flexible(), spacing: 12), count: 3)
                LazyVGrid(columns: cols, spacing: 10) {
                    sensorCard(
                        title: "CPU Die",
                        subtitle: snap.cpuPeakTempC.map { "Pico: \(Formatters.formatTemp($0))" } ?? "Sensores térmicos",
                        temp: snap.cpuTempC,
                        icon: "cpu"
                    )
                    .hoverHelp(id: "sens-cpu", title: "CPU Die (Tp*)", detail: "Média e pico entre os sensores de silício localizados diretamente nos núcleos da CPU.", accent: AppTheme.temperatureColor(snap.cpuTempC))

                    sensorCard(
                        title: "GPU Die",
                        subtitle: snap.gpuPeakTempC.map { "Pico: \(Formatters.formatTemp($0))" } ?? "Sensores gráficos",
                        temp: snap.gpuTempC,
                        icon: "display"
                    )
                    .hoverHelp(id: "sens-gpu", title: "GPU Die (Tg*)", detail: "Média e pico dos sensores térmicos distribuídos pelos núcleos gráficos do chip.", accent: AppTheme.temperatureColor(snap.gpuTempC))

                    sensorCard(
                        title: "SoC / Memória",
                        subtitle: "Chip unificado",
                        temp: snap.socTempC,
                        icon: "memorychip"
                    )
                    .hoverHelp(id: "sens-soc", title: "SoC / Memória (Tm*)", detail: "Temperatura média da região do pacote unificado onde ficam controladores e memória.", accent: AppTheme.temperatureColor(snap.socTempC))

                    sensorCard(
                        title: "SSD (NAND)",
                        subtitle: "Armazenamento NVMe",
                        temp: snap.ssdTempC,
                        icon: "internaldrive"
                    )
                    .hoverHelp(id: "sens-ssd", title: "SSD NAND (TH* / TN*)", detail: "Temperatura dos chips de armazenamento flash internos. Ideal abaixo de 65°C.", accent: AppTheme.temperatureColor(snap.ssdTempC))

                    sensorCard(
                        title: "Temp. da bateria",
                        subtitle: "Sensor térmico interno",
                        temp: snap.batteryTempC,
                        icon: "battery.100"
                    )
                    .hoverHelp(id: "sens-bat", title: "Bateria (TB*)", detail: "Temperatura das células de bateria. Manter abaixo de 45°C ajuda a preservar a vida útil.", accent: AppTheme.temperatureColor(snap.batteryTempC))

                    sensorCard(
                        title: "Sistema / Chassi",
                        subtitle: "Fonte: \(thermal.source)",
                        temp: snap.chassisTempC,
                        icon: "laptopcomputer"
                    )
                    .hoverHelp(id: "sens-chassis", title: "Sistema / Chassi (Ts*)", detail: "Temperatura interna da placa lógica e região próxima ao chassi. Fonte atual: \(thermal.source).", accent: AppTheme.temperatureColor(snap.chassisTempC))
                }

                // Fans section
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Image(systemName: "fanblades")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(AppTheme.gpuRenderer)
                        Text("Ventoinhas")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                        Spacer()
                        Text("\(snap.fans.count) detectada\(snap.fans.count == 1 ? "" : "s")")
                            .font(.system(size: 11))
                            .foregroundStyle(AppTheme.textMuted)
                    }

                    if snap.fans.isEmpty {
                        Text("Nenhuma ventoinha ativa detectada (sistema com resfriamento passivo ou parado).")
                            .font(.system(size: 12))
                            .foregroundStyle(AppTheme.textSecondary)
                    } else {
                        VStack(spacing: 10) {
                            HStack(spacing: 14) {
                                ForEach(snap.fans) { fan in
                                    fanCard(fan)
                                        .hoverHelp(
                                            id: "fan-\(fan.id)",
                                            title: fan.name,
                                            detail: "Rotação real em RPM (rotações por minuto) lida da chave F\(fan.id)Ac do AppleSMC, comparada à faixa mínima e máxima da ventoinha.",
                                            accent: AppTheme.gpuRenderer
                                        )
                                }
                            }

                            HStack(spacing: 14) {
                                ForEach(Array(snap.fans.enumerated()), id: \.element.id) { idx, fan in
                                    let accent: Color = idx == 0 ? AppTheme.gpuRenderer : (idx == 1 ? AppTheme.cpuPerf : AppTheme.netTeal)
                                    let values: [Double] = idx < store.fanRPMHistory.count
                                        ? store.fanRPMHistory[idx]
                                        : Array(repeating: fan.rpm, count: SystemMonitorStore.historyLength)
                                    VStack(alignment: .leading, spacing: 5) {
                                        HStack {
                                            Text("\(fan.name) — 60s")
                                                .font(.system(size: 11.5, weight: .semibold))
                                                .foregroundStyle(AppTheme.textSecondary)
                                            Spacer()
                                            Text("\(Formatters.formatRPM(fan.rpm)) (\(Int(fan.percent.rounded()))%)")
                                                .font(.system(size: 11.5, weight: .bold).monospacedDigit())
                                                .foregroundStyle(accent)
                                        }
                                        TaskManagerChart(
                                            values: values,
                                            maxValue: max(fan.maxRPM, 1000),
                                            minValue: 0,
                                            accent: accent,
                                            horizontalGridLines: 3,
                                            verticalGridLines: 10,
                                            topRightLabel: "\(Formatters.formatInt(Int(fan.maxRPM))) RPM",
                                            lineWidth: 1.8
                                        )
                                        .frame(height: 112)
                                    }
                                    .frame(maxWidth: .infinity)
                                    .hoverHelp(
                                        id: "fan-chart-\(fan.id)",
                                        title: "Histórico da \(fan.name)",
                                        detail: "Variação da velocidade em RPM nos últimos 60 segundos (faixa \(Formatters.formatInt(Int(fan.minRPM)))–\(Formatters.formatInt(Int(fan.maxRPM))) RPM).",
                                        accent: accent
                                    )
                                }
                            }
                        }
                    }
                }
                .padding(12)
                .background(AppTheme.bgCard)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(AppTheme.borderHairline, lineWidth: 1)
                )

                // Control card (opt-in Macs Fan Control style)
                FanControlCardView(
                    fans: snap.fans,
                    isRemote: store.isRemote,
                    remoteModeLabel: snap.fanControlMode,
                    remoteTargetRPM: snap.fanTargetRPM
                )

                Spacer(minLength: 0)
            } else {
                Spacer()
                ProgressView("Lendo sensores térmicos e energia...")
                    .frame(maxWidth: .infinity)
                Spacer()
            }
        }
        .padding(20)
        }
    }

    private func powerClockTile(title: String, value: String, subtitle: String, icon: String, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(accent)
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(AppTheme.textSecondary)
                    .lineLimit(1)
            }
            Text(value)
                .font(.system(size: 16, weight: .bold).monospacedDigit())
                .foregroundStyle(AppTheme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(subtitle)
                .font(.system(size: 10).monospacedDigit())
                .foregroundStyle(AppTheme.textMuted)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(AppTheme.bgCard)
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(accent.opacity(0.28), lineWidth: 0.9)
        )
    }

    private func tempChartCard(
        title: String,
        temp: Double?,
        peak: Double?,
        history: [Double],
        accent: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                Spacer()
                if let p = peak {
                    Text("Pico \(Formatters.formatTemp(p, decimals: 0))")
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(AppTheme.textMuted)
                }
                Text(Formatters.formatTemp(temp))
                    .font(.system(size: 13.5, weight: .bold).monospacedDigit())
                    .foregroundStyle(AppTheme.temperatureColor(temp))
            }

            TaskManagerChart(
                values: history,
                maxValue: 105,
                minValue: 25,
                accent: accent,
                horizontalGridLines: 4,
                verticalGridLines: 10,
                topRightLabel: "105 °C",
                lineWidth: 1.9
            )
            .frame(maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func sensorCard(title: String, subtitle: String, temp: Double?, icon: String) -> some View {
        let color = AppTheme.temperatureColor(temp)
        let norm = temp.map { min(max(($0 - 25.0) / 80.0, 0), 1) } ?? 0

        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top) {
                HStack(spacing: 6) {
                    Image(systemName: icon)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(AppTheme.textSecondary)
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                }
                Spacer()
                Text(Formatters.formatTemp(temp))
                    .font(.system(size: 15, weight: .bold).monospacedDigit())
                    .foregroundStyle(color)
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(AppTheme.bgChart)
                    RoundedRectangle(cornerRadius: 3)
                        .fill(color)
                        .frame(width: max(0, geo.size.width * norm))
                }
            }
            .frame(height: 5)

            Text(subtitle)
                .font(.system(size: 10).monospacedDigit())
                .foregroundStyle(AppTheme.textMuted)
        }
        .padding(10)
        .background(AppTheme.bgCard)
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(AppTheme.borderHairline, lineWidth: 1)
        )
    }

    private func fanCard(_ fan: FanMetric) -> some View {
        let barColor = fan.percent > 80 ? AppTheme.thermalOrange : AppTheme.gpuRenderer
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(fan.name)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                Spacer()
                Text(Formatters.formatRPM(fan.rpm))
                    .font(.system(size: 13, weight: .bold).monospacedDigit())
                    .foregroundStyle(barColor)
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(AppTheme.bgChart)
                    RoundedRectangle(cornerRadius: 4)
                        .fill(barColor)
                        .frame(width: max(0, geo.size.width * (fan.percent / 100.0)))
                }
            }
            .frame(height: 7)

            HStack {
                Text("Mín: \(Formatters.formatInt(Int(fan.minRPM))) RPM")
                Spacer()
                Text("\(Int(fan.percent.rounded()))%")
                Spacer()
                Text("Máx: \(Formatters.formatInt(Int(fan.maxRPM))) RPM")
            }
            .font(.system(size: 10).monospacedDigit())
            .foregroundStyle(AppTheme.textMuted)
        }
        .frame(maxWidth: .infinity)
        .padding(10)
        .background(AppTheme.bgChart.opacity(0.6))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(AppTheme.borderHairline, lineWidth: 0.8)
        )
    }
}
