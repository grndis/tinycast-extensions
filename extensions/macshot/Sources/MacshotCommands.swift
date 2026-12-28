import AppKit
import ExtensionKit
// Foundation has a Host too.
import class ExtensionKit.Host
import Foundation

enum MacshotActions {
    static func isInstalled() async -> Bool {
        await NSWorkspace.shared.urlForApplication(withBundleIdentifier: Macshot.bundleID) != nil
    }

    static func isRunning() async -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: Macshot.bundleID).isEmpty
    }

    /// Raycast starts macshot in the background and waits for it before closing its window, so a
    /// cold launch never eats the capture URL and the overlay starts once macshot is up.
    static func ensureRunning() async throws {
        if await isRunning() { return }
        let launch = Process()
        launch.executableURL = URL(filePath: "/usr/bin/open")
        launch.arguments = ["-g", "-b", Macshot.bundleID]
        launch.standardOutput = Pipe()
        launch.standardError = Pipe()
        try launch.run()
        launch.waitUntilExit()
        guard launch.terminationStatus == 0 else {
            throw Problem("macshot isn't installed — get it at github.com/sw33tLie/macshot")
        }
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            if await isRunning() {
                try? await Task.sleep(for: .milliseconds(250))
                return
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        throw Problem("macshot did not start within 10 seconds.")
    }

    /// Background delivery uses `open -g`: activating macshot would make it the app captures return to.
    static func send(_ url: URL, foreground: Bool) async throws {
        if foreground {
            let opened = await MainActor.run { NSWorkspace.shared.open(url) }
            guard opened else { throw Problem("macshot didn't accept \(url.absoluteString).") }
            return
        }
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/open")
        process.arguments = ["-g", url.absoluteString]
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw Problem("macshot didn't accept \(url.absoluteString).")
        }
    }

    static func openFiles(_ paths: [String]) async throws {
        guard let app = await NSWorkspace.shared.urlForApplication(withBundleIdentifier: Macshot.bundleID)
        else {
            throw Problem("macshot isn't installed — get it at github.com/sw33tLie/macshot")
        }
        let urls = paths.map { URL(filePath: $0) }
        let configuration = NSWorkspace.OpenConfiguration()
        _ = try await NSWorkspace.shared.open(urls, withApplicationAt: app, configuration: configuration)
    }

    static func openFullDiskAccessSettings() async {
        let url = URL(
            string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")
        if let url { await NSWorkspace.shared.open(url) }
    }

    static func reveal(_ path: String) async {
        await NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: path)])
    }

    /// Files on the clipboard, or the clipboard image written to `folder` as PNG.
    @MainActor
    static func clipboardFiles(in folder: URL) -> [String] {
        let pasteboard = NSPasteboard.general
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL],
            !urls.isEmpty
        {
            return urls.map(\.path)
        }
        guard let image = NSImage(pasteboard: pasteboard), image.isValid,
            let tiff = image.tiffRepresentation,
            let bitmap = NSBitmapImageRep(data: tiff),
            let png = bitmap.representation(using: .png, properties: [:])
        else { return [] }
        let destination = folder.appending(path: "open-\(UUID().uuidString).png")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard (try? png.write(to: destination, options: .atomic)) != nil else { return [] }
        return [destination.path]
    }

    /// Copies a capture into the extension's data folder so a host call can hand it over.
    static func stage(_ source: String, in folder: URL) throws -> String {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = "clipboard-\(UUID().uuidString).\(URL(filePath: source).pathExtension.isEmpty ? "png" : URL(filePath: source).pathExtension)"
        let destination = folder.appending(path: name)
        try fileManager.copyItem(at: URL(filePath: source), to: destination)
        return name
    }

    static func removeStaged(in folder: URL) {
        let cutoff = Date().addingTimeInterval(-3600)
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return }
        for name in names where name.hasPrefix("clipboard-") {
            let url = folder.appending(path: name)
            guard let date = try? url.resourceValues(forKeys: [.contentModificationDateKey])
                .contentModificationDate, date < cutoff
            else { continue }
            try? FileManager.default.removeItem(at: url)
        }
    }
}

/// Every command that only tells macshot what to do through its URL scheme.
struct MacshotURLCommand: Command {
    let action: String
    let start: ExtensionWire.Start

    func show(on host: Host) async {
        let foreground = action == "history" || action == "settings"
        if action == "stop-recording", await !MacshotActions.isRunning() {
            host.finish(hud: "macshot isn't running")
            return
        }
        guard await MacshotActions.isInstalled() else {
            host.finish(hud: "macshot isn't installed — get it at github.com/sw33tLie/macshot")
            return
        }
        var parameters: [String: String] = [:]
        if action == "ocr-translate", let target = start.arguments?["target"] {
            parameters["target"] = target
        }
        do {
            // Raycast's order: macshot running, Raycast window closed, then the action's URL.
            try await MacshotActions.ensureRunning()
            _ = try? await host.request(.closePalette)
            try await MacshotActions.send(
                Macshot.url(action: action, parameters: parameters), foreground: foreground)
            host.finish()
        } catch {
            host.finish(hud: explain(error))
        }
    }
}

struct OpenFromClipboardCommand: Command {
    let start: ExtensionWire.Start

    func show(on host: Host) async {
        do {
            let folder = start.dataFolder
            MacshotActions.removeStaged(in: folder)
            let files = await MacshotActions.clipboardFiles(in: folder)
            let supported = files.filter(Macshot.isSupported)
            guard !supported.isEmpty else {
                host.finish(hud: files.isEmpty ? "No image on clipboard" : "Unsupported file type")
                return
            }
            try await MacshotActions.openFiles(supported)
            _ = try? await host.request(.closePalette)
            host.finish()
        } catch {
            host.finish(hud: explain(error))
        }
    }
}

struct CopyLastCaptureCommand: Command {
    let start: ExtensionWire.Start

    func show(on host: Host) async {
        do {
            let captures = try MacshotHistory.load()
            guard let latest = captures.map({ ($0, $0.takenAt) }).max(by: { $0.1 < $1.1 })?.0 else {
                if await !MacshotActions.isInstalled() {
                    host.finish(hud: "macshot isn't installed — get it at github.com/sw33tLie/macshot")
                } else {
                    host.finish(hud: "No captures in macshot's history")
                }
                return
            }
            let name = try MacshotActions.stage(latest.imagePath, in: start.dataFolder)
            _ = try await host.request(.copyFile(stagedName: name))
            host.finish(hud: "Copied last capture")
        } catch let error as MacshotHistoryError where error == .permissionDenied {
            let open = try? await host.request(
                .confirm(
                    title: "Tinycast can't read macshot's history",
                    message: "Give Tinycast Full Disk Access, then restart it.",
                    destructiveLabel: "Open Settings")) == .bool(true)
            if open == true { await MacshotActions.openFullDiskAccessSettings() }
            host.finish()
        } catch {
            host.finish(hud: explain(error))
        }
    }
}
