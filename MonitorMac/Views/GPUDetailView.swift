import SwiftUI

struct GPUDetailView: View {
    @EnvironmentObject private var store: SystemMonitorStore

    var body: some View {
        let snap = store.snapshot
        VStack(alignment: .leading, spacing: 16) {
            // Header
            HStack(alignment: .center, spacing: 12) {
                Text("GPU 0")
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(AppTheme.textPrimary)

                Spacer()

                if let snap {
                    TempBadge(label: "GPU", celsius: snap.gpuTempC)
                    Text("\(snap.gpuName) · \(snap.gpuCoreCount) Núcleos · \(snap.gpuMetalLabel)")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }

            if let snap {
                let totalGB = max(Double(snap.memoryTotalBytes) / 1_073_741_824.0, 1.0)
                let usedGB = Double(snap.gpuMemoryUsedBytes) / 1_073_741_824.0

                // 2x2 Grid matching the approved GPU mockup
                VStack(spacing: 14) {
                    HStack(spacing: 14) {
                        gpuChartCard(
                            title: "Uso Total (Device)",
                            valueText: Formatters.formatPercent(snap.gpuDevicePercent),
                            values: store.gpuDeviceHistory,
                            maxValue: 100,
                            topRightLabel: "100%",
                            accent: AppTheme.gpuDevice
                        )
                        gpuChartCard(
                            title: "Renderer (3D / Compute)",
                            valueText: Formatters.formatPercent(snap.gpuRendererPercent),
                            values: store.gpuRendererHistory,
                            maxValue: 100,
                            topRightLabel: "100%",
                            accent: AppTheme.gpuRenderer
                        )
                    }

                    HStack(spacing: 14) {
                        gpuChartCard(
                            title: "Tiler (Geometria)",
                            valueText: Formatters.formatPercent(snap.gpuTilerPercent),
                            values: store.gpuTilerHistory,
                            maxValue: 100,
                            topRightLabel: "100%",
                            accent: AppTheme.gpuTiler
                        )
                        gpuChartCard(
                            title: "Memória GPU (Unificada)",
                            valueText: "\(Formatters.formatGB(snap.gpuMemoryUsedBytes)) / \(Formatters.formatGB(snap.memoryTotalBytes, decimals: 0))",
                            values: store.gpuMemoryHistory,
                            maxValue: totalGB,
                            topRightLabel: Formatters.formatGB(snap.memoryTotalBytes, decimals: 0),
                            accent: AppTheme.gpuMemory
                        )
                    }
                }
                .frame(maxHeight: .infinity)

                // Transparent note about Apple Silicon per-core GPU telemetry
                HStack(spacing: 7) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 11))
                        .foregroundStyle(AppTheme.textMuted)
                    Text("No Apple Silicon, o macOS expõe o uso por motor (Device, Renderer e Tiler) e memória unificada; o uso individual de cada um dos \(snap.gpuCoreCount) núcleos é gerenciado internamente pelo hardware.")
                        .font(.system(size: 11))
                        .foregroundStyle(AppTheme.textMuted)
                    Spacer()
                }
                .padding(.horizontal, 2)

                // Bottom metrics strip
                MetricsStrip {
                    MetricStatItem(label: "Uso Total", value: Formatters.formatPercent(snap.gpuDevicePercent), valueColor: AppTheme.gpuDevice)
                    MetricStatItem(label: "Renderer", value: Formatters.formatPercent(snap.gpuRendererPercent), valueColor: AppTheme.gpuRenderer)
                    MetricStatItem(label: "Tiler", value: Formatters.formatPercent(snap.gpuTilerPercent), valueColor: AppTheme.gpuTiler)
                    MetricStatItem(label: "Temp. GPU", value: Formatters.formatTemp(snap.gpuTempC), valueColor: AppTheme.temperatureColor(snap.gpuTempC))
                    MetricStatItem(label: "Memória em Uso", value: String(format: "%.1f GB", usedGB).replacingOccurrences(of: ".", with: ","))
                    MetricStatItem(label: "Memória Alocada", value: Formatters.formatGB(snap.gpuMemoryAllocBytes))
                    MetricStatItem(label: "Núcleos GPU", value: "\(snap.gpuCoreCount)")
                    MetricStatItem(label: "API Gráfica", value: snap.gpuMetalLabel)
                }
            } else {
                Spacer()
                ProgressView("Lendo estatísticas da GPU...")
                    .frame(maxWidth: .infinity)
                Spacer()
            }
        }
        .padding(22)
    }

    private func gpuChartCard(
        title: String,
        valueText: String,
        values: [Double],
        maxValue: Double,
        topRightLabel: String,
        accent: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                Spacer()
                Text(valueText)
                    .font(.system(size: 13.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(AppTheme.textPrimary)
            }

            TaskManagerChart(
                values: values,
                maxValue: maxValue,
                accent: accent,
                horizontalGridLines: 4,
                verticalGridLines: 10,
                topRightLabel: topRightLabel,
                lineWidth: 1.8
            )
            .frame(maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
