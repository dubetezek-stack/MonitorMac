import SwiftUI

private struct MemoryPressureChart: View {
    let points: [MemoryPressurePoint]

    private static func colors(for level: Int) -> (stroke: Color, fill: Color) {
        switch level {
        case 2:
            return (Color(hex: 0xEAB308), Color(hex: 0xA16207, alpha: 0.62))
        case 4...:
            return (Color(hex: 0xEF4444), Color(hex: 0x991B1B, alpha: 0.65))
        default:
            return (Color(hex: 0x22C55E), Color(hex: 0x15803D, alpha: 0.58))
        }
    }

    var body: some View {
        VStack(spacing: 4) {
            ZStack(alignment: .topTrailing) {
                Canvas { context, size in
                    let w = size.width
                    let h = size.height
                    guard w > 4, h > 4 else { return }

                    // Subtle horizontal grid lines
                    var grid = Path()
                    for i in 1..<4 {
                        let y = h * CGFloat(i) / 4.0
                        grid.move(to: CGPoint(x: 0, y: y))
                        grid.addLine(to: CGPoint(x: w, y: y))
                    }
                    context.stroke(grid, with: .color(AppTheme.gridLine), lineWidth: 0.7)

                    guard points.count >= 2 else { return }
                    let stepX = w / CGFloat(points.count - 1)

                    // Draw Activity Monitor-style contiguous green / yellow / red bands
                    for i in 0..<(points.count - 1) {
                        let p0 = points[i]
                        let p1 = points[i + 1]
                        let x0 = CGFloat(i) * stepX
                        let x1 = CGFloat(i + 1) * stepX
                        let v0 = min(max(p0.percent / 100.0, 0), 1)
                        let v1 = min(max(p1.percent / 100.0, 0), 1)
                        let y0 = h - CGFloat(v0) * (h - 3) - 1
                        let y1 = h - CGFloat(v1) * (h - 3) - 1

                        let palette = Self.colors(for: p1.level)
                        var band = Path()
                        band.move(to: CGPoint(x: x0, y: h))
                        band.addLine(to: CGPoint(x: x0, y: y0))
                        band.addLine(to: CGPoint(x: x1, y: y1))
                        band.addLine(to: CGPoint(x: x1, y: h))
                        band.closeSubpath()
                        context.fill(band, with: .color(palette.fill))

                        var topLine = Path()
                        topLine.move(to: CGPoint(x: x0, y: y0))
                        topLine.addLine(to: CGPoint(x: x1, y: y1))
                        context.stroke(topLine, with: .color(palette.stroke), lineWidth: 1.7)
                    }
                }
                .background(AppTheme.bgChart)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(AppTheme.borderHairline, lineWidth: 1)
                )

                Text("100%")
                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                    .foregroundStyle(AppTheme.textSecondary.opacity(0.85))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
            }

            HStack {
                Text("60s")
                Spacer()
                Text("0")
            }
            .font(.system(size: 10).monospacedDigit())
            .foregroundStyle(AppTheme.textMuted)
            .padding(.horizontal, 2)
        }
    }
}

private struct ActivityMemoryNotchDivider: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let x = rect.maxX - 0.5
        let notchY = rect.height * 0.375
        let notchDepth: CGFloat = min(7, rect.width - 1)
        let notchHalfH: CGFloat = 7
        p.move(to: CGPoint(x: x, y: rect.minY))
        p.addLine(to: CGPoint(x: x, y: notchY - notchHalfH))
        p.addLine(to: CGPoint(x: x - notchDepth, y: notchY))
        p.addLine(to: CGPoint(x: x, y: notchY + notchHalfH))
        p.addLine(to: CGPoint(x: x, y: rect.maxY))
        return p
    }
}

private struct ActivityMemoryBreakdownCard: View {
    let snap: TelemetrySnapshot

    var body: some View {
        let liveFormula = "\(Formatters.formatMemoryActivity(snap.memoryUsedBytes)) = \(Formatters.formatMemoryActivity(snap.memoryAppBytes)) + \(Formatters.formatMemoryActivity(snap.memoryWiredBytes)) + \(Formatters.formatMemoryActivity(snap.memoryCompressedBytes))"
        HStack(spacing: 0) {
            // Left column: 4 main rows matching macOS Activity Monitor
            VStack(spacing: 0) {
                leftRow(
                    id: "am-phys",
                    label: "Memória Física:",
                    value: Formatters.formatGB(snap.memoryTotalBytes, decimals: 2),
                    bold: true,
                    valueColor: AppTheme.textPrimary,
                    detail: "Total de RAM unificada instalada no Mac.",
                    formula: nil,
                    accent: AppTheme.memoryPurple
                )
                dividerLine
                leftRow(
                    id: "am-used",
                    label: "Memória Usada:",
                    value: Formatters.formatMemoryActivity(snap.memoryUsedBytes),
                    bold: false,
                    valueColor: AppTheme.memoryPurple,
                    detail: "Soma de Memória de App + Memória Residente + Comprimido (exclui Arquivos em Cache).",
                    formula: liveFormula,
                    accent: AppTheme.memoryPurple
                )
                dividerLine
                leftRow(
                    id: "am-cached",
                    label: "Arquivos em Cache:",
                    value: Formatters.formatMemoryActivity(snap.memoryCachedBytes),
                    bold: false,
                    valueColor: AppTheme.textPrimary,
                    detail: "Arquivos lidos recentemente mantidos em RAM para acesso rápido. Liberado automaticamente quando algum app precisa.",
                    formula: "(external_pages + purgeable_pages) × pageSize",
                    accent: AppTheme.memoryCached
                )
                dividerLine
                leftRow(
                    id: "am-swap",
                    label: "Troca Usada:",
                    value: Formatters.formatMemoryActivity(snap.swapUsedBytes),
                    bold: false,
                    valueColor: AppTheme.textPrimary,
                    detail: "Espaço do SSD utilizado como extensão da RAM (swap, lido via vm.swapusage).",
                    formula: "vm.swapusage",
                    accent: AppTheme.diskAmber
                )
            }
            .frame(maxWidth: .infinity)
            .padding(.leading, 14)
            .padding(.trailing, 8)
            .padding(.vertical, 6)

            // Center divider with left-pointing chevron aligned to "Memória Usada:"
            ActivityMemoryNotchDivider()
                .stroke(AppTheme.borderHairline, lineWidth: 1)
                .frame(width: 10)
                .padding(.vertical, 4)

            // Right column: breakdown of "Memória Usada:"
            VStack(spacing: 8) {
                rightRow(
                    id: "am-app",
                    label: "Memória de App:",
                    value: Formatters.formatMemoryActivity(snap.memoryAppBytes),
                    dotColor: AppTheme.memoryPurple,
                    detail: "Memória privada usada diretamente pelos aplicativos e processos abertos.",
                    formula: "(internal_pages − purgeable_pages) × pageSize"
                )
                rightRow(
                    id: "am-wired",
                    label: "Memória Residente:",
                    value: Formatters.formatMemoryActivity(snap.memoryWiredBytes),
                    dotColor: AppTheme.memoryWired,
                    detail: "Memória fixa (Wired) bloqueada pelo kernel e drivers gráficos (Metal/GPU).",
                    formula: "wire_count × pageSize"
                )
                rightRow(
                    id: "am-compressed",
                    label: "Comprimido:",
                    value: Formatters.formatMemoryActivity(snap.memoryCompressedBytes),
                    dotColor: AppTheme.memoryCompressed,
                    detail: "Páginas inativas compactadas na RAM pelo macOS para evitar uso excessivo de swap no SSD.",
                    formula: "compressor_page_count × pageSize"
                )
            }
            .frame(maxWidth: .infinity)
            .padding(.leading, 14)
            .padding(.trailing, 14)
            .padding(.vertical, 10)
        }
        .background(AppTheme.bgCard)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(AppTheme.borderHairline, lineWidth: 1)
        )
    }

    private var dividerLine: some View {
        Rectangle()
            .fill(AppTheme.borderHairline.opacity(0.8))
            .frame(height: 0.8)
    }

    private func leftRow(
        id: String,
        label: String,
        value: String,
        bold: Bool,
        valueColor: Color,
        detail: String,
        formula: String?,
        accent: Color
    ) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 12.5, weight: bold ? .bold : .medium))
                .foregroundStyle(bold ? AppTheme.textPrimary : AppTheme.textSecondary)
            Spacer(minLength: 10)
            Text(value)
                .font(.system(size: 12.5, weight: bold ? .bold : .semibold).monospacedDigit())
                .foregroundStyle(valueColor)
        }
        .padding(.vertical, 5)
        .hoverHelp(id: id, title: label.replacingOccurrences(of: ":", with: ""), detail: detail, formula: formula, accent: accent)
    }

    private func rightRow(
        id: String,
        label: String,
        value: String,
        dotColor: Color,
        detail: String,
        formula: String
    ) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(dotColor)
                .frame(width: 7, height: 7)
            Text(label)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(AppTheme.textSecondary)
            Spacer(minLength: 10)
            Text(value)
                .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(AppTheme.textPrimary)
        }
        .hoverHelp(id: id, title: label.replacingOccurrences(of: ":", with: ""), detail: detail, formula: formula, accent: dotColor)
    }
}

struct MemoryDetailView: View {
    @EnvironmentObject private var store: SystemMonitorStore

    var body: some View {
        let snap = store.snapshot
        VStack(alignment: .leading, spacing: 12) {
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
                let pressurePct = snap.memoryPressurePercent ?? snap.memoryUsedPercent

                // Top 2 side-by-side 60s charts: Usage + Activity Monitor-style Memory Pressure
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 7) {
                        HStack {
                            Text("Uso de Memória — 60 segundos")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(AppTheme.textPrimary)
                            Spacer()
                            Text("\(Formatters.formatGB(snap.memoryUsedBytes)) (\(Int(snap.memoryUsedPercent.rounded()))%)")
                                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                                .foregroundStyle(AppTheme.memoryPurple)
                        }

                        TaskManagerChart(
                            values: store.memoryHistory,
                            maxValue: 100,
                            accent: AppTheme.memoryPurple,
                            horizontalGridLines: 4,
                            verticalGridLines: 10,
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

                    VStack(alignment: .leading, spacing: 7) {
                        HStack {
                            Text("Pressão da Memória")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(AppTheme.textPrimary)
                            Spacer()
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(AppTheme.pressureColor(snap.memoryPressureLevel))
                                    .frame(width: 7, height: 7)
                                Text("\(snap.memoryPressureLabel.components(separatedBy: " ").first ?? "Normal") · \(Int(pressurePct.rounded()))%")
                                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(AppTheme.pressureColor(snap.memoryPressureLevel))
                            }
                        }

                        MemoryPressureChart(points: store.memoryPressureHistory)
                            .frame(maxHeight: .infinity)
                    }
                    .hoverHelp(
                        id: "mem-pressure-chart",
                        title: "Pressão da Memória (Estilo macOS)",
                        detail: "Gráfico oficial de pressão do kernel: Verde = folgada, Amarelo = atenção (compressão/swap ativos), Vermelho = gargalo crítico.",
                        formula: "100% − kern.memorystatus_level = \(Int(pressurePct.rounded()))%",
                        accent: AppTheme.pressureColor(snap.memoryPressureLevel)
                    )
                }
                .frame(minHeight: 160, maxHeight: .infinity)

                // macOS Activity Monitor-style Portuguese breakdown card
                ActivityMemoryBreakdownCard(snap: snap)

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
                        value: "\(snap.memoryPressureLabel.components(separatedBy: " ").first ?? "Normal") (\(Int(pressurePct.rounded()))%)",
                        dotColor: AppTheme.pressureColor(snap.memoryPressureLevel)
                    )
                    .hoverHelp(
                        id: "stat-mem-pressure",
                        title: "Pressão de Memória",
                        detail: "Indicador oficial do kernel (Verde = folgada, Amarelo = atenção, Vermelho = gargalo/lento). Mais confiável que apenas a porcentagem de RAM.",
                        formula: "kern.memorystatus_level livre: \(100 - Int(pressurePct.rounded()))%",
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
