import SwiftUI

@main
struct MonitorMaciOSApp: App {
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            NavigationStack {
                MacListView()
            }
            .preferredColorScheme(.dark)
            .tint(AppTheme.cpuPerf)
            .onChange(of: scenePhase) { _, phase in
                switch phase {
                case .active:
                    IOSMacBrowser.shared.start()
                    IOSRemoteServer.shared.restoreIfEnabled()
                case .background:
                    IOSMacBrowser.shared.stop()
                default:
                    break
                }
            }
            .onAppear {
                IOSMacBrowser.shared.start()
                IOSRemoteServer.shared.restoreIfEnabled()
                IOSUpdateManager.shared.startAutoCheck()
            }
        }
    }
}
