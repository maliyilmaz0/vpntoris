import SwiftUI
import AppKit
import Combine

/// Owns the status item, its glass panel and the right-click menu.
@MainActor final class MenuBarController: NSObject {
    let app: AppModel
    private let store: VPNStore
    private let management: ManagementWindowController
    let panel: GlassPanelController
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var iconState: StatusIcon.State?
    private var subscriptions: Set<AnyCancellable> = []

    init(app: AppModel) {
        self.app = app
        store = app.store
        management = ManagementWindowController(app: app)
        panel = GlassPanelController(root: PanelView(app: app))
        super.init()
        panel.takesKeyboard = !app.store.isPreview

        app.dismissPanel = { [weak self] in self?.panel.close() }
        app.presentPanel = { [weak self] in self?.showPanelWhenReady(attempts: 3) }
        app.presentWindow = { [weak self] in self?.panel.close(); self?.management.show() }
        panel.onShow = { [weak self] in self?.store.setVisible(true, .panel); self?.app.panelOpened() }
        panel.onClose = { [weak self] in self?.store.setVisible(false, .panel); self?.app.panelClosed() }

        if let button = statusItem.button {
            button.imagePosition = .imageLeading
            button.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
            button.target = self
            button.action = #selector(clicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        update()
        Publishers.Merge3(store.$profiles.map { _ in () }, app.flow.objectWillChange.map { _ in () }, store.$controllerAvailable.map { _ in () })
            .receive(on: RunLoop.main).sink { [weak self] in self?.update() }.store(in: &subscriptions)
        NotificationCenter.default.addObserver(self, selector: #selector(displayPreferencesDidChange), name: DisplayPreferences.didChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(trafficDidUpdate(_:)), name: DisplayPreferences.trafficDidUpdate, object: nil)
    }

    /// The item has no usable position while macOS is still placing it, or when it is
    /// hidden behind the notch, by a full-screen app or by a menu bar manager.
    private var isItemVisible: Bool {
        guard let window = statusItem.button?.window, let screen = window.screen else { return false }
        return window.occlusionState.contains(.visible) && window.frame.minX > screen.frame.minX && window.frame.maxY >= screen.frame.maxY - 2
    }

    /// Opens the panel under the icon. Without a visible icon it would land in a screen
    /// corner, so `fallback` runs instead.
    func showPanelWhenReady(attempts: Int = 15, fallback: (() -> Void)? = nil) {
        if isItemVisible { showPanel() }
        else if attempts > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in self?.showPanelWhenReady(attempts: attempts - 1, fallback: fallback) } }
        else { fallback?() }
    }

    func showPanel() { if let button = statusItem.button { panel.show(under: button) } }

    private func update() {
        guard let button = statusItem.button else { return }
        let phases = store.profiles.map { ($0.name, app.flow.phase($0)) }
        let live = phases.filter { $0.1.isConnected }.map(\.0)
        let state: StatusIcon.State = phases.contains { $0.1 == .needsCode } ? .attention
            : phases.contains { [.connecting, .verifying].contains($0.1) } ? .busy : live.isEmpty ? .idle : .connected
        if iconState != state { iconState = state; button.image = StatusIcon.image(state) }
        let tip = live.isEmpty ? String(localized: "VPNToris: not connected") : "VPNToris: " + live.joined(separator: ", ")
        if button.toolTip != tip { button.toolTip = tip; button.setAccessibilityLabel(tip) }
    }

    @objc private func displayPreferencesDidChange() {
        if !DisplayPreferences.showMenuBarTraffic { statusItem.button?.title = "" }
        if store.pollingPolicy.fetchTraffic { Task { await store.refreshTraffic() } }
    }

    @objc private func trafficDidUpdate(_ notification: Notification) {
        guard DisplayPreferences.showMenuBarTraffic, let button = statusItem.button, let items = notification.userInfo?["items"] as? [TrafficStatus] else { return }
        let title = items.isEmpty ? "" : " ↓\(Format.rate(items.reduce(0) { $0 + $1.receiveBps })) ↑\(Format.rate(items.reduce(0) { $0 + $1.sendBps }))"
        if button.title != title { button.title = title }
    }

    @objc private func clicked(_ sender: Any?) {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true { showQuickMenu(); return }
        if panel.isShown { panel.close() } else { showPanel() }
    }

    /// Right-click reaches every tunnel without opening the panel.
    private func showQuickMenu() {
        guard let button = statusItem.button else { return }
        panel.close()
        let menu = NSMenu()
        menu.autoenablesItems = false
        for profile in app.organizer.ordered(store.profiles) {
            let item = NSMenuItem(title: profile.name, action: #selector(toggleFromMenu(_:)), keyEquivalent: "")
            let phase = app.flow.phase(profile)
            item.target = self
            item.representedObject = profile.name
            item.isEnabled = store.controllerAvailable
            item.state = phase.isConnected ? .on : phase.isBusy ? .mixed : .off
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let window = NSMenuItem(title: String(localized: "Open VPNToris"), action: #selector(openWindow), keyEquivalent: "")
        let settings = NSMenuItem(title: String(localized: "Settings…"), action: #selector(openSettings), keyEquivalent: ",")
        let quit = NSMenuItem(title: String(localized: "Quit VPNToris"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        window.target = self; settings.target = self; quit.target = NSApp
        [window, settings, quit].forEach(menu.addItem)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 5), in: button)
    }

    @objc private func toggleFromMenu(_ item: NSMenuItem) {
        guard let name = item.representedObject as? String, let profile = store.profiles.first(where: { $0.name == name }) else { return }
        app.flow.toggle(profile)
        if app.flow.phase(profile) == .needsCode { app.showConnections(); showPanelWhenReady(attempts: 0) { [app] in app.open(.connections) } }
    }
    @objc private func openWindow() { app.open(.connections) }
    @objc private func openSettings() { app.show(.settings); showPanelWhenReady(attempts: 0) { [app] in app.open(.general) } }
}
