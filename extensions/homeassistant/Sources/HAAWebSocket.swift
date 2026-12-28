import Foundation

/// Minimal Home Assistant WebSocket client: enough for one-off registry lookups.
///
/// The entity and area registries exist only on the WebSocket API
/// (`config/entity_registry/list`, `config/area_registry/list`), which is how the Raycast extension
/// reads them to hide entities the user hid or disabled in Home Assistant.
enum HAAWebSocket {
    struct Response {
        let id: Int?
        let type: String?
        let success: Bool?
        let result: JSONValue?

        init(_ json: [String: JSONValue]) {
            id = json["id"].flatMap { value -> Int? in
                if case .number(let n) = value { Int(n) } else { nil }
            }
            type = json["type"]?.stringValue
            success = json["success"].flatMap { value -> Bool? in
                if case .bool(let b) = value { b } else { nil }
            }
            result = json["result"]
        }
    }

    static let timeout: TimeInterval = 8

    /// One connection per call: authenticates, runs each command in order, closes.
    /// Returns nil when the socket cannot be used; every failure leaves the caller with all states visible.
    static func run(session: URLSession, url: URL, token: String, commands: [String]) async -> [JSONValue]? {
        let task = session.webSocketTask(with: url)
        task.resume()
        defer { task.cancel(with: .goingAway, reason: nil) }
        do {
            return try await withTimeout(seconds: timeout) {
                guard let hello = try await receive(task), hello["type"]?.stringValue == "auth_required" else {
                    return nil
                }
                try await send(task, ["type": "auth", "access_token": token])
                guard let auth = try await receive(task), auth["type"]?.stringValue == "auth_ok" else { return nil }
                var results: [JSONValue] = []
                for (index, type) in commands.enumerated() {
                    try await send(task, ["id": index + 1, "type": type])
                    guard let reply = try await receive(task) else { return nil }
                    let response = Response(reply)
                    guard response.id == index + 1, response.success == true, let result = response.result else {
                        return nil
                    }
                    results.append(result)
                }
                return results
            }
        } catch {
            return nil
        }
    }

    private static func receive(_ task: URLSessionWebSocketTask) async throws -> [String: JSONValue]? {
        let message = try await task.receive()
        let data: Data
        switch message {
        case .string(let text): data = Data(text.utf8)
        case .data(let bytes): data = bytes
        @unknown default: return nil
        }
        return try? JSONDecoder().decode([String: JSONValue].self, from: data)
    }

    private static func send(_ task: URLSessionWebSocketTask, _ object: [String: Any]) async throws {
        try await task.send(.string(String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)))
    }

    private struct TimedOut: Error {}

    private static func withTimeout<T: Sendable>(seconds: TimeInterval, _ body: @escaping @Sendable () async throws -> T?)
        async throws -> T?
    {
        try await withThrowingTaskGroup(of: T?.self) { group in
            group.addTask { try await body() }
            group.addTask {
                try await Task.sleep(for: .seconds(seconds))
                throw TimedOut()
            }
            let first = try await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }
}
