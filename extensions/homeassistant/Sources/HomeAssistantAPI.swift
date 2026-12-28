import ExtensionKit
import Foundation

enum HAError: LocalizedError {
    case notConfigured
    case invalidURL(String)
    case http(Int, String)
    case unreadable

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            "Set the Instance URL and the long-lived token in this extension's settings."
        case .invalidURL(let value): "The instance URL “\(value)” isn't valid."
        case .http(401, _): "Home Assistant rejected the token (401)."
        case .http(let status, let body):
            body.isEmpty ? "Home Assistant answered \(status)." : "Home Assistant answered \(status): \(body)"
        case .unreadable: "Home Assistant's answer couldn't be read."
        }
    }
}

actor HARegistryCache {
    static let shared = HARegistryCache()
    private var values: [String: HomeAssistantClient.Registry] = [:]

    func get(_ key: String) -> HomeAssistantClient.Registry? { values[key] }
    func set(_ registry: HomeAssistantClient.Registry, key: String) { values[key] = registry }
}

extension JSONValue {
    /// Decodes a nested value as `T` through its own encoding.
    func decode<T: Decodable>(as type: T.Type) -> T? {
        guard let data = try? JSONEncoder().encode(self) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }
}

struct HAConfig: Sendable {
    let baseURLs: [URL]
    let token: String
    let ignoreCertificates: Bool
    let headers: [String: String]
    let showEntityID: Bool

    init?(start: ExtensionWire.Start) {
        func text(_ name: String) -> String {
            if case .text(let value)? = start.preferences[name] { return value }
            return ""
        }
        let instance = text("instance").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !instance.isEmpty else { return nil }
        let internalURL = text("instance-internal").trimmingCharacters(in: .whitespacesAndNewlines)
        let candidates = [instance, internalURL].filter { !$0.isEmpty }
        var urls: [URL] = []
        for candidate in candidates {
            let normalized = candidate.contains("://") ? candidate : "http://\(candidate)"
            guard let url = URL(string: normalized), url.host != nil else { return nil }
            if !urls.contains(url) { urls.append(url) }
        }
        baseURLs = urls
        token = text("token")
        ignoreCertificates = start.preferences["ignore-certs"] == .bool(true)
        headers = Self.parseHeaders(text("custom-headers"))
        showEntityID = start.preferences["show-entity-id"] == .bool(true)
    }

    init(baseURLs: [URL], token: String, ignoreCertificates: Bool = false, headers: [String: String] = [:], showEntityID: Bool = false) {
        self.baseURLs = baseURLs
        self.token = token
        self.ignoreCertificates = ignoreCertificates
        self.headers = headers
        self.showEntityID = showEntityID
    }

    static func parseHeaders(_ text: String) -> [String: String] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [:] }
        if let data = trimmed.data(using: .utf8),
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        {
            return object.compactMapValues { $0 as? String }
        }
        var result: [String: String] = [:]
        for line in trimmed.split(separator: "\n") {
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2 else { continue }
            result[parts[0].trimmingCharacters(in: .whitespaces)] =
                parts[1].trimmingCharacters(in: .whitespaces)
        }
        return result
    }
}

final class InsecureCertificateDelegate: NSObject, URLSessionDelegate, @unchecked Sendable {
    func urlSession(
        _ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
            let trust = challenge.protectionSpace.serverTrust
        else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }
}

final class HomeAssistantClient: @unchecked Sendable {
    let config: HAConfig
    private let session: URLSession

    init(config: HAConfig) {
        self.config = config
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 30
        if config.ignoreCertificates {
            session = URLSession(
                configuration: configuration, delegate: InsecureCertificateDelegate(),
                delegateQueue: nil)
        } else {
            session = URLSession(configuration: configuration)
        }
    }

    var primaryBaseURL: URL { config.baseURLs[0] }

    func request(path: String, method: String = "GET", body: [String: Any]? = nil) async throws -> Data {
        var lastError: (any Error)?
        for base in config.baseURLs {
            guard let url = URL(string: path, relativeTo: base) else { continue }
            var request = URLRequest(url: url)
            request.httpMethod = method
            request.setValue("Bearer \(config.token)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            for (key, value) in config.headers { request.setValue(value, forHTTPHeaderField: key) }
            if let body {
                request.httpBody = try JSONSerialization.data(withJSONObject: body)
            }
            do {
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse else { throw HAError.unreadable }
                guard (200..<300).contains(http.statusCode) else {
                    let message = String(decoding: data, as: UTF8.self).prefix(200)
                    if http.statusCode >= 500, base != config.baseURLs.last {
                        lastError = HAError.http(http.statusCode, String(message))
                        continue
                    }
                    throw HAError.http(http.statusCode, String(message))
                }
                return data
            } catch let error as HAError {
                if case .http(let status, _) = error, status >= 500, base != config.baseURLs.last {
                    lastError = error
                    continue
                }
                throw error
            } catch {
                lastError = error
                if base == config.baseURLs.last { throw error }
            }
        }
        throw lastError ?? HAError.unreadable
    }

    /// One entity registry entry; only the fields the lists need.
    struct RegistryEntry: Decodable, Sendable {
        let entityID: String
        let hiddenBy: String?
        let disabledBy: String?
        let areaID: String?

        enum CodingKeys: String, CodingKey {
            case entityID = "entity_id"
            case hiddenBy = "hidden_by"
            case disabledBy = "disabled_by"
            case areaID = "area_id"
        }
    }

    /// What the user set in Home Assistant: which entities are hidden or disabled, and each area's name.
    struct Registry: Sendable {
        let entries: [RegistryEntry]
        let areas: [String: String]

        func entry(_ entityID: String) -> RegistryEntry? { entries.first { $0.entityID == entityID } }

        func areaName(_ entityID: String) -> String? { entry(entityID)?.areaID.flatMap { areas[$0] } }

        func isVisible(_ entityID: String) -> Bool {
            guard let entry = entry(entityID) else { return true }
            return entry.hiddenBy == nil && entry.disabledBy == nil
        }
    }

    func states() async throws -> [HAEntity] {
        let data = try await request(path: "/api/states")
        do {
            return try JSONDecoder().decode([HAEntity].self, from: data)
        } catch {
            throw HAError.unreadable
        }
    }

    /// Raycast lists only the entities the user has not hidden or disabled in Home Assistant. The registry
    /// is read once per command run over the WebSocket API; without it every state stays visible.
    func visibleStates() async throws -> [HAEntity] {
        Self.visible(try await states(), registry: await registry())
    }

    func registry() async -> Registry? {
        let key = config.baseURLs.map(\.absoluteString).joined(separator: "|")
        if let cached = await HARegistryCache.shared.get(key) { return cached }
        guard let base = config.baseURLs.first, !config.token.isEmpty,
            var components = URLComponents(url: base, resolvingAgainstBaseURL: false)
        else { return nil }
        components.scheme = base.scheme == "https" ? "wss" : "ws"
        components.path = "/api/websocket"
        components.query = nil
        components.fragment = nil
        guard let url = components.url,
            let results = await HAAWebSocket.run(
                session: session, url: url, token: config.token,
                commands: ["config/entity_registry/list", "config/area_registry/list"]),
            results.count == 2,
            let entries = results[0].decode(as: [RegistryEntry].self),
            let areas = results[1].decode(as: [AreaEntry].self)
        else { return nil }
        let registry = Registry(
            entries: entries, areas: Dictionary(areas.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a }))
        await HARegistryCache.shared.set(registry, key: key)
        return registry
    }

    private struct AreaEntry: Decodable, Sendable {
        let id: String
        let name: String
    }

    static func visible(_ states: [HAEntity], registry: Registry?) -> [HAEntity] {
        guard let registry else { return states }
        return states.filter { registry.isVisible($0.entityID) }
    }

    func callService(_ service: String, entityID: String? = nil, data: [String: Any] = [:]) async throws {
        let parts = service.split(separator: ".", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { throw HAError.invalidURL(service) }
        var payload = data
        if let entityID { payload["entity_id"] = entityID }
        _ = try await request(path: "/api/services/\(parts[0])/\(parts[1])", method: "POST", body: payload)
    }

    func configuration() async throws -> [String: JSONValue] {
        let data = try await request(path: "/api/config")
        guard let object = try? JSONDecoder().decode([String: JSONValue].self, from: data) else {
            throw HAError.unreadable
        }
        return object
    }

    func services() async throws -> [String] {
        let data = try await request(path: "/api/services")
        guard let array = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw HAError.unreadable
        }
        var names: [String] = []
        for entry in array {
            guard let domain = entry["domain"] as? String,
                let services = entry["services"] as? [String: Any]
            else { continue }
            for name in services.keys { names.append("\(domain).\(name)") }
        }
        return names.sorted()
    }

    func conversation(_ text: String) async throws -> String {
        let data = try await request(
            path: "/api/conversation/process", method: "POST",
            body: ["text": text, "language": "en"])
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw HAError.unreadable
        }
        if let response = object["response"] as? [String: Any] {
            if let speech = response["speech"] as? [String: Any],
                let plain = speech["plain"] as? [String: Any], let text = plain["speech"] as? String
            {
                return text
            }
            if let text = response["speech"] as? String { return text }
        }
        throw HAError.unreadable
    }
}

/// What the user changed in this extension (hidden entities, names, custom and widget entries).
struct HAStore: Codable, Sendable, Equatable {
    var hidden: [String] = []
    var names: [String: String] = [:]
    var customEntities: [String] = []
    var widgetEntities: [String] = []
    var favorites: [String] = []

    private enum CodingKeys: String, CodingKey {
        case hidden, names, customEntities, widgetEntities, favorites
    }

    init() {}

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        hidden = try container.decodeIfPresent([String].self, forKey: .hidden) ?? []
        names = try container.decodeIfPresent([String: String].self, forKey: .names) ?? [:]
        customEntities = try container.decodeIfPresent([String].self, forKey: .customEntities) ?? []
        widgetEntities = try container.decodeIfPresent([String].self, forKey: .widgetEntities) ?? []
        favorites = try container.decodeIfPresent([String].self, forKey: .favorites) ?? []
    }

    func displayName(_ entity: HAEntity) -> String {
        names[entity.entityID] ?? entity.friendlyName
    }
}

enum HAStoreFile {
    private static let name = "store.json"

    static func load(_ folder: URL) -> HAStore {
        let url = folder.appending(path: name)
        guard let data = try? Data(contentsOf: url),
            let store = try? JSONDecoder().decode(HAStore.self, from: data)
        else { return HAStore() }
        return store
    }

    static func save(_ store: HAStore, in folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(store) {
            try? data.write(to: folder.appending(path: name), options: .atomic)
        }
    }
}
