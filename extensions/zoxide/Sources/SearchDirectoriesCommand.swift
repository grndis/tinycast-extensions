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
                        shortcut: .init(key: "o", modifiers: [.command, .shift])))
            }
            let editor = bundleID("open-in-editor", fallback: "com.apple.TextEdit")
            if editor != openIn, editor != terminal {
                actions.append(
                    ExtensionUI.Action(
                        id: "editor:\(entry.path)", title: "Open in \(Self.appName(editor))",
                        image: .symbol("pencil.and.outline"),
                        shortcut: .init(key: "e", modifiers: [.command, .shift])))
            }
            actions.append(
                ExtensionUI.Action(
                    id: "boost:\(entry.path)", title: "Boost in Zoxide", image: .symbol("arrow.up"),
                    shortcut: .init(key: "b", modifiers: [.command])))
            actions.append(
                ExtensionUI.Action(
                    id: "copy:\(entry.path)", title: "Copy Path", image: .symbol("doc.on.doc"),
                    shortcut: .init(key: "c", modifiers: [.command, .shift])))
            actions.append(
                ExtensionUI.Action(
                    id: "reveal:\(entry.path)", title: "Reveal in Finder",
                    image: .symbol("folder")))
            actions.append(
                ExtensionUI.Action(
                    id: "remove:\(entry.path)", title: "Remove from Zoxide",
                    image: .symbol("trash"), shortcut: .init(key: "x", modifiers: [.command, .shift]),
                    role: .destructive))
            return ExtensionUI.List.Item(
                id: entry.path, title: entry.name, subtitle: entry.parent,
                image: ExtensionUI.Image(.fileIcon(entry.path)), keywords: [entry.friendly(home: home)],
                actions: actions)
        }
        let empty: ExtensionUI.EmptyState? =
            if let loadError {
                .init(
                    kind: .failure, title: "zoxide didn't answer", message: loadError,
                    action: .init(id: "reload", title: "Try Again", image: .symbol("arrow.clockwise")))
            } else if entries.isEmpty {
                .init(
                    kind: .noData, title: "No directories yet",
                    message: "Use zoxide in a shell, or add a folder from Finder.",
                    action: .init(id: "add", title: "Add from Finder", image: .symbol("folder.badge.plus")))
            } else {
                .init(
                    kind: .noMatches, title: "No matching directories",
                    action: .init(id: "reload", title: "Try Again", image: .symbol("arrow.clockwise")))
            }
        return ExtensionUI.list(
            .init(
                sections: items.isEmpty ? [] : [.init(title: "Results", subtitle: "\(items.count)", items: items)],
                isLoading: isLoading, handlesSearch: true,
                searchPlaceholder: "Search frequently used directories…", emptyState: empty))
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
