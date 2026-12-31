import SwiftUI

struct DiskDetailView: View {
    @EnvironmentObject private var store: SystemMonitorStore

    var body: some View {
        let snap = store.snapshot
        let disk = store.diskDetail

        let unit = store.disks.first(where: \.isInternal)

        ScrollView { VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 12) {
                Text("Disco (SSD)")
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(AppTheme.textPrimary)

                Spacer()

                if let snap {
                    TempBadge(label: "SSD", celsius: snap.ssdTempC)
                        .hoverHelp(id: "disk-temp-badge", title: "Temperatura do SSD", detail: "Temperatura dos chips NAND internos lida via AppleSMC.", accent: AppTheme.temperatureColor(snap.ssdTempC))
                    Text("Apple NVMe · \(Formatters.formatBytes(snap.diskTotalBytes))")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }

            if let snap {
                let readMax = max(store.diskReadHistory.max() ?? 50, 50) * 1.15
                let writeMax = max(store.diskWriteHistory.max() ?? 50, 50) * 1.15
                let usedFrac = snap.diskTotalBytes > 0 ? Double(snap.diskUsedBytes) / Double(snap.diskTotalBytes) : 0

                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 7) {
                        HStack {
                            Text("Velocidade de Leitura")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(AppTheme.textPrimary)
                            Spacer()
                            Text(Formatters.formatSpeedMBs(snap.diskReadBytesPerSec))
                                .font(.system(size: 13.5, weight: .bold).monospacedDigit())
                                .foregroundStyle(AppTheme.diskAmber)
                        }
                        TaskManagerChart(
                            values: store.diskReadHistory,
                            maxValue: readMax,
                            accent: AppTheme.diskAmber,
                            topRightLabel: "\(Int(readMax.rounded())) MB/s"
                        )
                        .frame(maxHeight: .infinity)
                    }
                    .hoverHelp(id: "disk-read-chart", title: "Leitura do SSD", detail: "Velocidade de leitura em MB/s somada em todos os drivers IOBlockStorageDriver.", accent: AppTheme.diskAmber)

                    VStack(alignment: .leading, spacing: 7) {
                        HStack {
                            Text("Velocidade de Gravação")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(AppTheme.textPrimary)
                            Spacer()
                            Text(Formatters.formatSpeedMBs(snap.diskWriteBytesPerSec))
                                .font(.system(size: 13.5, weight: .bold).monospacedDigit())
                                .foregroundStyle(AppTheme.gpuRenderer)
                        }
                        TaskManagerChart(
                            values: store.diskWriteHistory,
                            maxValue: writeMax,
                            accent: AppTheme.gpuRenderer,
                            topRightLabel: "\(Int(writeMax.rounded())) MB/s"
                        )
                        .frame(maxHeight: .infinity)
                    }
                    .hoverHelp(id: "disk-write-chart", title: "Gravação do SSD", detail: "Velocidade de escrita em MB/s (inclui gravações de apps, downloads e Swap de memória).", accent: AppTheme.gpuRenderer)
                }
                .frame(height: 230)

                // Capacity bar
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Capacidade do Volume Principal (/)")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                        Spacer()
                        Text("\(Formatters.formatBytes(snap.diskUsedBytes)) usados de \(Formatters.formatBytes(snap.diskTotalBytes)) (\(Int((usedFrac * 100).rounded()))%)")
                            .font(.system(size: 12).monospacedDigit())
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 5)
                                .fill(AppTheme.bgChart)
                            RoundedRectangle(cornerRadius: 5)
                                .fill(usedFrac > 0.88 ? AppTheme.thermalOrange : AppTheme.diskAmber)
                                .frame(width: max(0, geo.size.width * min(max(usedFrac, 0), 1)))
                        }
                    }
                    .frame(height: 14)
                }
                .padding(14)
                .background(AppTheme.bgCard)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(AppTheme.borderHairline, lineWidth: 1)
                )
                .hoverHelp(id: "disk-capacity", title: "Capacidade do Volume", detail: "Espaço ocupado vs disponível no SSD principal (considera espaço purgável que o macOS pode liberar).", accent: AppTheme.diskAmber)

                MetricsStrip {
                    MetricStatItem(label: "Leitura", value: Formatters.formatSpeedMBs(snap.diskReadBytesPerSec), valueColor: AppTheme.diskAmber)
                        .hoverHelp(id: "disk-stat-r", title: "Leitura Atual", detail: "Taxa instantânea de dados lidos do armazenamento.", accent: AppTheme.diskAmber)
                    MetricStatItem(label: "Gravação", value: Formatters.formatSpeedMBs(snap.diskWriteBytesPerSec), valueColor: AppTheme.gpuRenderer)
                        .hoverHelp(id: "disk-stat-w", title: "Gravação Atual", detail: "Taxa instantânea de dados gravados no armazenamento.", accent: AppTheme.gpuRenderer)
                    MetricStatItem(label: "IOPS Leitura", value: Formatters.formatInt(Int((disk?.readIOPS ?? 0).rounded())))
                        .hoverHelp(id: "disk-stat-riops", title: "IOPS de Leitura", detail: "Quantidade de operações individuais de leitura executadas por segundo.", accent: AppTheme.diskAmber)
                    MetricStatItem(label: "IOPS Gravação", value: Formatters.formatInt(Int((disk?.writeIOPS ?? 0).rounded())))
                        .hoverHelp(id: "disk-stat-wiops", title: "IOPS de Gravação", detail: "Quantidade de operações individuais de escrita executadas por segundo.", accent: AppTheme.gpuRenderer)
                    MetricStatItem(label: "Livre", value: Formatters.formatBytes(snap.diskFreeBytes))
                        .hoverHelp(id: "disk-stat-free", title: "Espaço Livre", detail: "Armazenamento disponível para novos arquivos e Swap.", accent: AppTheme.textSecondary)
                    MetricStatItem(label: "Temp. SSD", value: Formatters.formatTemp(snap.ssdTempC), valueColor: AppTheme.temperatureColor(snap.ssdTempC))
                        .hoverHelp(id: "disk-stat-t", title: "Temperatura SSD", detail: "Temperatura média da memória NAND interna.", accent: AppTheme.temperatureColor(snap.ssdTempC))
                }
                if let unit { DiskPartsCard(disk: unit) }
            }
        }
        .padding(22) }
    }
}

/// Dois gráficos lado a lado, usados por um disco ou por uma rede.
struct PairCharts: View {
    let a: (title: String, value: String, values: [Double], color: Color)
    let b: (title: String, value: String, values: [Double], color: Color)
    let unit: String
    let floor: Double

    var body: some View { HStack(spacing: 14) { chart(a); chart(b) }.frame(height: 230) }
    private func chart(_ c: (title: String, value: String, values: [Double], color: Color)) -> some View {
        let top = max(c.values.max() ?? floor, floor) * 1.15
        return VStack(alignment: .leading, spacing: 7) {
            HStack { Text(c.title).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(AppTheme.textPrimary); Spacer(); Text(c.value).font(.system(size: 13.5, weight: .bold).monospacedDigit()).foregroundStyle(c.color) }
            TaskManagerChart(values: c.values, maxValue: top, accent: c.color, topRightLabel: "\(Int(top.rounded())) \(unit)").frame(maxHeight: .infinity)
        }
    }
}

/// Tela de um disco ligado ao Mac (USB, Thunderbolt, cartão).
struct DiskUnitView: View {
    @EnvironmentObject private var store: SystemMonitorStore
    let disk: DiskUnit

    var body: some View {
        let h = store.unitHistory[disk.id] ?? ([0, 0], [0, 0])
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .firstTextBaseline) {
                    Text(disk.title).font(.system(size: 26, weight: .bold)).foregroundStyle(AppTheme.textPrimary).lineLimit(1)
                    Spacer()
                    Text("\(disk.name) · \(disk.bus) · \(Formatters.formatBytes(disk.bytes))").font(.system(size: 13, weight: .medium)).foregroundStyle(AppTheme.textSecondary).lineLimit(1)
                }
                PairCharts(a: ("Velocidade de Leitura", Formatters.formatSpeedMBs(disk.readBytesPerSec), h.0, AppTheme.diskAmber), b: ("Velocidade de Gravação", Formatters.formatSpeedMBs(disk.writeBytesPerSec), h.1, AppTheme.gpuRenderer), unit: "MB/s", floor: 20)
                DiskPartsCard(disk: disk)
            }.padding(22)
        }
    }
}

/// Partições, volumes e saúde de um disco.
struct DiskPartsCard: View {
    @EnvironmentObject private var store: SystemMonitorStore
    let disk: DiskUnit
    private static let tones: [Color] = [AppTheme.diskAmber, AppTheme.cpuPerf, AppTheme.gpuTiler, AppTheme.netTeal, AppTheme.gpuDevice, AppTheme.thermalOrange]

    private var rows: [(Int, DiskPart)] { Array(disk.parts.enumerated()).sorted { $0.element.bytes > $1.element.bytes }.map { ($0.offset, $0.element) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Partições").font(.system(size: 15, weight: .semibold)).foregroundStyle(AppTheme.textPrimary)
            GeometryReader { g in // o disco inteiro, na proporção de cada parte
                HStack(spacing: 2) { ForEach(Array(disk.parts.enumerated()), id: \.element.id) { i, p in RoundedRectangle(cornerRadius: 3).fill(Self.tones[i % Self.tones.count]).frame(width: max(5, (g.size.width - CGFloat(disk.parts.count * 7)) * CGFloat(Double(p.bytes) / Double(max(1, disk.bytes))))) } }
            }.frame(height: 14)
            ForEach(rows, id: \.1.id) { i, p in
                VStack(alignment: .leading, spacing: 6) {
                    row(p, dot: Self.tones[i % Self.tones.count])
                    if let u = p.usedBytes, p.bytes > 0 { ProgressView(value: min(1, Double(u) / Double(p.bytes))).tint(Self.tones[i % Self.tones.count]).padding(.leading, 18) }
                    ForEach(p.volumes) { v in row(v, dot: nil).padding(.leading, 18) }
                }
                if p.id != rows.last?.1.id { Divider() }
            }
            Divider()
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), alignment: .leading)], alignment: .leading, spacing: 12) {
                fact("Identificador", disk.id); fact("Modelo", disk.name); fact("Conexão", disk.bus); fact("Tipo", disk.isSSD ? "SSD" : "Disco ou cartão")
                if let h = disk.health { fact("Saúde", h, h == "Boa" ? AppTheme.gpuDevice : AppTheme.thermalHot) }
                if let w = disk.wearPercent { fact("Vida útil usada", "\(w)%") }
                if let h = disk.powerOnHours { fact("Tempo ligado", "\(Formatters.formatInt(h)) h") }
                fact("Operações por segundo", Formatters.formatInt(Int((disk.readIOPS + disk.writeIOPS).rounded())))
            }
        }
        .padding(16).background(AppTheme.bgCard).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(AppTheme.borderHairline, lineWidth: 1))
    }

    private func row(_ p: DiskPart, dot: Color?) -> some View {
        HStack(spacing: 9) {
            if let dot { Circle().fill(dot).frame(width: 9, height: 9) }
            VStack(alignment: .leading, spacing: 1) {
                Text(p.name).font(.system(size: dot == nil ? 12 : 13, weight: dot == nil ? .regular : .semibold)).foregroundStyle(AppTheme.textPrimary).lineLimit(1)
                Text([p.id, p.kind, p.mount].compactMap { $0 }.joined(separator: " · ")).font(.system(size: 10.5)).foregroundStyle(AppTheme.textMuted).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            Text(dot == nil ? Formatters.formatBytes(p.usedBytes ?? 0) + " usados" : p.usedBytes.map { "\(Formatters.formatBytes($0)) de \(Formatters.formatBytes(p.bytes))" } ?? Formatters.formatBytes(p.bytes)).font(.system(size: 12).monospacedDigit()).foregroundStyle(AppTheme.textSecondary)
            if let m = p.mount, !store.isRemote, FileManager.default.fileExists(atPath: m) { Button { NSWorkspace.shared.open(URL(fileURLWithPath: m)) } label: { Image(systemName: "folder") }.buttonStyle(.borderless).help("Abrir no Finder").accessibilityLabel("Abrir \(p.name) no Finder") }
        }
    }
    private func fact(_ l: String, _ v: String, _ c: Color = AppTheme.textPrimary) -> some View { VStack(alignment: .leading, spacing: 2) { Text(l).font(.system(size: 11)).foregroundStyle(AppTheme.textSecondary); Text(v).font(.system(size: 13, weight: .semibold)).foregroundStyle(c).lineLimit(1) } }
}
