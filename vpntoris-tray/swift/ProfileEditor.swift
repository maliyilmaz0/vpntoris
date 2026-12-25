import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct ProfileEditor: View {
    @Environment(\.surface) private var surface
    let close: () -> Void
    @State var profile: VPNProfile
    @State private var ipsec: IPSecSettings
    @State private var configDropActive = false
    @State private var configImportError = ""
    let title: String
    @State private var entries: [RouteEntry]
    @State private var selectedTab: ProfileEditorTab
    @State private var saveError = ""
    @State private var clearPassword = false
    @State private var clearPSK = false
    @State private var showConfig = false
    @FocusState private var focusedAddress: UUID?
    let hasSavedCredentials: Bool
    let onSave: (VPNProfile, Bool, Bool) throws -> Void

    init(app: AppModel, value: ProfileEditorPresentation, close: @escaping () -> Void) {
        let profile = value.profile
        hasSavedCredentials = value.oldName != nil
        title = value.oldName == nil ? "New Connection" : "Edit Connection"
        _entries = State(initialValue: RouteEntry.entries(routes: profile.routes, notes: profile.routeNotes ?? [:]))
        _selectedTab = State(initialValue: value.tab)
        _profile = State(initialValue: profile)
        _ipsec = State(initialValue: profile.ipsec ?? IPSecSettings())
        onSave = { try app.save($0, from: value, clearPassword: $1, clearPSK: $2) }
        self.close = close
    }

    private var missing: Bool { [profile.name, profile.host].contains { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }
    private var heading: String { profile.name.isEmpty ? NSLocalizedString(title, comment: "") : profile.name }
    private var kind: String { VPNKind.name(profile.type, protocol: profile.openConnectProtocol ?? "anyconnect") }
    private func tabs(width: CGFloat) -> some View {
        NativeSegmentedPicker(label: String(localized: "Profile section"), choices: ProfileEditorTab.allCases.map { (NSLocalizedString($0.rawValue, comment: ""), $0) }, selection: $selectedTab, width: width)
            .frame(width: width, height: 28)
    }

    var body: some View { if surface == .panel { page } else { sheet } }

    /// The panel keeps Cancel and Save in reach at the top while the form scrolls below.
    private var page: some View {
        form.floatingTop {
            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    Button("Cancel", action: close).nativeGlassButton().keyboardShortcut(.cancelAction)
                    VStack(spacing: 0) {
                        Text(heading).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                        Text(kind).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                    }.frame(maxWidth: .infinity)
                    Button("Save", action: saveProfile).nativeGlassButton(prominent: true).keyboardShortcut(.defaultAction).disabled(missing)
                }.controlSize(.large)
                tabs(width: 368)
                if !saveError.isEmpty {
                    Label(saveError, systemImage: "exclamationmark.circle.fill").font(.system(size: 12)).foregroundStyle(Theme.failure)
                        .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("profile-save-error")
                }
            }.padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 8)
        }
    }

    private var form: some View {
        Form {
            switch selectedTab {
            case .connection: connectionSettings
            case .routes: routeSettings
            case .advanced: advancedSettings
            }
        }.pageForm()
    }

    private var sheet: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                OrbitBadge(name: profile.name.isEmpty ? "?" : profile.name, phase: .offline, size: 38)
                VStack(alignment: .leading, spacing: 1) {
                    Text(heading).font(.title3.weight(.semibold)).lineLimit(1)
                    Text(kind).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                tabs(width: 300)
            }.padding(.horizontal, 20).padding(.vertical, 14)
            Divider()
            form
            Divider()
            HStack(spacing: 10) {
                if saveError.isEmpty { Text(missing ? "Enter a name and a gateway to save." : "Changes apply when you save.").foregroundStyle(.secondary) }
                else { Label(saveError, systemImage: "exclamationmark.circle.fill").foregroundStyle(Theme.failure).lineLimit(3).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("profile-save-error") }
                Spacer()
                Button("Cancel", action: close).keyboardShortcut(.cancelAction)
                Button("Save", action: saveProfile).keyboardShortcut(.defaultAction).disabled(missing)
            }.font(.callout).controlSize(.large).padding(.horizontal, 20).padding(.vertical, 14)
        }.frame(width: 640, height: 570).tint(Theme.accentFill)
    }

    // MARK: Connection

    @ViewBuilder private var connectionSettings: some View {
        Section {
            TextField("Name", text: $profile.name, prompt: Text("Work VPN")).accessibilityIdentifier("profile-name")
            TextField("Description", text: $profile.description, prompt: Text("Optional"))
            Picker("VPN type", selection: $profile.type) {
                Text(verbatim: "FortiGate SSL VPN").tag("openfortivpn")
                Text(verbatim: "FortiGate IPsec").tag("ipsec")
                Text(verbatim: "GlobalProtect / OpenConnect").tag("openconnect")
                Text(verbatim: "OpenVPN").tag("openvpn")
            }
            if profile.type == "openconnect" {
                Picker("Gateway protocol", selection: Binding(get: { profile.openConnectProtocol ?? "anyconnect" }, set: { profile.openConnectProtocol = $0 })) {
                    ForEach(["anyconnect", "gp", "pulse", "nc", "f5", "fortinet", "array"], id: \.self) { Text(verbatim: VPNKind.name("openconnect", protocol: $0)).tag($0) }
                }
                Toggle("Use browser-based SAML / SSO", isOn: Binding(get: { profile.externalBrowser ?? false }, set: { profile.externalBrowser = $0 }))
            }
        }
        if profile.type == "openvpn" { openVPNSettings }
        Section("Gateway") {
            TextField("Address", text: $profile.host, prompt: Text(verbatim: "vpn.example.com")).accessibilityIdentifier("profile-host")
            TextField("Port", text: $profile.port, prompt: Text(verbatim: "443"))
            if !profile.port.isEmpty && !(1...65535).contains(Int(profile.port) ?? 0) { Text("A port is a number between 1 and 65535.").font(.callout).foregroundStyle(Theme.failure) }
        }
        Section {
            TextField("Username", text: $profile.user, prompt: Text("Optional"))
            SecureField("Password", text: $profile.password, prompt: Text(hasSavedCredentials ? "Leave blank to keep saved password" : "Optional")).disabled(clearPassword)
            if hasSavedCredentials { Toggle("Remove saved password", isOn: $clearPassword) }
            Toggle("Ask for a verification code (2FA / OTP)", isOn: Binding(get: { profile.twoFactor ?? false }, set: { profile.twoFactor = $0 }))
        } header: { Text("Sign in") } footer: { Text("Credentials are stored in your macOS Keychain.") }
    }

    private var openVPNSettings: some View {
        Section("Configuration file") {
            HStack(spacing: 12) {
                Image(systemName: profile.config.isEmpty ? "arrow.down.doc" : "checkmark.circle.fill").font(.title2).foregroundStyle(profile.config.isEmpty ? Color.secondary : Theme.live)
                VStack(alignment: .leading, spacing: 2) {
                    Text(profile.config.isEmpty ? "Drop an .ovpn file here" : "Configuration loaded")
                    Text(profile.config.isEmpty ? String(localized: "Its gateway and port are filled in for you.") : Format.bytes(UInt64(profile.config.utf8.count))).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button(profile.config.isEmpty ? "Choose File…" : "Replace…", action: chooseOpenVPNConfig)
            }.padding(6).background(configDropActive ? Theme.accent.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 8))
                .onDrop(of: [UTType.fileURL.identifier], isTargeted: $configDropActive, perform: loadOpenVPNDrop)
            if !configImportError.isEmpty { Text(configImportError).foregroundStyle(Theme.failure) }
            DisclosureGroup("Edit as text", isExpanded: $showConfig) {
                TextEditor(text: $profile.config).font(.system(size: 11, design: .monospaced)).frame(height: 170)
            }
        }
    }

    // MARK: Addresses

    @ViewBuilder private var routeSettings: some View {
        Section {
            if entries.isEmpty { Text("Only the addresses listed here go through this VPN. Everything else keeps using your normal connection.").foregroundStyle(.secondary) }
            ForEach($entries) { $entry in
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 8) {
                        TextField("IP address or CIDR", text: $entry.address, prompt: Text(verbatim: "10.0.0.0/24")).monospaced().focused($focusedAddress, equals: entry.id).frame(width: surface == .panel ? 138 : 180)
                            .onChange(of: entry.address) { value in splitPasted(value, into: entry.id) }
                        TextField("Note", text: $entry.note, prompt: Text(surface == .panel ? "Note" : "Note, e.g. Production database"), axis: .vertical).lineLimit(1...4)
                        Button { entries.removeAll { $0.id == entry.id } } label: { Image(systemName: "minus.circle.fill").symbolRenderingMode(.hierarchical) }
                            .buttonStyle(.plain).foregroundStyle(.secondary).help("Remove this address and its note").accessibilityLabel("Remove \(entry.address.isEmpty ? String(localized: "address") : entry.address)")
                    }.labelsHidden().textFieldStyle(.roundedBorder)
                    if let problem = problem(entry) { Text(problem).font(.callout).foregroundStyle(Theme.failure) }
                }
            }
            Button {
                let entry = RouteEntry()
                entries.append(entry)
                DispatchQueue.main.async { focusedAddress = entry.id }
            } label: { Label("Add Address", systemImage: "plus") }.accessibilityIdentifier("add-route")
        } header: { Text("Addresses behind this VPN") } footer: { Text("Paste several at once, separated by commas or lines. Notes stay on this Mac.") }
        Section {
            TextField("Domains", text: Binding(get: { profile.domains ?? "" }, set: { profile.domains = $0 }), prompt: Text(verbatim: "corp.example.com"))
            TextField("DNS servers", text: Binding(get: { profile.dnsServers ?? "" }, set: { profile.dnsServers = $0 }), prompt: Text(verbatim: "10.0.0.53"))
        } header: { Text("Private domains") } footer: { Text("Optional. Fill in both to resolve internal names through this VPN.") }
    }

    /// Flag a finished-looking mistake, but stay quiet while an address is still being typed.
    private func problem(_ entry: RouteEntry) -> String? {
        let value = entry.address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, focusedAddress != entry.id else { return nil }
        guard let canonical = try? RouteEntry.canonicalAddress(value) else { return RouteError.invalid(value).localizedDescription }
        let twins = entries.filter { (try? RouteEntry.canonicalAddress($0.address)) == canonical }
        return twins.count > 1 && twins.first?.id != entry.id ? RouteError.duplicate(canonical).localizedDescription : nil
    }

    private func splitPasted(_ value: String, into id: UUID) {
        let parts = RouteEntry.entries(routes: value)
        guard parts.count > 1, let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].address = parts[0].address
        entries.insert(contentsOf: parts.dropFirst(), at: index + 1)
    }

    // MARK: Advanced

    @ViewBuilder private var advancedSettings: some View {
        Section("Stay connected") {
            Toggle("Reconnect automatically", isOn: Binding(get: { profile.autoReconnect ?? true }, set: { profile.autoReconnect = $0 }))
            Toggle(isOn: Binding(get: { profile.connectOnLaunch ?? false }, set: { profile.connectOnLaunch = $0 })) {
                Text("Connect when VPNToris opens")
                if profile.twoFactor ?? false { Text("Not available for connections that ask for a code.") }
            }.disabled(profile.twoFactor ?? false)
        }
        Section {
            TextField("Address", text: Binding(get: { profile.backupGateways ?? "" }, set: { profile.backupGateways = $0 }), prompt: Text(verbatim: "vpn-backup.example.com"), axis: .vertical).lineLimit(1...4)
            Stepper(value: Binding(get: { max(profile.failoverThreshold ?? 2, 1) }, set: { profile.failoverThreshold = $0 }), in: 1...10) {
                LabeledContent("Switch after failed attempts", value: "\(max(profile.failoverThreshold ?? 2, 1))")
            }
        } header: { Text("Backup gateways") } footer: { Text("Optional fallback gateways, one per line.") }
        if profile.type == "ipsec" { ipsecSettings }
    }

    @ViewBuilder private var ipsecSettings: some View {
        Section("IPsec") {
            LabeledContent("IKE version") {
                NativeSegmentedPicker(label: "IKE", choices: [("IKEv1", 1), ("IKEv2", 2)], selection: $ipsec.ikeVersion, width: 160).frame(width: 160, height: 28)
                    .onChange(of: ipsec.ikeVersion) { version in if version == 1 && ipsec.authMode == "eap" { ipsec.authMode = "xauth" } }
            }
            if ipsec.ikeVersion == 1 { Picker("Exchange mode", selection: $ipsec.ikeMode) { Text("Main").tag("main"); Text("Aggressive").tag("aggressive") } }
            Picker("Extended authentication", selection: $ipsec.authMode) { Text("None").tag("none"); Text(verbatim: "XAuth").tag("xauth"); if ipsec.ikeVersion == 2 { Text(verbatim: "EAP").tag("eap") } }
            SecureField("Pre-shared key", text: $ipsec.preSharedKey, prompt: Text(hasSavedCredentials ? "Leave blank to keep saved pre-shared key" : "Optional")).disabled(clearPSK)
            if hasSavedCredentials { Toggle("Remove saved pre-shared key", isOn: $clearPSK) }
            Toggle("Mode Config / virtual IP", isOn: $ipsec.modeConfig)
            Toggle("NAT Traversal", isOn: $ipsec.natTraversal)
            Toggle("Force UDP encapsulation", isOn: $ipsec.forceEncap)
            if ipsec.ikeVersion == 2 { Toggle("MOBIKE", isOn: $ipsec.mobike) }
        }
        Section("Phase 1 (IKE SA)") {
            algorithm("Encryption", $ipsec.ikeEncryption, encryptionAlgorithms)
            algorithm("Authentication", $ipsec.ikeIntegrity, authenticationAlgorithms)
            if ipsec.ikeVersion == 2 { algorithm("PRF", $ipsec.ikePRF, prfAlgorithms) }
            algorithm("DH Group", $ipsec.dhGroups, dhGroups)
            TextField("Key life (seconds)", value: $ipsec.ikeLifetime, format: .number)
            TextField("Local ID", text: $ipsec.localID)
            TextField("Remote ID", text: $ipsec.remoteID)
            Picker("Dead peer detection", selection: $ipsec.dpdAction) { Text("Restart").tag("restart"); Text("Clear").tag("clear"); Text("Hold").tag("trap"); Text("None").tag("none") }
            TextField("Detection delay (seconds)", value: $ipsec.dpdDelay, format: .number)
            TextField("Detection timeout (seconds)", value: $ipsec.dpdTimeout, format: .number)
            Picker("Fragmentation", selection: $ipsec.fragmentation) { Text("Yes").tag("yes"); Text("Accept").tag("accept"); Text("No").tag("no") }
        }
        Section("Phase 2 (CHILD SA / ESP)") {
            ForEach(Array((ipsec.phase2Proposals ?? []).indices), id: \.self) { index in
                HStack {
                    Picker("Encryption", selection: Binding(get: { proposal(index).encryption }, set: { ipsec.phase2Proposals?[index].encryption = $0 })) { ForEach(encryptionAlgorithms, id: \.self) { Text(verbatim: $0.uppercased()).tag($0) } }
                    Picker("Authentication", selection: Binding(get: { proposal(index).authentication }, set: { ipsec.phase2Proposals?[index].authentication = $0 })) { ForEach(authenticationAlgorithms, id: \.self) { Text(verbatim: $0.uppercased()).tag($0) } }
                    Button { ipsec.phase2Proposals?.remove(at: index) } label: { Image(systemName: "minus.circle.fill").symbolRenderingMode(.hierarchical) }.buttonStyle(.plain).foregroundStyle(.secondary).disabled((ipsec.phase2Proposals?.count ?? 0) <= 1).accessibilityLabel("Remove proposal")
                }
            }
            Button("Add Proposal", systemImage: "plus") { ipsec.phase2Proposals = (ipsec.phase2Proposals ?? []) + [IPSecProposal()] }
            Toggle("Perfect forward secrecy", isOn: $ipsec.pfs)
            if ipsec.pfs { TextField("PFS DH groups", text: $ipsec.pfsGroups) }
            TextField("Key life (seconds)", value: $ipsec.childLifetime, format: .number)
            TextField("Key life (KB)", value: $ipsec.childLifetimeKB, format: .number)
            TextField("Replay window", value: $ipsec.replayWindow, format: .number)
            TextField("Local traffic selectors", text: $ipsec.localSelectors)
            TextField("Remote traffic selectors", text: $ipsec.remoteSelectors, prompt: Text("Uses the VPN addresses"))
        }
    }

    private func proposal(_ index: Int) -> IPSecProposal {
        let all = ipsec.phase2Proposals ?? []
        return all.indices.contains(index) ? all[index] : IPSecProposal()
    }

    /// A stored list of algorithms stays selectable as is, so opening a profile never narrows it.
    private func algorithm(_ title: LocalizedStringKey, _ value: Binding<String>, _ options: [String]) -> some View {
        Picker(title, selection: value) {
            if !options.contains(value.wrappedValue) { Text(verbatim: value.wrappedValue).tag(value.wrappedValue) }
            ForEach(options, id: \.self) { Text(verbatim: $0.uppercased()).tag($0) }
        }
    }
    private var encryptionAlgorithms: [String] { ["aes128", "aes192", "aes256", "aes128gcm16", "aes256gcm16", "chacha20poly1305", "3des", "des"] }
    private var authenticationAlgorithms: [String] { ["md5", "sha1", "sha256", "sha384", "sha512"] }
    private var prfAlgorithms: [String] { ["prfmd5", "prfsha1", "prfsha256", "prfsha384", "prfsha512"] }
    private var dhGroups: [String] { ["1", "2", "5", "14", "15", "16", "17", "18", "19", "20", "21", "31", "32"] }

    // MARK: Saving and importing

    private func saveProfile() {
        do {
            let validated: (routes: String, notes: [String: String])
            do { validated = try RouteEntry.validated(entries) }
            catch { selectedTab = .routes; throw error }
            var saved = profile
            saved.name = saved.name.trimmingCharacters(in: .whitespacesAndNewlines)
            saved.host = saved.host.trimmingCharacters(in: .whitespacesAndNewlines)
            saved.routes = validated.routes
            saved.routeNotes = validated.notes
            if saved.type == "ipsec" { saved.ipsec = ipsec }
            try onSave(saved, clearPassword, clearPSK)
            close()
        } catch { saveError = error.localizedDescription }
    }

    private func chooseOpenVPNConfig() {
        if let url = FileDialog.open([.data, .plainText]) { importOpenVPNConfig(url) }
    }

    private func loadOpenVPNDrop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            let url = (item as? URL) ?? (item as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
            if let url { DispatchQueue.main.async { importOpenVPNConfig(url) } }
        }
        return true
    }

    private func importOpenVPNConfig(_ url: URL) {
        do {
            let text = try bundledOpenVPNConfiguration(from: url)
            guard let remote = openVPNRemote(in: text) else { throw NSError(domain: "VPNToris", code: 2, userInfo: [NSLocalizedDescriptionKey: String(localized: "This file does not contain an OpenVPN remote directive.")]) }
            profile.type = "openvpn"
            profile.config = text
            profile.host = remote.host
            if let port = remote.port { profile.port = port }
            if profile.name.isEmpty { profile.name = url.deletingPathExtension().lastPathComponent }
            configImportError = ""
        } catch { configImportError = error.localizedDescription }
    }
}
