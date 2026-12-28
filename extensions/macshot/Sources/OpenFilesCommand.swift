import ExtensionKit
// Foundation has a Host too.
import class ExtensionKit.Host
import Foundation

/// Opens Finder's selection, or files the user picks, in the macshot editor.
actor OpenFilesCommand: Command {
    private let start: ExtensionWire.Start
    private var checkedFinder = false

    init(start: ExtensionWire.Start) {
        self.start = start
    }

    func show(on host: Host) async {
        guard !checkedFinder else { return host.render(list()) }
        checkedFinder = true
        let paths = await finderSelection(host)
        if !paths.isEmpty {
            await open(paths, on: host)
            return
        }
        host.render(list())
    }

    func handle(_ input: ExtensionWire.Input, on host: Host) async {
        guard case .action(let action) = input else { return }
        switch action {
        case "choose":
            if let picked = try? await host.request(.selectFiles(.filePicker), as: [ExtensionWire.FileSelection].self) {
                let paths = UserPaths.from(picked)
                if !paths.isEmpty { return await open(paths, on: host) }
            }
            await host.showHUD("No files selected")
        case "finder":
            let paths = await finderSelection(host)
            if paths.isEmpty { await host.showHUD("No files selected in Finder") } else { await open(paths, on: host) }
        default:
            break
        }
    }

    private func finderSelection(_ host: Host) async -> [String] {
        guard let selection = try? await host.request(.selectFiles(.finder), as: [ExtensionWire.FileSelection].self)
        else { return [] }
        return UserPaths.from(selection)
    }

    private func open(_ paths: [String], on host: Host) async {
        let supported = paths.filter(Macshot.isSupported)
        guard !supported.isEmpty else {
            await host.showHUD("Unsupported file type")
            return
        }
        do {
            try await MacshotActions.openFiles(supported)
            _ = try? await host.request(.closePalette)
        } catch {
            await host.showHUD(explain(error))
        }
    }

    private func list() -> ExtensionUI {
        let items = [
            ExtensionUI.List.Item(
                id: "choose", title: "Choose Files…",
                subtitle: "Images or videos to open in the macshot editor",
                image: .symbol("photo.on.rectangle.angled"),
                actions: [.init(id: "choose", title: "Choose Files…", image: .symbol("folder"))]),
            ExtensionUI.List.Item(
                id: "finder", title: "Open Finder Selection",
                subtitle: "Files selected in the frontmost Finder window",
                image: .symbol("finder"),
                actions: [.init(id: "finder", title: "Open Finder Selection", image: .symbol("finder"))]),
        ]
        return ExtensionUI.list(
            .init(
                sections: [.init(items: items)],
                searchPlaceholder: "Open in macshot"))
    }
}

enum UserPaths {
    static func from(_ selection: [ExtensionWire.FileSelection]) -> [String] {
        selection.compactMap { item in
            if case .selected(let url, _) = item { return url.path }
            return nil
        }
    }
}
