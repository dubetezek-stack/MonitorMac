import SwiftUI
import AppKit
import ServiceManagement
import Darwin

enum LaunchAtLoginHelper {
    static var isEnabled: Bool {
        if #available(macOS 13.0, *) {
            return SMAppService.mainApp.status == .enabled
        }
        return false
    }

    static func setEnabled(_ enabled: Bool) {
        if #available(macOS 13.0, *) {
            do {
                if enabled {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
            } catch {
                // Ad-hoc unsigned dev builds may fail registration until installed in /Applications
            }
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
        guard let bundleID = Bundle.main.bundleIdentifier else { return }
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .filter { $0.processIdentifier != myPID && !$0.isTerminated }
        guard let existing = others.first else { return }
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name("com.monitormac.reopenMainWindow"),
            object: nil,
            userInfo: nil,
            deliverImmediately: true
        )
        existing.activate(options: [.activateAllWindows])
        usleep(80_000)
        Darwin.exit(0)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: .darkAqua)
        store.start()

        reopenObserver = DistributedNotificationCenter.default().addObserver(
            forName: Self.reopenNotificationName,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.reopenMainWindow()
            }
        }

        // Start remote server (if previously enabled), LAN discovery, and GitHub auto-updater
        RemoteTelemetryServer.shared.configure(store: store)
        RemoteMacBrowser.shared.start()
        UpdateManager.shared.startAutoCheck()
        FanControlManager.shared.refreshHelperStatus()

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

    func reopenMainWindow() {
        wasQuitToWidgetOnly = false
        NSApp.setActivationPolicy(.regular)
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
                .environmentObject(appDelegate.store)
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
