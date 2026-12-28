import Foundation

/// Everything the Macshot port shares: URL schemes, file types and history parsing.
enum Macshot {
    static let bundleID = "com.sw33tlie.macshot.macshot"
    static let supportedExtensions: Set<String> = [
        "png", "jpg", "jpeg", "tiff", "tif", "bmp", "gif", "heic", "heif", "webp", "icns",
        "mp4", "m4v", "mov",
    ]

    static func url(action: String, parameters: [String: String] = [:]) -> URL {
        var components = URLComponents()
        components.scheme = "macshot"
        components.host = action
        let query = parameters.filter { !$0.value.isEmpty }.sorted { $0.key < $1.key }
        if !query.isEmpty {
            components.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        return components.url!
    }

    static func isSupported(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), !isDirectory.boolValue
        else { return false }
        return supportedExtensions.contains(URL(filePath: path).pathExtension.lowercased())
    }

    static var historyDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/Containers/\(bundleID)/Data/Library/Application Support/com.sw33tlie.macshot/history")
    }

    /// A Swift `Date` encoded as seconds since 2001-01-01 UTC.
    static func swiftDate(_ seconds: Any?) -> Date {
        guard let seconds = seconds as? Double, seconds.isFinite else { return Date(timeIntervalSince1970: 0) }
        return Date(timeIntervalSinceReferenceDate: seconds)
    }
}

struct MacshotCapture: Sendable, Equatable, Identifiable {
    let id: String
    let imagePath: String
    let thumbnailPath: String
    let date: Date
    let takenAt: Date
    let width: Int
    let height: Int
    let hasAnnotations: Bool
}

enum MacshotHistoryError: LocalizedError {
    case permissionDenied
    case unexpectedFormat

    var errorDescription: String? {
        switch self {
        case .permissionDenied: "macshot's history can't be read."
        case .unexpectedFormat: "macshot's history has an unexpected format."
        }
    }
}

enum MacshotHistory {
    static func isPermissionError(_ error: any Error) -> Bool {
        let code = (error as NSError).code
        return code == 1 || code == 13 || code == 257
    }

    /// Reads macshot's `index.json`, newest edit first. Never writes to the folder.
    static func load(directory: URL = Macshot.historyDirectory) throws -> [MacshotCapture] {
        let index = directory.appending(path: "index.json")
        let data: Data
        do {
            data = try Data(contentsOf: index)
        } catch {
            if (error as NSError).code == NSFileReadNoSuchFileError { return [] }
            if isPermissionError(error) { throw MacshotHistoryError.permissionDenied }
            throw error
        }
        guard let records = try JSONSerialization.jsonObject(with: data) as? [Any] else {
            throw MacshotHistoryError.unexpectedFormat
        }
        return records.compactMap { record($0, in: directory) }
            .sorted { $0.date > $1.date }
    }

    static func record(_ value: Any, in directory: URL) -> MacshotCapture? {
        guard let fields = value as? [String: Any] else { return nil }
        guard let id = fields["id"] as? String, isUUID(id) else { return nil }
        let fileExtension = (fields["fileExtension"] as? String) ?? "png"
        guard fileExtension.allSatisfy(\.isLetter), !fileExtension.isEmpty else { return nil }
        let revision = fields["revision"] as? String
        if let revision, !isUUID(revision) { return nil }
        let folder =
            if let revision {
                directory.appending(path: id).appending(path: revision)
            } else {
                directory
            }
        let image = folder.appending(
            path: revision != nil ? "image.\(fileExtension)" : "\(id).\(fileExtension)")
        guard FileManager.default.fileExists(atPath: image.path) else { return nil }
        let previews =
            revision != nil
            ? ["preview.png", "thumb.png"].map { folder.appending(path: $0) }
            : ["preview.png", "thumb.png"].map { directory.appending(path: "\(id)_\($0)") }
        let thumbnail = previews.first { FileManager.default.fileExists(atPath: $0.path) } ?? image
        let timestamp = fields["timestamp"]
        let lastEdited = fields["lastEditedAt"].flatMap { $0 as? Double } ?? (timestamp as? Double)
        return MacshotCapture(
            id: id, imagePath: image.path, thumbnailPath: thumbnail.path,
            date: Macshot.swiftDate(lastEdited), takenAt: Macshot.swiftDate(timestamp),
            width: fields["pixelWidth"] as? Int ?? 0, height: fields["pixelHeight"] as? Int ?? 0,
            hasAnnotations: fields["hasAnnotations"] as? Bool ?? false)
    }

    private static func isUUID(_ text: String) -> Bool {
        UUID(uuidString: text) != nil
    }
}
