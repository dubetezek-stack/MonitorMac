import SwiftUI
import AppKit

/// O que aparece na barra de menus. Cada troca faz o macOS redesenhar o item em todas as telas: só muda com texto novo, e no máximo a cada 3 segundos.
@MainActor
final class MenuBarText: ObservableObject {
    static let shared = MenuBarText()
    @Published private(set) var text = "MonitorMac"
    private var last = Date.distantPast
    func show(_ s: TelemetrySnapshot) {
        let t = "CPU \(Int(s.cpuTotalPercent.rounded()))%\(s.cpuTempC.map { " \(Int($0.rounded()))°" } ?? "")"
        guard t != text, Date().timeIntervalSince(last) > 2.8 else { return }; last = Date(); text = t
    }
}

struct MenuBarLabelView: View {
    @ObservedObject private var bar = MenuBarText.shared

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "waveform.path.ecg")
                .font(.system(size: 11, weight: .semibold))
            Text(bar.text).font(.system(size: 11.5, weight: .medium).monospacedDigit())
        }
    }
}

struct MenuBarPopoverView: View {
    @EnvironmentObject private var store: SystemMonitorStore
    @ObservedObject private var widgetManager = WidgetPanelManager.shared
    @ObservedObject private var remoteServer = RemoteTelemetryServer.shared
    @ObservedObject private var updateManager = UpdateManager.shared
    @ObservedObject private var fanControl = FanControlManager.shared
    @ObservedObject private var launchAtLogin = LaunchAtLoginManager.shared
    @ObservedObject private var dockIcon = DockIconManager.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 7) {
                Text("MonitorMac")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(AppTheme.textPrimary)
                Text("v\(updateManager.currentVersion)")
                    .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(AppTheme.cpuPerf)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(AppTheme.cpuPerf.opacity(0.14))
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                Spacer()
                if let snap = store.snapshot {
                    Text(snap.chipName)
                        .font(.system(size: 10.5))
                        .foregroundStyle(AppTheme.textMuted)
                }
            }

            if let snap = store.snapshot {
                VStack(spacing: 8) {
                    popoverBar(
                        label: "CPU · \(Formatters.formatClockMHz(snap.cpuTier0ClockMHz))",
                        value: Formatters.formatPercent(snap.cpuTotalPercent),
                        extra: Formatters.formatTemp(snap.cpuTempC, decimals: 0),
                        progress: snap.cpuTotalPercent / 100.0,
                        accent: AppTheme.cpuPerf
                    )
                    popoverBar(
                        label: "GPU · \(Formatters.formatClockMHz(snap.gpuClockMHz))",
                        value: Formatters.formatPercent(snap.gpuDevicePercent),
                        extra: Formatters.formatTemp(snap.gpuTempC, decimals: 0),
                        progress: snap.gpuDevicePercent / 100.0,
                        accent: AppTheme.gpuDevice
                    )
                    popoverBar(
                        label: "Memória",
                        value: Formatters.formatGB(snap.memoryUsedBytes),
                        extra: Formatters.formatPercent(snap.memoryUsedPercent),
                        progress: snap.memoryUsedPercent / 100.0,
                        accent: AppTheme.memoryPurple
                    )
                    if let b = snap.battery { popoverBar(label: "Bateria", value: "\(b.percent)%", extra: b.text, progress: Double(b.percent) / 100, accent: BatteryTag.color(b)) }
                }

                HStack(spacing: 8) {
                    miniPill(title: "Energia", value: Formatters.formatWatts(snap.systemPowerW), color: AppTheme.powerGold)
                    miniPill(title: "GPU W", value: Formatters.formatWatts(snap.gpuPowerW), color: AppTheme.gpuDevice)
                    if let f = snap.fans.first {
                        miniPill(title: "Fan 1", value: "\(Int(f.rpm.rounded()))", color: AppTheme.gpuRenderer)
                    }
                }

                HStack {
                    if fanControl.isEnabled && fanControl.mode != .auto {
                        Label("Fan: \(fanControl.mode.title)", systemImage: "fanblades")
                            .foregroundStyle(AppTheme.gpuRenderer)
                    } else {
                        Label(Formatters.formatSpeedMBs(snap.diskReadBytesPerSec + snap.diskWriteBytesPerSec), systemImage: "internaldrive")
                    }
                    Spacer()
                    if remoteServer.isRunning {
                        Label("Remoto ON", systemImage: "network")
                            .foregroundStyle(AppTheme.netTeal)
                    } else {
                        Label(Formatters.formatMbps(snap.netDownBytesPerSec + snap.netUpBytesPerSec), systemImage: "wifi")
                    }
                }
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(AppTheme.textSecondary)
            } else {
                ProgressView("Carregando...")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }

            Button { ChatPanel.shared.show() } label: { Label("Abrir o IA Chat em uma janela", systemImage: "bubble.left.and.text.bubble.right").frame(maxWidth: .infinity) }

            Rectangle().fill(AppTheme.borderHairline).frame(height: 1)

            VStack(spacing: 6) {
                HStack {
                    Toggle(isOn: Binding(
                        get: { launchAtLogin.isEnabled },
                        set: { newValue in
                            launchAtLogin.setEnabled(newValue)
                        }
                    )) {
                        Text("Iniciar com o macOS")
                            .font(.system(size: 11.5))
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                    .toggleStyle(.switch)
                    .controlSize(.mini)

                    Spacer()

                    Button {
                        updateManager.checkForUpdates(silent: false)
                    } label: {
                        Text("v\(updateManager.currentVersion)")
                            .font(.system(size: 10.5).monospacedDigit())
                            .foregroundStyle(AppTheme.textMuted)
                    }
                    .buttonStyle(.plain)
                }

                HStack {
                    Toggle(isOn: $dockIcon.isEnabled) {
                        Text("Ícone ao vivo na Dock")
                            .font(.system(size: 11.5))
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    Spacer()
                }

                HStack {
                    Toggle(isOn: $updateManager.automatic) {
                        Text("Atualizar sozinho")
                            .font(.system(size: 11.5))
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .help("Baixa a versão nova do GitHub e instala quando o Mac não estiver ocupado")
                    Spacer()
                }
            }

            HStack(spacing: 8) {
                Button("Abrir Painel") {
                    AppDelegate.shared?.reopenMainWindow()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Button(widgetManager.isVisible ? "Widget Ativo" : "Abrir Widget") {
                    widgetManager.show()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer()

                Button("Encerrar Tudo") {
                    AppDelegate.shared?.quitEverything()
                }
                .buttonStyle(.plain)
                .font(.system(size: 11))
                .foregroundStyle(AppTheme.textMuted)
            }
        }
        .padding(14)
        .frame(width: 304)
        .background(AppTheme.bgCanvas)
        .preferredColorScheme(.dark)
    }

    private func popoverBar(label: String, value: String, extra: String, progress: Double, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label)
                    .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(AppTheme.textSecondary)
                    .lineLimit(1)
                Spacer()
                Text(extra)
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(AppTheme.textMuted)
                Text(value)
                    .font(.system(size: 12, weight: .bold).monospacedDigit())
                    .foregroundStyle(accent)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3).fill(AppTheme.bgChart)
                    RoundedRectangle(cornerRadius: 3).fill(accent)
                        .frame(width: max(0, geo.size.width * min(max(progress, 0), 1)))
                }
            }
            .frame(height: 6)
        }
    }

    private func miniPill(title: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 9.5))
                .foregroundStyle(AppTheme.textMuted)
            Text(value)
                .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(color)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(AppTheme.bgCard)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}
