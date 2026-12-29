import SwiftUI

struct DiskDetailView: View {
    @EnvironmentObject private var store: SystemMonitorStore

    var body: some View {
        let snap = store.snapshot
        let disk = store.diskDetail

        VStack(alignment: .leading, spacing: 16) {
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
                .frame(maxHeight: .infinity)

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
            }
        }
        .padding(22)
    }
}
