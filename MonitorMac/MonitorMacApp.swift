import SwiftUI
import UserNotifications
import AppKit
import ServiceManagement
import Darwin

@MainActor
final class LaunchAtLoginManager: ObservableObject {
    static let shared = LaunchAtLoginManager()

    @Published private(set) var isEnabled = false
    @Published private(set) var requiresApproval = false
    @Published private(set) var lastError: String?

    private init() {
        refresh()
    }

    func refresh() {
        if #available(macOS 13.0, *) {
            switch SMAppService.mainApp.status {
            case .enabled:
                isEnabled = true
                requiresApproval = false
            case .requiresApproval:
                isEnabled = true
                requiresApproval = true
            default:
                isEnabled = false
                requiresApproval = false
            }
        } else {
            isEnabled = false
            requiresApproval = false
        }
    }

    func setEnabled(_ enabled: Bool) {
        if #available(macOS 13.0, *) {
            do {
                if enabled {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
                lastError = nil
            } catch {
                lastError = error.localizedDescription
            }
            refresh()
        }
    }

    func openLoginItemsSettings() {
        if #available(macOS 13.0, *) {
            SMAppService.openSystemSettingsLoginItems()
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static weak var shared: AppDelegate?
    static let reopenNotificationName = Notification.Name("com.monitormac.reopenMainWindow")

    let store = SystemMonitorStore()
    var allowFullTermination = false
    var wasQuitToWidgetOnly = false
    var openMainWindowAction: (() -> Void)?
    private var reopenObserver: NSObjectProtocol?

    override init() {
        super.init()
        AppDelegate.shared = self
    }

    nonisolated static func enforceSingleInstanceAndExitIfDuplicate() {
        let myPID = ProcessInfo.processInfo.processIdentifier
        guard let bundleID = Bundle.main.bundleIdentifier, ProcessInfo.processInfo.environment["MEDIDA"] == nil else { return }
        let myURL = Bundle.main.bundleURL.standardizedFileURL
        let myVer = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
        let myBuild = Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0") ?? 0

        let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .filter { $0.processIdentifier != myPID && !$0.isTerminated }
        guard !others.isEmpty else { return }

        for other in others {
            let otherURL = other.bundleURL?.standardizedFileURL
            let otherInfo = otherURL
                .map { $0.appendingPathComponent("Contents/Info.plist") }
                .flatMap { NSDictionary(contentsOf: $0) }
            let otherVer = (otherInfo?["CFBundleShortVersionString"] as? String) ?? "0"
            let otherBuild = Int((otherInfo?["CFBundleVersion"] as? String) ?? "0") ?? 0

            let verCmp = Self.compareVersions(myVer, otherVer)
            let isNewer = (verCmp > 0) || (verCmp == 0 && myBuild > otherBuild)
            let isCanonicalApplications = (myURL.path == "/Applications/MonitorMac.app" && otherURL?.path != "/Applications/MonitorMac.app")

            if isNewer || isCanonicalApplications {
                kill(other.processIdentifier, SIGTERM)
                for _ in 0..<15 {
                    if other.isTerminated { break }
                    usleep(100_000)
                }
                if !other.isTerminated {
                    other.forceTerminate()
                    usleep(150_000)
                }
            } else {
                DistributedNotificationCenter.default().postNotificationName(
                    Notification.Name("com.monitormac.reopenMainWindow"),
                    object: nil,
                    userInfo: nil,
                    deliverImmediately: true
                )
                other.activate(options: [.activateAllWindows])
                usleep(80_000)
                Darwin.exit(0)
            }
        }
    }

    nonisolated private static func compareVersions(_ a: String, _ b: String) -> Int {
        let aParts = a.split(separator: ".").map { Int($0.filter(\.isNumber)) ?? 0 }
        let bParts = b.split(separator: ".").map { Int($0.filter(\.isNumber)) ?? 0 }
        let maxLen = max(aParts.count, bParts.count)
        for i in 0..<maxLen {
            let x = i < aParts.count ? aParts[i] : 0
            let y = i < bParts.count ? bParts[i] : 0
            if x != y { return x < y ? -1 : 1 }
        }
        return 0
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: .darkAqua)
        store.start()

        sight = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.look() } }
        #if DEBUG
        // Só para medir quanto o app gasta: nada de rede, modelo ou ventoinha.
        if let m = ProcessInfo.processInfo.environment["MEDIDA"] {
            Task { try? await Task.sleep(for: .seconds(2)); if m == "escondida" { NSApp.windows.filter { $0.canBecomeMain }.forEach { $0.orderOut(nil) } }; try? await Task.sleep(for: .seconds(2)); print("vendo: \(store.seen), janelas \(NSApp.windows.filter(\.isVisible).map(\.className))"); fflush(stdout); try? await Task.sleep(for: .seconds(22)); exit(0) }
            return
        }
        #endif
        reopenObserver = DistributedNotificationCenter.default().addObserver(
            forName: Self.reopenNotificationName,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.reopenMainWindow()
            }
        }

        LSRegisterURL(Bundle.main.bundleURL as CFURL, true) // o macOS lê as permissões de rede da cópia registrada
        // Tarefas: filas por parte do Mac, ajuda para outros Macs, iPhone e trabalhos interrompidos
        LaneGate.shared.temperature = { [store] in [store.snapshot?.gpuTempC, store.snapshot?.cpuTempC].compactMap { $0 }.max() }
        TaskWorker.shared.onPrompt = { [weak self] in self?.reopenMainWindow(); NSApp.requestUserAttention(.criticalRequest) }
        TaskWorker.shared.brain = .shared; TaskWorker.shared.desk = .shared; TaskWorker.shared.shelf = .shared
        // As conversas de todos os aparelhos. Entre dois Macs, liga o de menor identificação.
        TaskWorker.shared.talks = .shared
        ChatSync.shared.dials = { TaskPeers.shared.myID < $0.id }; ChatSync.shared.start()
        ChatStore.shared.onGrant = { name, r in
            let c = UNMutableNotificationContent(); c.title = r == .full ? "Modo Full ligado pelo \(name)" : "\(name) pode autorizar comandos"; c.body = (r == .full ? "O que for pedido dele roda neste Mac sem perguntar." : "Os comandos que ele pedir à IA são autorizados por ele.") + " Para desligar, abra IA Config."; c.sound = .default
            Task { guard (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) == true else { return }; try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "comandos-" + name, content: c, trigger: nil)) }
        }
        ChatStore.shared.wake = {
            let c = AICluster.shared, m = AIModels.shared; guard !c.isBusy else { return }; if m.list.isEmpty { m.scan() }
            if let r = c.resting, (UserDefaults.standard.string(forKey: "MonitorMac.AIModel") ?? r.id) == r.id { c.wake(); return }
            if let x = m.list.first(where: { $0.id == UserDefaults.standard.string(forKey: "MonitorMac.AIModel") }) ?? m.list.first(where: c.alone) ?? m.list.first { c.power(x) }
        }
        AICluster.shared.holds = { VoiceChat.shared.on || ChatStore.shared.working }
        VoiceKey.register()
        ChatPanel.shared.openMain = { [weak self] in self?.reopenMainWindow() }
        TaskWorker.shared.state = { TaskCenter.shared.state }
        TaskWorker.shared.command = { TaskCenter.shared.command($0, $1) }
        TaskCenter.shared.notify = true
        TaskCenter.shared.restore()
        ClusterPicks.restore(); TaskWorker.shared.restore()

        // Start remote server (if previously enabled), LAN discovery, and GitHub auto-updater
        RemoteTelemetryServer.shared.configure(store: store)
        RemoteMacBrowser.shared.start()
        UpdateManager.shared.idle = {
            !AICluster.shared.isBusy && !ChatStore.shared.working && !VoiceChat.shared.on && !AIModels.shared.isDownloading && AILibrary.shared.busy == nil && TaskWorker.shared.lending == nil && !TaskWorker.shared.isBusy && !TaskCenter.shared.jobs.contains { $0.isActive } && (!NSApp.isActive || LaneGate.shared.idleSeconds() > 300) // num Mac sem ninguém usando, o app pode ficar na frente para sempre
        }
        UpdateManager.shared.startAutoCheck()
        AIControl.shared.start()
        FanControlManager.shared.refreshHelperStatus()
        LaunchAtLoginManager.shared.refresh()

        let widgetManager = WidgetPanelManager.shared
        widgetManager.configure(store: store)
        widgetManager.onOpenMainApp = { [weak self] in
            self?.reopenMainWindow()
        }
        widgetManager.onWidgetClosedByUser = { [weak self] in
            guard let self else { return }
            if self.wasQuitToWidgetOnly {
                self.allowFullTermination = true
                NSApp.terminate(nil)
            }
        }

        if widgetManager.isEnabledInDefaults {
            widgetManager.show(saveEnabled: false)
        }
    }

    private var sight: NSObjectProtocol?
    /// O item da barra de menus não conta: ele tem o próprio texto.
    private func look() { store.setSeen(NSApp.windows.contains { $0.isVisible && $0.occlusionState.contains(.visible) && !$0.className.contains("StatusBar") }) }

    func reopenMainWindow() {
        wasQuitToWidgetOnly = false
        LaunchAtLoginManager.shared.refresh()
        store.setSeen(true); store.setMainWindowVisible(true)
        NSApp.setActivationPolicy(.regular)
        DockIconManager.shared.refreshNow(snapshot: store.snapshot)
        NSApp.activate(ignoringOtherApps: true)
        if let mainWin = NSApp.windows.first(where: {
            !($0 is BorderlessWidgetPanel) && $0.canBecomeMain && $0.title != "Monitor Remoto"
        }) {
            mainWin.makeKeyAndOrderFront(nil)
        } else {
            openMainWindowAction?()
        }
    }

    func quitEverything() {
        allowFullTermination = true
        NSApp.terminate(nil)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Keep running so the Menu Bar monitor, Remote Server, and Desktop Widget stay alive
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if !allowFullTermination && WidgetPanelManager.shared.isVisible {
            // Hide main window and disappear from Dock/Cmd+Tab while keeping the widget running
            for window in NSApp.windows where !(window is BorderlessWidgetPanel) {
                window.orderOut(nil)
            }
            wasQuitToWidgetOnly = true
            store.setMainWindowVisible(false)
            NSApp.setActivationPolicy(.accessory)
            return .terminateCancel
        }
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let reopenObserver {
            DistributedNotificationCenter.default().removeObserver(reopenObserver)
            self.reopenObserver = nil
        }
        FanControlManager.shared.restoreAutoSynchronously()
        TaskCenter.shared.stopAll()
        AICluster.shared.quit(); AIControl.shared.stop()
        TaskWorker.shared.stopCurrent()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        reopenMainWindow()
        return false
    }
}

@main
struct MonitorMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    init() {
        if CommandLine.arguments.contains("--dump-telemetry") {
            SystemMonitorStore.dumpTelemetryAndExit()
        }
        if CommandLine.arguments.contains("--test-remote") {
            RemoteTelemetryServer.runSelfTestAndExit()
        }
        if let idx = CommandLine.arguments.firstIndex(of: "--render-dock-preview") {
            let outDir = (idx + 1 < CommandLine.arguments.count) ? CommandLine.arguments[idx + 1] : "/tmp"
            DockIconManager.renderPreviewSamplesAndExit(outputDir: outDir)
        }
        #if DEBUG
        TasksSelfTest.runIfAsked()
        #endif
        AppDelegate.enforceSingleInstanceAndExitIfDuplicate()
    }

    var body: some Scene {
        Window("MonitorMac", id: "main") {
            MainWindowHost(appDelegate: appDelegate)
                .environmentObject(appDelegate.store)
                .frame(minWidth: 980, minHeight: 650)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1200, height: 770)

        // Identical full performance monitor window for any remote Mac on the LAN
        WindowGroup("Monitor Remoto", id: "remote-monitor", for: RemoteHostTarget.self) { $target in
            if let target {
                RemoteWindowHost(target: target)
                    .frame(minWidth: 980, minHeight: 650)
            }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1180, height: 750)

        MenuBarExtra {
            MenuBarPopoverView()
                .environmentObject(appDelegate.store)
        } label: {
            MenuBarLabelView()
        }
        .menuBarExtraStyle(.window)
    }
}

private struct MainWindowHost: View {
    let appDelegate: AppDelegate
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        MainWindowView()
            .onAppear {
                appDelegate.openMainWindowAction = {
                    openWindow(id: "main")
                }
                appDelegate.store.start()
            }
    }
}

private struct RemoteWindowHost: View {
    let target: RemoteHostTarget
    @StateObject private var remoteStore: SystemMonitorStore

    init(target: RemoteHostTarget) {
        self.target = target
        _remoteStore = StateObject(wrappedValue: SystemMonitorStore(remoteTarget: target))
    }

    var body: some View {
        MainWindowView()
            .environmentObject(remoteStore)
            .onAppear {
                remoteStore.start()
            }
            .onDisappear {
                remoteStore.stop()
            }
    }
}
