import SwiftUI

struct ThermalDetailView: View {
    @EnvironmentObject private var store: SystemMonitorStore

    var body: some View {
        let snap = store.snapshot
        let thermal = store.thermalDetail

        VStack(alignment: .leading, spacing: 16) {
            // Header
            HStack(alignment: .center, spacing: 12) {
                Text("Temperatura e Ventoinhas")
                    .font(.system(size: 26, weight: .bold))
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
                            .font(.system(size: 12.5, weight: .semibold))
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
                .frame(minHeight: 180, maxHeight: 240)

                // Sensor cards grid
                let cols = Array(repeating: GridItem(.flexible(), spacing: 12), count: 3)
                LazyVGrid(columns: cols, spacing: 12) {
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
                        title: "Bateria",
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
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Image(systemName: "fanblades")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(AppTheme.gpuRenderer)
                        Text("Ventoinhas")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                        Spacer()
                        Text("\(snap.fans.count) detectada\(snap.fans.count == 1 ? "" : "s")")
                            .font(.system(size: 11.5))
                            .foregroundStyle(AppTheme.textMuted)
                    }

                    if snap.fans.isEmpty {
                        Text("Nenhuma ventoinha ativa detectada (sistema com resfriamento passivo ou parado).")
                            .font(.system(size: 12))
                            .foregroundStyle(AppTheme.textSecondary)
                    } else {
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
                    }
                }
                .padding(14)
                .background(AppTheme.bgCard)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(AppTheme.borderHairline, lineWidth: 1)
                )

                Spacer(minLength: 0)
            } else {
                Spacer()
                ProgressView("Lendo sensores térmicos...")
                    .frame(maxWidth: .infinity)
                Spacer()
            }
        }
        .padding(22)
    }

    private func tempChartCard(
        title: String,
        temp: Double?,
        peak: Double?,
        history: [Double],
        accent: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                Spacer()
                if let p = peak {
                    Text("Pico \(Formatters.formatTemp(p, decimals: 0))")
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(AppTheme.textMuted)
                }
                Text(Formatters.formatTemp(temp))
                    .font(.system(size: 14, weight: .bold).monospacedDigit())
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

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                HStack(spacing: 6) {
                    Image(systemName: icon)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(AppTheme.textSecondary)
                    Text(title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                }
                Spacer()
                Text(Formatters.formatTemp(temp))
                    .font(.system(size: 16, weight: .bold).monospacedDigit())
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
            .frame(height: 6)

            Text(subtitle)
                .font(.system(size: 10.5).monospacedDigit())
                .foregroundStyle(AppTheme.textMuted)
        }
        .padding(12)
        .background(AppTheme.bgCard)
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(AppTheme.borderHairline, lineWidth: 1)
        )
    }

    private func fanCard(_ fan: FanMetric) -> some View {
        let barColor = fan.percent > 80 ? AppTheme.thermalOrange : AppTheme.gpuRenderer
        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(fan.name)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                Spacer()
                Text(Formatters.formatRPM(fan.rpm))
                    .font(.system(size: 13.5, weight: .bold).monospacedDigit())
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
            .frame(height: 8)

            HStack {
                Text("Mín: \(Formatters.formatInt(Int(fan.minRPM))) RPM")
                Spacer()
                Text("\(Int(fan.percent.rounded()))%")
                Spacer()
                Text("Máx: \(Formatters.formatInt(Int(fan.maxRPM))) RPM")
            }
            .font(.system(size: 10.5).monospacedDigit())
            .foregroundStyle(AppTheme.textMuted)
        }
        .frame(maxWidth: .infinity)
        .padding(11)
        .background(AppTheme.bgChart.opacity(0.6))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(AppTheme.borderHairline, lineWidth: 0.8)
        )
    }
}
