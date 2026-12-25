import Foundation

/// One door to the local controller. Previews and tests swap in fixtures, so no
/// interface work can ever reach a real tunnel.
struct ControllerAPI {
    var send: (_ method: String, _ path: String, _ query: [String: String]) async throws -> Data

    static let base = URL(string: "http://127.0.0.1:17984")!
    static let live = ControllerAPI { method, path, query in
        var parts = URLComponents(url: base.appending(path: path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { parts.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } }
        var request = URLRequest(url: parts.url!)
        request.httpMethod = method
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status) else {
            let message = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw NSError(domain: "VPNToris", code: 1, userInfo: [NSLocalizedDescriptionKey: message.isEmpty ? String(localized: "The controller could not complete this request.") : message])
        }
        return data
    }
    static let unavailable = ControllerAPI { _, _, _ in throw URLError(.cannotConnectToHost) }

    func get<Value: Decodable>(_ type: Value.Type, _ path: String, _ query: [String: String] = [:]) async throws -> Value {
        try JSONDecoder().decode(type, from: await send("GET", path, query))
    }
    func text(_ path: String, _ query: [String: String] = [:]) async throws -> String { String(decoding: try await send("GET", path, query), as: UTF8.self) }
}
