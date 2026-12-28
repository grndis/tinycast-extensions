import CFNetwork
import Foundation

struct TranslationResult: Sendable, Equatable {
    let text: String
    let detected: String?
    let target: String
    /// Google's romanisation of the translation (Japanese, Chinese, …), when it sends one.
    var pronunciation: String? = nil
}

enum GoogleTranslateError: LocalizedError {
    case http(Int)
    case unreadable

    var errorDescription: String? {
        switch self {
        case .http(429): "Too many requests — try again later."
        case .http(let status): "Google Translate answered \(status)."
        case .unreadable: "Google Translate's answer couldn't be read."
        }
    }
}

enum GoogleTranslate {
    static let endpoint = "https://translate.google.com/translate_a/single"

    /// The request Google's web translate sends, without an API key.
    static func request(for text: String, from: String, to: String) -> URLRequest {
        var components = URLComponents(string: endpoint)!
        var items = [
            URLQueryItem(name: "client", value: "dict-chrome-ex"),
            URLQueryItem(name: "sl", value: from.isEmpty ? "auto" : from),
            URLQueryItem(name: "tl", value: to),
            URLQueryItem(name: "hl", value: to),
            URLQueryItem(name: "dt", value: "t"),
            URLQueryItem(name: "ie", value: "UTF-8"),
            URLQueryItem(name: "oe", value: "UTF-8"),
        ]
        var request: URLRequest
        let longText = text.count > 1800
        if longText {
            request = URLRequest(url: components.url!)
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded;charset=UTF-8", forHTTPHeaderField: "Content-Type")
            items.append(URLQueryItem(name: "q", value: text))
            request.httpBody = Data(items.map { "\($0.name)=\(formEncode($0.value ?? ""))" }.joined(separator: "&").utf8)
        } else {
            items.append(URLQueryItem(name: "q", value: text))
            components.queryItems = items
            request = URLRequest(url: components.url!)
        }
        return request
    }

    private static func formEncode(_ text: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?")
        return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text
    }

    /// Splits the `[[["translated", ...], ...], null, "en", ...]` answer; the pronunciation sits in the
    /// second sentence's spare slots (raw[0][1][2] or [3]), as Raycast reads it.
    static func parse(_ data: Data) throws -> (text: String, detected: String?, pronunciation: String?) {
        guard let raw = try? JSONSerialization.jsonObject(with: data) as? [Any],
            let sentences = raw.first as? [Any]
        else { throw GoogleTranslateError.unreadable }
        var text = ""
        for sentence in sentences {
            if let parts = sentence as? [Any], let chunk = parts.first as? String {
                text += chunk
            }
        }
        guard !text.isEmpty else { throw GoogleTranslateError.unreadable }
        var detected = raw.count > 2 ? raw[2] as? String : nil
        // raw[8][0][0] is Google's "did you mean" source when it disagrees with raw[2].
        if let alternatives = raw.count > 8 ? raw[8] as? [Any] : nil,
            let first = alternatives.first as? [Any], let code = first.first as? String
        {
            detected = code
        }
        var pronunciation: String?
        if sentences.count > 1, let parts = sentences[1] as? [Any] {
            for index in [2, 3] where parts.indices.contains(index) {
                if let candidate = parts[index] as? String, !candidate.isEmpty {
                    pronunciation = candidate
                    break
                }
            }
        }
        return (text, detected, pronunciation)
    }

    static func translate(
        _ text: String, from: String, to: String, proxy: String?
    ) async throws -> TranslationResult {
        let request = request(for: text, from: from, to: to)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 20
        if let proxy, !proxy.isEmpty, let parsed = proxyConfiguration(proxy) {
            configuration.connectionProxyDictionary = parsed
        }
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw GoogleTranslateError.http(http.statusCode)
        }
        let parsed = try parse(data)
        return TranslationResult(
            text: parsed.text, detected: parsed.detected, target: to, pronunciation: parsed.pronunciation)
    }

    static func proxyConfiguration(_ text: String) -> [String: Any]? {
        guard let url = URL(string: text), let host = url.host else { return nil }
        let port = url.port ?? (url.scheme == "https" ? 443 : 80)
        return [
            kCFNetworkProxiesHTTPEnable as String: true,
            kCFNetworkProxiesHTTPProxy as String: host,
            kCFNetworkProxiesHTTPPort as String: port,
            kCFNetworkProxiesHTTPSEnable as String: true,
            kCFNetworkProxiesHTTPSProxy as String: host,
            kCFNetworkProxiesHTTPSPort as String: port,
        ]
    }
}
