import SwiftUI
import AppKit

enum WidgetLayerMode: String {
    case desktop
    case floating
}

private enum WidgetDefaults {
    static let originXKey = "MonitorMac.WidgetOriginX"
    static let originYKey = "MonitorMac.WidgetOriginY"
    static let modeKey = "MonitorMac.WidgetMode"
}

final class DraggableGlassView: NSVisualEffectView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configure()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configure()
    }

    private func configure() {
        material = .hudWindow
        blendingMode = .behindWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = 22
        if #available(macOS 10.15, *) {
            layer?.cornerCurve = .continuous
        }
        layer?.masksToBounds = true
    }

    override var mouseDownCanMoveWindow: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }
}

struct FloatingWindowConfigurator: NSViewRepresentable {
    let mode: WidgetLayerMode

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> DraggableGlassView {
        let view = DraggableGlassView()
        DispatchQueue.main.async { [weak view] in
            guard let view, let window = view.window else { return }
            context.coordinator.configure(window: window, mode: mode)
        }
        return view
    }

    func updateNSView(_ nsView: DraggableGlassView, context: Context) {
        DispatchQueue.main.async { [weak nsView] in
            guard let nsView, let window = nsView.window else { return }
            context.coordinator.applyMode(mode, to: window)
            if !context.coordinator.hasPositioned {
                context.coordinator.configure(window: window, mode: mode)
            }
        }
    }

    final class Coordinator: NSObject {
        var hasPositioned = false
        private weak var observedWindow: NSWindow?
        private var moveObserver: NSObjectProtocol?

        deinit {
            if let moveObserver {
                NotificationCenter.default.removeObserver(moveObserver)
            }
        }

        func configure(window: NSWindow, mode: WidgetLayerMode) {
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = true
            window.isMovable = true
            window.isMovableByWindowBackground = true
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.standardWindowButton(.miniaturizeButton)?.isHidden = true
            window.standardWindowButton(.zoomButton)?.isHidden = true
            window.standardWindowButton(.closeButton)?.isHidden = true
            window.styleMask.insert(.fullSizeContentView)

            applyMode(mode, to: window)

            if !hasPositioned {
                positionWindow(window)
                hasPositioned = true
            }

            if observedWindow !== window {
                if let moveObserver {
                    NotificationCenter.default.removeObserver(moveObserver)
                }
                observedWindow = window
                moveObserver = NotificationCenter.default.addObserver(
                    forName: NSWindow.didMoveNotification,
                    object: window,
                    queue: .main
                ) { [weak self, weak window] _ in
                    guard let self, self.hasPositioned, let window else { return }
                    let defaults = UserDefaults.standard
                    defaults.set(Double(window.frame.origin.x), forKey: WidgetDefaults.originXKey)
                    defaults.set(Double(window.frame.origin.y), forKey: WidgetDefaults.originYKey)
                }
            }
        }

        func applyMode(_ mode: WidgetLayerMode, to window: NSWindow) {
            switch mode {
            case .desktop:
                let desktopLevel = Int(CGWindowLevelForKey(.desktopIconWindow)) + 1
                window.level = NSWindow.Level(rawValue: desktopLevel)
                window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
            case .floating:
                window.level = .floating
                window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            }
        }

        private func positionWindow(_ window: NSWindow) {
            let defaults = UserDefaults.standard
            let winSize = window.frame.size
            let width = max(winSize.width, 260)
            let height = max(winSize.height, 196)

            if defaults.object(forKey: WidgetDefaults.originXKey) != nil,
               defaults.object(forKey: WidgetDefaults.originYKey) != nil {
                let savedX = defaults.double(forKey: WidgetDefaults.originXKey)
                let savedY = defaults.double(forKey: WidgetDefaults.originYKey)
                let savedRect = NSRect(x: savedX, y: savedY, width: width, height: height)
                let isVisible = NSScreen.screens.contains { $0.visibleFrame.intersects(savedRect) }
                if isVisible {
                    window.setFrameOrigin(NSPoint(x: savedX, y: savedY))
                    return
                }
            }

            // Default Apple-style placement: top-right corner of the primary screen
            if let screen = NSScreen.main ?? NSScreen.screens.first {
                let vf = screen.visibleFrame
                let targetX = vf.maxX - width - 24
                let targetY = vf.maxY - height - 24
                window.setFrameOrigin(NSPoint(x: targetX, y: targetY))
                defaults.set(Double(targetX), forKey: WidgetDefaults.originXKey)
                defaults.set(Double(targetY), forKey: WidgetDefaults.originYKey)
            }
        }
    }
}

struct FloatingWidgetView: View {
    @EnvironmentObject private var store: SystemMonitorStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openWindow) private var openWindow
    @AppStorage(WidgetDefaults.modeKey) private var modeRaw: String = WidgetLayerMode.desktop.rawValue
    @State private var isHovering = false

    private var currentMode: WidgetLayerMode {
        WidgetLayerMode(rawValue: modeRaw) ?? .desktop
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            // Native frosted glass draggable background
            FloatingWindowConfigurator(mode: currentMode)
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))

            // Subtle dark Apple widget tint
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Color(hex: 0x101318, alpha: 0.55))
                .allowsHitTesting(false)

            // Metrics content (allowsHitTesting false so dragging ANY pixel moves the widget)
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "waveform.path.ecg")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(AppTheme.cpuPerf)
                    Text("MonitorMac")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    if currentMode == .floating {
                        Text("HUD")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(AppTheme.cpuPerf)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(AppTheme.cpuPerf.opacity(0.18))
                            .clipShape(RoundedRectangle(cornerRadius: 3))
                    }
                    Spacer()
                }
                .padding(.bottom, 1)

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
                                Text("\(Int(fan.rpm.rounded())) RPM")
                                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                                    .foregroundStyle(AppTheme.textSecondary)
                            }
                        }
                        Spacer()
                        Text("SSD \(Formatters.formatTemp(snap.ssdTempC, decimals: 0))")
                            .font(.system(size: 10, weight: .medium).monospacedDigit())
                            .foregroundStyle(AppTheme.temperatureColor(snap.ssdTempC))
                    }
                    .padding(.top, 2)
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 26)
                }
            }
            .padding(16)
            .allowsHitTesting(false)

            // Hover-only Apple-style pill controls
            if isHovering {
                HStack(spacing: 4) {
                    Button {
                        modeRaw = (currentMode == .desktop ? WidgetLayerMode.floating : .desktop).rawValue
                    } label: {
                        Image(systemName: currentMode == .floating ? "pin.fill" : "pin")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(currentMode == .floating ? AppTheme.cpuPerf : AppTheme.textSecondary)
                            .frame(width: 22, height: 22)
                            .background(Color.white.opacity(0.08))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help(currentMode == .floating ? "Fixar na Mesa (estilo Apple)" : "Manter Sempre no Topo")

                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(AppTheme.textSecondary)
                            .frame(width: 22, height: 22)
                            .background(Color.white.opacity(0.08))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help("Fechar Widget")
                }
                .padding(10)
                .transition(.opacity.animation(.easeInOut(duration: 0.16)))
            }

            // Crisp hairline outer rim
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(Color.white.opacity(0.14), lineWidth: 1)
                .allowsHitTesting(false)
        }
        .frame(width: 260)
        .fixedSize(horizontal: true, vertical: true)
        .ignoresSafeArea()
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.16)) {
                isHovering = hovering
            }
        }
        .contextMenu {
            Button {
                modeRaw = WidgetLayerMode.desktop.rawValue
            } label: {
                if currentMode == .desktop {
                    Label("Fixar na Mesa (Estilo Apple)", systemImage: "checkmark")
                } else {
                    Text("Fixar na Mesa (Estilo Apple)")
                }
            }
            Button {
                modeRaw = WidgetLayerMode.floating.rawValue
            } label: {
                if currentMode == .floating {
                    Label("Sempre no Topo (HUD)", systemImage: "checkmark")
                } else {
                    Text("Sempre no Topo (HUD)")
                }
            }
            Divider()
            Button("Abrir MonitorMac") {
                NSApp.activate(ignoringOtherApps: true)
                openWindow(id: "main")
            }
            Button("Fechar Widget") {
                dismiss()
            }
        }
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
        HStack(spacing: 8) {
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
