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

                if let snap {
                    let formulaText = "Em uso (\(Formatters.formatGB(snap.memoryUsedBytes))) = Apps (\(Formatters.formatGB(snap.memoryAppBytes))) + Wired (\(Formatters.formatGB(snap.memoryWiredBytes))) + Comprimida (\(Formatters.formatGB(snap.memoryCompressedBytes)))"
                    HStack(spacing: 5) {
                        Image(systemName: "questionmark.circle")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(AppTheme.memoryPurple)
                        Text("Como a RAM é calculada?")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(AppTheme.memoryPurple.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .stroke(AppTheme.memoryPurple.opacity(0.3), lineWidth: 0.8)
                    )
                    .hoverHelp(
                        id: "mem-how-calc",
                        title: "Cálculo de RAM no macOS",
                        detail: "O macOS soma Apps + Sistema (Wired) + Comprimida. O Cache de arquivos fica de fora porque o sistema libera esse espaço automaticamente quando algum app precisa.",
                        formula: formulaText,
                        accent: AppTheme.memoryPurple
                    )
                }

                Spacer()

                if let snap {
                    Text("\(Formatters.formatGB(snap.memoryTotalBytes)) Memória Unificada")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(AppTheme.textSecondary)
                        .hoverHelp(
                            id: "mem-unified-total",
                            title: "Memória Unificada",
                            detail: "No Apple Silicon, CPU e GPU compartilham exatamente os mesmos \(Formatters.formatGB(snap.memoryTotalBytes, decimals: 0)) de alta velocidade sem precisar copiar dados entre RAM e VRAM.",
                            accent: AppTheme.memoryPurple
                        )
                }
            }

            if let snap {
                let liveFormula = "\(Formatters.formatGB(snap.memoryUsedBytes)) = \(Formatters.formatGB(snap.memoryAppBytes)) + \(Formatters.formatGB(snap.memoryWiredBytes)) + \(Formatters.formatGB(snap.memoryCompressedBytes))"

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
                .hoverHelp(
                    id: "mem-main-chart",
                    title: "Histórico de Uso de RAM",
                    detail: "Percentual de memória efetivamente em uso nos últimos 60s (lido via host_statistics64 HOST_VM_INFO64). Mesmo padrão do Monitor de Atividade da Apple.",
                    formula: liveFormula,
                    accent: AppTheme.memoryPurple
                )

                // Memory Composition segmented bar
                VStack(alignment: .leading, spacing: 10) {
                    Text("Composição da Memória")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(AppTheme.textPrimary)

                    GeometryReader { geo in
                        let total = max(Double(snap.memoryTotalBytes), 1.0)
                        let segments: [(id: String, title: String, detail: String, formula: String, fraction: Double, color: Color)] = [
                            (
                                "seg-apps",
                                "Apps",
                                "Memória privada usada diretamente pelos aplicativos e processos abertos (exclui páginas descartáveis/purgáveis).",
                                "(internal_pages − purgeable_pages) × pageSize",
                                Double(snap.memoryAppBytes) / total,
                                AppTheme.memoryPurple
                            ),
                            (
                                "seg-wired",
                                "Sistema / Wired",
                                "Memória bloqueada pelo kernel do macOS e drivers (ex.: GPU/Metal). Não pode ser comprimida nem enviada para o SSD.",
                                "wire_count × pageSize",
                                Double(snap.memoryWiredBytes) / total,
                                AppTheme.memoryWired
                            ),
                            (
                                "seg-compressed",
                                "Comprimida",
                                "Páginas inativas que o macOS comprimiu em RAM para caber mais coisa sem precisar gravar no Swap do SSD.",
                                "compressor_page_count × pageSize",
                                Double(snap.memoryCompressedBytes) / total,
                                AppTheme.memoryCompressed
                            ),
                            (
                                "seg-cached",
                                "Cache de arquivos",
                                "Arquivos lidos recentemente mantidos em RAM para abrir mais rápido. NÃO conta como \"Em uso\" pois é liberado instantaneamente se necessário.",
                                "(external_pages + purgeable_pages) × pageSize",
                                Double(snap.memoryCachedBytes) / total,
                                AppTheme.memoryCached
                            ),
                            (
                                "seg-free",
                                "Livre",
                                "Espaço totalmente vazio e sem nenhum dado em cache. Ter pouca RAM \"Livre\" é normal no macOS porque ele aproveita a sobra como cache.",
                                "Total − (Em uso + Cache)",
                                Double(snap.memoryFreeBytes) / total,
                                AppTheme.memoryFree
                            )
                        ]

                        HStack(spacing: 1.5) {
                            ForEach(segments, id: \.id) { seg in
                                if seg.fraction > 0.004 {
                                    Rectangle()
                                        .fill(seg.color)
                                        .frame(width: max(4, (geo.size.width - 6) * seg.fraction))
                                        .hoverHelp(
                                            id: seg.id,
                                            title: seg.title,
                                            detail: seg.detail,
                                            formula: seg.formula,
                                            accent: seg.color
                                        )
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
                        legendItem(
                            id: "leg-apps",
                            color: AppTheme.memoryPurple,
                            label: "Apps (\(Formatters.formatGB(snap.memoryAppBytes)))",
                            detail: "Memória usada diretamente pelos aplicativos abertos (excluindo cache descartável).",
                            formula: "(internal − purgeable) × pageSize"
                        )
                        legendItem(
                            id: "leg-wired",
                            color: AppTheme.memoryWired,
                            label: "Sistema / Wired (\(Formatters.formatGB(snap.memoryWiredBytes)))",
                            detail: "Memória fixa do kernel e drivers (Metal/GPU) que não pode ser comprimida nem movida para swap.",
                            formula: "wire_count × pageSize"
                        )
                        legendItem(
                            id: "leg-comp",
                            color: AppTheme.memoryCompressed,
                            label: "Comprimida (\(Formatters.formatGB(snap.memoryCompressedBytes)))",
                            detail: "Dados de apps inativos comprimidos em RAM pelo macOS para economizar espaço.",
                            formula: "compressor_pages × pageSize"
                        )
                        legendItem(
                            id: "leg-cache",
                            color: AppTheme.memoryCached,
                            label: "Cache (\(Formatters.formatGB(snap.memoryCachedBytes)))",
                            detail: "Arquivos em cache para acelerar reaberturas. Liberado automaticamente quando um app precisar.",
                            formula: "(external + purgeable) × pageSize"
                        )
                        legendItem(
                            id: "leg-free",
                            color: AppTheme.memoryFree,
                            label: "Livre (\(Formatters.formatGB(snap.memoryFreeBytes)))",
                            detail: "Espaço de RAM totalmente vazio no momento.",
                            formula: "Total − (Em uso + Cache)"
                        )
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
                        .hoverHelp(
                            id: "stat-mem-used",
                            title: "RAM Em uso",
                            detail: "Total ocupado por aplicativos, sistema e memória comprimida. Não inclui cache de arquivos.",
                            formula: liveFormula,
                            accent: AppTheme.memoryPurple
                        )
                    MetricStatItem(label: "Disponível", value: Formatters.formatGB(snap.memoryAvailableBytes))
                        .hoverHelp(
                            id: "stat-mem-avail",
                            title: "RAM Disponível",
                            detail: "Soma da RAM Livre + Cache de arquivos que pode ser entregue aos apps instantaneamente.",
                            formula: "Total − Em uso",
                            accent: AppTheme.memoryCached
                        )
                    MetricStatItem(label: "Comprimida", value: Formatters.formatGB(snap.memoryCompressedBytes))
                        .hoverHelp(
                            id: "stat-mem-comp",
                            title: "RAM Comprimida",
                            detail: "Quantidade de memória compactada em RAM pelo macOS antes de recorrer ao SSD (swap).",
                            accent: AppTheme.memoryCompressed
                        )
                    MetricStatItem(label: "Cache de arquivos", value: Formatters.formatGB(snap.memoryCachedBytes))
                        .hoverHelp(
                            id: "stat-mem-cache",
                            title: "Cache de Arquivos",
                            detail: "Dados em disco mantidos na RAM para acesso rápido. O macOS descarta automaticamente quando há demanda.",
                            accent: AppTheme.memoryCached
                        )
                    MetricStatItem(label: "Swap usado", value: Formatters.formatBytes(snap.swapUsedBytes))
                        .hoverHelp(
                            id: "stat-mem-swap",
                            title: "Swap no SSD",
                            detail: "Espaço do SSD usado como extensão da RAM (lido via vm.swapusage). Valores altos indicam carga pesada de memória.",
                            accent: AppTheme.diskAmber
                        )
                    MetricStatItem(
                        label: "Pressão de Memória",
                        value: snap.memoryPressureLabel,
                        dotColor: AppTheme.pressureColor(snap.memoryPressureLevel)
                    )
                    .hoverHelp(
                        id: "stat-mem-pressure",
                        title: "Pressão de Memória",
                        detail: "Indicador oficial do kernel (Verde = folgada, Amarelo = atenção, Vermelho = gargalo/lento). Mais confiável que apenas a porcentagem de RAM.",
                        accent: AppTheme.pressureColor(snap.memoryPressureLevel)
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

    private func legendItem(id: String, color: Color, label: String, detail: String, formula: String) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
            Text(label)
                .font(.system(size: 11.5).monospacedDigit())
                .foregroundStyle(AppTheme.textSecondary)
                .lineLimit(1)
        }
        .hoverHelp(id: id, title: label, detail: detail, formula: formula, accent: color)
    }
}
