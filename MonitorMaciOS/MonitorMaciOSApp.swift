import SwiftUI

@main
struct MonitorMaciOSApp: App {
    @Environment(\.scenePhase) private var phase
    init() { Demo.fill() }

    var body: some Scene {
        WindowGroup {
            RootView().preferredColorScheme(.dark).tint(AppTheme.cpuPerf)
                .onChange(of: phase, initial: true) { _, p in
                    switch p {
                    case .active: PhoneTasks.shared.active(); IOSUpdateManager.shared.startAutoCheck(); IOSMacBrowser.shared.start(); IOSRemoteServer.shared.restoreIfEnabled()
                    case .background: PhoneTasks.shared.background(); IOSMacBrowser.shared.stop()
                    default: break
                    }
                }
        }
    }
}
