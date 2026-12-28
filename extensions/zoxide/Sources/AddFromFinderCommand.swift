import ExtensionKit
// Foundation has a Host too.
import class ExtensionKit.Host
import Foundation

struct AddFromFinderCommand: Command {
    private let start: ExtensionWire.Start

    init(start: ExtensionWire.Start) {
        self.start = start
    }

    private var client: ZoxideClient {
        var paths = ""
        if case .text(let value)? = start.preferences["addl-paths"] { paths = value }
        return ZoxideClient(extraPaths: paths)
    }

    func show(on host: Host) async {
        do {
            let folder = try await folderFromFinder(host)
            guard let folder else {
                host.finish(hud: "No folder selected")
                return
            }
            try await client.add(folder.path)
            let name = folder.lastPathComponent
            host.finish(hud: "Added \(name) to zoxide")
            _ = try? await host.request(
                .launch(command: "search-directories", arguments: [:], context: nil, inBackground: false))
        } catch {
            host.finish(hud: explain(error))
        }
    }

    private func folderFromFinder(_ host: Host) async throws -> URL? {
        if let selection = try? await host.request(.selectFiles(.finder), as: [ExtensionWire.FileSelection].self),
            let url = Self.firstURL(in: selection)
        {
            // Finder may hand over a file inside the folder; zoxide wants a directory.
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue {
                return url
            }
            return url.deletingLastPathComponent()
        }
        let picked = try await host.request(.selectFiles(.folderPicker), as: [ExtensionWire.FileSelection].self)
        return Self.firstURL(in: picked)
    }

    private static func firstURL(in selection: [ExtensionWire.FileSelection]) -> URL? {
        for item in selection {
            if case .selected(let url, _) = item { return url }
        }
        return nil
    }
}
