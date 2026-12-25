import SwiftUI
import AppKit
import UniformTypeIdentifiers

enum PanelLayout {
    @MainActor static func size(on screen: NSScreen?) -> CGSize {
        let available = (screen ?? NSScreen.main)?.visibleFrame.height ?? 900
        return CGSize(width: 400, height: min(680, max(420, available - 24)))
    }
}

enum PanelTab: String, CaseIterable, Identifiable {
    case connections, traffic, history, settings
    var id: String { rawValue }
    var title: String {
        switch self {
        case .connections: return String(localized: "Connections")
        case .traffic: return String(localized: "Traffic")
        case .history: return String(localized: "History")
        case .settings: return String(localized: "Settings")
        }
    }
    var icon: String {
        switch self {
        case .connections: return "lock.shield"
        case .traffic: return "chart.bar"
        case .history: return "clock"
        case .settings: return "gearshape"
        }
    }
}

/// Pages pushed on top of a tab.
enum PanelPage: Hashable { case detail(String), logs(String), editor, installed, notifications, backup, terminal, about }

enum Motion {
    static let page = Animation.smooth(duration: 0.26)
    static let tab = Animation.smooth(duration: 0.3)
}

/// Everything the panel and the large window share.
@MainActor final class AppModel: ObservableObject {
    let store: VPNStore
    let flow: ConnectionFlow
    let organizer: ProfileOrganizer
    let updater: UpdateChecker
    let management: ManagementModel
    @Published var tab: PanelTab = .connections
    @Published var path: [PanelPage] = []
    /// The profile being edited inside the panel. A draft survives closing the panel.
    @Published var panelEditor: ProfileEditorPresentation?
    @Published var showsUsage = false
    /// Waiting for a yes or no in the panel.
    @Published var deleting: ProfileStatus?
    @Published private(set) var installed: [DiscoveredVPNProfile] = []
    /// Bumped every time the panel opens, to refresh history and focus the search field.
    @Published private(set) var openings = 0
    private var closedAt = Date.distantPast
    var presentWindow: () -> Void = {}
    var presentPanel: () -> Void = {}
    var dismissPanel: () -> Void = {}

    init(store: VPNStore, defaults: UserDefaults = .standard) {
        self.store = store
        flow = ConnectionFlow(store: store)
        organizer = ProfileOrganizer(defaults: defaults)
        updater = UpdateChecker()
        management = ManagementModel()
    }

    // MARK: Navigation

    func panelOpened() {
        // Reopened soon after: carry on where it was. Later on, people come to connect.
        if panelEditor == nil, !flow.awaitingCode.isEmpty || Date().timeIntervalSince(closedAt) > 45 { showConnections() }
        openings += 1
    }
    func panelClosed() { closedAt = Date() }
    /// Changing tabs never hides an open editor, which would strand its draft.
    func show(_ tab: PanelTab) { guard panelEditor == nil else { return }; self.tab = tab; path = [] }
    func showConnections() { show(.connections) }

    func push(_ page: PanelPage) { guard path.last != page else { return }; withAnimation(Motion.page) { path.append(page) } }
    func pop() { guard !path.isEmpty else { return }; withAnimation(Motion.page) { _ = path.removeLast() } }

    func open(_ section: ManagementSection) {
        management.section = section
        presentWindow()
    }

    func showLogs(_ name: String, on surface: AppSurface) {
        if surface == .panel { push(.logs(name)) } else { management.logProfile = name; open(.logs) }
    }

    // MARK: Editing

    func edit(_ name: String, tab: ProfileEditorTab = .connection, on surface: AppSurface) {
        guard let stored = store.storedProfile(named: name) else { return }
        present(ProfileEditorPresentation(profile: stored, oldName: name, tab: tab), on: surface)
    }

    func create(_ profile: VPNProfile = VPNProfile(), on surface: AppSurface) { present(ProfileEditorPresentation(profile: profile), on: surface) }

    private func present(_ editor: ProfileEditorPresentation, on surface: AppSurface) {
        // Never replace an editor that may hold unsaved changes, wherever it is open.
        if management.editor != nil { presentWindow(); return }
        if panelEditor != nil {
            if path.last != .editor { path.removeAll { $0 == .editor }; push(.editor) }
            presentPanel()
            return
        }
        if surface == .panel { panelEditor = editor; push(.editor) }
        else { open(.connections); management.editor = editor }
    }

    func closePanelEditor() {
        withAnimation(Motion.page) { path.removeAll { $0 == .editor } }
        panelEditor = nil
    }

    func save(_ profile: VPNProfile, from editor: ProfileEditorPresentation, clearPassword: Bool, clearPSK: Bool) throws {
        if profile.name != editor.oldName && store.storedProfile(named: profile.name) != nil {
            throw NSError(domain: "VPNToris", code: 16, userInfo: [NSLocalizedDescriptionKey: String(localized: "A profile with this name already exists. Choose another name.")])
        }
        // The controller knows a tunnel by its profile name. Renaming a live one would leave it running with no way to close it.
        if let old = editor.oldName, old != profile.name, let status = store.profiles.first(where: { $0.name == old }), status.connected || flow.phase(status).isBusy {
            throw NSError(domain: "VPNToris", code: 18, userInfo: [NSLocalizedDescriptionKey: String(localized: "Disconnect this VPN before renaming it.")])
        }
        let before = editor.oldName.flatMap(store.storedProfile(named:))
        try store.save(profile, replacing: editor.oldName, clearPassword: clearPassword, clearPSK: clearPSK)
        if let old = editor.oldName, old != profile.name {
            organizer.renamed(old, to: profile.name)
            path = path.map { $0 == .detail(old) ? .detail(profile.name) : $0 == .logs(old) ? .logs(profile.name) : $0 }
        }
        if let before, Self.affectsTunnel(before, profile) { flow.markOutdated(profile.name) }
        Task { await store.refresh() }
    }

    /// A small change made in place, without opening the editor. Never touches the Keychain.
    func update(_ name: String, _ change: (inout VPNProfile) throws -> Void) throws {
        guard let before = store.storedProfile(named: name) else { throw NSError(domain: "VPNToris", code: 17, userInfo: [NSLocalizedDescriptionKey: String(localized: "This connection no longer exists.")]) }
        var profile = before
        try change(&profile)
        guard profile != before else { return }
        try store.save(profile, replacing: name)
        if Self.affectsTunnel(before, profile) { flow.markOutdated(name) }
        Task { await store.refresh() }
    }

    /// Accepts one address or a pasted list.
    func addAddresses(_ text: String, note: String = "", to name: String) throws {
        try update(name) { profile in
            var added = RouteEntry.entries(routes: text)
            guard !added.isEmpty else { return }
            if added.count == 1 { added[0].note = note }
            let checked = try RouteEntry.validated(RouteEntry.entries(routes: profile.routes, notes: profile.routeNotes ?? [:]) + added)
            profile.routes = checked.routes
            profile.routeNotes = checked.notes
        }
    }

    func removeAddress(_ address: String, from name: String) throws {
        try update(name) { profile in
            let rest = RouteEntry.entries(routes: profile.routes, notes: profile.routeNotes ?? [:]).filter { ((try? RouteEntry.canonicalAddress($0.address)) ?? $0.address) != address }
            let checked = try RouteEntry.validated(rest)
            profile.routes = checked.routes
            profile.routeNotes = checked.notes
        }
    }

    func setAutoReconnect(_ on: Bool, for name: String) throws {
        try update(name) { $0.autoReconnect = on }
        // A live tunnel keeps the choice it was opened with until the controller hears about it.
        if store.profiles.first(where: { $0.name == name })?.connected == true { Task { await store.action("arm", name: name) } }
    }

    private static func affectsTunnel(_ before: VPNProfile, _ after: VPNProfile) -> Bool {
        func relevant(_ profile: VPNProfile) -> VPNProfile {
            var copy = profile
            copy.name = ""; copy.description = ""; copy.password = ""; copy.routeNotes = nil
            copy.autoReconnect = nil; copy.connectOnLaunch = nil; copy.backupGateways = nil; copy.failoverThreshold = nil
            copy.ipsec?.preSharedKey = ""
            return copy
        }
        return relevant(before) != relevant(after)
    }

    // MARK: Importing

    func importFile(_ url: URL, on surface: AppSurface) {
        do { create(try ProfileImporter.importedProfile(from: url), on: surface) }
        catch {
            if surface == .panel { showConnections(); store.error = error.localizedDescription }
            else { open(.connections); management.alert = ManagementAlert(title: String(localized: "Import failed"), message: error.localizedDescription) }
        }
    }

    func chooseImport() { if let url = FileDialog.open([.data, .plainText]) { importFile(url, on: .panel) } }

    func findInstalled() {
        installed = ProfileImporter.discoverInstalledProfiles()
        push(.installed)
    }

    func reloadHistory() async {
        guard let history = try? await store.controller.get([HistoryEntry].self, "api/history") else { return }
        organizer.apply(history)
    }
}
