import Darwin
import ExtensionKit
// Foundation has a Host too.
import class ExtensionKit.Host
import Foundation

actor KillProcessCommand: Command {
    private let preferences: [String: ExtensionWire.Value]
    private var processes: [RunningProcess] = []
    private var query = ""
    private var sortMode: SortMode = .cpu
    private var refreshTask: Task<Void, Never>?
    private var hasLoaded = false

    init(preferences: [String: ExtensionWire.Value]) {
        self.preferences = preferences
    }

    private var showsPID: Bool { preferences["show-pid"] == .bool(true) }
    private var showsPath: Bool { preferences["show-path"] == .bool(true) }
    private var skipsConfirmation: Bool { preferences["skip-confirmation"] == .bool(true) }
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
                await self?.refreshIfNeeded(host)
            }
        }
    }

    private func refreshIfNeeded(_ host: Host) async {
        // Reload while the user is typing too: the list is small and the numbers stay honest.
        await reload(host)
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

    private func list(isLoading: Bool = false) -> ExtensionUI {
        let visible = ProcessList.sorted(processes, by: sortMode).filter {
            ProcessList.matches($0, query: query)
        }
        let items = visible.prefix(400).map { process in
            var accessories: [ExtensionUI.List.Accessory] = [
                .text(String(format: "%.1f%% CPU", process.cpu)),
                .text(memoryText(process)),
            ]
            if showsPID { accessories.insert(.text("PID \(process.pid)"), at: 0) }
            return ExtensionUI.List.Item(
                id: String(process.pid), title: process.name,
                subtitle: showsPath ? process.path : "PID \(process.pid)",
                image: .symbol("gearshape.2"),
                accessories: accessories,
                keywords: [String(process.pid), process.path],
                actions: [
                    ExtensionUI.Action(
                        id: "term:\(process.pid)", title: "Kill Process",
                        image: .symbol("xmark.circle"), shortcut: .init(key: "k", modifiers: [.command]),
                        role: .destructive),
                    ExtensionUI.Action(
                        id: "kill:\(process.pid)", title: "Force Kill",
                        image: .symbol("bolt.circle"),
                        shortcut: .init(key: "k", modifiers: [.command, .shift]),
                        role: .destructive),
                ])
        }
        return ExtensionUI.list(
            .init(
                sections: items.isEmpty ? [] : [ExtensionUI.List.Section(items: Array(items))],
                isLoading: isLoading,
                searchPlaceholder: "Filter processes",
                filter: .init(
                    title: "Sort By",
                    options: SortMode.allCases.map { mode in
                        ExtensionUI.Filter.Option(id: mode.rawValue, title: mode.title)
                    }),
                emptyState: .init(
                    kind: processes.isEmpty ? .noData : .noMatches,
                    title: processes.isEmpty ? "No processes" : "No matching processes",
                    action: .init(id: "refresh", title: "Refresh", image: .symbol("arrow.clockwise")))))
    }

    private func memoryText(_ process: RunningProcess) -> String {
        let megabytes = Double(process.rssKB) / 1024
        return megabytes >= 1024
            ? String(format: "%.1f GB", megabytes / 1024) : String(format: "%.0f MB", megabytes)
    }

    private func perform(_ action: String, on host: Host) async throws {
        if action == "refresh" { return await reload(host) }
        let parts = action.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2, let pid = Int32(parts[1]) else { return }
        guard let process = processes.first(where: { $0.pid == pid }) else {
            throw Problem("That process is no longer running.")
        }
        let force = parts[0] == "kill"
        if !skipsConfirmation {
            let approved = try await host.request(
                .confirm(
                    title: "\(force ? "Force kill" : "Kill") \(process.name)?",
                    message: "PID \(process.pid) — \(process.path)",
                    destructiveLabel: force ? "Force Kill" : "Kill")) == .bool(true)
            guard approved else { return }
        }
        guard pid > 1, pid != getpid() else { throw Problem("That process is critical.") }
        let signal = force ? SIGKILL : SIGTERM
        guard Darwin.kill(pid, signal) == 0 else {
            throw Problem(String(cString: strerror(errno)))
        }
        try? await Task.sleep(for: .milliseconds(300))
        if Darwin.kill(pid, 0) == 0 {
            await host.showHUD("Sent \(force ? "SIGKILL" : "SIGTERM") to \(process.name)")
        } else {
            await host.showHUD("Killed \(process.name)")
        }
        if closesAfterKill {
            _ = try? await host.request(.closePalette)
        } else {
            await reload(host)
        }
    }

    private static func fetch() async throws -> [RunningProcess] {
        let output = try await run(
            "/bin/ps", ["-axo", "pid=,ppid=,%cpu=,%mem=,rss=,comm=", "-ww"],
            environment: ["LC_ALL": "C", "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"])
        return ProcessList.parse(output)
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
