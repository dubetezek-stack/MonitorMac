import SwiftUI
import AppKit

final class WidgetInteractionView: NSView {
    weak var manager: WidgetPanelManager?

    override var mouseDownCanMoveWindow: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        let currentMode = manager?.mode ?? .desktop

        let desktopItem = NSMenuItem(
            title: "Fixar na Mesa (Estilo Apple)",
            action: #selector(selectDesktopMode),
            keyEquivalent: ""
        )
        desktopItem.target = self
        desktopItem.state = currentMode == .desktop ? .on : .off
        menu.addItem(desktopItem)

        let floatingItem = NSMenuItem(
            title: "Sempre no Topo (HUD)",
            action: #selector(selectFloatingMode),
            keyEquivalent: ""
        )
        floatingItem.target = self
        floatingItem.state = currentMode == .floating ? .on : .off
        menu.addItem(floatingItem)

        menu.addItem(.separator())

        let openItem = NSMenuItem(
            title: "Abrir MonitorMac",
            action: #selector(openMainApp),
            keyEquivalent: ""
        )
        openItem.target = self
        menu.addItem(openItem)

        menu.addItem(.separator())

        let closeItem = NSMenuItem(
            title: "Fechar Widget",
            action: #selector(closeWidget),
            keyEquivalent: ""
        )
        closeItem.target = self
        menu.addItem(closeItem)

        return menu
    }

    @objc private func selectDesktopMode() {
        Task { @MainActor [weak self] in
            self?.manager?.setMode(.desktop)
        }
    }

    @objc private func selectFloatingMode() {
        Task { @MainActor [weak self] in
            self?.manager?.setMode(.floating)
        }
    }

    @objc private func openMainApp() {
        Task { @MainActor [weak self] in
            self?.manager?.openMainApp()
        }
    }

    @objc private func closeWidget() {
        Task { @MainActor [weak self] in
            self?.manager?.closeByUser()
        }
    }
}

struct WidgetInteractionOverlay: NSViewRepresentable {
    let manager: WidgetPanelManager

    func makeNSView(context: Context) -> WidgetInteractionView {
        let view = WidgetInteractionView()
        view.manager = manager
        return view
    }

    func updateNSView(_ nsView: WidgetInteractionView, context: Context) {
        nsView.manager = manager
    }
}

struct FloatingWidgetView: View {
    @EnvironmentObject private var store: SystemMonitorStore
    @ObservedObject var manager: WidgetPanelManager

    var body: some View {
        ZStack {
            // Single clean dark rounded card — NO Liquid Glass double bezel, NO bottom gap
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color(hex: 0x15181F, alpha: 0.94))
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .stroke(Color.white.opacity(0.09), lineWidth: 1)
                )
                .allowsHitTesting(false)

            // Native AppKit layer handling left-click drag & right-click menu anywhere on the card
            WidgetInteractionOverlay(manager: manager)

            // Metrics content (non-hit-testing so dragging/right-click works on every pixel)
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "waveform.path.ecg")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(AppTheme.cpuPerf)
                    Text("MonitorMac")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Spacer()
                    if manager.mode == .floating {
                        Text("NO TOPO")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(AppTheme.cpuPerf)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(AppTheme.cpuPerf.opacity(0.16))
                            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    }
                }

                if let snap = store.snapshot {
                    hudMetricRow(
                        title: "CPU",
                        value: Formatters.formatPercent(snap.cpuTotalPercent),
                        temp: snap.cpuTempC,
                        history: store.cpuTotalHistory,
                        accent: AppTheme.cpuPerf
                    )
                    hudMetricRow(
                        title: "GPU",
                        value: Formatters.formatPercent(snap.gpuDevicePercent),
                        temp: snap.gpuTempC,
                        history: store.gpuDeviceHistory,
                        accent: AppTheme.gpuDevice
                    )
                    hudMetricRow(
                        title: "RAM",
                        value: "\(Int(snap.memoryUsedPercent.rounded()))%",
                        subtext: Formatters.formatGB(snap.memoryUsedBytes),
                        history: store.memoryHistory,
                        accent: AppTheme.memoryPurple
                    )

                    HStack(spacing: 8) {
                        if let fan = snap.fans.first {
                            HStack(spacing: 4) {
                                Image(systemName: "fanblades")
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(AppTheme.gpuRenderer)
                                Text("\(Formatters.formatInt(Int(fan.rpm.rounded()))) RPM")
                                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                                    .foregroundStyle(AppTheme.textSecondary)
                            }
                        }
                        Spacer()
                        Text("SSD \(Formatters.formatTemp(snap.ssdTempC, decimals: 0))")
                            .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(AppTheme.temperatureColor(snap.ssdTempC))
                    }
                    .padding(.top, 1)
                } else {
                    HStack {
                        Spacer()
                        ProgressView()
                            .controlSize(.small)
                            .padding(.vertical, 24)
                        Spacer()
                    }
                }
            }
            .padding(16)
            .allowsHitTesting(false)
        }
        .frame(width: 264)
        .fixedSize(horizontal: true, vertical: true)
        .preferredColorScheme(.dark)
    }

    private func hudMetricRow(
        title: String,
        value: String,
        temp: Double? = nil,
        subtext: String? = nil,
        history: [Double],
        accent: Color
    ) -> some View {
        HStack(spacing: 9) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(AppTheme.textSecondary)
                Text(value)
                    .font(.system(size: 14, weight: .bold).monospacedDigit())
                    .foregroundStyle(accent)
            }
            .frame(width: 44, alignment: .leading)

            SparklineView(values: Array(history.suffix(30)), maxValue: 100, accent: accent)
                .frame(height: 28)

            Group {
                if let t = temp {
                    Text(Formatters.formatTemp(t, decimals: 0))
                        .foregroundStyle(AppTheme.temperatureColor(t))
                } else if let s = subtext {
                    Text(s)
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }
            .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
            .frame(width: 48, alignment: .trailing)
        }
    }
}
