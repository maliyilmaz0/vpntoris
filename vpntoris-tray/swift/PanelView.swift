import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// The menu bar panel. One glass surface, four tabs, and pages pushed on top of them.
struct PanelView: View {
    @ObservedObject var app: AppModel
    @ObservedObject private var store: VPNStore
    @ObservedObject private var flow: ConnectionFlow
    @ObservedObject private var organizer: ProfileOrganizer
    @State private var query = ""
    @State private var search = ProfileSearch()
    @State private var selection: String?
    @State private var dropping = false
    @FocusState private var searchFocused: Bool
    @AppStorage("display.showPopoverTraffic") private var showTraffic = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(app: AppModel, initialQuery: String = "") {
        self.app = app
        _query = State(initialValue: initialQuery)
        store = app.store
        flow = app.flow
        organizer = app.organizer
    }

    var body: some View {
        ZStack {
            if let page = app.path.last { pushed(page).id(page).transition(slide(28)) }
            else { tab.id(app.tab).transition(.opacity).safeAreaInset(edge: .bottom, spacing: 0) { PanelTabBar(tab: $app.tab) } }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.surface, .panel)
        .background(KeyMonitor(handle: handleKey))
        .background(shortcuts)
        .tint(Theme.accentFill)
        .overlay { if dropping { dropTarget } }
        .onDrop(of: [UTType.fileURL.identifier], isTargeted: $dropping, perform: receiveDrop)
        .onAppear(perform: rebuildSearch)
        .onReceive(store.$profiles.dropFirst()) { _ in DispatchQueue.main.async(execute: rebuildSearch) }
        .onReceive(store.$routeNotes.dropFirst()) { _ in DispatchQueue.main.async(execute: rebuildSearch) }
        .onChange(of: query) { _ in selection = query.isEmpty ? nil : matches.first?.id }
        // The search field leaves the screen with its tab but would keep the keyboard, swallowing Escape and
        // typing. Clearing the focus state is not enough for a removed view. Pages focus their own fields later.
        .onChange(of: app.path.isEmpty && app.tab == .connections) { onList in
            if !onList { searchFocused = false; NSApp.windows.first { $0 is GlassPanel }?.makeFirstResponder(nil) }
        }
        .onChange(of: app.openings) { _ in
            rebuildSearch()
            if app.path.isEmpty, app.tab == .connections, flow.awaitingCode.isEmpty { searchFocused = true }
            Task { await app.reloadHistory() }
        }
        .alert(String(format: String(localized: "Delete “%@”?"), app.deleting?.name ?? ""), isPresented: Binding(get: { app.deleting != nil }, set: { if !$0 { app.deleting = nil } })) {
            Button("Cancel", role: .cancel) { app.deleting = nil }
            Button("Delete", role: .destructive) {
                if let profile = app.deleting { app.showConnections(); Task { await store.action("delete", name: profile.name) } }
                app.deleting = nil
            }
        } message: { Text("Its settings, IP notes and saved password are removed from this Mac.") }
    }

    private func slide(_ offset: CGFloat) -> AnyTransition { reduceMotion ? .opacity : .opacity.combined(with: .offset(x: offset)) }
    private func rebuildSearch() { search = ProfileSearch(profiles: store.profiles, notes: store.routeNotes, stored: store.metadataForSearch()) }
    private var matches: [ProfileMatch] { search.matches(query, in: organizer.ordered(store.profiles)) }

    @ViewBuilder private var tab: some View {
        switch app.tab {
        case .connections: connections
        case .traffic: TrafficTab(app: app)
        case .history: HistoryPage(app: app)
        case .settings: GeneralPage(app: app)
        }
    }

    @ViewBuilder private func pushed(_ page: PanelPage) -> some View {
        switch page {
        case .detail(let name):
            if let profile = store.profiles.first(where: { $0.name == name }) { ProfileDetailView(app: app, profile: profile, requestDelete: { app.deleting = profile }) }
            else { Color.clear.onAppear { app.path.removeAll { $0 == page } } }
        case .logs(let name): LogReader(store: store, name: name).floatingTop { PageBar(title: name, subtitle: "Logs", back: app.pop) }
        case .editor: if let editor = app.panelEditor { ProfileEditor(app: app, value: editor, close: app.closePanelEditor).id(editor.id) }
        case .installed:
            InstalledProfilesList(profiles: app.installed) { app.create($0, on: .panel) }
                .floatingTop { PageBar(title: String(localized: "Installed profiles"), back: app.pop) }
        case .notifications: NotificationsPage().floatingTop { PageBar(title: String(localized: "Notifications"), back: app.pop) }
        case .backup: BackupPage(store: store).floatingTop { PageBar(title: String(localized: "Backup"), back: app.pop) }
        case .terminal: TerminalPage().floatingTop { PageBar(title: String(localized: "Terminal"), back: app.pop) }
        case .about: AboutPage(app: app, updater: app.updater).floatingTop { PageBar(title: String(localized: "About"), back: app.pop) }
        }
    }

    // MARK: Connections

    private var connections: some View {
        let matches = matches
        // While searching, results stay in relevance order; otherwise live tunnels come first.
        let live = query.isEmpty ? matches.filter { $0.profile.connected } : []
        let rest = query.isEmpty ? matches.filter { !$0.profile.connected } : matches
        return ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                banners
                if store.profiles.isEmpty { emptyState }
                else if matches.isEmpty { noResults }
                if !live.isEmpty {
                    SectionLabel(title: "Connected") { if live.count > 1 { Button("Disconnect All") { flow.disconnectAll() }.buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(.secondary) } }
                    ForEach(live) { match in row(match).background(LiveSurface()) }
                }
                if !rest.isEmpty {
                    SectionLabel(title: query.isEmpty ? (live.isEmpty ? "Connections" : "Other connections") : "Results") { if query.isEmpty { sortMenu } }
                        .padding(.top, live.isEmpty ? 0 : 6)
                    Card(padding: 0) {
                        VStack(spacing: 0) {
                            ForEach(rest) { match in
                                row(match)
                                if match.id != rest.last?.id { Divider().opacity(0.6).padding(.leading, 56) }
                            }
                        }
                    }
                }
            }.padding(.horizontal, 12).padding(.top, 8).padding(.bottom, 10)
                .animation(reduceMotion ? nil : .smooth(duration: 0.28), value: live.map(\.id))
        }
        .scrollIndicators(.never).fadingBottom()
        .floatingTop { VStack(spacing: 12) { header; searchField }.padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 4) }
    }

    private func row(_ match: ProfileMatch) -> some View {
        ProfileRow(app: app, profile: match.profile, phase: flow.phase(match.profile), hint: match.hint, pinned: organizer.pinned.contains(match.id),
                   selected: selection == match.id, showTraffic: showTraffic, open: { app.push(.detail(match.id)) }, requestDelete: { app.deleting = match.profile },
                   outdated: flow.outdated.contains(match.id))
    }

    private var header: some View {
        let live = store.profiles.filter(\.connected)
        return HStack(spacing: 10) {
            BrandIcon(size: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text(headline(live)).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                if live.isEmpty || !showTraffic || !store.controllerAvailable {
                    if !store.profiles.isEmpty { Text(store.profiles.count == 1 ? String(localized: "1 connection") : String(format: String(localized: "%d connections"), store.profiles.count)).font(.system(size: 11)).foregroundStyle(.secondary) }
                } else { TotalRates(model: store.trafficModel) }
            }
            Spacer(minLength: 8)
            GlassGroup(spacing: 6) {
                HStack(spacing: 6) {
                    Menu {
                        Button("New Connection", systemImage: "plus") { app.create(on: .panel) }
                        Divider()
                        Button("Import VPN Profile…", systemImage: "square.and.arrow.down") { app.chooseImport() }
                        Button("Find Installed Profiles…", systemImage: "magnifyingglass") { app.findInstalled() }
                    } label: { Image(systemName: "plus") }
                        .help("Add Connection").accessibilityLabel("Add Connection")
                    Menu {
                        Button("Disconnect All", systemImage: "bolt.slash") { flow.disconnectAll() }.disabled(live.isEmpty)
                        Divider()
                        Button("Open Large Window", systemImage: "macwindow") { app.open(.connections) }
                        Divider()
                        Button("Quit VPNToris") { NSApplication.shared.terminate(nil) }
                    } label: { Image(systemName: "ellipsis") }
                        .help("More").accessibilityLabel("More")
                }.menuIndicator(.hidden).menuStyle(.button).glassIcon().fixedSize()
            }
        }
    }

    private func headline(_ live: [ProfileStatus]) -> String {
        guard store.controllerAvailable else { return String(localized: "VPNToris") }
        switch live.count {
        case 0: return String(localized: "Not connected")
        case 1: return live[0].name
        default: return String(format: String(localized: "%d tunnels up"), live.count)
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
            TextField("Search connections, IPs or notes", text: $query).textFieldStyle(.plain).font(.system(size: 13)).focused($searchFocused)
            if !query.isEmpty {
                Button { query = ""; searchFocused = true } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.plain).accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 13).frame(height: 36).contentShape(Capsule()).onTapGesture { searchFocused = true }
        .glass(in: Capsule())
        .overlay(Capsule().strokeBorder(Theme.accent.opacity(searchFocused ? 0.5 : 0), lineWidth: 1))
    }

    private var sortMenu: some View {
        Menu {
            Picker("Sort by", selection: $organizer.sort) {
                Text("Most used").tag(ProfileSort.usage)
                Text("Name").tag(ProfileSort.name)
            }.pickerStyle(.inline)
        } label: {
            HStack(spacing: 3) {
                Text(organizer.sort == .usage ? "Most used" : "Name")
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .semibold))
            }.font(.system(size: 11)).foregroundStyle(.secondary).contentShape(Rectangle())
        }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help("Sort by")
    }

    @ViewBuilder private var banners: some View {
        if !store.controllerAvailable {
            Banner(icon: "network.slash", color: Theme.attention, message: String(localized: "The VPN service is not responding. Connections are paused.")) {
                Button("Retry") { Task { await store.refresh() } }
            }
        }
        if !store.error.isEmpty {
            Banner(icon: "exclamationmark.circle.fill", color: Theme.failure, message: store.error) {
                Button("Dismiss") { store.error = "" }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            BrandIcon(size: 72)
            VStack(spacing: 5) {
                Text("Add your first connection").font(.system(size: 15, weight: .semibold))
                Text("Drop an .ovpn or FortiClient file here, or enter the gateway yourself.").font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            Button("New Connection") { app.create(on: .panel) }.nativeGlassButton(prominent: true).controlSize(.large)
            HStack(spacing: 8) {
                Button("Import VPN Profile…") { app.chooseImport() }
                Button("Find Installed Profiles…") { app.findInstalled() }
            }.buttonStyle(SoftButtonStyle())
        }.frame(maxWidth: .infinity).padding(.horizontal, 24).padding(.top, 64)
    }

    /// An address no VPN covers is usually one that should be. Offer to add it right here.
    private var noResults: some View {
        let address = try? RouteEntry.canonicalAddress(query.trimmingCharacters(in: .whitespacesAndNewlines))
        return VStack(spacing: 8) {
            Text(address == nil ? "No matching connections" : "No VPN covers this address").font(.system(size: 14, weight: .semibold))
            Text(address == nil ? "No profile, address or note matches this search." : "It uses your normal internet route.")
                .font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            HStack(spacing: 8) {
                if let address {
                    Menu("Add to a VPN…") {
                        ForEach(organizer.ordered(store.profiles)) { profile in
                            Button(profile.name) {
                                do { try app.addAddresses(address, to: profile.name); query = ""; app.push(.detail(profile.name)) }
                                catch { store.error = error.localizedDescription }
                            }
                        }
                    }.menuStyle(.button).nativeGlassButton(prominent: true).fixedSize()
                }
                Button("Clear search") { query = ""; searchFocused = true }.buttonStyle(SoftButtonStyle())
            }.padding(.top, 4)
        }.frame(maxWidth: .infinity).padding(.horizontal, 24).padding(.top, 48)
    }

    private var dropTarget: some View {
        RoundedRectangle(cornerRadius: GlassPanel.radius - 8, style: .continuous).fill(.regularMaterial)
            .overlay(RoundedRectangle(cornerRadius: GlassPanel.radius - 8, style: .continuous).strokeBorder(Theme.accent, style: .init(lineWidth: 2, dash: [7, 5])))
            .overlay {
                VStack(spacing: 8) {
                    Image(systemName: "arrow.down.doc").font(.system(size: 34, weight: .light)).foregroundStyle(Theme.accent)
                    Text("Drop to import").font(.headline)
                    Text("OpenVPN .ovpn/.conf and FortiClient export files").font(.caption).foregroundStyle(.secondary)
                }
            }.padding(8).allowsHitTesting(false)
    }

    private func receiveDrop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            let url = (item as? URL) ?? (item as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
            guard let url else { return }
            Task { @MainActor in app.importFile(url, on: .panel) }
        }
        return true
    }

    // MARK: Keyboard

    private var shortcuts: some View {
        ZStack {
            ForEach(Array(PanelTab.allCases.enumerated()), id: \.element) { index, tab in
                Button("") { go(tab) }.keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
            }
            Button("") { go(.connections); DispatchQueue.main.async { searchFocused = true } }.keyboardShortcut("f")
            Button("") { go(.settings) }.keyboardShortcut(",")
            Button("") { app.create(on: .panel) }.keyboardShortcut("n")
        }.opacity(0).accessibilityHidden(true)
    }

    private func go(_ tab: PanelTab) {
        withAnimation(Motion.tab) { app.show(tab) }
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        let editing = event.window?.firstResponder is NSTextView
        let escape = event.keyCode == 53
        if let page = app.path.last {
            // Escape in the editor belongs to its Cancel button.
            guard escape, !editing, page != .editor else { return false }
            app.pop()
            return true
        }
        guard app.tab == .connections else {
            guard escape, !editing else { return false }
            app.dismissPanel()
            return true
        }
        guard searchFocused || !editing, event.modifierFlags.intersection([.command, .option, .control]).isEmpty else { return false }
        let ids = matches.map(\.id)
        let visible = query.isEmpty ? matches.filter { $0.profile.connected }.map(\.id) + matches.filter { !$0.profile.connected }.map(\.id) : ids
        switch event.keyCode {
        case 125, 126:
            guard !visible.isEmpty else { return false }
            let step = event.keyCode == 125 ? 1 : -1
            let next = selection.flatMap { visible.firstIndex(of: $0) }.map { $0 + step } ?? (step > 0 ? 0 : visible.count - 1)
            selection = visible[min(max(next, 0), visible.count - 1)]
            return true
        case 36, 76:
            guard let name = selection, let profile = store.profiles.first(where: { $0.name == name }) else { return false }
            // Return never drops a live tunnel; it opens it instead.
            switch flow.phase(profile) {
            case .offline, .failed: flow.connect(profile)
            default: app.push(.detail(name))
            }
            return true
        case 53:
            if !query.isEmpty { query = "" } else if selection != nil { selection = nil } else { app.dismissPanel() }
            return true
        default: return false
        }
    }
}

/// A live tunnel glows: a green wash with a lit upper edge, the way light catches glass.
private struct LiveSurface: View {
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        shape.fill(LinearGradient(colors: [Theme.live.opacity(0.24), Theme.live.opacity(0.11)], startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.55), Theme.live.opacity(0.18)], startPoint: .top, endPoint: .bottom), lineWidth: 1))
    }
}

// MARK: - Navigation

/// Floats over the content, which refracts through it while scrolling.
struct PanelTabBar: View {
    @Binding var tab: PanelTab
    /// Centre of the lens while it is being dragged.
    @State private var dragged: CGFloat?
    @State private var width: CGFloat = 1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if UI_PREVIEW
    static var previewDrag: CGFloat?
    #endif

    private var cell: CGFloat { width / CGFloat(PanelTab.allCases.count) }
    private var index: Int { PanelTab.allCases.firstIndex(of: tab) ?? 0 }
    /// The tab under the lens, which lights up before the drag ends.
    private var shown: Int { dragged.map(position) ?? index }
    private func position(_ x: CGFloat) -> Int { min(max(Int(x / max(cell, 1)), 0), PanelTab.allCases.count - 1) }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(PanelTab.allCases.enumerated()), id: \.element) { position, item in
                let selected = position == shown
                Button { select(position) } label: {
                    VStack(spacing: 2) {
                        Image(systemName: item.icon).font(.system(size: 16, weight: .medium)).symbolVariant(selected ? .fill : .none).frame(height: 18)
                        Text(item.title).font(.system(size: 10, weight: .semibold)).lineLimit(1)
                    }
                    .foregroundStyle(selected ? Theme.accent : Color.primary)
                    .frame(maxWidth: .infinity).frame(height: 46)
                    .contentShape(Capsule())
                }.buttonStyle(.plain).accessibilityAddTraits(item == tab ? .isSelected : [])
            }
        }
        .background(alignment: .leading) {
            lens.frame(width: cell).offset(x: min(max((dragged ?? cell * (CGFloat(index) + 0.5)) - cell / 2, 0), width - cell))
        }
        .background(GeometryReader { proxy in Color.clear.onAppear { width = proxy.size.width }.onChange(of: proxy.size.width) { width = $0 } })
        .padding(4)
        // Behind, not around: the lens must lie on this glass to refract it.
        .background { Color.clear.glass(in: Capsule()) }
        #if UI_PREVIEW
        .onAppear { dragged = Self.previewDrag }
        #endif
        .simultaneousGesture(DragGesture(minimumDistance: 5)
            .onChanged { value in withAnimation(reduceMotion ? nil : .interactiveSpring(response: 0.22, dampingFraction: 0.8)) { dragged = value.location.x - 4 } }
            .onEnded { value in select(position(value.location.x - 4)) })
        .padding(.horizontal, 14).padding(.bottom, 12).padding(.top, 6)
    }

    /// At rest a quiet well in the bar; lifted into clear glass while it moves, as in Apple's own tab bars.
    @ViewBuilder private var lens: some View {
        if dragged != nil { Color.clear.glass(in: Capsule(), clear: true).scaleEffect(reduceMotion ? 1 : 1.1) }
        else { Capsule().fill(Color.primary.opacity(0.09)) }
    }
    private func select(_ position: Int) {
        withAnimation(reduceMotion ? nil : Motion.tab) { dragged = nil; tab = PanelTab.allCases[position] }
    }
}

/// Title row of a pushed page.
struct PageBar<Trailing: View>: View {
    let title: String
    var subtitle: LocalizedStringKey?
    let back: () -> Void
    @ViewBuilder var trailing: Trailing
    var body: some View {
        HStack(spacing: 10) {
            Button(action: back) { Image(systemName: "chevron.left") }.glassIcon().keyboardShortcut("[").help("Back").accessibilityLabel("Back")
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                if let subtitle { Text(subtitle).font(.system(size: 11)).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 8)
            trailing
        }.padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 8)
    }
}

extension PageBar where Trailing == EmptyView {
    init(title: String, subtitle: LocalizedStringKey? = nil, back: @escaping () -> Void) { self.init(title: title, subtitle: subtitle, back: back) { EmptyView() } }
}

/// Controls above a page: with a title in the panel, where no window shows one.
struct PageHeader<Controls: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder var controls: Controls
    @Environment(\.surface) private var surface
    var body: some View {
        HStack(spacing: 8) {
            if surface == .panel { Text(title).font(.system(size: 20, weight: .bold)) }
            Spacer(minLength: 8)
            controls
        }.padding(.horizontal, surface == .panel ? 18 : 20).padding(.top, surface == .panel ? 16 : 6).padding(.bottom, 8).frame(minHeight: surface == .panel ? 52 : 44)
    }
}

private struct TrafficTab: View {
    @ObservedObject var app: AppModel
    var body: some View {
        Group { if app.showsUsage { UsagePage(api: app.store.controller) } else { ActivityPage(api: app.store.controller) } }
            .floatingTop {
                PageHeader(title: "Traffic") {
                    NativeSegmentedPicker(label: String(localized: "Traffic"), choices: [(String(localized: "Live"), false), (String(localized: "Usage"), true)], selection: $app.showsUsage, width: 190).frame(width: 190, height: 28)
                }
            }
    }
}

// MARK: - Row

struct ProfileRow: View {
    let app: AppModel
    let profile: ProfileStatus
    let phase: ConnectionPhase
    let hint: RouteHint?
    let pinned: Bool
    let selected: Bool
    let showTraffic: Bool
    let open: () -> Void
    let requestDelete: () -> Void
    var outdated = false
    @State private var hovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Button(action: open) {
                    HStack(spacing: 10) {
                        OrbitBadge(name: profile.name, phase: phase)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 5) {
                                Text(profile.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                                if pinned { Image(systemName: "pin.fill").font(.system(size: 8)).foregroundStyle(.tertiary).accessibilityLabel("Pinned") }
                            }
                            subtitle.font(.system(size: 11)).lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        if selected && !phase.isConnected && !phase.isBusy { Text("↩").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).accessibilityHidden(true) }
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("\(profile.name), \(phase.title)").accessibilityHint("Shows details")
                ConnectionControl(app: app, profile: profile, phase: phase)
            }
            if phase.isConnected && showTraffic { LiveTraffic(model: app.store.trafficModel, name: profile.name) }
            if phase.isConnected && profile.routeStatus == "failed" {
                Label("Routes could not be added", systemImage: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundStyle(Theme.failure)
            }
            if outdated && phase.isConnected { ReconnectNote { app.flow.reconnect(profile) } }
            if phase == .needsCode || phase == .verifying { CodeEntry(flow: app.flow, profile: profile, verifying: phase == .verifying) }
            if let failure = phase.failure { FailureNote(app: app, profile: profile, message: failure) }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background { if selected || hovered && !phase.isBusy && phase.failure == nil { RoundedRectangle(cornerRadius: 12, style: .continuous).fill(selected ? Theme.accent.opacity(0.16) : Theme.fill).padding(4) } }
        .onHover { hovered = $0 }
        .contextMenu { ProfileActions(app: app, profile: profile, phase: phase, requestDelete: requestDelete) }
    }

    @ViewBuilder private var subtitle: some View {
        if let hint {
            HStack(spacing: 5) {
                Text(Format.address(hint.address)).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.accent)
                if !hint.note.isEmpty { Text(hint.note).foregroundStyle(.secondary) }
            }
        } else {
            switch phase {
            case .offline: Text(profile.description.isEmpty ? profile.host : profile.description).foregroundStyle(.secondary)
            case .connected: ConnectedFor(model: app.store.trafficModel, name: profile.name)
            case .needsCode: Text(phase.title).foregroundStyle(Theme.attention)
            case .failed: Text(phase.title).foregroundStyle(Theme.failure)
            default: Text(phase.title).foregroundStyle(.secondary)
            }
        }
    }
}

/// A switch while the tunnel is settled, a way out while it is changing.
struct ConnectionControl: View {
    let app: AppModel
    let profile: ProfileStatus
    let phase: ConnectionPhase
    var body: some View {
        Group {
            switch phase {
            case .connecting, .needsCode, .verifying:
                Button("Cancel") { app.flow.cancel(profile) }.buttonStyle(SoftButtonStyle())
            case .disconnecting: ProgressView().controlSize(.small)
            default:
                Toggle(profile.name, isOn: Binding(get: { phase.isConnected }, set: { _ in app.flow.toggle(profile) }))
                    .toggleStyle(.switch).controlSize(.small).labelsHidden().tint(Theme.live)
                    .disabled(!app.store.controllerAvailable)
                    .help(phase.isConnected ? "Disconnect" : "Connect")
            }
        }.frame(minWidth: 38, alignment: .trailing)
    }
}

struct SoftButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Surface(configuration: configuration) }

    private struct Surface: View {
        let configuration: Configuration
        @State private var hovered = false
        var body: some View {
            configuration.label.font(.system(size: 11, weight: .medium)).padding(.horizontal, 9).frame(height: 22)
                .background(configuration.isPressed ? Color.primary.opacity(0.16) : hovered ? Color.primary.opacity(0.12) : Color.primary.opacity(0.07), in: Capsule())
                .contentShape(Capsule()).onHover { hovered = $0 }
        }
    }
}

extension View {
    /// Round floating control. Menus and buttons share it, so the two always line up.
    @ViewBuilder func glassIcon() -> some View {
        if #available(macOS 26.0, *) { labelStyle(.iconOnly).buttonStyle(.glass).buttonBorderShape(.circle).controlSize(.large).tint(nil).foregroundStyle(.primary) }
        else { buttonStyle(IconButtonStyle()) }
    }
}

struct IconButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Surface(configuration: configuration) }

    private struct Surface: View {
        let configuration: Configuration
        @State private var hovered = false
        var body: some View {
            configuration.label.labelStyle(.iconOnly).font(.system(size: 13, weight: .medium)).foregroundStyle(Color.primary.opacity(0.75))
                .frame(width: 30, height: 30)
                .background(Color.primary.opacity(configuration.isPressed ? 0.17 : hovered ? 0.12 : 0.07), in: Circle())
                .contentShape(Circle()).onHover { hovered = $0 }
        }
    }
}

struct ProfileActions: View {
    let app: AppModel
    let profile: ProfileStatus
    let phase: ConnectionPhase
    let requestDelete: () -> Void
    @Environment(\.surface) private var surface
    var body: some View {
        Button(phase.isConnected ? "Disconnect" : phase.isBusy ? "Cancel" : "Connect") { app.flow.toggle(profile) }.disabled(!app.store.controllerAvailable)
        if phase.isConnected { Button("Reconnect") { app.flow.reconnect(profile) } }
        Divider()
        Button("Edit Profile…") { app.edit(profile.name, on: surface) }
        Button("Manage Addresses…") { app.edit(profile.name, tab: .routes, on: surface) }
        Button("View Logs") { app.showLogs(profile.name, on: surface) }
        Divider()
        Button("Copy Gateway") { Clipboard.copy(profile.host) }
        Button(app.organizer.pinned.contains(profile.name) ? "Unpin" : "Pin to Top") { withAnimation { app.organizer.togglePin(profile.name) } }
        Divider()
        Button("Delete Profile…", role: .destructive, action: requestDelete)
    }
}

// MARK: - Live values (the only views that redraw every second)

private struct TotalRates: View {
    @ObservedObject var model: TrafficModel
    var body: some View {
        let items = model.snapshot.items.values
        RatePair(down: items.reduce(0) { $0 + $1.receiveBps }, up: items.reduce(0) { $0 + $1.sendBps })
    }
}

struct RatePair: View {
    let down: Double
    let up: Double
    var body: some View {
        HStack(spacing: 8) {
            Text("↓ \(Format.rate(down))").accessibilityLabel(Text("Download \(Format.rate(down))"))
            Text("↑ \(Format.rate(up))").accessibilityLabel(Text("Upload \(Format.rate(up))"))
        }.font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
    }
}

private struct ConnectedFor: View {
    @ObservedObject var model: TrafficModel
    let name: String
    var body: some View {
        if let traffic = model.snapshot.items[name], traffic.duration > 0 {
            Text(String(format: String(localized: "Connected for %@"), Format.duration(traffic.duration))).monospacedDigit().foregroundStyle(.secondary)
        } else { Text("Connected").foregroundStyle(.secondary) }
    }
}

private struct LiveTraffic: View {
    @ObservedObject var model: TrafficModel
    let name: String
    var body: some View {
        if let traffic = model.snapshot.items[name] {
            HStack(spacing: 12) {
                RatePair(down: traffic.receiveBps, up: traffic.sendBps)
                TrafficSparkline(values: model.snapshot.history[name] ?? []).frame(height: 18)
            }.padding(.leading, 44)
        }
    }
}

// MARK: - Inline prompts

struct CodeEntry: View {
    @ObservedObject var flow: ConnectionFlow
    let profile: ProfileStatus
    let verifying: Bool
    @FocusState private var focused: Bool

    private var code: Binding<String> { Binding(get: { flow.codes[profile.name] ?? "" }, set: { flow.codes[profile.name] = $0 }) }
    private var empty: Bool { code.wrappedValue.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        HStack(spacing: 8) {
            TextField("Code from your authenticator", text: code)
                .textFieldStyle(.plain).textContentType(.oneTimeCode)
                .font(.system(size: empty ? 12 : 16, weight: empty ? .regular : .semibold, design: empty ? .default : .monospaced))
                .focused($focused).disabled(verifying).onSubmit { flow.submitCode(profile) }
                .padding(.horizontal, 10).frame(height: 32)
                .background(Theme.fill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(focused ? Theme.attention : Theme.hairline, lineWidth: focused ? 1.5 : 1))
                .accessibilityLabel("Verification code for \(profile.name)")
            if verifying { ProgressView().controlSize(.small).frame(width: 60) }
            else { Button("Verify") { flow.submitCode(profile) }.nativeGlassButton(prominent: true).disabled(empty) }
        }.onAppear { DispatchQueue.main.async { focused = true } }
    }
}

struct FailureNote: View {
    let app: AppModel
    let profile: ProfileStatus
    let message: String
    @Environment(\.surface) private var surface
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(message).font(.system(size: 11)).lineLimit(4).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            HStack(spacing: 6) {
                Button("Try Again") { app.flow.connect(profile) }
                Button("Logs") { app.showLogs(profile.name, on: surface) }
                Button("Edit") { app.edit(profile.name, on: surface) }
                Spacer(minLength: 0)
                Button { app.flow.dismissFailure(profile.name) } label: { Image(systemName: "xmark") }.accessibilityLabel("Dismiss")
            }.buttonStyle(SoftButtonStyle())
        }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.failure.opacity(0.09), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

/// Saved settings reach a live tunnel only when it is opened again. Say so where it matters.
struct ReconnectNote: View {
    let reconnect: () -> Void
    var body: some View {
        HStack(spacing: 8) {
            Label("Changes apply after reconnecting", systemImage: "arrow.triangle.2.circlepath").font(.system(size: 11)).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Button("Reconnect", action: reconnect).buttonStyle(SoftButtonStyle())
        }
    }
}

struct Banner<Actions: View>: View {
    let icon: String
    let color: Color
    let message: String
    @ViewBuilder var actions: Actions
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon).foregroundStyle(color)
            Text(message).fixedSize(horizontal: false, vertical: true).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            HStack { actions }.buttonStyle(SoftButtonStyle())
        }.font(.system(size: 12)).padding(10).background(color.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// Arrow keys and Return belong to the list even while the search field is typing.
struct KeyMonitor: NSViewRepresentable {
    let handle: (NSEvent) -> Bool
    func makeNSView(context: Context) -> MonitorView { MonitorView() }
    func updateNSView(_ view: MonitorView, context: Context) { view.handle = handle }

    final class MonitorView: NSView {
        var handle: (NSEvent) -> Bool = { _ in false }
        private var monitor: Any?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = window == nil ? nil : NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let window = self.window, event.window === window, window.attachedSheet == nil else { return event }
                return self.handle(event) ? nil : event
            }
        }
        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }
}
