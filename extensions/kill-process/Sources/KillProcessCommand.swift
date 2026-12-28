import AppKit
import Darwin
import ExtensionKit
// Foundation has a Host too.
import class ExtensionKit.Host
import Foundation

actor KillProcessCommand: Command {
    private struct Store: Codable, Sendable {
        var appGrouping: Bool?
    }

    private let preferences: [String: ExtensionWire.Value]
    private let storeFile: StoredFile<Store>
    private var appGrouping: Bool
    private var processes: [RunningProcess] = []
    private var query = ""
    private var sortMode: SortMode = .cpu
    private var refreshTask: Task<Void, Never>?
    private var hasLoaded = false

    init(start: ExtensionWire.Start) {
        preferences = start.preferences
        storeFile = StoredFile("store.json", in: start.dataFolder)
        appGrouping = storeFile.load()?.appGrouping ?? true
    }

    private var showsPID: Bool { preferences["show-pid"] == .bool(true) }
    private var showsPath: Bool { preferences["show-path"] == .bool(true) }
    private var skipsConfirmation: Bool { preferences["skip-confirmation"] == .bool(true) }
    private var prioritizesApps: Bool { preferences["prioritize-apps"] == .bool(true) }
    private var closesAfterKill: Bool {
        if case .bool(let value)? = preferences["close-after-kill"] { return value }
        return true
    }
    private var refreshInterval: Double {
        guard case .text(let text)? = preferences["refresh-duration"],
            let seconds = Double(text), (1...300).contains(seconds)
        else { return 3 }
        return seconds
    }
    private var queryOptions: ProcessList.Query {
        ProcessList.Query(
            text: query, searchInPaths: preferences["search-in-paths"] == .bool(true),
            searchInPid: preferences["search-in-pid"] == .bool(true))
    }

    func show(on host: Host) async {
        if !hasLoaded {
            host.render(list(isLoading: true))
            await reload(host)
            startRefresh(host)
        } else {
            host.render(list())
        }
    }

    private func startRefresh(_ host: Host) {
        guard refreshTask == nil else { return }
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let interval = await self?.refreshInterval else { return }
                try? await Task.sleep(for: .seconds(interval))
                guard !Task.isCancelled else { return }
                await self?.reload(host)
            }
        }
    }

    func handle(_ input: ExtensionWire.Input, on host: Host) async {
        switch input {
        case .search(let text, let filterID):
            query = text
            if let filterID, let mode = SortMode(rawValue: filterID) { sortMode = mode }
            host.render(list())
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

    private func reload(_ host: Host) async {
        do {
            processes = try await Self.fetch()
            hasLoaded = true
            host.render(list())
        } catch {
            host.render(.failure("Couldn't list processes", error, retry: "refresh"))
        }
    }

    // MARK: Rendering

    private func currentRows() -> [ProcessRow] {
        let options = queryOptions
        let rows = ProcessList.rows(processes, grouped: appGrouping)
        return ProcessList.sorted(
            ProcessList.visible(rows, options: options), by: sortMode, prioritizeApps: prioritizesApps)
    }

    private func list(isLoading: Bool = false) -> ExtensionUI {
        let rows = currentRows()
        let items = rows.map { row in
            var subtitle: [String] = []
            if row.groupSize > 0 { subtitle.append("\(row.members.count) processes") }
            if showsPID { subtitle.append(String(row.pid)) }
            if showsPath { subtitle.append(row.path) }
            return ExtensionUI.List.Item(
                id: row.id, title: row.name,
                subtitle: subtitle.isEmpty ? nil : subtitle.joined(separator: " - "),
                image: row.bundlePath.map { ExtensionUI.Image(.fileIcon($0)) } ?? .symbol("gearshape.2"),
                accessories: [.text(cpuText(row.cpu)), .text(memoryText(row.rssKB))],
                keywords: [String(row.pid), row.path, row.name],
                actions: actions(for: row))
        }
        return ExtensionUI.list(
            .init(
                sections: items.isEmpty ? [] : [ExtensionUI.List.Section(items: items)],
                isLoading: isLoading,
                searchPlaceholder: "Filter by name",
                filter: .init(
                    title: "Sort By",
                    options: SortMode.allCases.map { mode in
                        ExtensionUI.Filter.Option(id: mode.rawValue, title: mode.title)
                    }),
                emptyState: .init(
                    kind: processes.isEmpty ? .noData : .noMatches,
                    title: processes.isEmpty ? "No Processes Found" : "No matching processes",
                    action: .init(id: "refresh", title: "Refresh", image: .symbol("arrow.clockwise")))))
    }

    private func actions(for row: ProcessRow) -> [ExtensionUI.Action] {
        let pid = String(row.pid)
        var actions: [ExtensionUI.Action] = [
            .init(
                id: "term:\(pid)", title: "Kill", image: .symbol("xmark.circle"),
                shortcut: .init(key: "return", modifiers: []), role: .destructive),
            .init(
                id: "kill:\(pid)", title: "Force Kill", image: .symbol("xmark.circle.fill"),
                role: .destructive),
        ]
        if row.isApp {
            actions.append(
                .init(
                    id: "restart:\(pid)", title: "Restart", image: .symbol("arrow.counterclockwise"),
                    shortcut: .init(key: "r", modifiers: [.command, .option])))
            actions.append(
                .init(
                    id: "frestart:\(pid)", title: "Force Restart", image: .symbol("arrow.counterclockwise"),
                    shortcut: .init(key: "r", modifiers: [.command, .option, .shift])))
        }
        actions.append(
            .init(
                id: "term-all:\(pid)", title: "Kill All", image: .symbol("xmark.circle.fill"),
                shortcut: .init(key: "return", modifiers: [.option]), role: .destructive))
        actions.append(
            .init(
                id: "kill-all:\(pid)", title: "Force Kill All", image: .symbol("xmark.circle.fill"),
                shortcut: .init(key: "return", modifiers: [.option, .shift]), role: .destructive))
        actions.append(
            .init(
                id: "copy-path:\(pid)", title: "Copy Path", image: .symbol("doc.on.doc"),
                shortcut: .init(key: "c", modifiers: [.command, .option])))
        actions.append(
            .init(
                id: "refresh", title: "Reload", image: .symbol("arrow.clockwise"),
                shortcut: .init(key: "r", modifiers: [.command])))
        actions.append(
            .init(
                id: "toggle-grouping", title: appGrouping ? "Disable App Grouping" : "Enable App Grouping",
                image: .symbol("app.badge"), shortcut: .init(key: "tab", modifiers: [.shift])))
        return actions
    }

    private func cpuText(_ cpu: Double) -> String {
        cpu >= 100 ? String(format: "%.0f%%", cpu) : String(format: "%.1f%%", cpu)
    }

    private func memoryText(_ rssKB: Int) -> String {
        let megabytes = Double(rssKB) / 1024
        return megabytes >= 1024
            ? String(format: "%.1f GB", megabytes / 1024) : String(format: "%.0f MB", megabytes)
    }

    // MARK: Actions

    private func row(for id: Int32) -> ProcessRow? {
        currentRows().first { $0.pid == id }
    }

    private func perform(_ action: String, on host: Host) async throws {
        if action == "refresh" { return await reload(host) }
        if action == "toggle-grouping" {
            appGrouping.toggle()
            try? storeFile.save(Store(appGrouping: appGrouping))
            await host.showHUD("\(appGrouping ? "Enabled" : "Disabled") App Grouping")
            host.render(list())
            return
        }
        let parts = action.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2, let pid = Int32(parts[1]) else { return }
        guard let row = row(for: pid) else { throw Problem("That process is no longer running.") }
        switch parts[0] {
        case "copy-path":
            _ = try await host.request(.copy(text: row.path))
            await host.showHUD("Copied Path")
        case "term", "kill":
            try await kill(row, force: parts[0] == "kill", on: host)
        case "term-all", "kill-all":
            let targets = currentRows().filter { $0.name == row.name }
            for target in targets {
                try await kill(target, force: parts[0] == "kill-all", on: host, close: false)
            }
            if closesAfterKill {
                _ = try? await host.request(.closePalette)
            } else {
                await reload(host)
            }
        case "restart", "frestart":
            try await restart(row, force: parts[0] == "frestart", on: host)
        default:
            break
        }
    }

    /// Raycast's confirmation: "Kill <name>?" naming the process and its group.
    private func confirm(_ row: ProcessRow, force: Bool, verb: String = "Kill") async throws -> Bool {
        if skipsConfirmation { return true }
        let message =
            row.groupSize > 0
            ? "This ends \(row.name) and its \(row.groupSize) other \(row.groupSize == 1 ? "process" : "processes")."
            : "This ends \(row.name) (process ID \(row.pid))."
        return try await host.request(
            .confirm(
                title: "\(force ? "Force " : "")\(verb) \(row.name)?", message: message,
                destructiveLabel: "\(verb) Anyway")) == .bool(true)
    }

    private func kill(_ row: ProcessRow, force: Bool, on host: Host, close: Bool = true) async throws {
        guard try await confirm(row, force: force) else {
            await host.showHUD("Canceled Killing \(row.name)")
            return
        }
        let pids = row.killPids.filter { $0 > 1 && $0 != getpid() }
        guard !pids.isEmpty else { throw Problem("That process is critical.") }
        for pid in pids { Darwin.kill(pid, force ? SIGKILL : SIGTERM) }
        if !force { _ = await Self.waitForExit(pids.first ?? row.pid, timeout: 3) }
        if Darwin.kill(row.pid, 0) == 0 {
            await host.showHUD("\(row.name) is still running")
            await reload(host)
            return
        }
        await host.showHUD("Killed \(row.name)")
        if close && closesAfterKill {
            _ = try? await host.request(.closePalette)
        } else if close {
            await reload(host)
        }
    }

    /// Raycast's Restart: end the app's processes, then open its bundle again.
    private func restart(_ row: ProcessRow, force: Bool, on host: Host) async throws {
        guard try await confirm(row, force: force, verb: "Restart") else { return }
        let pids = row.killPids.filter { $0 > 1 && $0 != getpid() }
        for pid in pids { Darwin.kill(pid, force ? SIGKILL : SIGTERM) }
        _ = await Self.waitForExit(row.pid, timeout: 3)
        if Darwin.kill(row.pid, 0) == 0, !force {
            Darwin.kill(row.pid, SIGKILL)
            _ = await Self.waitForExit(row.pid, timeout: 1)
        }
        guard let bundle = row.bundlePath else { return }
        _ = try? await NSWorkspace.shared.openApplication(
            at: URL(fileURLWithPath: bundle), configuration: NSWorkspace.OpenConfiguration())
        await host.showHUD("Restarted \(row.name)")
        await reload(host)
    }

    /// Polls `kill(pid, 0)`; true once the process is gone.
    private static func waitForExit(_ pid: Int32, timeout: Double) async -> Bool {
        var waited = 0.0
        while waited < timeout {
            if Darwin.kill(pid, 0) != 0 { return true }
            try? await Task.sleep(for: .milliseconds(100))
            waited += 0.1
        }
        return Darwin.kill(pid, 0) != 0
    }

    private static func fetch() async throws -> [RunningProcess] {
        let output = try await run(
            "/bin/ps", ["-axo", "pid=,ppid=,%cpu=,%mem=,rss=,comm=", "-ww"],
            environment: ["LC_ALL": "C", "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"])
        var processes = ProcessList.parse(output)
        ProcessList.attachResponsibility(&processes)
        return processes
    }

    private static func run(_ path: String, _ arguments: [String], environment: [String: String]) async throws
        -> String
    {
        let process = Process()
        process.executableURL = URL(filePath: path)
        process.arguments = arguments
        var env = Foundation.ProcessInfo.processInfo.environment
        for (key, value) in environment { env[key] = value }
        process.environment = env
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        try process.run()
        let data = (try? pipe.fileHandleForReading.readToEnd()) ?? Data()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw Problem("ps exited with \(process.terminationStatus).")
        }
        return String(decoding: data, as: UTF8.self)
    }
}
