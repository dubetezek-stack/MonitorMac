import SwiftUI

struct MemoryDetailView: View {
    @EnvironmentObject private var store: SystemMonitorStore

    var body: some View {
        let snap = store.snapshot
        VStack(alignment: .leading, spacing: 18) {
            // Header
            HStack(alignment: .center, spacing: 12) {
                Text("Memória")
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(AppTheme.textPrimary)

                Spacer()

                if let snap {
                    Text("\(Formatters.formatGB(snap.memoryTotalBytes)) Memória Unificada")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }

            if let snap {
                // Main 60s utilization chart
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Uso de Memória — 60 segundos")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                        Spacer()
                        Text("\(Formatters.formatGB(snap.memoryUsedBytes)) / \(Formatters.formatGB(snap.memoryTotalBytes)) (\(Int(snap.memoryUsedPercent.rounded()))%)")
                            .font(.system(size: 13.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(AppTheme.memoryPurple)
                    }

                    TaskManagerChart(
                        values: store.memoryHistory,
                        maxValue: 100,
                        accent: AppTheme.memoryPurple,
                        horizontalGridLines: 4,
                        verticalGridLines: 12,
                        topRightLabel: Formatters.formatGB(snap.memoryTotalBytes),
                        lineWidth: 2.0
                    )
                    .frame(maxHeight: .infinity)
                }

                // Memory Composition segmented bar
                VStack(alignment: .leading, spacing: 10) {
                    Text("Composição da Memória")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(AppTheme.textPrimary)

                    GeometryReader { geo in
                        let total = max(Double(snap.memoryTotalBytes), 1.0)
                        let segments: [(Double, Color)] = [
                            (Double(snap.memoryAppBytes) / total, AppTheme.memoryPurple),
                            (Double(snap.memoryWiredBytes) / total, AppTheme.memoryWired),
                            (Double(snap.memoryCompressedBytes) / total, AppTheme.memoryCompressed),
                            (Double(snap.memoryCachedBytes) / total, AppTheme.memoryCached),
                            (Double(snap.memoryFreeBytes) / total, AppTheme.memoryFree)
                        ]

                        HStack(spacing: 1.5) {
                            ForEach(0..<segments.count, id: \.self) { idx in
                                let fraction = max(segments[idx].0, 0)
                                if fraction > 0.004 {
                                    Rectangle()
                                        .fill(segments[idx].1)
                                        .frame(width: max(4, (geo.size.width - 6) * fraction))
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                        .background(AppTheme.memoryFree)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .stroke(AppTheme.borderHairline, lineWidth: 1)
                        )
                    }
                    .frame(height: 22)

                    HStack(spacing: 18) {
                        legendItem(color: AppTheme.memoryPurple, label: "Apps (\(Formatters.formatGB(snap.memoryAppBytes)))")
                        legendItem(color: AppTheme.memoryWired, label: "Sistema / Wired (\(Formatters.formatGB(snap.memoryWiredBytes)))")
                        legendItem(color: AppTheme.memoryCompressed, label: "Comprimida (\(Formatters.formatGB(snap.memoryCompressedBytes)))")
                        legendItem(color: AppTheme.memoryCached, label: "Cache (\(Formatters.formatGB(snap.memoryCachedBytes)))")
                        legendItem(color: AppTheme.memoryFree, label: "Livre (\(Formatters.formatGB(snap.memoryFreeBytes)))")
                        Spacer()
                    }
                }
                .padding(14)
                .background(AppTheme.bgCard)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(AppTheme.borderHairline, lineWidth: 1)
                )

                // Bottom metrics strip
                MetricsStrip {
                    MetricStatItem(label: "Em uso", value: Formatters.formatGB(snap.memoryUsedBytes))
                    MetricStatItem(label: "Disponível", value: Formatters.formatGB(snap.memoryAvailableBytes))
                    MetricStatItem(label: "Comprimida", value: Formatters.formatGB(snap.memoryCompressedBytes))
                    MetricStatItem(label: "Cache de arquivos", value: Formatters.formatGB(snap.memoryCachedBytes))
                    MetricStatItem(label: "Swap usado", value: Formatters.formatBytes(snap.swapUsedBytes))
                    MetricStatItem(
                        label: "Pressão de Memória",
                        value: snap.memoryPressureLabel,
                        dotColor: AppTheme.pressureColor(snap.memoryPressureLevel)
                    )
                }
            } else {
                Spacer()
                ProgressView("Lendo estatísticas de memória...")
                    .frame(maxWidth: .infinity)
                Spacer()
            }
        }
        .padding(22)
    }

    private func legendItem(color: Color, label: String) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
            Text(label)
                .font(.system(size: 11.5).monospacedDigit())
                .foregroundStyle(AppTheme.textSecondary)
                .lineLimit(1)
        }
    }
}
