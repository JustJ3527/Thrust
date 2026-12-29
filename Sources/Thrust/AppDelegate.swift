import AppKit
import Combine
import SwiftUI
import ThrustCore
import UserNotifications

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, UNUserNotificationCenterDelegate {
    private var model: AppModel!
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    private var window: NSWindow?
    private var web: WebController?
    private var panel: NSPanel?

    private var notificationsAvailable: Bool { Bundle.main.bundleIdentifier != nil }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Resources.registerFonts()
        model = AppModel()
        model.cadence = { [weak self] in self?.cadence() ?? .idle }
        model.onTick = { [weak self] in self?.update() }
        model.onPanelChange = { [weak self] in self?.updatePanel() }
        model.onAlert = { [weak self] in self?.notify($0) }

        buildMenu()
        buildStatusItem()
        if notificationsAvailable {
            let center = UNUserNotificationCenter.current()
            center.delegate = self
            center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
        }
        model.start()
        updatePanel()

        #if DEBUG
        if let folder = ProcessInfo.processInfo.environment["THRUST_SHOTS"] {
            openWindow()
            Screenshots.run(model: model, web: web!, window: window!, folder: folder)
            return
        }
        #endif
        if !UserDefaults.standard.bool(forKey: "launchedOnce") {
            UserDefaults.standard.set(true, forKey: "launchedOnce")
            openWindow()
        }
    }

    /// Ouvrir l'app une seconde fois (Finder, Spotlight) affiche la fenêtre.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openWindow()
        return false
    }

    private func cadence() -> AppModel.Cadence {
        if popover.isShown || window?.occlusionState.contains(.visible) == true { return .watching }
        if panel?.isVisible == true, panel?.occlusionState.contains(.visible) == true { return .glancing }
        return .idle
    }

    private func update() {
        if let snapshot = model.snapshot, let button = statusItem.button {
            button.title = " \(Int(snapshot.cpu.total.rounded())) %  \(Int(snapshot.memoryPercent.rounded())) %"
            button.toolTip = "Processeur \(Int(snapshot.cpu.total.rounded())) % · Mémoire \(Int(snapshot.memoryPercent.rounded())) %"
        }
        if window?.occlusionState.contains(.visible) == true { web?.push() }
    }

    // MARK: Barre des menus

    private func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        guard let button = statusItem.button else { return }
        button.image = NSImage(systemSymbolName: "circle.circle", accessibilityDescription: "Thrust")
        button.imagePosition = .imageLeading
        button.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize(for: .small), weight: .medium)
        button.target = self
        button.action = #selector(togglePopover)
        popover.behavior = .transient
    }

    @objc private func togglePopover() {
        guard let button = statusItem.button else { return }
        if popover.isShown { popover.performClose(nil); return }
        let view = PopoverView(model: model) { [weak self] in
            self?.popover.performClose(nil)
            self?.openWindow()
        }
        let controller = NSHostingController(rootView: view)
        controller.sizingOptions = .preferredContentSize
        popover.contentViewController = controller
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
        model.refreshNow()
    }

    // MARK: Fenêtre

    @objc func openWindow() {
        NSApp.setActivationPolicy(.regular)
        if window == nil {
            let web = WebController(model: model)
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 1280, height: 800),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered, defer: false)
            window.title = "Thrust"
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.contentMinSize = NSSize(width: 960, height: 600)
            window.isReleasedWhenClosed = false
            window.collectionBehavior = [.fullScreenPrimary]
            window.backgroundColor = NSColor(Color.paper)

            let container = NSView(frame: window.contentLayoutRect)
            web.view.frame = container.bounds
            web.view.autoresizingMask = [.width, .height]
            container.addSubview(web.view)
            // Bande invisible en haut pour déplacer la fenêtre.
            let strip = DragStrip(frame: NSRect(x: 0, y: container.bounds.height - 24,
                                                width: container.bounds.width, height: 24))
            strip.autoresizingMask = [.width, .minYMargin]
            container.addSubview(strip)
            window.contentView = container
            window.delegate = self
            window.center()
            window.setFrameAutosaveName("ThrustMain")
            self.window = window
            self.web = web
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        model.refreshNow()
    }

    func windowWillClose(_ notification: Notification) {
        // La scène 3D est détruite pour rendre sa mémoire.
        web = nil
        window?.contentView = nil
        window = nil
        NSApp.setActivationPolicy(.accessory)
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        let visible = window?.occlusionState.contains(.visible) == true
        web?.setVisible(visible)
        if visible { model.refreshNow() }
    }

    // MARK: Panneau de bureau

    private func updatePanel() {
        guard model.showPanel else {
            panel?.orderOut(nil)
            panel?.contentView = nil
            panel = nil
            return
        }
        let size = model.compactPanel ? NSSize(width: 300, height: 140) : NSSize(width: 560, height: 270)
        if panel == nil {
            let panel = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
            panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            panel.isMovableByWindowBackground = true
            panel.hidesOnDeactivate = false
            panel.contentView = NSHostingView(rootView: DesktopPanelView(model: model))
            if !panel.setFrameUsingName("ThrustPanel"), let screen = NSScreen.main?.visibleFrame {
                panel.setFrameOrigin(NSPoint(x: screen.minX + 40, y: screen.minY + 40))
            }
            panel.setFrameAutosaveName("ThrustPanel")
            self.panel = panel
        }
        if let panel {
            var frame = panel.frame
            frame.origin.y += frame.height - size.height
            frame.size = size
            panel.setFrame(frame, display: true)
            panel.orderFrontRegardless()
        }
    }

    // MARK: Menus et notifications

    private func buildMenu() {
        let main = NSMenu()
        func submenu(_ title: String, _ items: [(String, Selector, String)]) {
            let item = NSMenuItem()
            let menu = NSMenu(title: title)
            for (name, action, key) in items { menu.addItem(withTitle: name, action: action, keyEquivalent: key) }
            item.submenu = menu
            main.addItem(item)
        }
        submenu("Thrust", [("Masquer Thrust", #selector(NSApplication.hide(_:)), "h"),
                           ("Quitter Thrust", #selector(NSApplication.terminate(_:)), "q")])
        submenu("Édition", [("Copier", #selector(NSText.copy(_:)), "c"), ("Coller", #selector(NSText.paste(_:)), "v"),
                            ("Tout sélectionner", #selector(NSText.selectAll(_:)), "a")])
        submenu("Fenêtre", [("Fermer", #selector(NSWindow.performClose(_:)), "w"),
                            ("Placer dans le Dock", #selector(NSWindow.performMiniaturize(_:)), "m"),
                            ("Plein écran", #selector(NSWindow.toggleFullScreen(_:)), "f")])
        NSApp.mainMenu = main
    }

    private func notify(_ alert: ThrustCore.Alert) {
        guard notificationsAvailable else { return }
        let content = UNMutableNotificationContent()
        content.title = alert.title
        content.body = alert.message
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        DispatchQueue.main.async { self.openWindow() }
        completionHandler()
    }
}

private final class DragStrip: NSView {
    override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
}
