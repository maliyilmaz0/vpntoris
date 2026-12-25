import Foundation
import Combine

@main struct RouteNotesTests {
    @MainActor static func main() async throws {
        var checks = 0
        func expect(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
            guard try condition() else { throw NSError(domain: "TestFailure", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
            checks += 1
        }
        func rejects(_ message: String, _ operation: () throws -> Void) throws {
            do { try operation() } catch { checks += 1; return }
            throw NSError(domain: "TestFailure", code: 2, userInfo: [NSLocalizedDescriptionKey: message])
        }

        try expect(RouteEntry.canonicalAddress(" 192.0.2.8 ") == "192.0.2.8/32", "Bare IP must use /32")
        try expect(RouteEntry.canonicalAddress("10.20.30.99/24") == "10.20.30.0/24", "Normalize host bits")
        try expect(RouteEntry.canonicalAddress("255.255.255.255/32") == "255.255.255.255/32", "Largest address")
        try expect(RouteEntry.canonicalAddress("192.0.2.1/0") == "0.0.0.0/0", "Existing /0 representation remains compatible")
        for invalid in ["", "300.0.0.1", "10.0.0", "010.0.0.1", "10.0.0.1/33", "10.0.0.1/-1", "10.0.0.1/", "10.0.0.1/2/3", "::1", "host.example", "10.0.0.1; x", "١.0.0.1"] {
            try rejects("Accepted invalid route: \(invalid)") { _ = try RouteEntry.canonicalAddress(invalid) }
        }
        let entries = RouteEntry.entries(routes: "192.0.2.8; 10.20.30.99/24\n198.51.100.2/32", notes: ["10.20.30.0/24": "Office"])
        try expect(entries.count == 3 && entries[1].note == "Office", "Legacy separators and canonical notes")
        try rejects("Duplicate canonical networks must be rejected") {
            _ = try RouteEntry.validated([RouteEntry(address: "10.20.30.99/24"), RouteEntry(address: "10.20.30.0/24")])
        }
        try rejects("A note without an address must not disappear") { _ = try RouteEntry.validated([RouteEntry(note: "Keep this")]) }
        let validated = try RouteEntry.validated([RouteEntry(address: "192.0.2.8", note: "  Üretim veritabanı\nPrimary DB 🔐  "), RouteEntry()])
        try expect(validated.routes == "192.0.2.8/32", "Ignore empty draft row")
        try expect(validated.notes[validated.routes] == "Üretim veritabanı\nPrimary DB 🔐", "Preserve multiline Unicode notes")

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("vpntoris-notes-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = RouteNotesRepository(url: root.appendingPathComponent("route-notes.json"))
        try expect(repository.load().isEmpty, "Missing notes file must be backwards compatible")
        try repository.save(["Work": validated.notes, "Personal": [validated.routes: "Different purpose"]])
        try expect(repository.load()["Work"] == validated.notes, "Notes survive disk round trip")
        let permissions = try FileManager.default.attributesOfItem(atPath: repository.url.path)[.posixPermissions] as? NSNumber
        try expect(permissions?.intValue == 0o600, "Notes permissions must be 0600")
        let renamed = try repository.replacing(profile: "Office", oldName: "Work", routes: validated.routes, notes: validated.notes)
        try repository.save(renamed)
        try expect(repository.load()["Work"] == nil && repository.load()["Office"] == validated.notes, "Rename moves notes")
        try expect(repository.load()["Personal"]?[validated.routes] == "Different purpose", "Same IP has independent notes per profile")
        try repository.save(repository.replacing(profile: "Office", oldName: "Office", routes: "198.51.100.0/24", notes: validated.notes))
        try expect(repository.load()["Office"] == nil, "Removed routes prune notes")

        let directory = root.appendingPathComponent("store")
        let store = VPNStore(directory: directory, preview: true)
        var profile = VPNProfile()
        profile.name = "Engineering"
        profile.host = "vpn.example.test"
        profile.routes = validated.routes
        profile.routeNotes = validated.notes
        profile.password = "test-only-password"
        try store.save(profile, replacing: nil)
        let configData = try Data(contentsOf: directory.appendingPathComponent("configs.json"))
        let configText = String(decoding: configData, as: UTF8.self)
        try expect(!configText.contains("routeNotes") && !configText.contains("test-only-password"), "Controller JSON excludes notes and passwords")
        let restarted = VPNStore(directory: directory, preview: true)
        try expect(restarted.storedProfile(named: profile.name)?.routeNotes == validated.notes, "Notes survive a store restart")
        var edited = restarted.storedProfile(named: profile.name)!
        edited.name = "Engineering renamed"
        try restarted.save(edited, replacing: profile.name)
        try expect(restarted.routeNotes[profile.name] == nil && restarted.routeNotes[edited.name] == validated.notes, "Store rename keeps notes")
        let backup = try JSONEncoder().encode(restarted.backupProfiles(includeSecrets: false))
        let restored = VPNStore(directory: root.appendingPathComponent("restored"), preview: true)
        try restored.restoreProfiles(JSONDecoder().decode([VPNProfile].self, from: backup))
        try expect(restored.storedProfile(named: edited.name)?.routeNotes == validated.notes, "Backup and restore keep notes")
        let legacy = try JSONDecoder().decode([VPNProfile].self, from: configData)
        try expect(legacy.first?.routeNotes == nil, "Older profiles without notes still decode")
        edited.routeNotes = [:]
        try restored.save(edited, replacing: edited.name)
        try expect(restored.routeNotes[edited.name] == nil, "Clearing a note persists")
        let notesURL = directory.appendingPathComponent("route-notes.json")
        try Data("damaged".utf8).write(to: notesURL)
        let beforeCorruptSave = try Data(contentsOf: directory.appendingPathComponent("configs.json"))
        try rejects("Damaged notes file must not be overwritten") { try restarted.save(edited, replacing: edited.name) }
        try expect(Data(contentsOf: notesURL) == Data("damaged".utf8), "Corrupt notes remain recoverable")
        try expect(Data(contentsOf: directory.appendingPathComponent("configs.json")) == beforeCorruptSave, "Notes failure leaves profile unchanged")
        try Data("damaged-config".utf8).write(to: root.appendingPathComponent("restored/configs.json"))
        try rejects("Damaged configs must not be replaced with one profile") { try restored.save(edited, replacing: edited.name) }
        let credentialDirectory = root.appendingPathComponent("credential-access")
        let seed = VPNStore(directory: credentialDirectory, preview: true)
        var first = VPNProfile()
        first.name = "First"; first.host = "vpn.example.test"; first.routes = "192.0.2.1/32"
        var second = first; second.name = "Second"
        try seed.save(first, replacing: nil)
        try seed.save(second, replacing: nil)
        var reads: [String] = []
        var writes: [String] = []
        var secrets = ["First.password": "existing-secret", "Second.password": "other-secret"]
        let access = CredentialAccess(read: { name, field in
            let key = "\(name).\(field)"; reads.append(key); return secrets[key] ?? ""
        }, write: { value, name, field in
            let key = "\(name).\(field)"; writes.append(key); secrets[key] = value; return true
        }, delete: { name in secrets = secrets.filter { !$0.key.hasPrefix(name + ".") } })
        let safeStore = VPNStore(directory: credentialDirectory, credentials: access)
        for _ in 0..<5 { _ = safeStore.storedProfile(named: "First") }
        await safeStore.connectLaunchProfiles()
        _ = try safeStore.backupProfiles(includeSecrets: false)
        try expect(reads.isEmpty && writes.isEmpty, "Opening, searching and secret-free backup must not access Keychain")
        first.routeNotes = [first.routes: "Metadata edit"]
        try safeStore.save(first, replacing: first.name)
        try expect(reads.isEmpty && writes.isEmpty && secrets["First.password"] == "existing-secret", "Notes-only save must preserve passwords without Keychain access")
        let untouchedConfig = try Data(contentsOf: credentialDirectory.appendingPathComponent("configs.json"))
        try safeStore.updateRouteNote(profile: "Second", address: "192.0.2.1", note: "Other profile")
        try safeStore.updateRouteNote(profile: "First", address: "192.0.2.1", note: "  Karttan not\nÜretim 🔐  ")
        try expect(safeStore.routeNotes["First"]?[first.routes] == "Karttan not\nÜretim 🔐", "Inline editing preserves multiline Unicode and canonicalizes the address")
        try expect(safeStore.routeNotes["Second"]?[first.routes] == "Other profile", "Inline edits preserve other profiles")
        let reloadedNotes = VPNStore(directory: credentialDirectory, preview: true)
        try expect(reloadedNotes.routeNotes == safeStore.routeNotes, "Inline note persists across restart")
        try expect(reads.isEmpty && writes.isEmpty, "Inline note edits never access Keychain")
        try expect(Data(contentsOf: credentialDirectory.appendingPathComponent("configs.json")) == untouchedConfig, "Inline notes never rewrite VPN configuration")
        try safeStore.updateRouteNote(profile: "First", address: first.routes, note: "  ")
        try expect(safeStore.routeNotes["First"] == nil, "Empty inline note removes only that note")
        try expect(safeStore.routeNotes["Second"]?[first.routes] == "Other profile", "Clearing one note preserves the other profile")
        try rejects("A deleted route must not regain a note") { try safeStore.updateRouteNote(profile: "First", address: "198.51.100.1", note: "Stale") }
        try rejects("A deleted profile must not regain a note") { try safeStore.updateRouteNote(profile: "Missing", address: first.routes, note: "Stale") }
        try rejects("Inline editing must preserve corrupted notes") { try restarted.updateRouteNote(profile: edited.name, address: edited.routes, note: "Overwrite") }
        try expect(Data(contentsOf: notesURL) == Data("damaged".utf8), "Corrupt sidecar survives failed inline edit")
        try expect(safeStore.profileWithCredentials(named: "First")?.password == "existing-secret", "Explicit connection loads requested credential")
        _ = try safeStore.profileWithCredentials(named: "First")
        try expect(reads == ["First.password"], "Do not read unrelated profiles or repeat a successful read within the session")
        first.password = "replacement-secret"
        try safeStore.save(first, replacing: first.name)
        try expect(writes == ["First.password"] && secrets["First.password"] == "replacement-secret", "Only explicitly entered credentials are changed")
        try expect(safeStore.profileWithCredentials(named: "First")?.password == "replacement-secret", "Credential cache updates after password replacement")
        first.password = ""
        try safeStore.save(first, replacing: first.name, clearPassword: true)
        try expect(secrets["First.password"] == "", "Explicit password removal remains available")
        let deniedStore = VPNStore(directory: credentialDirectory, credentials: CredentialAccess(read: { _, _ in throw CocoaError(.userCancelled) }, write: { _, _, _ in false }, delete: { _ in }))
        try rejects("Denied access must cancel rather than return an empty password") { _ = try deniedStore.profileWithCredentials(named: "Second") }
        var renamedSecond = second; renamedSecond.name = "Renamed Second"
        try safeStore.save(renamedSecond, replacing: second.name)
        try expect(secrets["Renamed Second.password"] == "other-secret" && secrets["Second.password"] == nil, "Rename transfers existing credentials before removing the old account")
        let idlePolicy = VPNPollingPolicy(panelVisible: false, popoverTraffic: true, menuBarTraffic: false)
        try expect(!idlePolicy.fetchTraffic && idlePolicy.interval == .seconds(5), "A hidden panel must skip unused traffic and reduce polling")
        try expect(VPNPollingPolicy(panelVisible: false, popoverTraffic: false, menuBarTraffic: true).fetchTraffic, "Menu bar traffic remains available with the panel closed")
        try expect(VPNPollingPolicy(panelVisible: true, popoverTraffic: true, menuBarTraffic: false).fetchTraffic, "Visible traffic cards request current traffic")
        try expect(!VPNPollingPolicy(panelVisible: true, popoverTraffic: false, menuBarTraffic: false).fetchTraffic, "Disabled traffic displays must not query traffic")
        let performanceStore = VPNStore(directory: root.appendingPathComponent("performance"), preview: true)
        let status = ProfileStatus(name: "Fixture", description: "", type: "openvpn", protocol: "", host: "vpn.example.test", activeGateway: "vpn.example.test", gatewayCount: 1, routes: "192.0.2.1/32", connected: true, twoFactor: false, autoReconnect: false, needsOtp: false, routeStatus: "ready")
        performanceStore.applyProfiles([status])
        var profileInvalidations = 0
        let profileSubscription = performanceStore.objectWillChange.sink { profileInvalidations += 1 }
        for _ in 0..<100 { performanceStore.applyProfiles([status]) }
        try expect(profileInvalidations == 0, "100 identical controller snapshots must cause zero profile-view invalidations")
        performanceStore.applyProfiles([])
        try expect(profileInvalidations == 1, "A changed controller snapshot still updates the UI once")
        var trafficInvalidations = 0
        let trafficSubscription = performanceStore.trafficModel.objectWillChange.sink { trafficInvalidations += 1 }
        for tick in 1...100 {
            performanceStore.trafficModel.apply([TrafficStatus(name: "Fixture", received: UInt64(tick * 10), sent: UInt64(tick), receiveBps: Double(tick), sendBps: 1, duration: Int64(tick))])
        }
        try expect(profileInvalidations == 1 && trafficInvalidations == 100, "100 traffic ticks update only the traffic view, never the profile list")
        try expect(performanceStore.trafficModel.snapshot.history["Fixture"]?.count == 30, "Traffic history stays bounded during long-running sessions")
        try expect(performanceStore.trafficModel.snapshot.history["Fixture"]?.first == 72 && performanceStore.trafficModel.snapshot.history["Fixture"]?.last == 101, "Traffic history retains the latest samples in order")
        performanceStore.trafficModel.apply([])
        try expect(performanceStore.trafficModel.snapshot.items.isEmpty && performanceStore.trafficModel.snapshot.history.isEmpty, "Disconnected traffic profiles do not retain stale history")
        performanceStore.trafficModel.apply([])
        try expect(trafficInvalidations == 101, "Repeated empty traffic results do not invalidate any view")
        withExtendedLifetime((profileSubscription, trafficSubscription)) {}

        // Connection flow: what the panel shows while the controller is still working.
        func profileRow(_ name: String, connected: Bool = false, code: Bool = false, needsOtp: Bool = false, routes: String = "192.0.2.1/32", state: String = "") -> ProfileStatus {
            ProfileStatus(name: name, description: "", type: "openfortivpn", protocol: "", host: "vpn.example.test", activeGateway: "vpn.example.test", gatewayCount: 1, routes: routes, connected: connected, twoFactor: code, autoReconnect: false, needsOtp: needsOtp, routeStatus: state)
        }
        let flowStore = VPNStore(directory: root.appendingPathComponent("flow"), preview: true)
        var calls: [String] = []
        var pending: [String: CheckedContinuation<String?, Never>] = [:]
        let flow = ConnectionFlow(store: flowStore) { action, name, otp in
            calls.append(otp.isEmpty ? "\(action) \(name)" : "\(action) \(name) \(otp)")
            return await withCheckedContinuation { pending[action] = $0 }
        }
        func settle() async { for _ in 0..<20 { await Task.yield() } }
        func finish(_ action: String, _ result: String? = nil) async { pending.removeValue(forKey: action)?.resume(returning: result); await settle() }
        let plain = profileRow("Plain"), secured = profileRow("Secured", code: true)
        flowStore.applyProfiles([plain, secured])
        try expect(flow.phase(plain) == .offline, "A settled profile starts offline")
        flow.connect(plain); flow.connect(plain); await settle()
        try expect(calls == ["connect Plain"] && flow.phase(plain) == .connecting, "Connecting shows at once and a double click sends one request")
        await finish("connect", "bad password")
        try expect(flow.phase(plain) == .failed("bad password") && flowStore.error.isEmpty, "A failure belongs to its own profile")
        flow.connect(plain); await settle()
        try expect(flow.phase(plain) == .connecting, "Retrying clears the previous failure")
        let connectReply = pending.removeValue(forKey: "connect")
        flow.cancel(plain); await settle()
        connectReply?.resume(returning: "tunnel stopped"); await settle()
        try expect(flow.phase(plain) == .disconnecting && calls.last == "disconnect Plain", "Cancel asks the controller to stop")
        await finish("disconnect")
        try expect(flow.phase(plain) == .offline, "A cancelled attempt is not reported as a failure")
        flow.connect(secured); await settle()
        try expect(flow.phase(secured) == .needsCode, "A 2FA profile offers the code field immediately")
        flow.submitCode(secured); await settle()
        try expect(calls.last == "connect Secured", "An empty code is never sent")
        flow.codes["Secured"] = " 123456 "
        flow.submitCode(secured); flow.submitCode(secured); await settle()
        try expect(calls.last == "otp Secured 123456" && calls.filter { $0.hasPrefix("otp") }.count == 1 && flow.phase(secured) == .verifying, "The trimmed code is sent once")
        await finish("otp")
        flowStore.applyProfiles([plain, profileRow("Secured", code: true, needsOtp: false, state: "adding")])
        flowStore.applyProfiles([plain, profileRow("Secured", code: true, needsOtp: true, state: "adding")])
        try expect(flow.phase(secured) == .needsCode && flow.codes["Secured"] == "", "A rejected code reopens an empty field")
        flowStore.applyProfiles([plain, profileRow("Secured", connected: true, code: true)])
        await finish("connect")
        try expect(flow.phase(profileRow("Secured", connected: true, code: true)) == .connected && flow.awaitingCode.isEmpty, "Connecting clears the code prompt")
        flowStore.applyProfiles([profileRow("Plain", needsOtp: true), secured])
        try expect(flow.phase(profileRow("Plain", needsOtp: true)) == .needsCode, "A gateway may ask for a code on reconnect")
        flowStore.applyProfiles([plain, secured])
        try expect(flow.phase(plain) == .offline, "The prompt leaves when the gateway stops waiting")
        flow.disconnect(profileRow("Secured", connected: true)); await settle()
        try expect(calls.last == "disconnect Secured" && flow.phase(profileRow("Secured", connected: true)) == .disconnecting, "Disconnecting shows at once")
        await finish("disconnect")
        flowStore.controllerAvailable = false
        let before = calls.count
        flow.connect(plain); await settle()
        try expect(calls.count == before, "Nothing is sent while the controller is unreachable")

        // Reconnecting applies saved changes to a live tunnel.
        flowStore.controllerAvailable = true
        flowStore.applyProfiles([profileRow("Plain", connected: true), secured])
        flow.markOutdated("Plain"); flow.markOutdated("Secured")
        try expect(flow.outdated == ["Plain"], "Only a live tunnel can be out of date")
        flow.reconnect(profileRow("Plain", connected: true)); await settle()
        try expect(calls.last == "disconnect Plain", "Reconnecting closes the tunnel first")
        flowStore.applyProfiles([plain, secured])
        await finish("disconnect")
        try expect(calls.last == "connect Plain" && flow.outdated.isEmpty, "Then opens it again with the saved settings")
        await finish("connect")

        // A stale status must not swallow the second half of a reconnect.
        flowStore.applyProfiles([profileRow("Plain", connected: true), secured])
        flow.reconnect(profileRow("Plain", connected: true)); await settle()
        await finish("disconnect")
        try expect(calls.last == "disconnect Plain", "It waits while the tunnel still looks open")
        flowStore.applyProfiles([plain, secured])
        for _ in 0..<40 where calls.last != "connect Plain" { try await Task.sleep(for: .milliseconds(25)) }
        try expect(calls.last == "connect Plain", "And connects once the tunnel is reported closed")
        await finish("connect")
        flowStore.controllerAvailable = false

        // Small edits made in the panel. No credential may be read or written for them.
        var credentialCalls = 0, refused = false
        let quickDirectory = root.appendingPathComponent("quick")
        let quickStore = VPNStore(directory: quickDirectory, credentials: CredentialAccess(read: { _, _ in credentialCalls += 1; return "" }, write: { _, _, _ in credentialCalls += 1; return true }, delete: { _ in credentialCalls += 1 }), controller: .unavailable)
        var quick = VPNProfile()
        quick.name = "Ofis"; quick.host = "vpn.example.test"; quick.user = "deniz"; quick.routes = "10.20.0.0/16"; quick.port = "8443"; quick.domains = "corp.example.test"
        quick.routeNotes = ["10.20.0.0/16": "Merkez"]
        try quickStore.save(quick, replacing: nil)
        var neighbour = VPNProfile(); neighbour.name = "Komşu"; neighbour.host = "other.example.test"; neighbour.routes = "192.0.2.0/24"
        try quickStore.save(neighbour, replacing: nil)
        let interfaceDefaults = UserDefaults(suiteName: "com.vpntoris.tests.quick.\(UUID().uuidString)")!
        let app = AppModel(store: quickStore, defaults: interfaceDefaults)
        try app.addAddresses("10.30.0.5", to: "Ofis")
        try app.addAddresses("10.40.0.0/24, 10.50.0.1", to: "Ofis")
        var changed = quickStore.storedProfile(named: "Ofis")!
        try expect(RouteEntry.entries(routes: changed.routes).count == 4 && changed.routeNotes?["10.20.0.0/16"] == "Merkez", "Adding addresses keeps the others and their notes")
        try expect(changed.host == quick.host && changed.port == "8443" && changed.user == "deniz" && changed.domains == quick.domains, "Adding an address changes nothing else")
        let beforeBadInput = try Data(contentsOf: quickDirectory.appendingPathComponent("configs.json"))
        refused = false; do { try app.addAddresses("not-an-ip", to: "Ofis") } catch is RouteError { refused = true }
        try expect(refused, "An invalid address must be refused")
        refused = false; do { try app.addAddresses("10.30.0.5/32", to: "Ofis") } catch is RouteError { refused = true }
        try expect(refused, "A duplicate address must be refused")
        try expect(try Data(contentsOf: quickDirectory.appendingPathComponent("configs.json")) == beforeBadInput, "A refused address leaves the file untouched")
        try app.removeAddress("10.20.0.0/16", from: "Ofis")
        changed = quickStore.storedProfile(named: "Ofis")!
        try expect(RouteEntry.entries(routes: changed.routes).count == 3 && quickStore.routeNotes["Ofis"]?["10.20.0.0/16"] == nil, "Removing an address removes its note")
        try app.setAutoReconnect(false, for: "Ofis")
        try app.update("Ofis") { $0.connectOnLaunch = true }
        changed = quickStore.storedProfile(named: "Ofis")!
        try expect(changed.autoReconnect == false && changed.connectOnLaunch == true, "Switches save in place")
        try expect(quickStore.storedProfile(named: "Komşu")?.routes == "192.0.2.0/24" && credentialCalls == 0, "Other profiles and the Keychain are not involved")
        app.path = [.detail("Ofis")]
        app.edit("Ofis", on: .panel)
        try expect(app.path == [.detail("Ofis"), .editor] && app.management.editor == nil, "The panel edits in place, not in the window")
        let draft = app.panelEditor!.id
        app.edit("Komşu", on: .panel); app.create(on: .window); app.showConnections()
        try expect(app.panelEditor?.id == draft && app.path.last == .editor, "An open editor is never replaced")
        app.show(.settings)
        try expect(app.path.last == .editor && app.tab == .connections, "Opening settings never hides an unsaved edit")
        app.path = []
        app.edit("Komşu", on: .panel)
        try expect(app.path == [.editor] && app.panelEditor?.id == draft, "A hidden draft comes back instead of blocking Edit")
        app.path = [.detail("Ofis"), .editor]
        var moved = changed; moved.name = "Yeni Ofis"
        quickStore.applyProfiles([profileRow("Ofis", connected: true)])
        refused = false; do { try app.save(moved, from: app.panelEditor!, clearPassword: false, clearPSK: false) } catch { refused = (error as NSError).code == 18 }
        try expect(refused && quickStore.storedProfile(named: "Ofis") != nil, "A live tunnel cannot be renamed")
        quickStore.applyProfiles([]) // a drop would post a notification, which needs an app bundle
        try app.save(moved, from: app.panelEditor!, clearPassword: false, clearPSK: false)
        app.closePanelEditor()
        try expect(app.path == [.detail("Yeni Ofis")] && app.panelEditor == nil && quickStore.storedProfile(named: "Ofis") == nil, "Renaming keeps the page open under the new name")
        refused = false; do { try app.save(moved, from: ProfileEditorPresentation(profile: VPNProfile()), clearPassword: false, clearPSK: false) } catch { refused = (error as NSError).code == 16 }
        try expect(refused, "A taken name must be refused")

        // Search
        let office = profileRow("Ofis", routes: "10.20.0.0/16, 10.20.4.15/32"), spare = profileRow("Yedek Ofis", routes: "10.20.4.0/24"), harbour = profileRow("İstanbul Liman", routes: "192.0.2.12/32")
        let list = [office, spare, harbour]
        let search = ProfileSearch(profiles: list, notes: ["İstanbul Liman": ["192.0.2.12/32": "Kamera sunucusu"]], stored: [:])
        try expect(search.matches(" ", in: list).map(\.id) == list.map(\.id), "An empty search keeps the given order")
        try expect(search.matches("10.20.4.15", in: list).map { $0.hint?.address } == ["10.20.4.15/32", "10.20.4.0/24"], "An address finds the most specific VPN first")
        try expect(search.matches("10.20.99.1", in: list).map(\.id) == ["Ofis"], "An unlisted address finds the network that contains it")
        try expect(search.matches("8.8.8.8", in: list).isEmpty, "An address outside every VPN has no match")
        try expect(search.matches("ofis", in: list).map(\.id) == ["Ofis", "Yedek Ofis"], "Name prefixes rank first")
        try expect(search.matches("istanbul", in: list).map(\.id) == ["İstanbul Liman"], "Turkish letters match without diacritics")
        try expect(search.matches("kamera", in: list).first?.hint == RouteHint(address: "192.0.2.12/32", note: "Kamera sunucusu"), "Notes are searchable and shown")

        // Ordering lives in interface preferences, never in the controller configuration.
        let suite = "com.vpntoris.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let organizer = ProfileOrganizer(defaults: defaults)
        organizer.apply((0..<3).map { HistoryEntry(id: "\($0)", profile: "Yedek Ofis", event: "connected", time: "2026-12-2\($0)T10:00:00+03:00", received: 0, sent: 0) } + [HistoryEntry(id: "x", profile: "Ofis", event: "disconnected", time: "2026-12-20T10:00:00+03:00", received: 0, sent: 0)])
        try expect(organizer.usage["Yedek Ofis"]?.count == 3 && organizer.usage["Ofis"] == nil, "Only connections count as use")
        try expect(organizer.ordered(list).map(\.name) == ["Yedek Ofis", "İstanbul Liman", "Ofis"], "Most used first, then by name")
        organizer.togglePin("Ofis")
        try expect(organizer.ordered(list).first?.name == "Ofis", "Pinned profiles lead")
        organizer.renamed("Ofis", to: "Yeni Ofis")
        organizer.sort = .name
        let reopened = ProfileOrganizer(defaults: defaults)
        try expect(reopened.pinned == ["Yeni Ofis"] && reopened.sort == .name, "Pins follow renames and survive a restart")
        try expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("flow/configs.json").path), "Interface state never creates a VPN configuration")

        let today = ISO8601DateFormatter().string(from: Calendar.current.dateInterval(of: .hour, for: Date())!.start)
        try expect(UsagePage.buckets([today: AnalyticsTraffic(received: 5, sent: 2), "2020-01-01T00:00:00+03:00": AnalyticsTraffic(received: 9, sent: 9)], hourly: true).map(\.received) == [5], "Hourly usage reads controller keys and drops old data")
        print("PASS: \(checks) macOS route, note persistence and credential access checks")
    }
}
