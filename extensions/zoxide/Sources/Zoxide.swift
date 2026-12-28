import ExtensionKit
import Foundation

/// One line of `zoxide query -ls`: `score  path`.
struct ZoxideEntry: Sendable, Equatable, Identifiable {
    let score: Double?
    let path: String

    var id: String { path }
    var name: String { (path as NSString).lastPathComponent }
    var parent: String {
        let parent = (path as NSString).deletingLastPathComponent
        return parent.isEmpty ? "/" : parent
    }

    /// The path with the home folder shortened to `~`.
    func friendly(home: String) -> String {
        guard path == home || path.hasPrefix(home + "/") else { return path }
        return "~" + path.dropFirst(home.count)
    }
}

enum ZoxideList {
    /// Reads `zoxide query -ls` output. A missing score still keeps the path.
    static func parse(_ text: String) -> [ZoxideEntry] {
        text.split(separator: "\n").compactMap { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { return nil }
            let parts = trimmed.split(maxSplits: 1, whereSeparator: \.isWhitespace)
            if parts.count == 2, let score = Double(parts[0]) {
                return ZoxideEntry(
                    score: score,
                    path: String(parts[1]).trimmingCharacters(in: .whitespaces))
            }
            return ZoxideEntry(score: nil, path: trimmed)
        }
    }

    /// Subsequence match over the whole path, best (most compact) matches first.
    static func fuzzyFilter(_ entries: [ZoxideEntry], query: String, home: String) -> [ZoxideEntry] {
        let needle = Array(query.trimmingCharacters(in: .whitespaces).lowercased())
        guard !needle.isEmpty else { return entries }
        var scored: [(entry: ZoxideEntry, gap: Int, order: Int)] = []
        for (order, entry) in entries.enumerated() {
            let haystack = Array(entry.friendly(home: home).lowercased())
            var index = 0
            var first: Int?
            var last = 0
            var matched = true
            for character in needle {
                while index < haystack.count, haystack[index] != character { index += 1 }
                if index == haystack.count {
                    matched = false
                    break
                }
                if first == nil { first = index }
                last = index
                index += 1
            }
            guard matched else { continue }
            scored.append((entry, last - (first ?? 0) - needle.count, order))
        }
        return scored.sorted { left, right in
            left.gap != right.gap ? left.gap < right.gap : left.order < right.order
        }.map(\.entry)
    }

    /// `zoxide query` takes keywords rather than a phrase.
    static func keywords(from query: String) -> [String] {
        query.split(whereSeparator: \.isWhitespace).map(String.init)
    }
}

/// Runs the zoxide binary with the configured PATH.
struct ZoxideClient: Sendable {
    let extraPaths: String

    static let candidateFolders = [
        "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin",
    ]

    var searchPath: String {
        var parts: [String] = []
        if !extraPaths.isEmpty { parts.append(extraPaths) }
        parts.append(contentsOf: Self.candidateFolders)
        if let existing = ProcessInfo.processInfo.environment["PATH"] { parts.append(existing) }
        return parts.joined(separator: ":")
    }

    func entries(keywords: [String] = []) async throws -> [ZoxideEntry] {
        var arguments = ["query", "-ls"]
        if !keywords.isEmpty { arguments.append("--"); arguments.append(contentsOf: keywords) }
        let output = try await Self.run(arguments: arguments, path: searchPath)
        return ZoxideList.parse(output)
    }

    func add(_ path: String) async throws {
        _ = try await Self.run(arguments: ["add", "--", path], path: searchPath)
    }

    func remove(_ path: String) async throws {
        _ = try await Self.run(arguments: ["remove", "--", path], path: searchPath)
    }

    private static func run(arguments: [String], path: String) async throws -> String {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/env")
        process.arguments = ["zoxide"] + arguments
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = path
        process.environment = env
        let out = Pipe()
        let err = Pipe()
        process.standardOutput = out
        process.standardError = err
        do {
            try process.run()
        } catch {
            throw Problem("zoxide not found. Install it with `brew install zoxide`.")
        }
        let data = (try? out.fileHandleForReading.readToEnd()) ?? Data()
        let errorData = (try? err.fileHandleForReading.readToEnd()) ?? Data()
        process.waitUntilExit()
        let errorText = String(decoding: errorData, as: UTF8.self)
        if process.terminationStatus != 0 {
            if errorText.localizedCaseInsensitiveContains("not found")
                || process.terminationStatus == 127
            {
                throw Problem("zoxide not found. Install it with `brew install zoxide`.")
            }
            if errorText.contains("no match") || process.terminationStatus == 1, data.isEmpty {
                return ""
            }
            throw Problem(errorText.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return String(decoding: data, as: UTF8.self)
    }
}
