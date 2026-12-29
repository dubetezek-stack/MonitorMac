import SwiftUI

struct NetworkDetailView: View {
    @EnvironmentObject private var store: SystemMonitorStore

    var body: some View {
        let snap = store.snapshot
        let net = store.netDetail

        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 12) {
                Text("Rede")
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(AppTheme.textPrimary)

                Spacer()

                if let net {
                    Text("\(net.displayName) (\(net.interfaceName)) · IP \(net.ipv4Address)")
                        .font(.system(size: 13, weight: .medium).monospacedDigit())
                        .foregroundStyle(AppTheme.textSecondary)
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
                }
                .frame(maxHeight: .infinity)

                MetricsStrip {
                    MetricStatItem(label: "Download", value: Formatters.formatMbps(snap.netDownBytesPerSec), valueColor: AppTheme.netTeal)
                    MetricStatItem(label: "Upload", value: Formatters.formatMbps(snap.netUpBytesPerSec), valueColor: AppTheme.cpuPerf)
                    MetricStatItem(label: "Baixado (Sessão)", value: Formatters.formatBytes(net?.sessionDownBytes ?? 0))
                    MetricStatItem(label: "Enviado (Sessão)", value: Formatters.formatBytes(net?.sessionUpBytes ?? 0))
                    MetricStatItem(label: "Interface", value: net?.displayName ?? snap.netInterfaceName)
                    MetricStatItem(label: "Endereço IPv4", value: net?.ipv4Address ?? "—")
                }
            }
        }
        .padding(22)
    }
}
