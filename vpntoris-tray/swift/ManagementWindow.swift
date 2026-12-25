import SwiftUI
import AppKit
import Combine

enum ManagementSection: String, Hashable, CaseIterable {
    case connections, activity, usage, history, logs, general, notifications, backup, terminal, about

    var title: String {
        switch self {
        case .connections: return String(localized: "Connections")
        case .activity: return String(localized: "Live Traffic")
        case .usage: return String(localized: "Usage")
        case .history: return String(localized: "History")
        case .logs: return String(localized: "Logs")
        case .general: return String(localized: "General")
        case .notifications: return String(localized: "Notifications")
        case .backup: return String(localized: "Backup")
        case .terminal: return String(localized: "Terminal")
        case .about: return String(localized: "About")
        }
    }
    var icon: String {
        switch self {
        case .connections: return "lock.shield"
        case .activity: return "point.3.connected.trianglepath.dotted"
        case .usage: return "chart.bar"
        case .history: return "clock"
        case .logs: return "text.alignleft"
        case .general: return "gearshape"
        case .notifications: return "bell"
        case .backup: return "externaldrive"
        case .terminal: return "terminal"
        case .about: return "info.circle"
        }
    }
}

struct ManagementAlert: Identifiable { let id = UUID(); let title: String; let message: String }
struct DiscoveredProfiles: Identifiable { let id = UUID(); let items: [DiscoveredVPNProfile] }

enum ProfileEditorTab: String, CaseIterable, Identifiable {
    case connection = "Connection"
    case routes = "Addresses"
    case advanced = "Advanced"
    var id: String { rawValue }
}

struct ProfileEditorPresentation: Identifiable {
    let id = UUID()
    var profile: VPNProfile
    var oldName: String? = nil
    var tab: ProfileEditorTab = .connection
}

@MainActor final class ManagementModel: ObservableObject {
    @Published var section: ManagementSection? = .connections
    @Published var logProfile = ""
    @Published var editor: ProfileEditorPresentation?
    @Published var importing = false
    @Published var discovered: DiscoveredProfiles?
    @Published var alert: ManagementAlert?

    func discover() { discovered = DiscoveredProfiles(items: ProfileImporter.discoverInstalledProfiles()) }
}

struct ManagementView: View {
    let app: AppModel
    @ObservedObject private var model: ManagementModel
    @ObservedObject private var store: VPNStore

    init(app: AppModel) { self.app = app; model = app.management; store = app.store }

    var body: some View {
        NavigationSplitView {
            List(selection: $model.section) {
                Section("VPN") { ForEach([ManagementSection.connections, .activity, .usage, .history, .logs], id: \.self, content: item) }
                Section("VPNToris") { ForEach([ManagementSection.general, .notifications, .backup, .terminal, .about], id: \.self, content: item) }
            }.navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 240)
        } detail: {
            page.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 860, minHeight: 560)
        .tint(Theme.accentFill)
        .sheet(item: $model.editor) { value in
            ProfileEditor(app: app, value: value) { model.editor = nil }
        }
        .sheet(item: $model.discovered) { found in
            DiscoveredProfilesView(profiles: found.items) { profile in
                // Let this sheet leave before the editor arrives.
                Task { try? await Task.sleep(for: .milliseconds(350)); app.create(profile, on: .window) }
            }
        }
        .fileImporter(isPresented: $model.importing, allowedContentTypes: [.data, .plainText], allowsMultipleSelection: false) { result in
            do { if let url = try result.get().first { app.importFile(url, on: .window) } }
            catch { model.alert = ManagementAlert(title: String(localized: "Import failed"), message: error.localizedDescription) }
        }
        .alert(model.alert?.title ?? "", isPresented: Binding(get: { model.alert != nil }, set: { if !$0 { model.alert = nil } })) { Button("OK") { model.alert = nil } } message: { Text(model.alert?.message ?? "") }
    }

    private func item(_ section: ManagementSection) -> some View { Label(section.title, systemImage: section.icon).tag(section) }

    @ViewBuilder private var page: some View {
        switch model.section ?? .connections {
        case .connections: ConnectionsPage(app: app)
        case .activity: ActivityPage(api: store.controller)
        case .usage: UsagePage(api: store.controller)
        case .history: HistoryPage(app: app)
        case .logs: LogsPage(store: store, model: model)
        case .general: GeneralPage(app: app)
        case .notifications: NotificationsPage()
        case .backup: BackupPage(store: store)
        case .terminal: TerminalPage()
        case .about: AboutPage(app: app, updater: app.updater)
        }
    }
}

/// VPNToris stays a menu bar app. It joins the Dock and ⌘-Tab only while this window is open.
@MainActor final class ManagementWindowController: NSObject, NSWindowDelegate {
    private let app: AppModel
    private var window: NSWindow?
    private var titles: AnyCancellable?

    init(app: AppModel) { self.app = app }

    func show() {
        if window == nil {
            let hosting = NSHostingController(rootView: ManagementView(app: app))
            hosting.sizingOptions = []
            if #available(macOS 14.0, *) { hosting.sceneBridgingOptions = [.toolbars] }
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 660), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            window.contentViewController = hosting
            window.setContentSize(NSSize(width: 1000, height: 660))
            window.contentMinSize = NSSize(width: 860, height: 560)
            window.title = "VPNToris"
            window.toolbarStyle = .unified
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            window.setFrameAutosaveName("VPNTorisManagement")
            self.window = window
            titles = app.management.$section.sink { [weak window] section in window?.title = (section ?? .connections).title }
        }
        app.store.setVisible(true, .window)
        if app.store.isPreview {
            // Previews must never take the keyboard from whatever is being typed elsewhere.
            window?.orderFrontRegardless()
        } else {
            NSApp.setActivationPolicy(.regular)
            window?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
        Task { await app.reloadHistory() }
    }

    func windowWillClose(_ notification: Notification) {
        app.store.setVisible(false, .window)
        // Rebuilt on demand, so a closed window costs nothing.
        window?.contentViewController = nil
        window = nil
        titles = nil
        if !app.store.isPreview { NSApp.setActivationPolicy(.accessory) }
    }
}

// MARK: - Connections

struct ConnectionsPage: View {
    @ObservedObject var app: AppModel
    @ObservedObject private var store: VPNStore
    @ObservedObject private var flow: ConnectionFlow
    @ObservedObject private var organizer: ProfileOrganizer
    @State private var selection: String?
    @State private var order = [KeyPathComparator(\Row.name, comparator: .localizedStandard)]
    @State private var query = ""
    @State private var deleting: ProfileStatus?

    struct Row: Identifiable {
        var id: String { name }
        let name: String, kind: String, gateway: String
        let addresses: Int, uses: Int
        let last: Date
        let profile: ProfileStatus
    }

    init(app: AppModel) { self.app = app; store = app.store; flow = app.flow; organizer = app.organizer }

    private var rows: [Row] {
        ProfileSearch(profiles: store.profiles, notes: store.routeNotes).matches(query, in: store.profiles).map(\.profile).map { profile in
            let usage = organizer.usage[profile.name]
            return Row(name: profile.name, kind: VPNKind.name(profile.type, protocol: profile.protocol), gateway: profile.host,
                       addresses: ProfileDetailView.addresses(profile.routes).count, uses: usage?.count ?? 0, last: usage?.last ?? .distantPast, profile: profile)
        }.sorted(using: order)
    }

    var body: some View {
        Table(rows, selection: $selection, sortOrder: $order) {
            TableColumn("Name", value: \.name) { row in
                HStack(spacing: 8) {
                    OrbitBadge(name: row.name, phase: flow.phase(row.profile), size: 26)
                    Text(row.name).fontWeight(.medium)
                    if organizer.pinned.contains(row.name) { Image(systemName: "pin.fill").font(.caption2).foregroundStyle(.tertiary) }
                }.padding(.vertical, 4)
            }.width(min: 120, ideal: 170)
            TableColumn("Type", value: \.kind) { Text($0.kind).foregroundStyle(.secondary) }.width(min: 80, ideal: 135)
            TableColumn("Gateway", value: \.gateway) { Text($0.gateway).foregroundStyle(.secondary).textSelection(.enabled) }.width(min: 90, ideal: 135)
            TableColumn("Addresses", value: \.addresses) { Text("\($0.addresses)").monospacedDigit().foregroundStyle(.secondary) }.width(min: 44, ideal: 56, max: 80)
            TableColumn("Last connected", value: \.last) { Text($0.last == .distantPast ? "—" : Format.relative($0.last)).foregroundStyle(.secondary) }.width(min: 80, ideal: 110)
            TableColumn("") { row in
                ConnectionControl(app: app, profile: row.profile, phase: flow.phase(row.profile)).frame(maxWidth: .infinity, alignment: .trailing)
            }.width(58)
        }
        .contextMenu(forSelectionType: String.self) { names in
            if let profile = profile(names.first) { ProfileActions(app: app, profile: profile, phase: flow.phase(profile)) { deleting = profile } }
        } primaryAction: { names in if let name = names.first { app.edit(name, on: .window) } }
        .searchable(text: $query, prompt: "Search connections, IPs or notes")
        .toolbar {
            ToolbarItemGroup {
                Button { if let selection { app.edit(selection, on: .window) } } label: { Label("Edit", systemImage: "pencil") }.disabled(selection == nil).help("Edit Profile")
                Button { deleting = profile(selection) } label: { Label("Delete", systemImage: "trash") }.disabled(selection == nil).help("Delete Profile")
                Menu {
                    Button("New Connection", systemImage: "plus") { app.create(on: .window) }
                    Divider()
                    Button("Import VPN Profile…", systemImage: "square.and.arrow.down") { app.management.importing = true }
                    Button("Find Installed Profiles…", systemImage: "magnifyingglass") { app.management.discover() }
                } label: { Label("Add Connection", systemImage: "plus") }.help("Add Connection")
            }
        }
        .overlay { if store.profiles.isEmpty { EmptyHint(icon: "lock.shield", title: "Add your first connection", message: "Create one with the + button, or import an OpenVPN or FortiClient file.") } }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let profile = codeProfile { CodeEntry(flow: flow, profile: profile, verifying: flow.phase(profile) == .verifying).frame(maxWidth: 420).padding(14).frame(maxWidth: .infinity).background(.bar) }
            else if !store.error.isEmpty { Banner(icon: "exclamationmark.circle.fill", color: Theme.failure, message: store.error) { Button("Dismiss") { store.error = "" } }.padding(12).background(.bar) }
            else if let failed = store.profiles.first(where: { flow.phase($0).failure != nil }), let message = flow.failures[failed.name] {
                Banner(icon: "exclamationmark.circle.fill", color: Theme.failure, message: "\(failed.name): \(message)") { Button("View Logs") { app.showLogs(failed.name, on: .window) }; Button("Dismiss") { flow.dismissFailure(failed.name) } }.padding(12).background(.bar)
            }
        }
        .alert(String(format: String(localized: "Delete “%@”?"), deleting?.name ?? ""), isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Cancel", role: .cancel) { deleting = nil }
            Button("Delete", role: .destructive) { if let name = deleting?.name { Task { await store.action("delete", name: name) } }; deleting = nil; selection = nil }
        } message: { Text("Its settings, IP notes and saved password are removed from this Mac.") }
    }

    private func profile(_ name: String?) -> ProfileStatus? { name.flatMap { name in store.profiles.first { $0.name == name } } }
    private var codeProfile: ProfileStatus? { store.profiles.first { [.needsCode, .verifying].contains(flow.phase($0)) } }
}

struct DiscoveredProfilesView: View {
    @Environment(\.dismiss) private var dismiss
    let profiles: [DiscoveredVPNProfile]
    let onImport: (VPNProfile) -> Void
    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Installed profiles").font(.title3.weight(.semibold))
                Text("OpenVPN and FortiClient configuration files found on this Mac").foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
            Divider()
            InstalledProfilesList(profiles: profiles) { dismiss(); onImport($0) }
            Divider()
            HStack { Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.cancelAction) }.padding(14)
        }.frame(width: 600, height: 440)
    }
}

struct InstalledProfilesList: View {
    let profiles: [DiscoveredVPNProfile]
    let onImport: (VPNProfile) -> Void
    var body: some View {
        ScrollView {
            LazyVStack(spacing: 8) {
                ForEach(profiles) { item in
                    Card {
                        HStack(spacing: 10) {
                            OrbitBadge(name: item.profile.name, phase: .offline, size: 30)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.profile.name).fontWeight(.medium)
                                Text(verbatim: "\(item.profile.host) · \(item.source.path)").font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(item.source.path)
                            }
                            Spacer(minLength: 8)
                            Button("Import") { onImport(item.profile) }
                        }
                    }
                }
            }.padding(.horizontal, 12).padding(.vertical, 10)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay { if profiles.isEmpty { EmptyHint(icon: "magnifyingglass", title: "No Profiles Found", message: "No readable OpenVPN or FortiClient profiles were found in their standard macOS locations.") } }
    }
}
