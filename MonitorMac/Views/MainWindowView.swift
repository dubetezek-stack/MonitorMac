import SwiftUI
import AppKit

private struct MainWindowConfigurator: NSViewRepresentable {
    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { [weak view] in
            guard let window = view?.window else { return }
            context.coordinator.attach(to: window)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { [weak nsView] in
            guard let window = nsView?.window else { return }
            context.coordinator.attach(to: window)
        }
    }

    final class Coordinator {
        private weak var attachedWindow: NSWindow?
        private var eventMonitor: Any?
        private var lastDownEvent: NSEvent?
        private var lastDownLocation: NSPoint = .zero

        deinit {
            if let eventMonitor {
                NSEvent.removeMonitor(eventMonitor)
            }
        }

        func attach(to window: NSWindow) {
            window.isMovable = true
            window.isMovableByWindowBackground = false // senão, arrastar uma barra ou selecionar um texto leva a janela junto

            guard attachedWindow !== window else { return }
            attachedWindow = window

            if let eventMonitor {
                NSEvent.removeMonitor(eventMonitor)
            }

            eventMonitor = NSEvent.addLocalMonitorForEvents(
                matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]
            ) { [weak self, weak window] event in
                guard let self, let window, event.window === window else {
                    return event
                }

                switch event.type {
                case .leftMouseDown:
                    self.lastDownEvent = nil
                    guard event.clickCount == 1 else { return event }

                    let loc = event.locationInWindow
                    let size = window.frame.size
                    let edge: CGFloat = 8
                    guard loc.x >= edge, loc.x <= size.width - edge, loc.y <= size.height - edge, loc.y >= size.height - Self.top else {
                        return event
                    }

                    if let hitView = window.contentView?.hitTest(loc) {
                        if Self.isInteractiveAppKitView(hitView) {
                            return event
                        }
                    }

                    self.lastDownEvent = event
                    self.lastDownLocation = loc
                    return event

                case .leftMouseDragged:
                    guard let downEvent = self.lastDownEvent else { return event }
                    if window.firstResponder is NSTextView {
                        self.lastDownEvent = nil
                        return event
                    }
                    let loc = event.locationInWindow
                    let dx = loc.x - self.lastDownLocation.x
                    let dy = loc.y - self.lastDownLocation.y
                    if (dx * dx + dy * dy) >= 16.0 { // >= 4pt drag threshold
                        self.lastDownEvent = nil
                        window.performDrag(with: downEvent)
                        return nil
                    }
                    return event

                case .leftMouseUp:
                    self.lastDownEvent = nil
                    return event

                default:
                    return event
                }
            }
        }

        /// Só a faixa do alto move a janela, como nos outros apps.
        static let top: CGFloat = 48

        private static func isInteractiveAppKitView(_ view: NSView) -> Bool {
            var current: NSView? = view
            while let v = current {
                if v is NSTextView || v is NSTextField || v is NSScroller || v is NSControl {
                    return true
                }
                current = v.superview
            }
            return false
        }
    }
}

enum MainSection: String, CaseIterable {
    case desempenho = "Desempenho"
    case processos = "Processos"
    case cluster = "Cluster MAC"
    case ia = "IA Chat"
    case iaCluster = "IA Config"

    var icon: String {
        switch self { case .desempenho: return "waveform.path.ecg"; case .processos: return "list.bullet"; case .cluster: return "square.stack.3d.up"; case .ia: return "bubble.left.and.text.bubble.right"; case .iaCluster: return "point.3.connected.trianglepath.dotted" }
    }
    var help: String {
        switch self {
        case .desempenho: return "Mostra os gráficos em tempo real de CPU, GPU, Memória, Temperatura, Discos e Redes."
        case .processos: return "Lista todos os processos abertos no macOS com uso de CPU, RAM e threads."
        case .cluster: return "Divide Blender, vídeos, fotos, transcrição e IA em textos entre os seus Macs e junta tudo em uma pasta só."
        case .ia: return "Converse com um modelo de IA que roda nos seus Macs, sem internet."
        case .iaCluster: return "Escolha os Macs, a memória de cada um e o modelo, e baixe modelos novos."
        }
    }
}

enum PerformanceTab: String, CaseIterable, Identifiable {
    case cpu
    case gpu
    case memory
    case pressure
    case thermal
    case disk
    case network

    var id: String { rawValue }
}

private struct SidebarTabButton: View {
    let title: String
    let subtitle: String
    let values: [Double]
    let maxValue: Double
    let minValue: Double
    let accent: Color
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        Button(action: action) {
            HStack(spacing: 9) {
                SparklineView(values: values, maxValue: maxValue, minValue: minValue, accent: accent)
                    .frame(width: 48, height: 34)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 10.5).monospacedDigit())
                        .foregroundStyle(AppTheme.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 9)
            .padding(.vertical, 8)
            .background(
                shape.fill(
                    isSelected
                        ? accent.opacity(0.14)
                        : (isHovered ? Color.white.opacity(0.05) : Color.white.opacity(0.001))
                )
            )
            .overlay(alignment: .leading) {
                if isSelected {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(accent)
                        .frame(width: 3, height: 34)
                        .padding(.leading, 1)
                }
            }
            .overlay(
                shape.stroke(
                    isSelected ? accent.opacity(0.35) : (isHovered ? AppTheme.borderHairline : Color.clear),
                    lineWidth: 1
                )
            )
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

struct MainWindowView: View {
    @EnvironmentObject private var store: SystemMonitorStore
    @ObservedObject private var widgetManager = WidgetPanelManager.shared
    @ObservedObject private var remoteServer = RemoteTelemetryServer.shared
    @ObservedObject private var remoteBrowser = RemoteMacBrowser.shared
    @ObservedObject private var updateManager = UpdateManager.shared
    @ObservedObject private var launchAtLogin = LaunchAtLoginManager.shared
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss
    @StateObject private var hoverHelp = HoverHelpStore()
    @State private var section: MainSection = .desempenho
    @State private var selectedTab: PerformanceTab = .cpu
    /// Disco ou rede extra aberto (disk4, en8). Vale mais que selectedTab.
    @State private var selectedUnit: String?
    @State private var showRemoteSettings = false

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle()
                .fill(AppTheme.borderHairline)
                .frame(width: 1)
                .ignoresSafeArea(.all, edges: .top)
            detailArea
        }
        .background(AppTheme.bgCanvas)
        .background(MainWindowConfigurator())
        .environmentObject(hoverHelp)
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showRemoteSettings) {
            RemoteSettingsView()
        }
        .onAppear {
            if !store.isRemote {
                store.setMainWindowVisible(true)
                store.setProcessesSectionVisible(section == .processos)
            }
        }
        .onChange(of: chatPanel.pending, initial: true) { if !store.isRemote, chatPanel.pending != nil { section = .iaCluster; chatPanel.pending = nil } }
        .onChange(of: section) { _, newSection in
            if !store.isRemote {
                store.setProcessesSectionVisible(newSection == .processos)
            }
        }
    }

    @ObservedObject private var chatPanel = ChatPanel.shared
    init(section: MainSection = .desempenho, unit: String? = nil, tab: PerformanceTab = .cpu) { _section = State(initialValue: section); _selectedUnit = State(initialValue: unit); _selectedTab = State(initialValue: tab) }

    private var extraDisks: [DiskUnit] { let main = store.disks.first(where: \.isInternal)?.id ?? store.disks.first?.id; return store.disks.filter { $0.id != main } }

    private var navigation: some View {
        let items = MainSection.allCases.filter { !store.isRemote || $0 == .desempenho || $0 == .processos }
        return VStack(spacing: 3) {
            HStack(spacing: 3) { ForEach(items.prefix(2), id: \.self) { navButton($0) } }
            if items.count > 2 { HStack(spacing: 3) { ForEach(items.dropFirst(2), id: \.self) { navButton($0) } } }
        }
        .padding(3)
        .background(Color(hex: 0x14161B))
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(AppTheme.borderHairline, lineWidth: 1))
        .padding(.top, 2)
    }

    private func navButton(_ item: MainSection) -> some View {
        Button { section = item } label: {
            VStack(spacing: 3) {
                Image(systemName: item.icon).font(.system(size: 13, weight: .medium)).frame(height: 15).foregroundStyle(section == item ? AppTheme.cpuPerf : AppTheme.textMuted)
                Text(item.rawValue).font(.system(size: 11, weight: section == item ? .semibold : .medium)).foregroundStyle(section == item ? AppTheme.textPrimary : AppTheme.textSecondary).lineLimit(1).fixedSize()
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(section == item ? Color(hex: 0x2B303A) : Color.white.opacity(0.001))
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .hoverHelp(id: "nav-\(item.rawValue)", title: item.rawValue, detail: item.help, accent: AppTheme.cpuPerf)
    }

    private func unitCard(_ id: String, title: String, subtitle: String, floor: Double, accent: Color, help: String) -> some View {
        let h = store.unitHistory[id], v = h.map { zip($0.a, $0.b).map { $0 + $1 } } ?? []
        return SidebarTabButton(title: title, subtitle: subtitle, values: v, maxValue: max(v.max() ?? floor, floor), minValue: 0, accent: accent, isSelected: selectedUnit == id) { selectedUnit = id }
            .hoverHelp(id: "sidebar-unit-\(id)", title: title, detail: help, accent: accent)
    }

    private var pressureCard: some View {
        let pct = store.snapshot.map { $0.memoryPressurePercent ?? $0.memoryUsedPercent } ?? 0, level = store.snapshot?.memoryPressureLevel ?? 1, c = AppTheme.pressureColor(level)
        return SidebarTabButton(title: "Pressão de memória", subtitle: "\(Int(pct.rounded()))% · \(level >= 4 ? "Crítica" : level == 2 ? "Atenção" : "Normal")", values: store.memoryPressureHistory.map(\.percent), maxValue: 100, minValue: 0, accent: c, isSelected: selectedUnit == nil && selectedTab == .pressure) { selectedTab = .pressure; selectedUnit = nil }
            .hoverHelp(id: "sidebar-pressure", title: "Pressão de memória", detail: "O quanto o macOS está apertado de memória. Verde é folga, amarelo é atenção e vermelho pede fechar programas.", accent: c)
    }

    private var sidebar: some View {
        let remoteKind = (store.remoteDeviceKind ?? store.remoteTarget?.deviceKind)?.lowercased()
        let isRemoteIOS = (remoteKind == "iphone" || remoteKind == "ipad")
        let remoteModel = store.remoteDeviceModel ?? store.remoteTarget?.deviceModel
        let appBuild = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        let remoteVer = store.remoteAppVersion ?? store.remoteTarget?.appVersion
        let badgeText: String = store.isRemote
            ? (remoteVer.map { "v\($0)" } ?? "Remoto")
            : "v\(updateManager.currentVersion)"
        let badgeColor: Color = store.isRemote ? AppTheme.netTeal : AppTheme.cpuPerf
        let brandIcon: String = isRemoteIOS ? (remoteKind == "ipad" ? "ipad" : "iphone") : "waveform.path.ecg"
        let brandTitle: String = isRemoteIOS ? "iPhone Monitor" : "MonitorMac"
        let brandHelpTitle: String = store.isRemote
            ? "\(brandTitle) Remoto \(remoteVer.map { "v\($0)" } ?? "")".trimmingCharacters(in: .whitespaces)
            : "MonitorMac v\(updateManager.currentVersion)"
        let brandHelpDetail: String = store.isRemote
            ? "\(remoteModel.map { "\($0) · " } ?? "")\(store.snapshot?.chipName ?? "Apple Silicon") · \(store.snapshot?.osVersion ?? (isRemoteIOS ? "iOS" : "macOS")) · Local: v\(updateManager.currentVersion)"
            : "Build \(appBuild) · \(store.snapshot?.chipName ?? "Apple Silicon") · \(store.snapshot?.osVersion ?? "macOS")"
        return VStack(spacing: 11) {
            // Brand header + visible version badge (remote version when connected to another Mac or iPhone)
            HStack(spacing: 5) {
                Image(systemName: brandIcon)
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(badgeColor)
                Text(brandTitle)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1).minimumScaleFactor(0.75).layoutPriority(1)
                Spacer(minLength: 0)
                if let b = store.snapshot?.battery { BatteryTag(b: b, size: 10.5).fixedSize().help("Bateria: \(b.text)") }
                Text(badgeText).fixedSize()
                    .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(badgeColor)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(badgeColor.opacity(0.14))
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .stroke(badgeColor.opacity(0.32), lineWidth: 0.8)
                    )
            }
            .padding(.horizontal, 4)
            .padding(.top, 2)
            .hoverHelp(
                id: "sidebar-brand-version",
                title: brandHelpTitle,
                detail: brandHelpDetail,
                accent: badgeColor
            )

            navigation

            if section == .desempenho {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 6) {
                        sidebarCard(
                            tab: .cpu,
                            title: "CPU",
                            subtitle: cpuSubtitle,
                            values: store.cpuTotalHistory,
                            maxValue: 100,
                            accent: AppTheme.cpuPerf,
                            helpDetail: "Processamento central em tempo real, dividido por núcleo individual e temperatura do die."
                        )
                        sidebarCard(
                            tab: .gpu,
                            title: "GPU",
                            subtitle: gpuSubtitle,
                            values: store.gpuDeviceHistory,
                            maxValue: 100,
                            accent: AppTheme.gpuDevice,
                            helpDetail: "Uso dos motores gráficos (Device, Renderer e Tiler), memória unificada e temperatura da GPU."
                        )
                        sidebarCard(
                            tab: .memory,
                            title: "Memória",
                            subtitle: memorySubtitle,
                            values: store.memoryHistory,
                            maxValue: 100,
                            accent: AppTheme.memoryPurple,
                            helpDetail: "Memória RAM unificada compartilhada entre CPU e GPU: Apps + Sistema (Wired) + Comprimida."
                        )
                        pressureCard
                        sidebarCard(
                            tab: .thermal,
                            title: "Energia & Temp.",
                            subtitle: thermalSubtitle,
                            values: store.cpuTempHistory,
                            maxValue: 105,
                            minValue: 25,
                            accent: AppTheme.thermalOrange,
                            helpDetail: "Temperaturas (CPU, GPU, SoC, SSD, Bateria), potência em Watts, clocks e rotação das ventoinhas."
                        )
                        sidebarCard(
                            tab: .disk,
                            title: "Disco (SSD)",
                            subtitle: diskSubtitle,
                            values: diskCombinedHistory,
                            maxValue: max(diskCombinedHistory.max() ?? 100, 100),
                            accent: AppTheme.diskAmber,
                            helpDetail: "Taxa de leitura/gravação, IOPS, espaço livre e temperatura do SSD NVMe."
                        )
                        ForEach(extraDisks) { d in
                            unitCard(d.id, title: d.title, subtitle: "\(d.bus) · \(Formatters.formatSpeedMBs(d.readBytesPerSec + d.writeBytesPerSec))", floor: 20, accent: AppTheme.diskAmber, help: "\(d.name), \(Formatters.gb(Int64(d.bytes))). Clique para ver partições, espaço e velocidade.")
                        }
                        sidebarCard(
                            tab: .network,
                            title: store.networks.count > 1 ? "Rede (total)" : "Rede",
                            subtitle: netSubtitle,
                            values: netCombinedHistory,
                            maxValue: max(netCombinedHistory.max() ?? 50, 20),
                            accent: AppTheme.netTeal,
                            helpDetail: "Tráfego de download e upload em Mbps somando Wi-Fi, cabo e USB."
                        )
                        if store.networks.count > 1 {
                            ForEach(store.networks) { n in
                                unitCard(n.id, title: n.name, subtitle: "\(n.ip) · \(Formatters.formatMbps(n.downBytesPerSec + n.upBytesPerSec))", floor: 20, accent: AppTheme.netTeal, help: "\(n.name) (\(n.id))\(n.linkLabel.map { ", ligação de \($0)" } ?? ""). Clique para ver os gráficos.")
                            }
                        }
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Resumo Rápido")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(AppTheme.textMuted)
                        .textCase(.uppercase)
                        .padding(.horizontal, 6)
                        .padding(.top, 4)

                    if let snap = store.snapshot {
                        quickMiniRow(label: "Processos", value: Formatters.formatInt(snap.processCount), accent: AppTheme.cpuPerf)
                        quickMiniRow(label: "Threads", value: Formatters.formatInt(snap.threadCount), accent: AppTheme.cpuPerf)
                        quickMiniRow(label: "CPU Total", value: Formatters.formatPercent(snap.cpuTotalPercent), accent: AppTheme.cpuPerf)
                        quickMiniRow(label: "Memória", value: Formatters.formatPercent(snap.memoryUsedPercent), accent: AppTheme.memoryPurple)
                        quickMiniRow(label: "Pressão de memória", value: Formatters.formatPercent(snap.memoryPressurePercent ?? snap.memoryUsedPercent), accent: AppTheme.pressureColor(snap.memoryPressureLevel))
                        quickMiniRow(label: "Temp. CPU", value: Formatters.formatTemp(snap.cpuTempC, decimals: 0), accent: AppTheme.temperatureColor(snap.cpuTempC))
                        quickMiniRow(label: "Temp. GPU", value: Formatters.formatTemp(snap.gpuTempC, decimals: 0), accent: AppTheme.temperatureColor(snap.gpuTempC))
                    }
                    Spacer()
                }
            }

            Spacer(minLength: 0)

            // Discovered LAN Macs (local window only)
            if !store.isRemote && !remoteBrowser.discoveredMacs.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text("REDE LOCAL")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(AppTheme.textMuted)
                        .tracking(0.7)
                        .padding(.horizontal, 4)

                    ForEach(remoteBrowser.discoveredMacs.prefix(4)) { mac in
                        let kind = mac.deviceKind?.lowercased()
                        let isIOS = (kind == "iphone" || kind == "ipad")
                        let iconName = kind == "iphone" ? "iphone" : (kind == "ipad" ? "ipad" : "desktopcomputer")
                        let appLabel = isIOS ? "iPhone Monitor" : "MonitorMac"
                        let detailModel = mac.deviceModel.map { "\($0) · " } ?? ""
                        Button {
                            openWindow(id: "remote-monitor", value: mac)
                        } label: {
                            HStack(spacing: 6) {
                                Circle().fill(AppTheme.netTeal).frame(width: 6, height: 6)
                                Image(systemName: iconName)
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(AppTheme.netTeal)
                                Text(mac.displayName)
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(AppTheme.textPrimary)
                                    .lineLimit(1)
                                Spacer()
                                if let ver = mac.appVersion, !ver.isEmpty {
                                    Text("v\(ver)")
                                        .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                                        .foregroundStyle(AppTheme.textMuted)
                                }
                                Image(systemName: "arrow.up.right.square")
                                    .font(.system(size: 10))
                                    .foregroundStyle(AppTheme.textMuted)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(AppTheme.netTeal.opacity(0.10))
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .hoverHelp(
                            id: "lan-mac-\(mac.id)",
                            title: mac.appVersion.map { "\(mac.displayName) · \(appLabel) v\($0)" } ?? "\(mac.displayName) · \(appLabel)",
                            detail: "\(detailModel)\(mac.chipName) — Clique para monitorar ao vivo (\(mac.host):\(String(mac.port))).",
                            accent: AppTheme.netTeal
                        )
                    }
                }
            }

            // Footer controls
            VStack(spacing: 7) {
                Rectangle()
                    .fill(AppTheme.borderHairline)
                    .frame(height: 1)

                if !store.isRemote {
                    Button {
                        showRemoteSettings = true
                    } label: {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(remoteServer.isRunning ? AppTheme.netTeal : AppTheme.textMuted)
                                .frame(width: 7, height: 7)
                            Text(remoteServer.isRunning ? "Remoto (Ativo)" : "Acesso Remoto")
                                .font(.system(size: 12, weight: .medium))
                            Spacer()
                            Image(systemName: "network")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(remoteServer.isRunning ? AppTheme.netTeal : AppTheme.textMuted)
                        }
                        .foregroundStyle(AppTheme.textPrimary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6.5)
                        .background(Color(hex: 0x232730))
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .stroke(remoteServer.isRunning ? AppTheme.netTeal.opacity(0.35) : AppTheme.borderHairline, lineWidth: 1)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .hoverHelp(
                        id: "sidebar-remote-btn",
                        title: "Acesso Remoto na Rede Local",
                        detail: "Compartilha este Mac na rede local (Bonjour + HTTP/JSON) para outros Macs e o futuro app de iPhone verem tudo ao vivo.",
                        accent: AppTheme.netTeal
                    )

                    Button {
                        widgetManager.show()
                    } label: {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(widgetManager.isVisible ? AppTheme.gpuDevice : AppTheme.textMuted)
                                .frame(width: 7, height: 7)
                            Text(widgetManager.isVisible ? "Widget na Mesa (Ativo)" : "Abrir Widget na Mesa")
                                .font(.system(size: 12, weight: .medium))
                            Spacer()
                            Image(systemName: "macwindow.on.rectangle")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(AppTheme.textMuted)
                        }
                        .foregroundStyle(AppTheme.textPrimary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6.5)
                        .background(Color(hex: 0x232730))
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .stroke(widgetManager.isVisible ? AppTheme.gpuDevice.opacity(0.35) : AppTheme.borderHairline, lineWidth: 1)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .hoverHelp(
                        id: "sidebar-widget-btn",
                        title: "Widget Persistente na Mesa",
                        detail: "O widget continua rodando mesmo se você fechar ou encerrar o app (⌘Q). Para removê-lo, clique nele com o botão direito → \"Fechar Widget\".",
                        accent: AppTheme.gpuDevice
                    )

                    Button {
                        if launchAtLogin.requiresApproval {
                            launchAtLogin.openLoginItemsSettings()
                        } else {
                            launchAtLogin.setEnabled(!launchAtLogin.isEnabled)
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(launchAtLogin.requiresApproval
                                      ? AppTheme.cpuSuper
                                      : (launchAtLogin.isEnabled ? AppTheme.cpuPerf : AppTheme.textMuted))
                                .frame(width: 7, height: 7)
                            Text(launchAtLogin.requiresApproval
                                 ? "Aprovar nos Ajustes"
                                 : (launchAtLogin.isEnabled ? "Iniciar com Mac (Ativo)" : "Iniciar com o macOS"))
                                .font(.system(size: 12, weight: .medium))
                            Spacer()
                            Image(systemName: launchAtLogin.isEnabled ? "checkmark.circle.fill" : "power")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(launchAtLogin.isEnabled ? AppTheme.cpuPerf : AppTheme.textMuted)
                        }
                        .foregroundStyle(AppTheme.textPrimary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6.5)
                        .background(Color(hex: 0x232730))
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .stroke(launchAtLogin.isEnabled ? AppTheme.cpuPerf.opacity(0.35) : AppTheme.borderHairline, lineWidth: 1)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .hoverHelp(
                        id: "sidebar-login-btn",
                        title: "Iniciar com o macOS",
                        detail: "Abre o MonitorMac automaticamente ao ligar/iniciar sessão no Mac (também restaura o Widget na Mesa se estiver ativo).",
                        accent: AppTheme.cpuPerf
                    )

                    if launchAtLogin.requiresApproval {
                        Button("Abrir Itens de Início nos Ajustes →") {
                            launchAtLogin.openLoginItemsSettings()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(AppTheme.cpuSuper)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                    }
                }

                HStack(spacing: 6) {
                    Text("Atualização:")
                        .font(.system(size: 10))
                        .foregroundStyle(AppTheme.textMuted)
                    Spacer()
                    ForEach([0.5, 1.0, 2.0], id: \.self) { rate in
                        let label = rate == 0.5 ? "0,5s" : (rate == 1.0 ? "1s" : "2s")
                        let selected = abs(store.refreshInterval - rate) < 0.05
                        Button {
                            store.refreshInterval = rate
                        } label: {
                            Text(label)
                                .font(.system(size: 10, weight: selected ? .semibold : .regular).monospacedDigit())
                                .foregroundStyle(selected ? AppTheme.textPrimary : AppTheme.textSecondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(selected ? Color(hex: 0x2E3440) : Color.white.opacity(0.001))
                                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                                .contentShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .hoverHelp(
                    id: "sidebar-refresh-rate",
                    title: "Taxa de Atualização",
                    detail: "Define de quanto em quanto tempo os sensores de CPU, GPU, Memória, Temperatura e Rede são lidos. 1s equilibra fluidez e baixo consumo.",
                    accent: AppTheme.textSecondary
                )

                if !store.isRemote {
                    HStack {
                        Text("Versão v\(updateManager.currentVersion)")
                            .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(AppTheme.textSecondary)
                        Spacer()
                        Button {
                            updateManager.checkForUpdates(silent: false)
                        } label: {
                            Text(updateFooterText)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(updateFooterColor)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 2)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 38)
        .padding(.bottom, 12)
        .frame(width: 262)
        .background(AppTheme.bgSidebar)
    }

    private func sidebarCard(
        tab: PerformanceTab,
        title: String,
        subtitle: String,
        values: [Double],
        maxValue: Double,
        minValue: Double = 0,
        accent: Color,
        helpDetail: String
    ) -> some View {
        SidebarTabButton(
            title: title,
            subtitle: subtitle,
            values: values,
            maxValue: maxValue,
            minValue: minValue,
            accent: accent,
            isSelected: selectedUnit == nil && selectedTab == tab
        ) {
            selectedTab = tab
            selectedUnit = nil
        }
        .hoverHelp(id: "sidebar-\(tab.rawValue)", title: title, detail: helpDetail, accent: accent)
    }

    private func quickMiniRow(label: String, value: String, accent: Color) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(AppTheme.textSecondary)
            Spacer()
            Text(value)
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .foregroundStyle(accent)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(AppTheme.bgChart)
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
    }

    private var detailArea: some View {
        VStack(spacing: 0) {
            if let target = store.remoteTarget {
                remoteBanner(target: target)
            } else if let banner = updateBannerView {
                banner
            }

            Group {
                if section == .processos {
                    ProcessesView()
                } else if section == .cluster {
                    TasksView()
                } else if section == .ia {
                    AIChatView(openCluster: { section = .iaCluster })
                } else if section == .iaCluster {
                    AIView { section = .ia }
                } else if let u = selectedUnit, let d = store.disks.first(where: { $0.id == u }) {
                    DiskUnitView(disk: d)
                } else if let u = selectedUnit, let n = store.networks.first(where: { $0.id == u }) {
                    NetUnitView(net: n)
                } else {
                    switch selectedTab {
                    case .cpu:
                        CPUDetailView()
                    case .gpu:
                        GPUDetailView()
                    case .memory, .pressure:
                        MemoryDetailView()
                    case .thermal:
                        ThermalDetailView()
                    case .disk:
                        DiskDetailView()
                    case .network:
                        NetworkDetailView()
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            HoverHelpBarView(
                versionLabel: store.isRemote
                    ? {
                        let kind = (store.remoteDeviceKind ?? store.remoteTarget?.deviceKind)?.lowercased()
                        let isIOS = (kind == "iphone" || kind == "ipad")
                        let prefix = isIOS ? "iPhone Monitor" : "Remoto"
                        return (store.remoteAppVersion ?? store.remoteTarget?.appVersion).map {
                            "\(prefix) v\($0) · Local v\(updateManager.currentVersion)"
                        } ?? "\(prefix) · Local v\(updateManager.currentVersion)"
                    }()
                    : nil
            )
        }
        .background(AppTheme.bgCanvas)
    }

    private func remoteBanner(target: RemoteHostTarget) -> some View {
        let dotColor: Color = {
            switch store.remoteState {
            case .connected: return AppTheme.gpuDevice
            case .connecting: return AppTheme.cpuSuper
            case .unauthorized, .disconnected: return AppTheme.thermalHot
            case .local: return AppTheme.textMuted
            }
        }()

        let statusText: String = {
            switch store.remoteState {
            case .connected:
                let lat = store.remoteLatencyMs.map { " · \($0) ms" } ?? ""
                return "Conectado ao vivo\(lat)"
            case .connecting:
                return "Conectando..."
            case .unauthorized:
                return "PIN inválido"
            case .disconnected(let reason):
                return "Desconectado: \(reason)"
            case .local:
                return ""
            }
        }()

        let remoteKind = (store.remoteDeviceKind ?? target.deviceKind)?.lowercased()
        let remoteModel = store.remoteDeviceModel ?? target.deviceModel
        let bannerIcon = remoteKind == "iphone" ? "iphone" : (remoteKind == "ipad" ? "ipad" : "desktopcomputer")
        let bannerLabel = remoteModel.map { "Remoto (\($0)): \(target.displayName)" } ?? "Remoto: \(target.displayName)"

        return HStack(spacing: 10) {
            Circle().fill(dotColor).frame(width: 8, height: 8)
            Image(systemName: bannerIcon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(AppTheme.netTeal)
            Text("\(bannerLabel) (\(target.host):\(String(target.port)))")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(AppTheme.textPrimary)
            if let remoteVer = store.remoteAppVersion ?? target.appVersion, !remoteVer.isEmpty {
                Text("v\(remoteVer)")
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundStyle(AppTheme.netTeal)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(AppTheme.netTeal.opacity(0.18))
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .stroke(AppTheme.netTeal.opacity(0.35), lineWidth: 0.7)
                    )
            }
            Text(statusText)
                .font(.system(size: 11.5).monospacedDigit())
                .foregroundStyle(AppTheme.textSecondary)
            Spacer()
            Button("Fechar") {
                store.stop()
                dismiss()
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(AppTheme.netTeal.opacity(0.12))
        .overlay(alignment: .bottom) {
            Rectangle().fill(AppTheme.netTeal.opacity(0.35)).frame(height: 1)
        }
    }

    private var updateBannerView: AnyView? {
        switch updateManager.status {
        case .available(let info):
            return AnyView(
                HStack(spacing: 10) {
                    Image(systemName: "arrow.down.circle.fill")
                        .foregroundStyle(AppTheme.gpuDevice)
                    Text("Nova versão disponível: **MonitorMac v\(info.version)**")
                        .font(.system(size: 12))
                        .foregroundStyle(AppTheme.textPrimary)
                    Spacer()
                    Button("Ver no GitHub") {
                        NSWorkspace.shared.open(info.htmlURL)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    Button {
                        updateManager.downloadAndInstall(info)
                    } label: {
                        HStack(spacing: 4) {
                            if BiometricAuth.isTouchIDAvailable {
                                Image(systemName: "touchid")
                                    .font(.system(size: 10.5, weight: .semibold))
                            }
                            Text("Atualizar Agora")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(AppTheme.gpuDevice.opacity(0.12))
                .overlay(alignment: .bottom) {
                    Rectangle().fill(AppTheme.gpuDevice.opacity(0.3)).frame(height: 1)
                }
            )
        case .authenticating:
            return AnyView(
                HStack(spacing: 10) {
                    Image(systemName: "touchid")
                        .foregroundStyle(AppTheme.cpuPerf)
                    ProgressView().controlSize(.small)
                    Text("Aguardando confirmação com \(BiometricAuth.preferredAuthLabel)...")
                        .font(.system(size: 12))
                        .foregroundStyle(AppTheme.textPrimary)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(AppTheme.cpuPerf.opacity(0.12))
                .overlay(alignment: .bottom) {
                    Rectangle().fill(AppTheme.cpuPerf.opacity(0.3)).frame(height: 1)
                }
            )
        case .downloading(let progress):
            return AnyView(
                HStack(spacing: 10) {
                    ProgressView(value: progress)
                        .frame(width: 140)
                    Text("Baixando atualização... \(Int((progress * 100).rounded()))%")
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(AppTheme.textPrimary)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(AppTheme.cpuPerf.opacity(0.12))
                .overlay(alignment: .bottom) {
                    Rectangle().fill(AppTheme.cpuPerf.opacity(0.3)).frame(height: 1)
                }
            )
        case .installing:
            return AnyView(
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("Instalando atualização e reiniciando o MonitorMac...")
                        .font(.system(size: 12))
                        .foregroundStyle(AppTheme.textPrimary)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(AppTheme.cpuPerf.opacity(0.12))
                .overlay(alignment: .bottom) {
                    Rectangle().fill(AppTheme.cpuPerf.opacity(0.3)).frame(height: 1)
                }
            )
        case .installerOpened(let release, let url):
            return AnyView(
                HStack(spacing: 10) {
                    Image(systemName: "touchid")
                        .foregroundStyle(AppTheme.netTeal)
                    Text("Instalador v\(release.version) aberto — confirme com o Touch ID no Instalador do macOS.")
                        .font(.system(size: 12))
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(2)
                    Spacer()
                    Button("Abrir Instalador") {
                        updateManager.openDownloadedInstaller(url)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    if url.pathExtension.lowercased() == "pkg" {
                        Button("Instalar Direto (Senha)") {
                            updateManager.installPkgDirectlyWithAdmin(pkgURL: url, release: release)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.mini)
                    }
                    Button("Fechar") {
                        updateManager.dismissError()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(AppTheme.netTeal.opacity(0.12))
                .overlay(alignment: .bottom) {
                    Rectangle().fill(AppTheme.netTeal.opacity(0.32)).frame(height: 1)
                }
            )
        case .error(let message, let release, let installerURL):
            return AnyView(
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(AppTheme.thermalOrange)
                    Text(message)
                        .font(.system(size: 12))
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(2)
                    Spacer()
                    if let installerURL {
                        Button("Abrir Instalador") {
                            updateManager.openDownloadedInstaller(installerURL)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                    if let release {
                        Button("Tentar Novamente") {
                            updateManager.downloadAndInstall(release)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.mini)
                    }
                    Button("Fechar") {
                        updateManager.dismissError()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(AppTheme.thermalOrange.opacity(0.14))
                .overlay(alignment: .bottom) {
                    Rectangle().fill(AppTheme.thermalOrange.opacity(0.35)).frame(height: 1)
                }
            )
        default:
            return nil
        }
    }

    private var updateFooterText: String {
        switch updateManager.status {
        case .checking: return "Verificando..."
        case .upToDate: return "Atualizado ✓"
        case .available(let info): return "Nova v\(info.version)!"
        case .authenticating: return "Aguardando Touch ID..."
        case .downloading: return "Baixando..."
        case .installing: return "Instalando..."
        case .installerOpened: return "Instalador aberto"
        case .error: return "Erro (tentar)"
        case .idle: return "Verificar update"
        }
    }

    private var updateFooterColor: Color {
        switch updateManager.status {
        case .available: return AppTheme.gpuDevice
        case .upToDate: return AppTheme.gpuDevice.opacity(0.85)
        case .authenticating: return AppTheme.cpuPerf
        case .installerOpened: return AppTheme.netTeal
        case .error: return AppTheme.thermalOrange
        default: return AppTheme.textSecondary
        }
    }

    // MARK: - Subtitles
    private var cpuSubtitle: String {
        guard let snap = store.snapshot else { return "Lendo..." }
        let temp = snap.cpuTempC.map { " · \(Int($0.rounded()))°C" } ?? ""
        return "\(Formatters.formatPercent(snap.cpuTotalPercent)) · \(snap.cpuCores.count) Núcl.\(temp)"
    }

    private var gpuSubtitle: String {
        guard let snap = store.snapshot else { return "Lendo..." }
        let temp = snap.gpuTempC.map { " · \(Int($0.rounded()))°C" } ?? ""
        return "\(Formatters.formatPercent(snap.gpuDevicePercent)) · \(snap.gpuCoreCount) Núcl.\(temp)"
    }

    private var memorySubtitle: String {
        guard let snap = store.snapshot else { return "Lendo..." }
        return "\(Formatters.formatGB(snap.memoryUsedBytes)) / \(Formatters.formatGB(snap.memoryTotalBytes, decimals: 0)) (\(Int(snap.memoryUsedPercent.rounded()))%)"
    }

    private var thermalSubtitle: String {
        guard let snap = store.snapshot else { return "Lendo..." }
        let c = Formatters.formatTemp(snap.cpuTempC, decimals: 0)
        let w = snap.systemPowerW.map { " · \(Int($0.rounded()))W" } ?? ""
        let rpm = snap.fans.first.map { " · \(Int($0.rpm.rounded()))RPM" } ?? ""
        return "\(c)\(w)\(rpm)"
    }

    private var diskSubtitle: String {
        guard let snap = store.snapshot else { return "Lendo..." }
        let speed = Formatters.formatSpeedMBs(snap.diskReadBytesPerSec + snap.diskWriteBytesPerSec)
        let temp = snap.ssdTempC.map { " · \(Int($0.rounded()))°C" } ?? ""
        return "\(speed)\(temp)"
    }

    private var netSubtitle: String {
        guard let snap = store.snapshot else { return "Lendo..." }
        let speed = Formatters.formatMbps(snap.netDownBytesPerSec + snap.netUpBytesPerSec)
        return "\(store.networks.first { $0.id.caseInsensitiveCompare(snap.netInterfaceName) == .orderedSame }?.name ?? snap.netInterfaceName) · \(speed)"
    }

    private var diskCombinedHistory: [Double] {
        zip(store.diskReadHistory, store.diskWriteHistory).map { $0 + $1 }
    }

    private var netCombinedHistory: [Double] {
        zip(store.netDownHistory, store.netUpHistory).map { $0 + $1 }
    }
}
