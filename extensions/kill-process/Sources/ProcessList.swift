import Darwin
import Foundation

/// One row of `ps` output, as the Kill Process list shows it.
struct RunningProcess: Sendable, Equatable, Identifiable {
    let pid: Int32
    let ppid: Int32
    let cpu: Double
    let memory: Double
    let rssKB: Int
    let path: String
    /// The pid macOS holds responsible for this process (`responsibility_get_pid_responsible_for_pid`), 0 when unknown.
    var responsiblePid: Int32 = 0

    var id: Int32 { pid }
    var name: String { (path as NSString).lastPathComponent }
}

/// One list row: a single process, or an app's processes folded together the way Raycast folds them.
struct ProcessRow: Sendable, Equatable, Identifiable {
    let id: String
    let name: String
    let path: String
    /// The process the row stands for.
    let pid: Int32
    let cpu: Double
    let memory: Double
    let rssKB: Int
    let bundlePath: String?
    /// Processes Kill ends: the process itself plus the app's own helpers (never a terminal's children).
    let killPids: [Int32]
    /// Every process folded into this row, so a search can reach inside it.
    let members: [RunningProcess]

    var isApp: Bool { bundlePath != nil }
    var groupSize: Int { members.count - 1 }
}

enum SortMode: String, Sendable, CaseIterable {
    case cpu
    case memory

    var title: String {
        switch self {
        case .cpu: "CPU usage"
        case .memory: "Memory usage"
        }
    }
}

enum ProcessList {
    /// `ps -axo pid=,ppid=,%cpu=,%mem=,rss=,comm=` with `LC_ALL=C`.
    static func parse(_ text: String) -> [RunningProcess] {
        text.split(separator: "\n").compactMap { line in
            let parts = line.trimmingCharacters(in: .whitespaces).split(
                maxSplits: 5, whereSeparator: \.isWhitespace).map(String.init)
            guard parts.count == 6,
                let pid = Int32(parts[0]), let ppid = Int32(parts[1]),
                let cpu = number(parts[2]), let memory = number(parts[3]), let rss = Int(parts[4])
            else { return nil }
            // Idle kernel tasks have an empty command.
            let path = parts[5].trimmingCharacters(in: .whitespaces)
            return RunningProcess(
                pid: pid, ppid: ppid, cpu: cpu, memory: memory, rssKB: rss,
                path: path.isEmpty ? "[\(pid)]" : path)
        }
    }

    /// Some locales print a decimal comma even with LC_ALL=C.
    private static func number(_ text: String) -> Double? {
        Double(text.replacingOccurrences(of: ",", with: "."))
    }

    /// The outermost `.app` bundle an executable lives in.
    static func outerBundle(of path: String) -> String? {
        guard let range = path.range(of: ".app") else { return nil }
        let end = range.upperBound
        guard end == path.endIndex || path[end] == "/" else { return nil }
        return String(path[..<end])
    }

    // MARK: Grouping

    private static func responsibility() -> (@convention(c) (Int32) -> Int32)? {
        guard
            let symbol = dlsym(
                UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid")
        else { return nil }
        return unsafeBitCast(symbol, to: (@convention(c) (Int32) -> Int32).self)
    }

    /// Fills `responsiblePid` from libproc; macOS answers 0 for processes it does not track.
    static func attachResponsibility(_ processes: inout [RunningProcess]) {
        guard let responsibleOf = responsibility() else { return }
        for index in processes.indices {
            let pid = responsibleOf(processes[index].pid)
            if pid > 0, pid != processes[index].pid { processes[index].responsiblePid = pid }
        }
    }

    static func solo(_ process: RunningProcess) -> ProcessRow {
        ProcessRow(
            id: String(process.pid), name: process.name, path: process.path, pid: process.pid,
            cpu: process.cpu, memory: process.memory, rssKB: process.rssKB,
            bundlePath: outerBundle(of: process.path), killPids: [process.pid], members: [process])
    }

    /// Raycast's grouping: rows are folded per `.app` bundle (or per responsible owner); a group of one
    /// stays a plain process row. Without grouping every process is its own row.
    static func rows(_ processes: [RunningProcess], grouped: Bool) -> [ProcessRow] {
        guard grouped else { return processes.map(solo) }
        let byPid = Dictionary(processes.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        var keys: [Int32: String] = [:]
        var groups: [String: [RunningProcess]] = [:]
        for process in processes {
            guard let key = groupKey(process, byPid: byPid) else { continue }
            keys[process.pid] = key
            groups[key, default: []].append(process)
        }
        var emitted = Set<String>()
        var rows: [ProcessRow] = []
        for process in processes {
            guard let key = keys[process.pid], let group = groups[key], group.count > 1 else {
                rows.append(solo(process))
                continue
            }
            guard emitted.insert(key).inserted else { continue }
            rows.append(aggregate(key: key, group: group))
        }
        return rows
    }

    private static func groupKey(_ process: RunningProcess, byPid: [Int32: RunningProcess]) -> String? {
        if let bundle = outerBundle(of: process.path) { return "app:\(bundle)" }
        let owner = responsibleOwner(process, byPid: byPid)
        if let bundle = outerBundle(of: owner.path) { return "app:\(bundle)" }
        if owner.responsiblePid > 1 { return "resp:\(owner.pid)" }
        return nil
    }

    private static func responsibleOwner(_ process: RunningProcess, byPid: [Int32: RunningProcess])
        -> RunningProcess
    {
        var visited: Set<Int32> = [process.pid]
        var current = process
        while current.responsiblePid > 1, !visited.contains(current.responsiblePid),
            let owner = byPid[current.responsiblePid]
        {
            visited.insert(current.responsiblePid)
            current = owner
        }
        return current
    }

    private static func aggregate(key: String, group: [RunningProcess]) -> ProcessRow {
        let bundle = key.hasPrefix("app:") ? String(key.dropFirst(4)) : nil
        let appName: String = {
            if let bundle { return ((bundle as NSString).lastPathComponent as NSString).deletingPathExtension }
            if key.hasPrefix("resp:"), let pid = Int32(key.dropFirst(5)),
                let owner = group.first(where: { $0.pid == pid }) ?? group.first
            {
                return owner.name
            }
            return group[0].name
        }()
        let pids = Set(group.map(\.pid))
        let main =
            group.first { $0.name == appName }
            ?? group.first { !pids.contains($0.ppid) }
            ?? group[0]
        let children = group.filter { $0.pid != main.pid }
        // An app's group only ends its own processes and XPC services; terminal children stay running.
        let ownChildren =
            bundle == nil
            ? children
            : children.filter { outerBundle(of: $0.path) == bundle || $0.path.contains(".xpc/") }
        return ProcessRow(
            id: key, name: main.name, path: main.path, pid: main.pid,
            cpu: group.reduce(0) { $0 + $1.cpu }, memory: group.reduce(0) { $0 + $1.memory },
            rssKB: group.reduce(0) { $0 + $1.rssKB }, bundlePath: bundle,
            killPids: [main.pid] + ownChildren.map(\.pid), members: group)
    }

    // MARK: Search and order

    struct Query: Sendable {
        var text = ""
        var searchInPaths = false
        var searchInPid = false
    }

    static func matches(_ process: RunningProcess, query: String, options: Query = Query()) -> Bool {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !needle.isEmpty else { return true }
        if process.name.lowercased().contains(needle) { return true }
        if options.searchInPaths, process.path.lowercased().contains(needle) { return true }
        if options.searchInPid, String(process.pid).contains(needle) { return true }
        return false
    }

    static func matches(_ row: ProcessRow, options: Query) -> Bool {
        let needle = options.text.trimmingCharacters(in: .whitespaces).lowercased()
        guard !needle.isEmpty else { return true }
        if row.name.lowercased().contains(needle) { return true }
        if options.searchInPaths, row.path.lowercased().contains(needle) { return true }
        if options.searchInPid, row.killPids.contains(where: { String($0).contains(needle) }) { return true }
        return false
    }

    /// A row that matches stands for its whole group; one that doesn't still shows the matching members
    /// of its group on their own, so a helper can be found and ended by itself (Raycast does the same).
    static func visible(_ rows: [ProcessRow], options: Query) -> [ProcessRow] {
        let needle = options.text.trimmingCharacters(in: .whitespaces)
        guard !needle.isEmpty else { return rows }
        return rows.flatMap { row -> [ProcessRow] in
            if matches(row, options: options) { return [row] }
            guard row.groupSize > 0 else { return [] }
            return row.members.filter { matches($0, query: needle, options: options) }.map(solo)
        }
    }

    static func sorted(_ rows: [ProcessRow], by mode: SortMode, prioritizeApps: Bool) -> [ProcessRow] {
        rows.sorted { left, right in
            if prioritizeApps, left.isApp != right.isApp { return left.isApp }
            let primary = mode == .cpu ? (left.cpu, right.cpu) : (left.memory, right.memory)
            let secondary = mode == .cpu ? (left.memory, right.memory) : (left.cpu, right.cpu)
            if primary.0 != primary.1 { return primary.0 > primary.1 }
            if secondary.0 != secondary.1 { return secondary.0 > secondary.1 }
            let names = left.name.localizedCaseInsensitiveCompare(right.name)
            if names != .orderedSame { return names == .orderedAscending }
            return left.pid < right.pid
        }
    }
}
