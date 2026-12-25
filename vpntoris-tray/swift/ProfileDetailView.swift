import SwiftUI

struct ProfileDetailView: View {
    @ObservedObject var app: AppModel
    let profile: ProfileStatus
    let requestDelete: () -> Void
    @ObservedObject private var store: VPNStore
    @ObservedObject private var flow: ConnectionFlow
    @ObservedObject private var organizer: ProfileOrganizer
    @State private var stored: VPNProfile?
    @AppStorage("display.showPopoverTraffic") private var showTraffic = true

    init(app: AppModel, profile: ProfileStatus, requestDelete: @escaping () -> Void) {
        self.app = app
        self.profile = profile
        self.requestDelete = requestDelete
        store = app.store
        flow = app.flow
        organizer = app.organizer
    }

    var body: some View {
        let phase = flow.phase(profile)
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    hero(phase)
                    if !store.error.isEmpty {
                        Banner(icon: "exclamationmark.circle.fill", color: Theme.failure, message: store.error) { Button("Dismiss") { store.error = "" } }
                    }
                    if phase.isConnected && showTraffic { TrafficBlock(model: store.trafficModel, name: profile.name) }
                    if flow.outdated.contains(profile.name) && phase.isConnected { Card { ReconnectNote { flow.reconnect(profile) } } }
                    SectionLabel(title: "Addresses").padding(.top, 6)
                    addresses
                    SectionLabel(title: "Stay connected").padding(.top, 6)
                    switches
                    SectionLabel(title: "Details").padding(.top, 6)
                    details
                }.padding(.horizontal, 12).padding(.top, 4).padding(.bottom, 14)
            }.scrollIndicators(.never).fadingBottom()
            .floatingTop {
                PageBar(title: "", back: app.pop) {
                    Menu { ProfileActions(app: app, profile: profile, phase: phase, requestDelete: requestDelete) } label: { Image(systemName: "ellipsis") }
                        .menuIndicator(.hidden).menuStyle(.button).glassIcon().fixedSize().accessibilityLabel("Actions for \(profile.name)")
                }
            }
            .onAppear { stored = store.storedProfile(named: profile.name) }
            .onReceive(store.$profiles) { _ in stored = store.storedProfile(named: profile.name) }
    }

    private func hero(_ phase: ConnectionPhase) -> some View {
        VStack(spacing: 12) {
            OrbitBadge(name: profile.name, phase: phase, size: 76)
            VStack(spacing: 3) {
                Text(profile.name).font(.system(size: 18, weight: .semibold)).multilineTextAlignment(.center)
                Text(status(phase)).font(.system(size: 12)).foregroundStyle(phase == .needsCode ? Theme.attention : phase.failure != nil ? Theme.failure : Color.secondary)
            }
            if phase == .needsCode || phase == .verifying { CodeEntry(flow: flow, profile: profile, verifying: phase == .verifying) }
            if let failure = phase.failure { FailureNote(app: app, profile: profile, message: failure) }
            else { mainButton(phase) }
            shortcuts
        }.frame(maxWidth: .infinity).padding(.bottom, 6)
    }

    private func status(_ phase: ConnectionPhase) -> String {
        if phase == .offline, let last = organizer.usage[profile.name]?.last { return String(format: String(localized: "Last connected %@"), Format.relative(last)) }
        return phase.title
    }

    @ViewBuilder private func mainButton(_ phase: ConnectionPhase) -> some View {
        let title: LocalizedStringKey = phase.isConnected ? "Disconnect" : phase == .disconnecting ? "Disconnecting…" : phase.isBusy ? "Cancel" : "Connect"
        Button { flow.toggle(profile) } label: { Text(title).font(.system(size: 13, weight: .semibold)).frame(width: 150) }
            .nativeGlassButton(prominent: phase == .offline).controlSize(.large)
            .disabled(!store.controllerAvailable || phase == .disconnecting)
    }

    @ViewBuilder private var addresses: some View {
        let notes = store.routeNotes[profile.name] ?? [:]
        let list = Self.addresses(profile.routes)
        Card(padding: 0) {
            if list.isEmpty {
                Text("No address goes through this VPN yet.").font(.system(size: 12)).foregroundStyle(.secondary).padding(12)
            }
            VStack(spacing: 0) {
                ForEach(list, id: \.self) { address in
                    AddressRow(address: address, note: notes[address] ?? "", save: { try store.updateRouteNote(profile: profile.name, address: address, note: $0) },
                               remove: { try app.removeAddress(address, from: profile.name) })
                    Divider().opacity(0.6).padding(.leading, 12)
                }
                AddAddressRow { try app.addAddresses($0, to: profile.name) }
            }
        }
    }

    static func addresses(_ routes: String) -> [String] {
        var seen = Set<String>()
        return RouteEntry.entries(routes: routes).map { (try? RouteEntry.canonicalAddress($0.address)) ?? $0.address }.filter { seen.insert($0).inserted }
    }

    private var details: some View {
        Card(padding: 0) {
            VStack(spacing: 0) {
                fact("Gateway", gateway, copy: true)
                if profile.gatewayCount > 1, profile.activeGateway != profile.host { fact("Active gateway", profile.activeGateway, copy: true) }
                fact("Type", VPNKind.name(profile.type, protocol: profile.protocol))
                if let user = stored?.user, !user.isEmpty { fact("Username", user, copy: true) }
                if let domains = stored?.domains, !domains.isEmpty { fact("Domains", domains) }
                fact("Verification code", String(localized: profile.twoFactor ? "Asked every time" : "Not used"), last: true)
            }
        }
    }

    /// The three things people open a profile for, one click away.
    private var shortcuts: some View {
        let pinned = organizer.pinned.contains(profile.name)
        return GlassGroup(spacing: 8) {
            HStack(spacing: 8) {
                shortcut("Edit", "pencil") { app.edit(profile.name, on: .panel) }
                shortcut("Logs", "text.alignleft") { app.showLogs(profile.name, on: .panel) }
                shortcut(pinned ? "Unpin" : "Pin", pinned ? "pin.slash" : "pin") { withAnimation(Motion.page) { organizer.togglePin(profile.name) } }
            }
        }
    }

    private func shortcut(_ title: LocalizedStringKey, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 14, weight: .medium)).frame(height: 16)
                Text(title).font(.system(size: 11, weight: .medium)).lineLimit(1)
            }.frame(maxWidth: .infinity).frame(height: 48).contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }.buttonStyle(.plain).glass(in: RoundedRectangle(cornerRadius: 14, style: .continuous), interactive: true)
    }

    private var switches: some View {
        Card(padding: 0) {
            VStack(spacing: 0) {
                toggle("Reconnect automatically", stored?.autoReconnect ?? profile.autoReconnect) { try app.setAutoReconnect($0, for: profile.name) }
                Divider().opacity(0.6).padding(.leading, 12)
                toggle("Connect when VPNToris opens", stored?.connectOnLaunch ?? false) { on in try app.update(profile.name) { $0.connectOnLaunch = on } }
                    .disabled(profile.twoFactor).help(profile.twoFactor ? "Not available for connections that ask for a code." : "")
            }
        }
    }

    private func toggle(_ title: LocalizedStringKey, _ on: Bool, _ change: @escaping (Bool) throws -> Void) -> some View {
        Toggle(isOn: Binding(get: { on }, set: { value in
            do { try change(value); stored = store.storedProfile(named: profile.name) } catch { store.error = error.localizedDescription }
        })) { Text(title).font(.system(size: 12)).frame(maxWidth: .infinity, alignment: .leading) }
            .toggleStyle(.switch).controlSize(.mini).padding(.horizontal, 12).frame(height: 34)
    }

    private var gateway: String {
        guard let port = stored?.port, !port.isEmpty, port != "443" else { return profile.host }
        return "\(profile.host):\(port)"
    }

    private func fact(_ title: LocalizedStringKey, _ value: String, copy: Bool = false, last: Bool = false) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(title).foregroundStyle(.secondary)
                Spacer(minLength: 12)
                Text(value).lineLimit(1).truncationMode(.middle).textSelection(.enabled).help(value)
                if copy { CopyButton(value: value).padding(.trailing, -4) }
            }.font(.system(size: 12)).padding(.horizontal, 12).frame(height: 32)
            if !last { Divider().opacity(0.6).padding(.leading, 12) }
        }
    }
}

private struct TrafficBlock: View {
    @ObservedObject var model: TrafficModel
    let name: String
    var body: some View {
        if let traffic = model.snapshot.items[name] {
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top) {
                        figure("Download", "arrow.down", Format.rate(traffic.receiveBps), traffic.received)
                        figure("Upload", "arrow.up", Format.rate(traffic.sendBps), traffic.sent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Duration").font(.system(size: 11)).foregroundStyle(.secondary)
                            Text(Format.duration(traffic.duration)).font(.system(size: 15, weight: .semibold).monospacedDigit())
                        }
                    }
                    TrafficSparkline(values: model.snapshot.history[name] ?? []).frame(height: 40)
                }
            }
        }
    }
    private func figure(_ title: LocalizedStringKey, _ icon: String, _ rate: String, _ total: UInt64) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(title, systemImage: icon).font(.system(size: 11)).foregroundStyle(.secondary).labelStyle(TightLabelStyle())
            Text(rate).font(.system(size: 15, weight: .semibold).monospacedDigit())
            Text(String(format: String(localized: "%@ total"), Format.bytes(total))).font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct TightLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View { HStack(spacing: 3) { configuration.icon.imageScale(.small); configuration.title } }
}

/// The address copies on click, the note edits on click. A draft survives controller refreshes,
/// and saving touches only the notes file.
struct AddressRow: View {
    let address: String
    let note: String
    let save: (String) throws -> Void
    let remove: () throws -> Void
    @State private var editing = false
    @State private var confirming = false
    @State private var draft = ""
    @State private var failure = ""
    @State private var hovered = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(Format.address(address)).font(.system(size: 12, weight: .medium, design: .monospaced)).textSelection(.enabled)
                    if !editing {
                        Button(action: begin) {
                            Text(note.isEmpty ? String(localized: "Add note…") : note)
                                .font(.system(size: 12)).foregroundStyle(note.isEmpty ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.secondary))
                                .multilineTextAlignment(.leading).lineLimit(3).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityLabel(note.isEmpty ? "Add a note for \(address)" : "Edit note for \(address): \(note)")
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                if !editing {
                    HStack(spacing: 2) {
                        Button(action: begin) { Image(systemName: "pencil").font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 20, height: 20).contentShape(Rectangle()) }
                            .buttonStyle(.plain).help("Edit note").accessibilityHidden(true)
                        CopyButton(value: Format.address(address), help: "Copy address")
                    }.opacity(hovered ? 1 : 0.35)
                }
            }
            if editing {
                TextField("What is this address for?", text: $draft, axis: .vertical).lineLimit(1...5).textFieldStyle(.plain).font(.system(size: 12))
                    .focused($focused).onExitCommand(perform: cancel).onSubmit(commit)
                    .padding(8).background(Theme.fill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Theme.accent.opacity(focused ? 0.55 : 0.2)))
                    .accessibilityLabel("Note for \(address)")
                if !failure.isEmpty { Text(failure).font(.system(size: 11)).foregroundStyle(Theme.failure).fixedSize(horizontal: false, vertical: true) }
                HStack(spacing: 6) {
                    Button { if confirming { do { try remove() } catch { failure = error.localizedDescription } } else { confirming = true } } label: {
                        Text(confirming ? "Remove address and note?" : "Remove…").foregroundStyle(Theme.failure)
                    }.buttonStyle(SoftButtonStyle())
                    Spacer()
                    Button("Cancel", action: cancel).buttonStyle(SoftButtonStyle())
                    Button("Save Note", action: commit).nativeGlassButton(prominent: true).controlSize(.small)
                }
            }
        }.padding(.horizontal, 12).padding(.vertical, 9).onHover { hovered = $0 }
    }

    private func begin() { draft = note; failure = ""; confirming = false; editing = true; DispatchQueue.main.async { focused = true } }
    private func cancel() { editing = false; focused = false; failure = "" }
    private func commit() { do { try save(draft); cancel() } catch { failure = error.localizedDescription } }
}

/// Type or paste an address and press Return; it is saved on the spot.
private struct AddAddressRow: View {
    let add: (String) throws -> Void
    @State private var text = ""
    @State private var failure = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: "plus.circle.fill").foregroundStyle(text.isEmpty ? AnyShapeStyle(.tertiary) : AnyShapeStyle(Theme.accent))
                TextField("Add an address, e.g. 10.0.0.8 or 10.0.0.0/24", text: $text).textFieldStyle(.plain).font(.system(size: 12)).onSubmit(commit).onChange(of: text) { _ in failure = "" }
                if !text.trimmingCharacters(in: .whitespaces).isEmpty { Button("Add", action: commit).buttonStyle(SoftButtonStyle()) }
            }
            if !failure.isEmpty { Text(failure).font(.system(size: 11)).foregroundStyle(Theme.failure).fixedSize(horizontal: false, vertical: true) }
        }.padding(.horizontal, 12).padding(.vertical, 9)
    }
    private func commit() { do { try add(text); text = "" } catch { failure = error.localizedDescription } }
}
