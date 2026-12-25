import Foundation
import Combine

enum ConnectionPhase: Equatable {
    case offline, connecting, needsCode, verifying, connected, disconnecting
    case failed(String)

    var isConnected: Bool { self == .connected }
    var isBusy: Bool { [.connecting, .verifying, .disconnecting, .needsCode].contains(self) }
    var failure: String? { if case .failed(let message) = self { return message }; return nil }

    var title: String {
        switch self {
        case .offline: return String(localized: "Not connected")
        case .connecting: return String(localized: "Connecting…")
        case .needsCode: return String(localized: "Enter your verification code")
        case .verifying: return String(localized: "Verifying code…")
        case .connected: return String(localized: "Connected")
        case .disconnecting: return String(localized: "Disconnecting…")
        case .failed: return String(localized: "Could not connect")
        }
    }
}

/// What the person asked for, layered over what the controller reports. Lives beside
/// the store so a verification code or a failure survives closing the panel.
@MainActor final class ConnectionFlow: ObservableObject {
    enum Intent { case connect, disconnect }

    @Published private(set) var intents: [String: Intent] = [:]
    @Published private(set) var failures: [String: String] = [:]
    @Published private(set) var awaitingCode: Set<String> = []
    @Published private(set) var submittedCode: Set<String> = []
    @Published var codes: [String: String] = [:]
    /// Live tunnels whose saved settings changed. The gateway session keeps the old ones until it reconnects.
    @Published private(set) var outdated: Set<String> = []
    private var attempts: [String: UUID] = [:]
    private let store: VPNStore
    private var consumedCode: Set<String> = []
    private var subscription: AnyCancellable?
    typealias Perform = (_ action: String, _ name: String, _ otp: String) async -> String?
    private let perform: Perform

    init(store: VPNStore, perform: Perform? = nil) {
        self.store = store
        self.perform = perform ?? { await store.perform($0, name: $1, otp: $2) }
        subscription = store.$profiles.sink { [weak self] profiles in self?.sync(profiles) }
    }

    func phase(_ profile: ProfileStatus) -> ConnectionPhase {
        let name = profile.name
        if intents[name] == .disconnect { return .disconnecting }
        if profile.connected { return store.controllerAvailable ? .connected : .offline }
        if awaitingCode.contains(name) { return submittedCode.contains(name) ? .verifying : .needsCode }
        if intents[name] == .connect || profile.routeStatus == "adding" || profile.routeStatus == "waiting" { return .connecting }
        if let failure = failures[name] { return .failed(failure) }
        return .offline
    }

    func toggle(_ profile: ProfileStatus) {
        switch phase(profile) {
        case .offline, .failed: connect(profile)
        case .connected: disconnect(profile)
        case .connecting, .needsCode, .verifying: cancel(profile)
        case .disconnecting: break
        }
    }

    func connect(_ profile: ProfileStatus) {
        let name = profile.name
        guard store.controllerAvailable, intents[name] == nil, !profile.connected else { return }
        let attempt = UUID()
        attempts[name] = attempt
        failures[name] = nil
        intents[name] = .connect
        if profile.twoFactor { awaitingCode.insert(name); submittedCode.remove(name); codes[name] = "" }
        Task {
            let failure = await perform("connect", name, "")
            // A cancelled or superseded attempt must not report its own failure.
            guard attempts[name] == attempt else { return }
            attempts[name] = nil
            intents[name] = nil
            clearCode(name)
            failures[name] = failure
        }
    }

    func disconnect(_ profile: ProfileStatus) {
        let name = profile.name
        guard store.controllerAvailable, intents[name] != .disconnect else { return }
        attempts[name] = nil
        intents[name] = .disconnect
        clearCode(name)
        Task {
            let failure = await perform("disconnect", name, "")
            intents[name] = nil
            if let failure, store.profiles.first(where: { $0.name == name })?.connected == true { store.error = failure }
        }
    }

    private func isLive(_ name: String) -> Bool { store.profiles.contains { $0.name == name && $0.connected } }
    func markOutdated(_ name: String) { if isLive(name) { outdated.insert(name) } }

    /// Applies saved changes to a live tunnel: close it, then open it again.
    func reconnect(_ profile: ProfileStatus) {
        let name = profile.name
        guard store.controllerAvailable, intents[name] == nil, profile.connected else { return }
        intents[name] = .disconnect
        Task {
            let failure = await perform("disconnect", name, "")
            // A status poll that was already under way can still report the tunnel as open.
            // Connecting on that stale answer would do nothing and leave the VPN closed.
            for _ in 0..<12 where failure == nil && isLive(name) {
                try? await Task.sleep(for: .milliseconds(250))
                await store.refresh()
            }
            intents[name] = nil
            guard let current = store.profiles.first(where: { $0.name == name }) else { return }
            if current.connected { store.error = failure ?? String(localized: "Operation failed") } else { connect(current) }
        }
    }

    func cancel(_ profile: ProfileStatus) { failures[profile.name] = nil; disconnect(profile) }

    func disconnectAll() { for profile in store.profiles where profile.connected || phase(profile).isBusy { disconnect(profile) } }

    func submitCode(_ profile: ProfileStatus) {
        let name = profile.name
        let code = (codes[name] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !code.isEmpty, !submittedCode.contains(name) else { return }
        submittedCode.insert(name)
        Task {
            // A rejected submission reopens the field instead of leaving it spinning.
            if let failure = await perform("otp", name, code) {
                submittedCode.remove(name)
                store.error = failure
            }
        }
    }

    func dismissFailure(_ name: String) { failures[name] = nil }

    #if UI_PREVIEW
    func previewFailure(_ name: String, _ message: String) { failures[name] = message }
    #endif

    private func clearCode(_ name: String) { awaitingCode.remove(name); submittedCode.remove(name); consumedCode.remove(name); codes[name] = nil }

    private func sync(_ profiles: [ProfileStatus]) {
        let live = Set(profiles.filter(\.connected).map(\.name))
        if !outdated.isSubset(of: live) { outdated.formIntersection(live) }
        for profile in profiles {
            let name = profile.name
            if profile.connected {
                if awaitingCode.contains(name) { clearCode(name) }
                if failures[name] != nil { failures[name] = nil }
            } else if profile.needsOtp, !awaitingCode.contains(name) {
                awaitingCode.insert(name)
                codes[name] = ""
                if !store.isPreview { notify(name) }
            } else if !profile.needsOtp, awaitingCode.contains(name), intents[name] == nil {
                clearCode(name)
            } else if submittedCode.contains(name) {
                // The gateway took the code and then asked again: it was wrong or expired.
                if !profile.needsOtp { consumedCode.insert(name) }
                else if consumedCode.remove(name) != nil { submittedCode.remove(name); codes[name] = "" }
            }
        }
    }

    private func notify(_ name: String) {
        AppNotifications.send("otp", title: String(localized: "VPNToris needs a verification code"), body: String(format: String(localized: "%@ is waiting. Open VPNToris and enter the new code."), name), id: "vpntoris-otp-\(name)")
    }
}

// MARK: - Ordering

struct ProfileUsage: Equatable { var count = 0; var last: Date? }

enum ProfileSort: String { case usage, name }

/// Interface-only preferences. Kept out of configs.json, which the controller owns.
@MainActor final class ProfileOrganizer: ObservableObject {
    @Published private(set) var usage: [String: ProfileUsage] = [:]
    @Published private(set) var pinned: Set<String>
    @Published var sort: ProfileSort { didSet { defaults.set(sort.rawValue, forKey: "ui.sort") } }
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        pinned = Set(defaults.stringArray(forKey: "ui.pinned") ?? [])
        sort = ProfileSort(rawValue: defaults.string(forKey: "ui.sort") ?? "") ?? .usage
    }

    func apply(_ history: [HistoryEntry]) {
        var next: [String: ProfileUsage] = [:]
        let parser = ISO8601DateFormatter()
        for entry in history where entry.event == "connected" {
            var item = next[entry.profile] ?? ProfileUsage()
            item.count += 1
            if let date = parser.date(from: entry.time), date > item.last ?? .distantPast { item.last = date }
            next[entry.profile] = item
        }
        if usage != next { usage = next }
    }

    func togglePin(_ name: String) {
        if pinned.remove(name) == nil { pinned.insert(name) }
        defaults.set(pinned.sorted(), forKey: "ui.pinned")
    }

    func renamed(_ old: String, to new: String) {
        guard old != new, pinned.remove(old) != nil else { return }
        pinned.insert(new)
        defaults.set(pinned.sorted(), forKey: "ui.pinned")
    }

    func ordered(_ profiles: [ProfileStatus]) -> [ProfileStatus] {
        profiles.sorted { left, right in
            let pins = (pinned.contains(left.name), pinned.contains(right.name))
            if pins.0 != pins.1 { return pins.0 }
            if sort == .usage {
                let counts = (usage[left.name]?.count ?? 0, usage[right.name]?.count ?? 0)
                if counts.0 != counts.1 { return counts.0 > counts.1 }
            }
            return left.name.localizedStandardCompare(right.name) == .orderedAscending
        }
    }
}

// MARK: - Search

struct RouteHint: Equatable { let address: String; let note: String }
struct ProfileMatch: Identifiable, Equatable { var id: String { profile.name }; let profile: ProfileStatus; var hint: RouteHint? }

/// Built once per configuration change, so typing never touches the disk. An address
/// finds the profile whose network contains it, even if that address is not listed.
struct ProfileSearch {
    private struct Entry { let profile: ProfileStatus; let routes: [(hint: RouteHint, network: UInt32, prefix: Int)]; let haystack: String }
    private var entries: [String: Entry] = [:]

    init(profiles: [ProfileStatus] = [], notes: RouteNotesRepository.Notes = [:], stored: [String: VPNProfile] = [:]) {
        for profile in profiles {
            let own = notes[profile.name] ?? [:]
            let routes = RouteEntry.entries(routes: profile.routes, notes: own).compactMap { entry -> (hint: RouteHint, network: UInt32, prefix: Int)? in
                guard let canonical = try? RouteEntry.canonicalAddress(entry.address), let block = Self.block(canonical) else { return nil }
                return (RouteHint(address: canonical, note: entry.note), block.network, block.prefix)
            }
            let item = stored[profile.name]
            let text = [profile.description, profile.type, VPNKind.name(profile.type, protocol: profile.protocol), profile.host, profile.activeGateway,
                        item?.backupGateways, item?.user, item?.domains, item?.dnsServers, item?.config, item?.ipsec?.localID, item?.ipsec?.remoteID,
                        item?.ipsec?.localSelectors, item?.ipsec?.remoteSelectors].compactMap { $0 }.joined(separator: "\n")
            entries[profile.name] = Entry(profile: profile, routes: routes, haystack: text)
        }
    }

    func matches(_ query: String, in ordered: [ProfileStatus]) -> [ProfileMatch] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return ordered.map { ProfileMatch(profile: $0) } }
        let target = query.contains("/") ? nil : (try? RouteEntry.canonicalAddress(query)).flatMap(Self.block)?.network
        var ranked: [(rank: Int, match: ProfileMatch)] = []
        for profile in ordered {
            guard let entry = entries[profile.name] else { continue }
            if let target, let route = entry.routes.filter({ Self.contains($0, target) }).max(by: { $0.prefix < $1.prefix }) {
                ranked.append((32 - route.prefix, ProfileMatch(profile: profile, hint: route.hint)))
            } else if profile.name.range(of: query, options: [.caseInsensitive, .diacriticInsensitive, .anchored]) != nil {
                ranked.append((100, ProfileMatch(profile: profile)))
            } else if profile.name.localizedStandardContains(query) {
                ranked.append((101, ProfileMatch(profile: profile)))
            } else if let route = entry.routes.first(where: { $0.hint.note.localizedStandardContains(query) || $0.hint.address.contains(query) }) {
                ranked.append((102, ProfileMatch(profile: profile, hint: route.hint)))
            } else if entry.haystack.localizedStandardContains(query) {
                ranked.append((103, ProfileMatch(profile: profile)))
            }
        }
        return ranked.enumerated().sorted { ($0.element.rank, $0.offset) < ($1.element.rank, $1.offset) }.map(\.element.match)
    }

    private static func block(_ canonical: String) -> (network: UInt32, prefix: Int)? {
        let parts = canonical.split(separator: "/")
        guard parts.count == 2, let prefix = Int(parts[1]) else { return nil }
        return (parts[0].split(separator: ".").reduce(0) { $0 << 8 | (UInt32($1) ?? 0) }, prefix)
    }
    private static func contains(_ route: (hint: RouteHint, network: UInt32, prefix: Int), _ target: UInt32) -> Bool {
        route.prefix == 0 || target & (UInt32.max << (32 - route.prefix)) == route.network
    }
}
