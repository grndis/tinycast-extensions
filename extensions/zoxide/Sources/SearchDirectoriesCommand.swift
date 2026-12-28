import AppKit
import ExtensionKit
// Foundation has a Host too.
import class ExtensionKit.Host
import Foundation

actor SearchDirectoriesCommand: Command {
    private let start: ExtensionWire.Start
    private var entries: [ZoxideEntry] = []
    private var query = ""
    private var hasLoaded = false
    private var loadError: String?
    private var queryTask: Task<Void, Never>?
    private var spotlightResults: [ZoxideEntry]?

    init(start: ExtensionWire.Start) {
        self.start = start
    }

    private var strict: Bool { text("search-mode") == "zoxide" }
    private var home: String { FileManager.default.homeDirectoryForCurrentUser.path }
    private var client: ZoxideClient { ZoxideClient(extraPaths: text("addl-paths")) }

    private func text(_ name: String) -> String {
        if case .text(let value)? = start.preferences[name] { return value }
        return ""
    }

    private func bundleID(_ name: String, fallback: String) -> String {
        let value = text(name)
        return value.isEmpty ? fallback : value
    }

    func show(on host: Host) async {
        if let route = host.screen, route.hasPrefix("spotlight:") {
            return await showSpotlight(query: String(route.dropFirst(10)), on: host)
        }
        guard !hasLoaded else { return host.render(list()) }
        host.render(list(isLoading: true))
        do {
            entries = try await client.entries()
            hasLoaded = true
            loadError = nil
        } catch {
            loadError = explain(error)
        }
        host.render(list())
    }

    func handle(_ input: ExtensionWire.Input, on host: Host) async {
        switch input {
        case .search(let text, _):
            guard text != query else { return }
            query = text
            if strict {
                await queryZoxide(host)
            } else {
                host.render(list())
            }
        case .action(let action):
            do {
                try await perform(action, on: host)
            } catch {
                await host.showHUD(explain(error))
            }
        default:
            break
        }
    }

    private func queryZoxide(_ host: Host) async {
        let keywords = ZoxideList.keywords(from: query)
        queryTask?.cancel()
        queryTask = Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await self.client.entries(keywords: keywords)
                guard !Task.isCancelled else { return }
                await self.setEntries(result, error: nil, on: host)
            } catch {
                guard !Task.isCancelled else { return }
                await self.setEntries([], error: explain(error), on: host)
            }
        }
    }

    private func setEntries(_ new: [ZoxideEntry], error: String?, on host: Host) async {
        entries = new
        loadError = error
        hasLoaded = true
        host.render(list())
    }

    private var visible: [ZoxideEntry] {
        if strict {
            return Array(entries.prefix(500))
        }
        return Array(ZoxideList.fuzzyFilter(entries, query: query, home: home).prefix(500))
    }

    private func list(isLoading: Bool = false) -> ExtensionUI {
        let results = visible
        let items = results.map { entry in
            let openIn = bundleID("open-in", fallback: "com.apple.finder")
            var actions: [ExtensionUI.Action] = [
                ExtensionUI.Action(
                    id: "open:\(entry.path)", title: "Open in \(Self.appName(openIn))",
                    image: .symbol("folder"),
                    shortcut: .init(key: "return", modifiers: []))
            ]
            let terminal = bundleID("open-in-terminal", fallback: "com.apple.Terminal")
            if terminal != openIn {
                actions.append(
                    ExtensionUI.Action(
                        id: "terminal:\(entry.path)", title: "Open in \(Self.appName(terminal))",
                        image: .symbol("terminal"),
                        shortcut: .init(key: "return", modifiers: [.command])))
            }
            let editor = bundleID("open-in-editor", fallback: "com.apple.TextEdit")
            if editor != openIn, editor != terminal {
                actions.append(
                    ExtensionUI.Action(
                        id: "editor:\(entry.path)", title: "Open in \(Self.appName(editor))",
                        image: .symbol("pencil.and.outline"),
                        shortcut: .init(key: "return", modifiers: [.command, .shift])))
            }
            actions.append(
                ExtensionUI.Action(
                    id: "boost:\(entry.path)", title: "Boost in Zoxide", image: .symbol("arrow.up"),
                    shortcut: .init(key: "b", modifiers: [.command])))
            actions.append(
                ExtensionUI.Action(
                    id: "copy:\(entry.path)", title: "Copy Path", image: .symbol("doc.on.doc"),
                    shortcut: .init(key: "c", modifiers: [.command])))
            actions.append(
                ExtensionUI.Action(
                    id: "reveal:\(entry.path)", title: "Show in Finder", image: .symbol("folder"),
                    shortcut: .init(key: "f", modifiers: [.command])))
            actions.append(
                ExtensionUI.Action(
                    id: "remove:\(entry.path)", title: "Remove from Zoxide",
                    image: .symbol("trash"), shortcut: .init(key: "x", modifiers: [.command, .shift]),
                    role: .destructive))
            return ExtensionUI.List.Item(
                id: entry.path, title: entry.name, subtitle: entry.parent,
                image: ExtensionUI.Image(.fileIcon(entry.path)),
                accessories: [.tag(entry.score.map { String(format: "%.1f", $0) } ?? "0.0", color: .secondary)],
                keywords: [entry.friendly(home: home)], actions: actions)
        }
        let missing = loadError?.localizedCaseInsensitiveContains("not found") == true
        let trimmedQuery = query.trimmingCharacters(in: .whitespaces)
        let empty: ExtensionUI.EmptyState?
        if missing {
            empty = .init(
                kind: .failure, title: "zoxide not found",
                message:
                    "Install zoxide to use this extension, e.g. `brew install zoxide`. If it is installed elsewhere, add its directory under Additional path directories in preferences.",
                action: .init(
                    id: "install", title: "View Installation Instructions",
                    image: .symbol("arrow.up.right.square")))
        } else if let loadError {
            empty = .init(
                kind: .failure, title: "zoxide didn't answer", message: loadError,
                action: .init(id: "reload", title: "Try Again", image: .symbol("arrow.clockwise")))
        } else if results.isEmpty {
            empty = .init(
                kind: .noData, title: "No results found",
                message:
                    "Would you like to search using Spotlight? Directories found and opened using Spotlight will be added to zoxide.",
                action: trimmedQuery.isEmpty
                    ? .init(id: "add", title: "Add from Finder", image: .symbol("folder.badge.plus"))
                    : .init(
                        id: "spotlight:\(trimmedQuery)", title: "Search Using Spotlight",
                        image: .symbol("magnifyingglass")))
        } else {
            empty = .init(
                kind: .noMatches, title: "No results found",
                action: .init(id: "reload", title: "Try Again", image: .symbol("arrow.clockwise")))
        }
        return ExtensionUI.list(
            .init(
                sections: items.isEmpty ? [] : [.init(title: "Results", subtitle: "\(items.count)", items: items)],
                isLoading: isLoading, handlesSearch: true,
                searchPlaceholder: "Search frequently used directories…", emptyState: empty))
    }

    // MARK: Spotlight

    /// Raycast's "Search Using Spotlight": folders found by Spotlight for the query; opening one adds it to zoxide.
    private func showSpotlight(query: String, on host: Host) async {
        if spotlightResults == nil {
            host.render(spotlightList([], query: query, isLoading: true))
            let found = await Self.spotlightFolders(query: query)
            spotlightResults = found
        }
        host.render(spotlightList(spotlightResults ?? [], query: query, isLoading: false))
    }

    private func spotlightList(_ entries: [ZoxideEntry], query: String, isLoading: Bool) -> ExtensionUI {
        let openIn = bundleID("open-in", fallback: "com.apple.finder")
        let items = entries.map { entry in
            ExtensionUI.List.Item(
                id: entry.path, title: entry.name, subtitle: entry.parent,
                image: ExtensionUI.Image(.fileIcon(entry.path)),
                keywords: [entry.friendly(home: home)],
                actions: [
                    .init(
                        id: "sopen:\(entry.path)", title: "Open in \(Self.appName(openIn))",
                        image: .symbol("folder"), shortcut: .init(key: "return", modifiers: [])),
                    .init(
                        id: "scopy:\(entry.path)", title: "Copy Path", image: .symbol("doc.on.doc"),
                        shortcut: .init(key: "c", modifiers: [.command])),
                    .init(
                        id: "sreveal:\(entry.path)", title: "Show in Finder", image: .symbol("folder"),
                        shortcut: .init(key: "f", modifiers: [.command])),
                ])
        }
        return ExtensionUI.list(
            .init(
                sections: items.isEmpty ? [] : [.init(title: "Results", subtitle: "\(items.count)", items: items)],
                isLoading: isLoading, searchPlaceholder: "Search using Spotlight…",
                emptyState: isLoading
                    ? .init(kind: .noData, title: "Searching Spotlight…")
                    : .init(kind: .noMatches, title: "No results found")))
    }

    private func performSpotlight(_ action: String, on host: Host) async throws {
        let parts = action.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return }
        let url = URL(filePath: parts[1])
        switch parts[0] {
        case "sopen":
            let openIn = bundleID("open-in", fallback: "com.apple.finder")
            try await Self.open(url, with: openIn)
            try? await client.add(parts[1])
            _ = try? await host.request(.closePalette)
        case "scopy":
            _ = try await host.request(.copy(text: parts[1]))
            await host.showHUD("Copied path")
        case "sreveal":
            NSWorkspace.shared.activateFileViewerSelecting([url])
            _ = try? await host.request(.closePalette)
        default:
            break
        }
    }

    private static func spotlightFolders(query: String) async -> [ZoxideEntry] {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/mdfind")
        process.arguments = [
            "kMDItemContentType == 'public.folder' && kMDItemDisplayName == '*\(query)*'cd",
        ]
        let out = Pipe()
        process.standardOutput = out
        process.standardError = Pipe()
        do {
            try process.run()
        } catch {
            return []
        }
        let data = (try? out.fileHandleForReading.readToEnd()) ?? Data()
        process.waitUntilExit()
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return data
            .split(separator: UInt8(ascii: "\n"))
            .map { String(decoding: $0, as: UTF8.self) }
            .filter { !$0.isEmpty }
            .prefix(200)
            .map { ZoxideEntry(score: nil, path: $0) }
            .sorted { $0.friendly(home: home).localizedCaseInsensitiveCompare($1.friendly(home: home)) == .orderedAscending }
    }

    private static func appName(_ bundleID: String) -> String {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)?
            .deletingPathExtension().lastPathComponent ?? bundleID
    }

    private func perform(_ action: String, on host: Host) async throws {
        if action == "reload" {
            hasLoaded = false
            return await show(on: host)
        }
        if action == "add" {
            _ = try? await host.request(.launch(command: "add-from-finder", arguments: [:], context: nil, inBackground: false))
            return
        }
        if action == "install" {
            await host.open(URL(string: "https://github.com/ajeetdsouza/zoxide#installation")!)
            return
        }
        if action.hasPrefix("spotlight:") {
            _ = try? await host.push(String(action))
            return
        }
        if action.hasPrefix("sopen:") || action.hasPrefix("scopy:") || action.hasPrefix("sreveal:") {
            return try await performSpotlight(action, on: host)
        }
        let parts = action.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return }
        let kind = parts[0]
        let path = parts[1]
        let url = URL(filePath: path)
        switch kind {
        case "open", "terminal", "editor":
            let prefix = kind == "open" ? "open-in" : kind == "terminal" ? "open-in-terminal" : "open-in-editor"
            let fallback = kind == "open" ? "com.apple.finder" : kind == "terminal" ? "com.apple.Terminal" : "com.apple.TextEdit"
            try await Self.open(url, with: bundleID(prefix, fallback: fallback))
            try? await client.add(path)
            _ = try? await host.request(.closePalette)
        case "copy":
            _ = try await host.request(.copy(text: path))
            await host.showHUD("Copied path")
        case "boost":
            try await client.add(path)
            await host.showHUD("Boosted in zoxide")
            await reload(host)
        case "remove":
            try await client.remove(path)
            await host.showHUD("Removed from zoxide")
            await reload(host)
        case "reveal":
            NSWorkspace.shared.activateFileViewerSelecting([url])
            _ = try? await host.request(.closePalette)
        default:
            break
        }
    }

    private func reload(_ host: Host) async {
        if let fresh = try? await client.entries() {
            entries = fresh
            host.render(list())
        }
    }

    private static func open(_ url: URL, with bundleID: String) async throws {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            throw Problem("No application with bundle id \(bundleID).")
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        do {
            _ = try await NSWorkspace.shared.open([url], withApplicationAt: app, configuration: configuration)
        } catch {
            throw Problem("Couldn't open \(url.lastPathComponent): \(error.localizedDescription)")
        }
    }
}
