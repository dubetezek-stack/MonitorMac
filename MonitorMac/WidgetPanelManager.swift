import AppKit
import SwiftUI

enum WidgetLayerMode: String {
    case desktop
    case floating
}

final class BorderlessWidgetPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class WidgetPanelManager: ObservableObject {
    static let shared = WidgetPanelManager()

    private enum DefaultsKey {
        static let originX = "MonitorMac.WidgetOriginX"
        static let originY = "MonitorMac.WidgetOriginY"
        static let mode = "MonitorMac.WidgetMode"
        static let enabled = "MonitorMac.WidgetEnabled"
    }

    @Published private(set) var isVisible: Bool = false
    @Published var mode: WidgetLayerMode

    var onOpenMainApp: (() -> Void)?
    var onWidgetClosedByUser: (() -> Void)?

    private var panel: BorderlessWidgetPanel?
    private var moveObserver: NSObjectProtocol?
    private weak var store: SystemMonitorStore?
    private var hasPositioned = false

    var isEnabledInDefaults: Bool {
        UserDefaults.standard.bool(forKey: DefaultsKey.enabled)
    }

    private init() {
        let savedMode = UserDefaults.standard.string(forKey: DefaultsKey.mode) ?? WidgetLayerMode.desktop.rawValue
        self.mode = WidgetLayerMode(rawValue: savedMode) ?? .desktop
    }

    func configure(store: SystemMonitorStore) {
        self.store = store
    }

    func show(saveEnabled: Bool = true) {
        guard let store else { return }
        if saveEnabled {
            UserDefaults.standard.set(true, forKey: DefaultsKey.enabled)
        }

        if let existing = panel {
            applyMode(to: existing)
            existing.orderFront(nil)
            isVisible = true
            return
        }

        let contentView = FloatingWidgetView(manager: self)
            .environmentObject(store)

        let hostingView = NSHostingView(rootView: contentView)
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        hostingView.translatesAutoresizingMaskIntoConstraints = false

        let containerView = NSView()
        containerView.wantsLayer = true
        containerView.layer?.backgroundColor = NSColor.clear.cgColor

        let interactionView = WidgetInteractionView()
        interactionView.manager = self
        interactionView.translatesAutoresizingMaskIntoConstraints = false

        containerView.addSubview(hostingView)
        containerView.addSubview(interactionView)

        NSLayoutConstraint.activate([
            hostingView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            hostingView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
            hostingView.topAnchor.constraint(equalTo: containerView.topAnchor),
            hostingView.bottomAnchor.constraint(equalTo: containerView.bottomAnchor),

            interactionView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            interactionView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
            interactionView.topAnchor.constraint(equalTo: containerView.topAnchor),
            interactionView.bottomAnchor.constraint(equalTo: containerView.bottomAnchor)
        ])

        let initialSize = NSSize(width: 264, height: 186)
        let newPanel = BorderlessWidgetPanel(
            contentRect: NSRect(origin: .zero, size: initialSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        newPanel.isOpaque = false
        newPanel.backgroundColor = .clear
        newPanel.hasShadow = true
        newPanel.isMovable = true
        newPanel.isMovableByWindowBackground = true
        newPanel.hidesOnDeactivate = false
        newPanel.isReleasedWhenClosed = false
        newPanel.acceptsMouseMovedEvents = true
        newPanel.contentView = containerView

        hostingView.layoutSubtreeIfNeeded()
        let fit = hostingView.fittingSize
        if fit.width > 100 && fit.height > 80 {
            newPanel.setContentSize(fit)
        }

        applyMode(to: newPanel)
        positionPanel(newPanel)
        observeMoves(for: newPanel)

        self.panel = newPanel
        newPanel.orderFront(nil)
        self.isVisible = true

        // Re-sync exact content height once the first SwiftUI frame publishes
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self, weak hostingView, weak newPanel] in
            guard let self, let hostingView, let newPanel else { return }
            hostingView.layoutSubtreeIfNeeded()
            let updated = hostingView.fittingSize
            if updated.width > 100 && updated.height > 80 {
                let topLeft = NSPoint(x: newPanel.frame.minX, y: newPanel.frame.maxY)
                newPanel.setContentSize(updated)
                newPanel.setFrameTopLeftPoint(topLeft)
                self.saveOrigin(newPanel.frame.origin)
            }
        }
    }

    func setMode(_ newMode: WidgetLayerMode) {
        mode = newMode
        UserDefaults.standard.set(newMode.rawValue, forKey: DefaultsKey.mode)
        if let panel {
            applyMode(to: panel)
            panel.orderFront(nil)
        }
    }

    func openMainApp() {
        onOpenMainApp?()
    }

    func closeByUser() {
        UserDefaults.standard.set(false, forKey: DefaultsKey.enabled)
        if let moveObserver {
            NotificationCenter.default.removeObserver(moveObserver)
            self.moveObserver = nil
        }
        panel?.orderOut(nil)
        panel?.close()
        panel = nil
        hasPositioned = false
        isVisible = false
        onWidgetClosedByUser?()
    }

    private func applyMode(to panel: NSPanel) {
        switch mode {
        case .desktop:
            let desktopLevel = Int(CGWindowLevelForKey(.desktopIconWindow)) + 1
            panel.level = NSWindow.Level(rawValue: desktopLevel)
            panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        case .floating:
            panel.level = .floating
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        }
    }

    private func positionPanel(_ panel: NSPanel) {
        let defaults = UserDefaults.standard
        let size = panel.frame.size

        if defaults.object(forKey: DefaultsKey.originX) != nil,
           defaults.object(forKey: DefaultsKey.originY) != nil {
            let x = defaults.double(forKey: DefaultsKey.originX)
            let y = defaults.double(forKey: DefaultsKey.originY)
            let rect = NSRect(x: x, y: y, width: size.width, height: size.height)
            let visible = NSScreen.screens.contains { $0.visibleFrame.intersects(rect) }
            if visible {
                panel.setFrameOrigin(NSPoint(x: x, y: y))
                hasPositioned = true
                return
            }
        }

        if let screen = NSScreen.main ?? NSScreen.screens.first {
            let vf = screen.visibleFrame
            let x = vf.maxX - size.width - 24
            let y = vf.maxY - size.height - 24
            panel.setFrameOrigin(NSPoint(x: x, y: y))
            saveOrigin(NSPoint(x: x, y: y))
        }
        hasPositioned = true
    }

    private func observeMoves(for panel: NSPanel) {
        if let moveObserver {
            NotificationCenter.default.removeObserver(moveObserver)
        }
        moveObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didMoveNotification,
            object: panel,
            queue: .main
        ) { [weak self, weak panel] _ in
            guard let self, self.hasPositioned, let panel else { return }
            self.saveOrigin(panel.frame.origin)
        }
    }

    private func saveOrigin(_ origin: NSPoint) {
        let defaults = UserDefaults.standard
        defaults.set(Double(origin.x), forKey: DefaultsKey.originX)
        defaults.set(Double(origin.y), forKey: DefaultsKey.originY)
    }
}
