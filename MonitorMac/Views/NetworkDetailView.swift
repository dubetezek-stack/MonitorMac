import SwiftUI

struct NetworkDetailView: View {
    @EnvironmentObject private var store: SystemMonitorStore

    var body: some View {
        let snap = store.snapshot
        let net = store.netDetail, name = store.networks.first { $0.id == net?.interfaceName }?.name

        ScrollView { VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 12) {
                Text("Rede")
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(AppTheme.textPrimary)

                Spacer()

                if let net {
                    Text("\(name ?? net.displayName) (\(net.interfaceName)) · IP \(net.ipv4Address)")
                        .font(.system(size: 13, weight: .medium).monospacedDigit())
                        .foregroundStyle(AppTheme.textSecondary)
                        .hoverHelp(id: "net-if-info", title: "Interface de Rede Ativa", detail: "Interface principal detectada com maior tráfego e seu endereço IPv4 local.", accent: AppTheme.netTeal)
                }
            }

            if let snap {
                let downMax = max(store.netDownHistory.max() ?? 10, 10) * 1.2
                let upMax = max(store.netUpHistory.max() ?? 5, 5) * 1.2

                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 7) {
                        HStack {
                            Text("Download (Recebimento)")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(AppTheme.textPrimary)
                            Spacer()
                            Text(Formatters.formatMbps(snap.netDownBytesPerSec))
                                .font(.system(size: 13.5, weight: .bold).monospacedDigit())
                                .foregroundStyle(AppTheme.netTeal)
                        }
                        TaskManagerChart(
                            values: store.netDownHistory,
                            maxValue: downMax,
                            accent: AppTheme.netTeal,
                            topRightLabel: String(format: "%.0f Mbps", downMax)
                        )
                        .frame(maxHeight: .infinity)
                    }
                    .hoverHelp(id: "net-down-chart", title: "Download (Recebimento)", detail: "Velocidade de entrada de dados em Megabits por segundo (lida via getifaddrs).", accent: AppTheme.netTeal)

                    VStack(alignment: .leading, spacing: 7) {
                        HStack {
                            Text("Upload (Envio)")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(AppTheme.textPrimary)
                            Spacer()
                            Text(Formatters.formatMbps(snap.netUpBytesPerSec))
                                .font(.system(size: 13.5, weight: .bold).monospacedDigit())
                                .foregroundStyle(AppTheme.cpuPerf)
                        }
                        TaskManagerChart(
                            values: store.netUpHistory,
                            maxValue: upMax,
                            accent: AppTheme.cpuPerf,
                            topRightLabel: String(format: "%.0f Mbps", upMax)
                        )
                        .frame(maxHeight: .infinity)
                    }
                    .hoverHelp(id: "net-up-chart", title: "Upload (Envio)", detail: "Velocidade de saída de dados em Megabits por segundo.", accent: AppTheme.cpuPerf)
                }
                .frame(height: 260)

                MetricsStrip {
                    MetricStatItem(label: "Download", value: Formatters.formatMbps(snap.netDownBytesPerSec), valueColor: AppTheme.netTeal)
                        .hoverHelp(id: "net-stat-d", title: "Download Atual", detail: "Taxa instantânea de recebimento em Mbps (1 Byte = 8 bits).", accent: AppTheme.netTeal)
                    MetricStatItem(label: "Upload", value: Formatters.formatMbps(snap.netUpBytesPerSec), valueColor: AppTheme.cpuPerf)
                        .hoverHelp(id: "net-stat-u", title: "Upload Atual", detail: "Taxa instantânea de envio em Mbps.", accent: AppTheme.cpuPerf)
                    MetricStatItem(label: "Baixado (Sessão)", value: Formatters.formatBytes(net?.sessionDownBytes ?? 0))
                        .hoverHelp(id: "net-stat-sd", title: "Total Baixado", detail: "Volume acumulado de dados recebidos desde que o MonitorMac foi iniciado.", accent: AppTheme.netTeal)
                    MetricStatItem(label: "Enviado (Sessão)", value: Formatters.formatBytes(net?.sessionUpBytes ?? 0))
                        .hoverHelp(id: "net-stat-su", title: "Total Enviado", detail: "Volume acumulado de dados enviados desde que o MonitorMac foi iniciado.", accent: AppTheme.cpuPerf)
                    MetricStatItem(label: "Interface", value: name ?? net?.displayName ?? snap.netInterfaceName)
                        .hoverHelp(id: "net-stat-if", title: "Interface", detail: "Adaptador de rede em uso (Wi-Fi / Ethernet).", accent: AppTheme.textSecondary)
                    MetricStatItem(label: "Endereço IPv4", value: net?.ipv4Address ?? "—")
                        .hoverHelp(id: "net-stat-ip", title: "IPv4 Local", detail: "Endereço IP do seu Mac na rede local.", accent: AppTheme.textSecondary)
                }
                if !store.networks.isEmpty { list }
            }
        }
        .padding(22) }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("Conexões ativas").font(.system(size: 15, weight: .semibold)).foregroundStyle(AppTheme.textPrimary)
            ForEach(store.networks) { n in
                HStack(spacing: 11) {
                    Image(systemName: n.icon).foregroundStyle(AppTheme.netTeal).frame(width: 20)
                    VStack(alignment: .leading, spacing: 1) { Text(n.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(AppTheme.textPrimary); Text([n.id, n.ip, n.linkLabel.map { "até \($0)" }].compactMap { $0 }.joined(separator: " · ")).font(.system(size: 10.5).monospacedDigit()).foregroundStyle(AppTheme.textMuted) }
                    Spacer()
                    Label(Formatters.formatMbps(n.downBytesPerSec), systemImage: "arrow.down").foregroundStyle(AppTheme.netTeal)
                    Label(Formatters.formatMbps(n.upBytesPerSec), systemImage: "arrow.up").foregroundStyle(AppTheme.cpuPerf).frame(width: 110, alignment: .trailing)
                }.font(.system(size: 12.5, weight: .medium).monospacedDigit())
            }
        }
        .padding(16).background(AppTheme.bgCard).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(AppTheme.borderHairline, lineWidth: 1))
    }
}

/// Tela de uma rede: Wi-Fi, cabo, Thunderbolt, USB ou VPN.
struct NetUnitView: View {
    @EnvironmentObject private var store: SystemMonitorStore
    let net: NetUnit

    var body: some View {
        let h = store.unitHistory[net.id] ?? ([0, 0], [0, 0])
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .firstTextBaseline) {
                    Label(net.name, systemImage: net.icon).font(.system(size: 26, weight: .bold)).foregroundStyle(AppTheme.textPrimary)
                    Spacer()
                    Text("\(net.id) · IP \(net.ip)").font(.system(size: 13, weight: .medium).monospacedDigit()).foregroundStyle(AppTheme.textSecondary)
                }
                PairCharts(a: ("Recebendo", Formatters.formatMbps(net.downBytesPerSec), h.0, AppTheme.netTeal), b: ("Enviando", Formatters.formatMbps(net.upBytesPerSec), h.1, AppTheme.cpuPerf), unit: "Mbps", floor: 10)
                MetricsStrip {
                    MetricStatItem(label: "Velocidade da ligação", value: net.linkLabel ?? "—")
                    MetricStatItem(label: "Recebido (Sessão)", value: Formatters.formatBytes(net.sessionDownBytes))
                    MetricStatItem(label: "Enviado (Sessão)", value: Formatters.formatBytes(net.sessionUpBytes))
                    MetricStatItem(label: "Endereço IPv4", value: net.ip)
                }
                if net.kind == "thunderbolt" { Text("É a rede mais rápida entre os Macs. O Cluster MAC e o IA Cluster escolhem este caminho sozinhos.").font(.system(size: 12)).foregroundStyle(AppTheme.textSecondary) }
            }.padding(22)
        }
    }
}
