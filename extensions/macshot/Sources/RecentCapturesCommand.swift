import ExtensionKit
// Foundation has a Host too.
import class ExtensionKit.Host
import Foundation

actor RecentCapturesCommand: Command {
    private let start: ExtensionWire.Start
    private var captures: [MacshotCapture] = []
    private var permissionDenied = false
    private var errorMessage: String?
    private var loaded = false
    private var refreshTask: Task<Void, Never>?
    private var staged: Set<String> = []
    /// Dropdown filter: all captures, or only annotated ones (Raycast's "All Captures" / "Annotated").
    private var showAnnotatedOnly = false

    init(start: ExtensionWire.Start) {
        self.start = start
    }

    func show(on host: Host) async {
        if !loaded {
            await reload(host)
            loaded = true
            startRefresh(host)
        } else {
            host.render(grid())
        }
    }

    private func startRefresh(_ host: Host) {
        guard refreshTask == nil else { return }
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                await self?.refreshIfChanged(host)
            }
        }
    }

    private func refreshIfChanged(_ host: Host) async {
        guard let fresh = try? MacshotHistory.load(), fresh != captures else { return }
        captures = fresh
        host.render(grid())
    }

    private func reload(_ host: Host) async {
        do {
            captures = try MacshotHistory.load()
            permissionDenied = false
            errorMessage = nil
        } catch let error as MacshotHistoryError where error == .permissionDenied {
            permissionDenied = true
        } catch {
            errorMessage = explain(error)
        }
        host.render(grid())
    }

    /// Copies a capture's thumbnail into the data folder so the list can show it.
    private func previewPath(for capture: MacshotCapture) -> String? {
        let folder = start.dataFolder.appending(path: "Previews")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = folder.appending(path: "\(capture.id).png")
        if !staged.contains(capture.id) || !FileManager.default.fileExists(atPath: destination.path) {
            try? FileManager.default.removeItem(at: destination)
            guard (try? FileManager.default.copyItem(
                at: URL(filePath: capture.thumbnailPath), to: destination)) != nil
            else { return nil }
            staged.insert(capture.id)
        }
        return "Previews/\(capture.id).png"
    }

    /// Raycast's Recent Captures is a grid of thumbnails grouped by day, four to a row.
    private func grid() -> ExtensionUI {
        let wanted = showAnnotatedOnly ? captures.filter(\.hasAnnotations) : captures
        var days: [Date] = []
        var grouped: [Date: [MacshotCapture]] = [:]
        let calendar = Calendar.current
        for capture in wanted {
            let day = calendar.startOfDay(for: capture.date)
            if grouped[day] == nil { days.append(day) }
            grouped[day, default: []].append(capture)
        }
        let sections = days.map { day in
            ExtensionUI.Grid.Section(title: Self.dayText(day), items: (grouped[day] ?? []).map(gridItem(for:)))
        }
        let empty: ExtensionUI.EmptyState?
        if permissionDenied {
            empty = .init(
                kind: .permissionDenied, title: "Tinycast can't read macshot's history",
                message: "Give Tinycast Full Disk Access in System Settings, then restart it.",
                action: .init(
                    id: "permission", title: "Open Full Disk Access Settings",
                    image: .symbol("lock")))
        } else if let errorMessage {
            empty = .init(
                kind: .failure, title: "Couldn't read macshot's history", message: errorMessage,
                action: .init(id: "reload", title: "Try Again", image: .symbol("arrow.clockwise")))
        } else if captures.isEmpty {
            empty = .init(
                kind: .noData, title: "No captures in macshot's history",
                message: "Take a capture with macshot, then come back.")
        } else {
            empty = .init(kind: .noMatches, title: "No captures found")
        }
        return ExtensionUI.grid(
            .init(
                sections: sections, columns: 4, searchPlaceholder: "Search by date or size",
                filter: .init(
                    title: "Filter Captures",
                    options: [
                        ExtensionUI.Filter.Option(id: "all", title: "All Captures"),
                        ExtensionUI.Filter.Option(id: "annotated", title: "Annotated"),
                    ]),
                emptyState: empty,
                layout: .init(aspectRatio: 1.5, contentMode: .fit)))
    }

    private func gridItem(for capture: MacshotCapture) -> ExtensionUI.Grid.Item {
        let preview = previewPath(for: capture)
        var actions: [ExtensionUI.Action] = [
            .init(
                id: "copy:\(capture.id)", title: "Copy Capture", image: .symbol("doc.on.doc"),
                shortcut: .init(key: "c", modifiers: [.command])),
            .init(
                id: "edit:\(capture.id)", title: "Edit in macshot", image: .symbol("pencil"),
                shortcut: .init(key: "e", modifiers: [.command])),
            .init(
                id: "open:\(capture.id)", title: "Open in macshot",
                image: .symbol("arrow.up.forward.app")),
            .init(
                id: "reveal:\(capture.id)", title: "Show in Finder",
                image: .symbol("folder"), shortcut: .init(key: "f", modifiers: [.command])),
        ]
        let size = capture.width > 0 && capture.height > 0 ? "\(capture.width) × \(capture.height)" : nil
        return ExtensionUI.Grid.Item(
            id: capture.id, image: preview.map { ExtensionUI.Image(.dataFile($0), revision: 1) }
                ?? .symbol("photo"),
            title: Self.timeText(capture.date), subtitle: size,
            badge: capture.hasAnnotations ? "Annotated" : nil, keywords: [capture.id],
            actions: actions)
    }

    func handle(_ input: ExtensionWire.Input, on host: Host) async {
        if case .search(_, let filterID) = input {
            let annotated = filterID == "annotated"
            guard annotated != showAnnotatedOnly else { return }
            showAnnotatedOnly = annotated
            host.render(grid())
            return
        }
        guard case .action(let action) = input else { return }
        if action == "reload" {
            loaded = false
            return await show(on: host)
        }
        if action == "permission" {
            await MacshotActions.openFullDiskAccessSettings()
            return
        }
        let parts = action.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2, let capture = captures.first(where: { $0.id == parts[1] }) else { return }
        switch parts[0] {
        case "copy":
            do {
                let name = try MacshotActions.stage(capture.imagePath, in: start.dataFolder)
                _ = try await host.request(.copyFile(stagedName: name))
                await host.showHUD("Copied capture")
            } catch {
                await host.showHUD(explain(error))
            }
        case "open", "edit":
            do {
                try await MacshotActions.openFiles([capture.imagePath])
                _ = try? await host.request(.closePalette)
            } catch {
                await host.showHUD(explain(error))
            }
        case "reveal":
            await MacshotActions.reveal(capture.imagePath)
            _ = try? await host.request(.closePalette)
        default:
            break
        }
    }

    /// Grid title: the time of day, as Raycast shows it.
    private static func timeText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    /// Section header: the day, e.g. "Monday, December 28, 2026".
    private static func dayText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "EEEE, MMMM d, yyyy"
        return formatter.string(from: date)
    }
}
