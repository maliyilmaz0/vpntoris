import Foundation

struct DiscoveredVPNProfile: Identifiable {
    let id = UUID()
    let profile: VPNProfile
    let source: URL
}

/// Reads OpenVPN and FortiClient files. Parsing rules are unchanged from the original importer.
enum ProfileImporter {
    static func importedProfile(from url: URL) throws -> VPNProfile {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let rawText = try String(contentsOf: url, encoding: .utf8)
        let text = url.pathExtension.lowercased() == "ovpn" || rawText.contains("client\n") || rawText.contains("client\r\n") ? try bundledOpenVPNConfiguration(from: url) : rawText
        var profile = VPNProfile()
        profile.name = url.deletingPathExtension().lastPathComponent
        if url.pathExtension.lowercased() == "ovpn" || text.contains("client\n") || text.contains("client\r\n") {
            profile.type = "openvpn"
            profile.config = text
            if let remote = openVPNRemote(in: text) { profile.host = remote.host; if let port = remote.port { profile.port = port } }
            return profile
        }
        profile.type = text.localizedCaseInsensitiveContains("ipsec") ? "ipsec" : "openfortivpn"
        profile.host = xmlValue(["server", "gateway", "remote_gateway"], in: text)
        profile.user = xmlValue(["username", "user"], in: text)
        let importedName = xmlValue(["name", "connection_name"], in: text)
        if !importedName.isEmpty { profile.name = importedName }
        let importedPort = xmlValue(["port"], in: text)
        if !importedPort.isEmpty { profile.port = importedPort }
        if profile.type == "ipsec" { profile.ipsec = IPSecSettings() }
        guard !profile.host.isEmpty else { throw NSError(domain: "VPNToris", code: 1, userInfo: [NSLocalizedDescriptionKey: "No OpenVPN remote or FortiClient gateway was found in the selected file."]) }
        return profile
    }

    static func discoverInstalledProfiles() -> [DiscoveredVPNProfile] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let roots = [
            home.appendingPathComponent("Library/Application Support/OpenVPN Connect/profiles"),
            home.appendingPathComponent("Library/Application Support/OpenVPN"),
            home.appendingPathComponent("Library/Application Support/Tunnelblick/Configurations"),
            home.appendingPathComponent("Library/Application Support/Viscosity/OpenVPN"),
            home.appendingPathComponent("Library/Application Support/Fortinet/FortiClient"),
            URL(fileURLWithPath: "/Library/Application Support/Fortinet/FortiClient"),
            URL(fileURLWithPath: "/Library/Application Support/OpenVPN"),
            URL(fileURLWithPath: "/Library/Application Support/Tunnelblick/Shared")
        ]
        let extensions = Set(["ovpn", "conf", "xml", "plist", "mobileconfig", "fct", "fcconfig"])
        var results: [DiscoveredVPNProfile] = []
        var seen = Set<String>()
        for root in roots where FileManager.default.fileExists(atPath: root.path) {
            guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            for case let url as URL in enumerator {
                guard results.count < 200, extensions.contains(url.pathExtension.lowercased()), seen.insert(url.standardizedFileURL.path).inserted else { continue }
                let fortiProfiles = fortiClientProfiles(from: url)
                if !fortiProfiles.isEmpty { results.append(contentsOf: fortiProfiles.map { DiscoveredVPNProfile(profile: $0, source: url) }) }
                else if let profile = try? importedProfile(from: url) { results.append(DiscoveredVPNProfile(profile: profile, source: url)) }
            }
        }
        return results.sorted { $0.profile.name.localizedCaseInsensitiveCompare($1.profile.name) == .orderedAscending }
    }

    static func fortiClientProfiles(from url: URL) -> [VPNProfile] {
        guard url.pathExtension.lowercased() == "plist", let data = try? Data(contentsOf: url), let root = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any], let profiles = root["Profiles"] as? [String: Any] else { return [] }
        return profiles.compactMap { key, value in
            guard let values = value as? [String: Any], let host = values["Server"] as? String, !host.isEmpty else { return nil }
            var profile = VPNProfile()
            profile.name = (values["Name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? key
            profile.host = host
            if let port = values["ServerPort"] as? NSNumber { profile.port = port.stringValue }
            profile.user = values["User"] as? String ?? ""
            profile.description = values["Comment"] as? String ?? ""
            let vpnType = (values["VpnType"] as? NSNumber)?.intValue ?? 0
            profile.type = vpnType == 0 ? "openfortivpn" : "ipsec"
            if profile.type == "ipsec" { profile.ipsec = IPSecSettings() }
            return profile
        }
    }

    static func xmlValue(_ names: [String], in text: String) -> String {
        for name in names {
            let escaped = NSRegularExpression.escapedPattern(for: name)
            if let expression = try? NSRegularExpression(pattern: "<\(escaped)[^>]*>\\s*([^<]+)\\s*</\(escaped)>", options: [.caseInsensitive]), let match = expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), let range = Range(match.range(at: 1), in: text) { return String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines) }
        }
        return ""
    }
}

func openVPNRemote(in configuration: String) -> (host: String, port: String?)? {
    for rawLine in configuration.components(separatedBy: .newlines) {
        let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.hasPrefix("#"), !line.hasPrefix(";"), !line.isEmpty else { continue }
        let fields = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
        if fields.first?.lowercased() == "remote", fields.count >= 2 { return (String(fields[1]), fields.count >= 3 ? String(fields[2]) : nil) }
    }
    return nil
}

func bundledOpenVPNConfiguration(from url: URL) throws -> String {
    let base = url.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath()
    let configuration = try String(contentsOf: url, encoding: .utf8)
    let supported = Set(["ca", "cert", "key", "tls-auth", "tls-crypt", "tls-crypt-v2", "pkcs12"])
    var result: [String] = []
    var inlineBlock = false
    var totalBytes = configuration.utf8.count
    for rawLine in configuration.components(separatedBy: .newlines) {
        let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("<") { inlineBlock = !trimmed.hasPrefix("</") }
        if inlineBlock || trimmed.isEmpty || trimmed.hasPrefix("#") || trimmed.hasPrefix(";") {
            result.append(rawLine)
            continue
        }
        let fields = openVPNFields(trimmed)
        guard fields.count >= 2, supported.contains(fields[0].lowercased()) else {
            result.append(rawLine)
            continue
        }
        let directive = fields[0].lowercased()
        let candidate = URL(fileURLWithPath: fields[1], relativeTo: base).standardizedFileURL.resolvingSymlinksInPath()
        let basePrefix = base.path.hasSuffix("/") ? base.path : base.path + "/"
        guard candidate.path.hasPrefix(basePrefix) else {
            throw NSError(domain: "VPNToris", code: 12, userInfo: [NSLocalizedDescriptionKey: "OpenVPN dependency must be inside the profile folder: \(fields[1])"])
        }
        let data = try Data(contentsOf: candidate, options: [.mappedIfSafe])
        totalBytes += data.count
        guard totalBytes <= 1024 * 1024 else {
            throw NSError(domain: "VPNToris", code: 13, userInfo: [NSLocalizedDescriptionKey: "OpenVPN profile bundle exceeds 1 MB."])
        }
        let content: String
        if directive == "pkcs12" {
            content = data.base64EncodedString(options: [.lineLength64Characters, .endLineWithLineFeed])
        } else {
            guard let text = String(data: data, encoding: .utf8) else {
                throw NSError(domain: "VPNToris", code: 14, userInfo: [NSLocalizedDescriptionKey: "OpenVPN dependency is not UTF-8 text: \(fields[1])"])
            }
            content = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        result.append("<\(directive)>")
        result.append(content)
        result.append("</\(directive)>")
        if directive == "tls-auth", fields.count >= 3 { result.append("key-direction \(fields[2])") }
    }
    return result.joined(separator: "\n")
}

func openVPNFields(_ line: String) -> [String] {
    var fields: [String] = []
    var current = ""
    var quote: Character?
    var escaped = false
    for character in line {
        if escaped { current.append(character); escaped = false; continue }
        if character == "\\" { escaped = true; continue }
        if let active = quote {
            if character == active { quote = nil } else { current.append(character) }
            continue
        }
        if character == "\"" || character == "'" { quote = character; continue }
        if character.isWhitespace {
            if !current.isEmpty { fields.append(current); current = "" }
        } else { current.append(character) }
    }
    if escaped { current.append("\\") }
    if !current.isEmpty { fields.append(current) }
    return fields
}
