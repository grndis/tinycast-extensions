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

    func states() async throws -> [HAEntity] {
        let data = try await request(path: "/api/states")
        do {
            return try JSONDecoder().decode([HAEntity].self, from: data)
        } catch {
            throw HAError.unreadable
        }
    }

    private struct RegistryEntry: Decodable {
        let entityID: String
        let hiddenBy: String?
        let disabledBy: String?

        enum CodingKeys: String, CodingKey {
            case entityID = "entity_id"
            case hiddenBy = "hidden_by"
            case disabledBy = "disabled_by"
        }
    }

    /// Raycast keeps only entities the user has not hidden or disabled in Home Assistant
    /// (`config/entity_registry/list` → `hidden_by` / `disabled_by`). When the registry cannot be
    /// read every state stays visible.
    func visibleStates() async throws -> [HAEntity] {
        Self.visible(try await states(), registry: try? await request(path: "/api/config/entity_registry/list"))
    }

    static func visible(_ states: [HAEntity], registry: Data?) -> [HAEntity] {
        guard let registry, let entries = try? JSONDecoder().decode([RegistryEntry].self, from: registry) else {
            return states
        }
        let hidden = Set(
            entries.filter { $0.hiddenBy != nil || $0.disabledBy != nil }.map(\.entityID))
        return states.filter { !hidden.contains($0.entityID) }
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
