import Foundation

/// One row of `ps` output, as the Kill Process list shows it.
struct RunningProcess: Sendable, Equatable, Identifiable {
    let pid: Int32
    let ppid: Int32
    let cpu: Double
    let memory: Double
    let rssKB: Int
    let path: String

    var id: Int32 { pid }
    var name: String { (path as NSString).lastPathComponent }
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

    static func sorted(_ processes: [RunningProcess], by mode: SortMode) -> [RunningProcess] {
        processes.sorted { left, right in
            let l = mode == .cpu ? left.cpu : left.memory
            let r = mode == .cpu ? right.cpu : right.memory
            return l != r ? l > r : left.pid < right.pid
        }
    }

    static func matches(_ process: RunningProcess, query: String) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return true }
        let needle = trimmed.lowercased()
        return process.name.lowercased().contains(needle)
            || process.path.lowercased().contains(needle)
            || String(process.pid).contains(needle)
    }
}
