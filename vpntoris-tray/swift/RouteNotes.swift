import Foundation

struct RouteEntry: Identifiable, Equatable {
    let id = UUID()
    var address = ""
    var note = ""

    static func entries(routes: String, notes: [String: String] = [:]) -> [RouteEntry] {
        routes.components(separatedBy: CharacterSet(charactersIn: ",;\n"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .map { address in
                let key = (try? canonicalAddress(address)) ?? address
                return RouteEntry(address: address, note: notes[key] ?? notes[address] ?? "")
            }
    }

    /// Match the controller's IPv4-only route contract. A single IP becomes /32.
    static func canonicalAddress(_ value: String) throws -> String {
        let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = value.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 1 || parts.count == 2 else { throw RouteError.invalid(value) }
        let octets = parts[0].split(separator: ".", omittingEmptySubsequences: false)
        guard octets.count == 4 else { throw RouteError.invalid(value) }
        var address: UInt32 = 0
        for octet in octets {
            guard !octet.isEmpty, octet.allSatisfy({ $0.isASCII && $0.isNumber }),
                  octet.count == 1 || !octet.hasPrefix("0"), let number = UInt8(octet) else {
                throw RouteError.invalid(value)
            }
            address = (address << 8) | UInt32(number)
        }
        let prefix: Int
        if parts.count == 2 {
            guard !parts[1].isEmpty, parts[1].allSatisfy({ $0.isASCII && $0.isNumber }),
                  let number = Int(parts[1]), (0...32).contains(number) else { throw RouteError.invalid(value) }
            prefix = number
        } else { prefix = 32 }
        let mask: UInt32 = prefix == 0 ? 0 : UInt32.max << (32 - prefix)
        let network = address & mask
        let formatted = [24, 16, 8, 0].map { String((network >> $0) & 255) }.joined(separator: ".")
        return "\(formatted)/\(prefix)"
    }

    static func validated(_ entries: [RouteEntry]) throws -> (routes: String, notes: [String: String]) {
        var routes: [String] = []
        var notes: [String: String] = [:]
        for entry in entries {
            if entry.address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && entry.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
            let address = try canonicalAddress(entry.address)
            guard !routes.contains(address) else { throw RouteError.duplicate(address) }
            routes.append(address)
            let note = entry.note.trimmingCharacters(in: .whitespacesAndNewlines)
            if !note.isEmpty { notes[address] = note }
        }
        return (routes.joined(separator: ", "), notes)
    }
}

enum RouteError: LocalizedError {
    case invalid(String), duplicate(String)
    var errorDescription: String? {
        switch self {
        case .invalid(let value): return String(format: String(localized: "“%@” is not a valid IPv4 address or range. Use 10.0.0.8 or 10.0.0.0/24."), value)
        case .duplicate(let value): return String(format: String(localized: "%@ is already listed in this connection."), value)
        }
    }
}

/// macOS-only metadata. The shared controller rewrites configs.json, so notes
/// intentionally live in a separate file and never become route arguments.
struct RouteNotesRepository {
    let url: URL
    typealias Notes = [String: [String: String]]

    func load() throws -> Notes {
        guard FileManager.default.fileExists(atPath: url.path) else { return [:] }
        return try JSONDecoder().decode(Notes.self, from: Data(contentsOf: url))
    }

    func save(_ notes: Notes) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let temporary = url.deletingLastPathComponent().appendingPathComponent(".route-notes-\(UUID().uuidString).tmp")
        defer { try? FileManager.default.removeItem(at: temporary) }
        guard FileManager.default.createFile(atPath: temporary.path, contents: try encoder.encode(notes), attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        if FileManager.default.fileExists(atPath: url.path) {
            _ = try FileManager.default.replaceItemAt(url, withItemAt: temporary)
        } else {
            try FileManager.default.moveItem(at: temporary, to: url)
        }
    }

    func replacing(profile: String, oldName: String?, routes: String, notes: [String: String]) throws -> Notes {
        var all = try load()
        if let oldName, oldName != profile { all.removeValue(forKey: oldName) }
        let allowed = Set(RouteEntry.entries(routes: routes).compactMap { try? RouteEntry.canonicalAddress($0.address) })
        all[profile] = notes.filter { allowed.contains($0.key) && !$0.value.isEmpty }
        if all[profile]?.isEmpty == true { all.removeValue(forKey: profile) }
        return all
    }
}
