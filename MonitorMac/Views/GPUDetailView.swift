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
                        .hoverHelp(
                            id: "gpu-temp-badge",
                            title: "Temperatura da GPU",
                            detail: "Média dos sensores térmicos Tg* dos blocos gráficos lidos via AppleSMC.",
                            accent: AppTheme.temperatureColor(snap.gpuTempC)
                        )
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
                        .hoverHelp(
                            id: "gpu-chart-device",
                            title: "Uso Total (Device)",
                            detail: "Percentual geral em que a GPU inteira está ocupada executando qualquer trabalho (3D, vídeo, interface ou compute/IA).",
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
                        .hoverHelp(
                            id: "gpu-chart-renderer",
                            title: "Renderer (3D / Compute)",
                            detail: "Carga dos shaders responsáveis por renderizar pixels, iluminação, Blender, jogos e cálculos paralelos em Metal/IA.",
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
                        .hoverHelp(
                            id: "gpu-chart-tiler",
                            title: "Tiler (Geometria)",
                            detail: "Estágio que organiza vértices e triângulos em blocos (tiles) antes de enviá-los ao Renderer (arquitetura TBDR da Apple).",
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
                        .hoverHelp(
                            id: "gpu-chart-mem",
                            title: "Memória Gráfica Unificada",
                            detail: "Porção da memória unificada atualmente usada pela GPU para texturas, buffers e cenas (\"In use system memory\" no IOAccelerator).",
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
                        .hoverHelp(id: "gpu-stat-dev", title: "Device Utilization", detail: "Ocupação global do chip gráfico reportada pelo driver IOAccelerator.", accent: AppTheme.gpuDevice)
                    MetricStatItem(label: "Renderer", value: Formatters.formatPercent(snap.gpuRendererPercent), valueColor: AppTheme.gpuRenderer)
                        .hoverHelp(id: "gpu-stat-ren", title: "Renderer", detail: "Percentual de uso das unidades de shader e computação paralela.", accent: AppTheme.gpuRenderer)
                    MetricStatItem(label: "Tiler", value: Formatters.formatPercent(snap.gpuTilerPercent), valueColor: AppTheme.gpuTiler)
                        .hoverHelp(id: "gpu-stat-til", title: "Tiler", detail: "Percentual de uso do estágio de geometria e divisão em tiles.", accent: AppTheme.gpuTiler)
                    MetricStatItem(label: "Temp. GPU", value: Formatters.formatTemp(snap.gpuTempC), valueColor: AppTheme.temperatureColor(snap.gpuTempC))
                        .hoverHelp(id: "gpu-stat-tmp", title: "Temperatura GPU", detail: "Média térmica dos sensores Tg* da GPU no AppleSMC.", accent: AppTheme.temperatureColor(snap.gpuTempC))
                    MetricStatItem(label: "Memória em Uso", value: String(format: "%.1f GB", usedGB).replacingOccurrences(of: ".", with: ","))
                        .hoverHelp(id: "gpu-stat-mused", title: "Memória GPU em Uso", detail: "Memória ativamente sendo lida/escrita pela GPU neste momento.", accent: AppTheme.gpuMemory)
                    MetricStatItem(label: "Memória Alocada", value: Formatters.formatGB(snap.gpuMemoryAllocBytes))
                        .hoverHelp(id: "gpu-stat-malloc", title: "Memória Alocada", detail: "Total reservado pelo driver gráfico para apps abertos (pode ser maior que a memória em uso ativo).", accent: AppTheme.gpuMemory)
                    MetricStatItem(label: "Núcleos GPU", value: "\(snap.gpuCoreCount)")
                        .hoverHelp(id: "gpu-stat-cores", title: "Núcleos da GPU", detail: "Quantidade total de núcleos gráficos físicos detectados no chip (gpu-core-count).", accent: AppTheme.gpuDevice)
                    MetricStatItem(label: "API Gráfica", value: snap.gpuMetalLabel)
                        .hoverHelp(id: "gpu-stat-metal", title: "API Gráfica", detail: "Versão do framework gráfico Metal nativo da Apple suportada por este Mac.", accent: AppTheme.gpuRenderer)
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
