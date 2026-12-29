import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: .darkAqua)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Keep running in the Menu Bar so live telemetry & widget updates continue
        return false
    }
}

@main
struct MonitorMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store: SystemMonitorStore

    init() {
        if CommandLine.arguments.contains("--dump-telemetry") {
            SystemMonitorStore.dumpTelemetryAndExit()
        }
        let s = SystemMonitorStore()
        s.start()
        _store = StateObject(wrappedValue: s)
    }

    var body: some Scene {
        WindowGroup("MonitorMac", id: "main") {
            MainWindowView()
                .environmentObject(store)
                .frame(minWidth: 960, minHeight: 620)
                .onAppear {
                    store.start()
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1180, height: 740)

        Window("Widget MonitorMac", id: "floating-widget") {
            FloatingWidgetView()
                .environmentObject(store)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)

        MenuBarExtra {
            MenuBarPopoverView()
                .environmentObject(store)
        } label: {
            MenuBarLabelView()
                .environmentObject(store)
        }
        .menuBarExtraStyle(.window)
    }
}
