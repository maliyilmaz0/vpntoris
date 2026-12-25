import SwiftUI
import Security
import UserNotifications
import CryptoKit

struct ProfileStatus: Codable, Identifiable, Equatable {
    var id: String { name }
    let name: String
    let description: String
    let type: String
    let `protocol`: String
    let host: String
    let activeGateway: String
    let gatewayCount: Int
    let routes: String
    let connected: Bool
    let twoFactor: Bool
    let autoReconnect: Bool
    let needsOtp: Bool
    let routeStatus: String
}

struct ActiveRoute: Codable, Identifiable { var id: String { profile + cidr }; let profile: String; let cidr: String; let port: String }

struct TrafficStatus: Codable, Identifiable, Equatable {
    var id: String { name }
    let name: String
    let received: UInt64
    let sent: UInt64
    let receiveBps: Double
    let sendBps: Double
    let duration: Int64
}

struct HistoryEntry: Codable, Identifiable { let id: String; let profile: String; let event: String; let time: String; let received: UInt64; let sent: UInt64 }
struct RouteMatch: Codable, Identifiable { var id: String { profile + cidr }; let profile: String; let cidr: String; let prefix: Int; let connected: Bool }
struct RouteCheck: Codable { let target: String; let matches: [RouteMatch]; let conflict: Bool }
struct ActiveFlow: Codable, Identifiable { let id: String; let profile: String; let process: String; let pid: Int; let local: String; let remote: String; let remoteIp: String; let port: Int; let `protocol`: String }
struct AnalyticsTraffic: Codable { let received: UInt64; let sent: UInt64 }
struct AnalyticsProfile: Codable, Identifiable { var id: String { name }; let name: String; let received: UInt64; let sent: UInt64; let reconnects: Int; let hourly: [String: AnalyticsTraffic]; let daily: [String: AnalyticsTraffic]; let destinations: [String: Int]; let processes: [String: Int] }
struct AnalyticsSettings: Codable { let hourlyDays: Int; let dailyDays: Int }

enum DisplayPreferences {
    private static let popoverKey = "display.showPopoverTraffic"
    private static let menuBarKey = "display.showMenuBarTraffic"

    static var showPopoverTraffic: Bool {
        get {
            let defaults = UserDefaults.standard
            return defaults.object(forKey: popoverKey) == nil ? true : defaults.bool(forKey: popoverKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: popoverKey) }
    }

    static var showMenuBarTraffic: Bool {
        get {
            let defaults = UserDefaults.standard
            return defaults.object(forKey: menuBarKey) == nil ? false : defaults.bool(forKey: menuBarKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: menuBarKey) }
    }

    static let didChange = Notification.Name("VPNTorisDisplayPreferencesDidChange")
    static let trafficDidUpdate = Notification.Name("VPNTorisTrafficDidUpdate")
}

enum AppNotifications {
    static func enabled(_ event: String) -> Bool { let key = "notifications.\(event)"; return UserDefaults.standard.object(forKey: key) == nil || UserDefaults.standard.bool(forKey: key) }
    static func send(_ event: String, title: String, body: String, id: String, sound: Bool = true) {
        guard enabled(event) else { return }
        let defaults = UserDefaults.standard
        let quietEnabled = defaults.bool(forKey: "notifications.quietEnabled")
        let hour = Calendar.current.component(.hour, from: Date())
        let start = defaults.object(forKey: "notifications.quietStart") as? Int ?? 22
        let end = defaults.object(forKey: "notifications.quietEnd") as? Int ?? 8
        let quiet = quietEnabled && (start <= end ? hour >= start && hour < end : hour >= start || hour < end)
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        if sound && !quiet && (defaults.object(forKey: "notifications.sound") == nil || defaults.bool(forKey: "notifications.sound")) { content.sound = .default }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }
}

enum CLIInstaller {
    static let commandName = "vpntorisctl"
    static var executable: URL { Bundle.main.bundleURL.appending(path: "Contents/MacOS/vpntorisctl") }
    static var preferredDirectory: URL {
        let manager = FileManager.default
        for path in ["/opt/homebrew/bin", "/usr/local/bin"] where manager.fileExists(atPath: path) && manager.isWritableFile(atPath: path) { return URL(fileURLWithPath: path, isDirectory: true) }
        return URL(fileURLWithPath: "/usr/local/bin", isDirectory: true)
    }
    static var destination: URL { preferredDirectory.appending(path: commandName) }
    static var terminalCommand: String { "sudo ln -sf \"/Applications/VPNToris.app/Contents/MacOS/vpntorisctl\" \"\(destination.path)\"" }
    static func installIfPossible() -> String {
        let manager = FileManager.default
        guard manager.isWritableFile(atPath: preferredDirectory.path) else { return String(localized: "Administrator permission is required. Copy the command below into Terminal.") }
        do {
            if manager.fileExists(atPath: destination.path) {
                let values = try destination.resourceValues(forKeys: [.isSymbolicLinkKey])
                guard values.isSymbolicLink == true else { return "A regular file already exists at \(destination.path). It was not changed." }
                try manager.removeItem(at: destination)
            }
            try manager.createSymbolicLink(at: destination, withDestinationURL: executable)
            return "CLI installed: \(destination.path)"
        } catch { return "CLI installation failed: \(error.localizedDescription)" }
    }
}

struct ReleaseAsset: Codable { let name: String; let browserDownloadUrl: URL; enum CodingKeys: String, CodingKey { case name; case browserDownloadUrl = "browser_download_url" } }
struct GitHubRelease: Codable { let tagName: String; let name: String?; let htmlUrl: URL; let assets: [ReleaseAsset]; enum CodingKeys: String, CodingKey { case tagName = "tag_name"; case name; case htmlUrl = "html_url"; case assets } }

struct BackupEnvelope: Codable { let version: Int; let kdf: String; let iterations: Int; let salt: String; let payload: String }

enum BackupCrypto {
    static func encrypt(_ data: Data, password: String) throws -> Data {
        var salt = Data(count: 16)
        let status = salt.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 16, $0.baseAddress!) }
        guard status == errSecSuccess else { throw NSError(domain: "VPNToris", code: 9, userInfo: [NSLocalizedDescriptionKey: "Could not generate secure random data."]) }
        let iterations = 200_000
        let key = derive(password: password, salt: salt, iterations: iterations)
        let sealed = try AES.GCM.seal(data, using: key)
        guard let combined = sealed.combined else { throw NSError(domain: "VPNToris", code: 10, userInfo: [NSLocalizedDescriptionKey: "Could not create encrypted backup."]) }
        return try JSONEncoder.pretty.encode(BackupEnvelope(version: 1, kdf: "PBKDF2-HMAC-SHA256", iterations: iterations, salt: salt.base64EncodedString(), payload: combined.base64EncodedString()))
    }
    static func decrypt(_ data: Data, password: String) throws -> Data {
        let envelope = try JSONDecoder().decode(BackupEnvelope.self, from: data)
        guard envelope.version == 1, envelope.kdf == "PBKDF2-HMAC-SHA256", envelope.iterations >= 100_000, envelope.iterations <= 1_000_000, let salt = Data(base64Encoded: envelope.salt), let payload = Data(base64Encoded: envelope.payload) else { throw NSError(domain: "VPNToris", code: 11, userInfo: [NSLocalizedDescriptionKey: "Unsupported or damaged backup file."]) }
        let key = derive(password: password, salt: salt, iterations: envelope.iterations)
        return try AES.GCM.open(AES.GCM.SealedBox(combined: payload), using: key)
    }
    private static func derive(password: String, salt: Data, iterations: Int) -> SymmetricKey {
        let key = SymmetricKey(data: Data(password.utf8))
        var input = salt
        input.append(contentsOf: [0, 0, 0, 1])
        var current = Data(HMAC<SHA256>.authenticationCode(for: input, using: key))
        var result = current
        if iterations > 1 {
            for _ in 1..<iterations {
                current = Data(HMAC<SHA256>.authenticationCode(for: current, using: key))
                for index in result.indices { result[index] ^= current[index] }
            }
        }
        return SymmetricKey(data: result)
    }
}

@MainActor final class UpdateChecker: ObservableObject {
    @Published var release: GitHubRelease?
    @Published var state = String(localized: "Ready to check")
    @Published var checking = false
    @Published var downloading = false
    @Published var downloadedFile: URL?
    var currentVersion: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0" }
    var updateAvailable: Bool { guard let release else { return false }; return version(release.tagName, isNewerThan: currentVersion) }

    func check(silent: Bool = false) async {
        checking = true
        if !silent { state = String(localized: "Checking GitHub Releases…") }
        defer { checking = false }
        do {
            var request = URLRequest(url: URL(string: "https://api.github.com/repos/maliyilmaz0/vpntoris/releases/latest")!)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("VPNToris/\(currentVersion)", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw NSError(domain: "VPNToris", code: 2, userInfo: [NSLocalizedDescriptionKey: "GitHub did not return a release."]) }
            release = try JSONDecoder().decode(GitHubRelease.self, from: data)
            state = updateAvailable ? "Version \(release?.tagName ?? "") is available" : String(localized: "VPNToris is up to date")
            if updateAvailable, let tag = release?.tagName, UserDefaults.standard.string(forKey: "notifications.lastUpdate") != tag {
                AppNotifications.send("update", title: "VPNToris update available", body: "Version \(tag) is ready to download.", id: "vpntoris-update-\(tag)")
                UserDefaults.standard.set(tag, forKey: "notifications.lastUpdate")
            }
        } catch {
            if !silent { state = error.localizedDescription }
        }
    }

    func download() async {
        guard let release, let disk = release.assets.first(where: { $0.name.hasSuffix(".dmg") }), let checksum = release.assets.first(where: { $0.name == disk.name + ".sha256" || $0.name.hasSuffix(".dmg.sha256") }) else { state = String(localized: "This release does not include a DMG and SHA-256 checksum."); return }
        downloading = true
        state = "Downloading \(disk.name)…"
        defer { downloading = false }
        do {
            async let diskResult = URLSession.shared.data(from: disk.browserDownloadUrl)
            async let checksumResult = URLSession.shared.data(from: checksum.browserDownloadUrl)
            let ((diskData, diskResponse), (checksumData, checksumResponse)) = try await (diskResult, checksumResult)
            guard (diskResponse as? HTTPURLResponse)?.statusCode == 200, (checksumResponse as? HTTPURLResponse)?.statusCode == 200 else { throw NSError(domain: "VPNToris", code: 3, userInfo: [NSLocalizedDescriptionKey: "Release download failed."]) }
            let expected = String(decoding: checksumData, as: UTF8.self).split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" }).first.map(String.init)?.lowercased() ?? ""
            let actual = SHA256.hash(data: diskData).map { String(format: "%02x", $0) }.joined()
            guard expected.count == 64, expected == actual else { throw NSError(domain: "VPNToris", code: 4, userInfo: [NSLocalizedDescriptionKey: String(localized: "SHA-256 verification failed. The file was not saved.")]) }
            let directory = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0].appending(path: "VPNToris Updates", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let destination = directory.appending(path: disk.name)
            try diskData.write(to: destination, options: .atomic)
            downloadedFile = destination
            state = String(localized: "Downloaded and SHA-256 verified")
        } catch { state = error.localizedDescription }
    }

    private func version(_ candidate: String, isNewerThan current: String) -> Bool {
        let left = candidate.trimmingCharacters(in: CharacterSet(charactersIn: "vV")).split(separator: ".").map { Int($0.prefix(while: { $0.isNumber })) ?? 0 }
        let right = current.split(separator: ".").map { Int($0.prefix(while: { $0.isNumber })) ?? 0 }
        for index in 0..<max(left.count, right.count) {
            let a = index < left.count ? left[index] : 0
            let b = index < right.count ? right[index] : 0
            if a != b { return a > b }
        }
        return false
    }
}

struct BrandIcon: View {
    let size: CGFloat
    private static let logo = Bundle.main.url(forResource: "VPNTorisLogo", withExtension: "png").flatMap { NSImage(contentsOf: $0) }
    var body: some View {
        if let image = Self.logo {
            Image(nsImage: image).resizable().scaledToFit().frame(width: size, height: size)
        } else {
            Image(systemName: "shield.lefthalf.filled").resizable().scaledToFit().frame(width: size, height: size).foregroundStyle(.orange)
        }
    }
}

enum ProfileKeychain {
    static let service = "com.vpntoris.credentials"
    static func read(profile: String, field: String) throws -> String {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: "\(profile).\(field)", kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return "" }
        guard status == errSecSuccess, let data = result as? Data else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status), userInfo: [NSLocalizedDescriptionKey: "Keychain access was not allowed for \(profile). The operation was cancelled."])
        }
        return String(data: data, encoding: .utf8) ?? ""
    }
    @discardableResult
    static func write(_ value: String, profile: String, field: String) -> Bool {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: "\(profile).\(field)"]
        if value.isEmpty { let status = SecItemDelete(base as CFDictionary); return status == errSecSuccess || status == errSecItemNotFound }
        let data = Data(value.utf8)
        let updated = SecItemUpdate(base as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if updated == errSecSuccess { return true }
        if updated == errSecItemNotFound {
            var item = base; item[kSecValueData as String] = data; return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
        }
        return false
    }
    static func delete(profile: String) {
        write("", profile: profile, field: "password")
        write("", profile: profile, field: "psk")
    }
}

struct CredentialAccess {
    var read: (String, String) throws -> String
    var write: (String, String, String) -> Bool
    var delete: (String) -> Void
    static let system = CredentialAccess(
        read: { try ProfileKeychain.read(profile: $0, field: $1) },
        write: { ProfileKeychain.write($0, profile: $1, field: $2) },
        delete: { ProfileKeychain.delete(profile: $0) }
    )
}

@MainActor final class VPNStore: ObservableObject {
    @Published var profiles: [ProfileStatus] = []
    @Published var error = ""
    @Published var busy: Set<String> = []
    let trafficModel = TrafficModel()
    private var refreshingProfiles = false
    private var refreshingTraffic = false
    private var monitoringTask: Task<Void, Never>?
    private var visibleSurfaces: Set<Surface> = []
    enum Surface { case panel, window }
    var pollingPolicy: VPNPollingPolicy {
        VPNPollingPolicy(panelVisible: !visibleSurfaces.isEmpty, popoverTraffic: DisplayPreferences.showPopoverTraffic, menuBarTraffic: DisplayPreferences.showMenuBarTraffic)
    }
    @Published var routeNotes: RouteNotesRepository.Notes = [:]
    @Published var controllerAvailable = false
    @Published var controllerError = ""
    let isPreview: Bool
    private let directory: URL
    private let credentials: CredentialAccess
    private var credentialCache: [String: [String: String]] = [:]
    private var notesRepository: RouteNotesRepository { RouteNotesRepository(url: directory.appendingPathComponent("route-notes.json")) }
    private let api = ControllerAPI.base
    let controller: ControllerAPI
    private var previousConnections: [String: Bool] = [:]
    private var previousGateways: [String: String] = [:]
    private var connectionStateInitialized = false
    private var pendingReconnect: Set<String> = []

    init(directory: URL? = nil, preview: Bool = false, credentials: CredentialAccess = .system, controller: ControllerAPI? = nil) {
        self.directory = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("VPNToris")
        self.isPreview = preview
        self.credentials = credentials
        self.controller = controller ?? (preview ? .unavailable : .live)
        reloadNotes()
    }

    private func reloadNotes() {
        do { routeNotes = try notesRepository.load() }
        catch { self.error = "IP notes could not be loaded: \(error.localizedDescription)" }
    }

    func startMonitoring() {
        guard !isPreview, monitoringTask == nil else { return }
        migrateLegacyCredentials()
        monitoringTask = Task { [weak self] in
            guard let self else { return }
            await refresh()
            await connectLaunchProfiles()
            while !Task.isCancelled {
                await refresh()
                if pollingPolicy.fetchTraffic { await refreshTraffic() }
                do { try await Task.sleep(for: pollingPolicy.interval) }
                catch { break }
            }
        }
    }

    func stopMonitoring() {
        monitoringTask?.cancel()
        monitoringTask = nil
    }

    func setVisible(_ visible: Bool, _ surface: Surface) {
        guard visibleSurfaces.contains(surface) != visible else { return }
        if visible { visibleSurfaces.insert(surface) } else { visibleSurfaces.remove(surface) }
        if visible {
            Task {
                await refresh()
                if pollingPolicy.fetchTraffic { await refreshTraffic() }
            }
        }
    }

    func refresh() async {
        guard !isPreview, !refreshingProfiles else { return }
        refreshingProfiles = true
        defer { refreshingProfiles = false }
        do {
            var request = URLRequest(url: api.appending(path: "api/profiles"))
            request.timeoutInterval = 5
            let (data, response) = try await URLSession.shared.data(for: request)
            guard !Task.isCancelled else { return }
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            applyProfiles(try JSONDecoder().decode([ProfileStatus].self, from: data))
        } catch {
            guard !Task.isCancelled else { return }
            if controllerAvailable { controllerAvailable = false }
            if controllerError != error.localizedDescription { controllerError = error.localizedDescription }
        }
    }

    func applyProfiles(_ updated: [ProfileStatus]) {
        if !controllerAvailable { controllerAvailable = true }
        if !controllerError.isEmpty { controllerError = "" }
        // Identical controller snapshots must not invalidate the whole view tree.
        guard profiles != updated else { return }
        if connectionStateInitialized && !isPreview {
            for profile in updated {
                if let previous = previousConnections[profile.name], previous != profile.connected {
                    if !profile.connected && profile.autoReconnect { pendingReconnect.insert(profile.name); notifyConnection(profile.name, connected: false) }
                    else if profile.connected && pendingReconnect.remove(profile.name) != nil { AppNotifications.send("reconnect", title: String(localized: "VPN reconnected"), body: profile.name, id: "vpntoris-reconnected-\(profile.name)") }
                    else { notifyConnection(profile.name, connected: profile.connected) }
                }
                if profile.gatewayCount > 1, let previous = previousGateways[profile.name], previous != profile.activeGateway {
                    notifyGatewayChange(profile.name, gateway: profile.activeGateway)
                }
            }
        }
        profiles = updated
        previousConnections = Dictionary(uniqueKeysWithValues: updated.map { ($0.name, $0.connected) })
        previousGateways = Dictionary(uniqueKeysWithValues: updated.map { ($0.name, $0.activeGateway) })
        connectionStateInitialized = true
    }

    private func notifyConnection(_ profile: String, connected: Bool) {
        AppNotifications.send(connected ? "connect" : "disconnect", title: connected ? String(localized: "VPN connected") : String(localized: "VPN disconnected"), body: profile, id: "vpntoris-state-\(profile)-\(connected)", sound: !connected)
    }

    private func notifyGatewayChange(_ profile: String, gateway: String) {
        AppNotifications.send("gateway", title: String(localized: "VPN gateway changed"), body: String(format: String(localized: "%@ will use %@"), profile, gateway), id: "vpntoris-gateway-\(profile)-\(gateway)")
    }

    func refreshTraffic() async {
        guard !isPreview, !refreshingTraffic else { return }
        refreshingTraffic = true
        defer { refreshingTraffic = false }
        do {
            var request = URLRequest(url: api.appending(path: "api/traffic"))
            request.timeoutInterval = 5
            let (data, response) = try await URLSession.shared.data(for: request)
            guard !Task.isCancelled, (response as? HTTPURLResponse)?.statusCode == 200 else { return }
            let items = try JSONDecoder().decode([TrafficStatus].self, from: data)
            if !visibleSurfaces.isEmpty && DisplayPreferences.showPopoverTraffic { trafficModel.apply(items) }
            if DisplayPreferences.showMenuBarTraffic {
                NotificationCenter.default.post(name: DisplayPreferences.trafficDidUpdate, object: nil, userInfo: ["items": items])
            }
        } catch {}
    }

    func action(_ action: String, name: String, otp: String = "") async {
        if let failure = await perform(action, name: name, otp: otp) { error = failure }
        else if !isPreview { error = "" }
    }

    /// Returns the failure instead of publishing it, so callers can show it on the profile it belongs to.
    func perform(_ action: String, name: String, otp: String = "") async -> String? {
        guard !isPreview else { return nil }
        busy.insert(name)
        defer { busy.remove(name) }
        do {
            var parts = URLComponents(url: api.appending(path: "api/action"), resolvingAgainstBaseURL: false)!
            parts.queryItems = [.init(name: "action", value: action), .init(name: "name", value: name)]
            var request = URLRequest(url: parts.url!)
            request.httpMethod = "POST"
            // The controller holds a connect request open for up to 190 seconds while it
            // waits for a verification code. The default 60 seconds reported a false failure.
            if action == "connect" { request.timeoutInterval = 200 }
            if !otp.isEmpty { request.setValue(otp, forHTTPHeaderField: "X-VPNToris-OTP") }
            if (action == "connect" || action == "arm"), let profile = try await profileForConnecting(name) {
                request.setValue(profile.password, forHTTPHeaderField: "X-VPNToris-Password")
                request.setValue(profile.ipsec?.preSharedKey ?? "", forHTTPHeaderField: "X-VPNToris-PSK")
            }
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 204 else {
                let message = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                return message.isEmpty ? String(localized: "Operation failed") : message
            }
            if action == "delete" {
                deleteCredentials(named: name)
                var notes = try notesRepository.load()
                notes.removeValue(forKey: name)
                try notesRepository.save(notes)
                routeNotes = notes
            }
            try? await Task.sleep(for: .seconds(1))
            await refresh()
            return nil
        } catch { return error.localizedDescription }
    }

    func resetConnections() async {
        guard !isPreview else { return }
        do {
            var request = URLRequest(url: api.appending(path: "api/reset"))
            request.httpMethod = "POST"
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 204 else {
                throw NSError(domain: "VPNToris", code: 1, userInfo: [NSLocalizedDescriptionKey: String(data: data, encoding: .utf8) ?? "Reset failed"])
            }
            await refresh()
        } catch { self.error = error.localizedDescription }
    }

    func storedProfile(named name: String) -> VPNProfile? { loadConfigs().first { $0.name == name } }
    func metadataForSearch() -> [String: VPNProfile] {
        Dictionary(loadConfigs().map { ($0.name, $0) }, uniquingKeysWith: { _, last in last })
    }

    private func credential(profile: String, field: String) throws -> String {
        if let cached = credentialCache[profile]?[field] { return cached }
        let value = try credentials.read(profile, field)
        credentialCache[profile, default: [:]][field] = value
        return value
    }

    func profileWithCredentials(named name: String) throws -> VPNProfile? {
        guard var profile = storedProfile(named: name) else { return nil }
        if !isPreview {
            if profile.password.isEmpty { profile.password = try credential(profile: name, field: "password") }
            if profile.type == "ipsec", profile.ipsec?.preSharedKey.isEmpty == true {
                profile.ipsec?.preSharedKey = try credential(profile: name, field: "psk")
            }
        }
        return profile
    }

    /// macOS may ask for permission to read the Keychain and waits for the answer.
    /// Waiting off the main thread keeps the panel alive meanwhile.
    private func profileForConnecting(_ name: String) async throws -> VPNProfile? {
        guard !isPreview, let profile = storedProfile(named: name) else { return try profileWithCredentials(named: name) }
        let missing = (profile.password.isEmpty ? ["password"] : []) + (profile.type == "ipsec" && profile.ipsec?.preSharedKey.isEmpty == true ? ["psk"] : [])
        for field in missing where credentialCache[name]?[field] == nil {
            let read = credentials.read
            let value = try await Task.detached(priority: .userInitiated) { try read(name, field) }.value
            credentialCache[name, default: [:]][field] = value
        }
        return try profileWithCredentials(named: name)
    }

    func save(_ profile: VPNProfile, replacing oldName: String?, clearPassword: Bool = false, clearPSK: Bool = false) throws {
        let url = try configURL()
        var configs = FileManager.default.fileExists(atPath: url.path)
            ? try JSONDecoder().decode([VPNProfile].self, from: Data(contentsOf: url)) : []
        if let oldName { configs.removeAll { $0.name == oldName } }
        configs.removeAll { $0.name == profile.name }
        let previousNotes = try notesRepository.load()
        let notes = try notesRepository.replacing(profile: profile.name, oldName: oldName, routes: profile.routes, notes: profile.routeNotes ?? previousNotes[oldName ?? profile.name] ?? [:])
        if !isPreview {
            // Empty editor fields preserve existing secrets. Metadata-only edits must
            // neither fetch nor rewrite Keychain entries (each can trigger authorization).
            for (field, replacement, clear) in [("password", profile.password, clearPassword), ("psk", profile.ipsec?.preSharedKey ?? "", clearPSK)] {
                var value: String? = clear ? "" : replacement.isEmpty ? nil : replacement
                if value == nil, let oldName, oldName != profile.name {
                    let previous = try credential(profile: oldName, field: field)
                    if !previous.isEmpty { value = previous }
                }
                if let value {
                    guard credentials.write(value, profile.name, field) else {
                        throw NSError(domain: "VPNToris", code: 15, userInfo: [NSLocalizedDescriptionKey: String(localized: "Credentials could not be saved to Keychain. Please try again.")])
                    }
                    credentialCache[profile.name, default: [:]][field] = value
                }
            }
        }
        var persisted = profile
        persisted.password = ""
        persisted.ipsec?.preSharedKey = ""
        persisted.routeNotes = nil
        // Notes from other profiles are hydrated for backups, but are never sent to the controller.
        configs = configs.map { item in var copy = item; copy.routeNotes = nil; return copy }
        configs.append(persisted)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try notesRepository.save(notes)
        do { try writeConfigs(configs, to: url) }
        catch {
            try? notesRepository.save(previousNotes)
            throw error
        }
        if !isPreview, let oldName, oldName != profile.name { deleteCredentials(named: oldName) }
        routeNotes = notes
    }

    func updateRouteNote(profile name: String, address: String, note: String) throws {
        // Re-read metadata so a stale card cannot recreate notes for a deleted route.
        let configs = try JSONDecoder().decode([VPNProfile].self, from: Data(contentsOf: configURL()))
        let canonical = try RouteEntry.canonicalAddress(address)
        guard let profile = configs.first(where: { $0.name == name }),
              RouteEntry.entries(routes: profile.routes).contains(where: { (try? RouteEntry.canonicalAddress($0.address)) == canonical }) else {
            throw NSError(domain: "VPNToris", code: 17, userInfo: [NSLocalizedDescriptionKey: String(localized: "This address no longer exists. Reopen the connection and try again.")])
        }
        var latest = try notesRepository.load()
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        var profileNotes = latest[name] ?? [:]
        profileNotes[canonical] = trimmed.isEmpty ? nil : trimmed
        latest[name] = profileNotes.isEmpty ? nil : profileNotes
        try notesRepository.save(latest)
        routeNotes = latest
    }

    private func writeConfigs(_ configs: [VPNProfile], to url: URL) throws {
        let data = try JSONEncoder.pretty.encode(configs)
        let temporary = url.deletingLastPathComponent().appending(path: "configs.json.tmp")
        try? FileManager.default.removeItem(at: temporary)
        guard FileManager.default.createFile(atPath: temporary.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw NSError(domain: "VPNToris", code: 2, userInfo: [NSLocalizedDescriptionKey: "Could not stage configs.json"])
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temporary.path)
        if FileManager.default.fileExists(atPath: url.path) {
            _ = try FileManager.default.replaceItemAt(url, withItemAt: temporary)
        } else {
            try FileManager.default.moveItem(at: temporary, to: url)
        }
    }

    private func loadConfigs() -> [VPNProfile] {
        guard let url = try? configURL(), let data = try? Data(contentsOf: url) else { return [] }
        return ((try? JSONDecoder().decode([VPNProfile].self, from: data)) ?? []).map { stored in
            var profile = stored
            profile.routeNotes = routeNotes[profile.name] ?? profile.routeNotes
            return profile
        }
    }

    func deleteCredentials(named name: String) {
        credentialCache.removeValue(forKey: name)
        if !isPreview { credentials.delete(name) }
    }

    func backupProfiles(includeSecrets: Bool) throws -> [VPNProfile] {
        try loadConfigs().map { profile in
            if includeSecrets { return try profileWithCredentials(named: profile.name) ?? profile }
            var copy = profile
            copy.password = ""
            copy.ipsec?.preSharedKey = ""
            return copy
        }
    }

    func restoreProfiles(_ profiles: [VPNProfile]) throws {
        for profile in profiles { try save(profile, replacing: profile.name) }
        Task { await refresh() }
    }

    func migrateLegacyCredentials() {
        guard let url = try? configURL() else { return }
        repairConfigPermissions(at: url)
        guard let data = try? Data(contentsOf: url) else { return }
        guard var configs = try? JSONDecoder().decode([VPNProfile].self, from: data) else {
            NSLog("VPNToris: configs.json could not be decoded; legacy credential migration skipped")
            return
        }
        var changed = false
        var failed: Set<String> = []
        for index in configs.indices {
            if !configs[index].password.isEmpty {
                if ProfileKeychain.write(configs[index].password, profile: configs[index].name, field: "password") {
                    configs[index].password = ""
                    changed = true
                } else {
                    failed.insert(configs[index].name)
                }
            }
            if configs[index].ipsec?.preSharedKey.isEmpty == false {
                if ProfileKeychain.write(configs[index].ipsec?.preSharedKey ?? "", profile: configs[index].name, field: "psk") {
                    configs[index].ipsec?.preSharedKey = ""
                    changed = true
                } else {
                    failed.insert(configs[index].name)
                }
            }
        }
        if changed {
            do {
                try writeConfigs(configs, to: url)
            } catch {
                NSLog("VPNToris: could not rewrite configs.json after credential migration: \(error.localizedDescription)")
                failed.formUnion(configs.map(\.name))
            }
        }
        if !failed.isEmpty {
            let message = "VPN credentials for \(failed.sorted().joined(separator: ", ")) could not be moved to the Keychain and remain in configs.json. Re-save or delete these profiles to clear them."
            NSLog("VPNToris: %@", message)
            error = message
        }
    }

    private func repairConfigPermissions(at url: URL) {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let permissions = attributes[.posixPermissions] as? NSNumber else { return }
        if permissions.uint16Value & 0o077 != 0 {
            do {
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
                NSLog("VPNToris: configs.json permissions repaired to 0600")
            } catch {
                NSLog("VPNToris: could not repair configs.json permissions: \(error.localizedDescription)")
            }
        }
    }

    func connectLaunchProfiles() async {
        for profile in loadConfigs() {
            let connected = profiles.first(where: { $0.name == profile.name })?.connected == true
            if connected && profile.autoReconnect == true { await action("arm", name: profile.name) }
            else if !connected && profile.connectOnLaunch == true && profile.twoFactor != true { await action("connect", name: profile.name) }
        }
    }

    private func configURL() throws -> URL {
        directory.appendingPathComponent("configs.json")
    }
}

extension JSONEncoder { static var pretty: JSONEncoder { let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]; return e } }


@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    var daemon: Process?
    private let store = VPNStore()
    private var menuBar: MenuBarController!

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        if Bundle.main.bundlePath.hasPrefix("/Applications/") { _ = CLIInstaller.installIfPossible() }
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            if settings.authorizationStatus == .notDetermined { UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in } }
        }
        let process = Process(); process.executableURL = Bundle.main.bundleURL.appending(path: "Contents/MacOS/vpntorisd"); process.arguments = ["--daemon", String(ProcessInfo.processInfo.processIdentifier)]; try? process.run(); daemon = process

        menuBar = MenuBarController(app: AppModel(store: store))
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(systemDidWake), name: NSWorkspace.didWakeNotification, object: nil)
        store.startMonitoring()
        Task { await menuBar.app.updater.check(silent: true) }
        // A launched menu-bar app should expose its controls immediately.
        // Opening the app again also brings the panel back without a second instance.
        menuBar.showPanelWhenReady()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { menuBar?.showPanelWhenReady(attempts: 3) { [weak self] in self?.menuBar.app.open(.connections) } }
        return true
    }

    @objc private func systemDidWake() {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:17984/api/recover")!)
        request.httpMethod = "POST"
        URLSession.shared.dataTask(with: request).resume()
    }

    func openSettings() { menuBar?.app.open(.general) }

    func applicationWillTerminate(_ notification: Notification) {
        store.stopMonitoring()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        if daemon?.isRunning == true { daemon?.terminate() }
    }
}

#if !UI_PREVIEW && !MACOS_TESTS
@main struct VPNTorisApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    var body: some Scene {
        Settings { EmptyView() }
            .commands {
                CommandGroup(replacing: .appSettings) { Button("Settings…") { delegate.openSettings() }.keyboardShortcut(",") }
                CommandGroup(replacing: .newItem) {}
            }
    }
}

#endif
