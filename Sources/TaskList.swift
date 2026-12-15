import Foundation

/// A command the user started from a shell, which a session can wait for.
struct TaskCandidate: Equatable, Identifiable {
    let pid: Int32
    let name: String
    let started: Date

    var id: Int32 { pid }
}

/// Finds the commands worth waiting for: direct children of a shell, such as
/// a build, a download or an agent started in a terminal or by a script.
/// Shells, pagers, editors and system processes are left out.
enum TaskList {
    private static let shells: Set<String> = ["zsh", "bash", "sh", "fish", "dash", "ksh", "tcsh", "csh"]
    private static let ignored: Set<String> = shells.union([
        "login", "ps", "pgrep", "pkill", "kill", "grep", "egrep", "ugrep", "rg", "awk", "sed",
        "head", "tail", "cat", "less", "more", "man", "top", "htop", "btop", "watch",
        "vi", "vim", "nvim", "nano", "emacs", "tmux", "screen", "ssh", "sleep", "env",
        "xargs", "tee", "sort", "uniq", "wc", "cut", "tr", "find", "ls", "script",
        "caffeinate", "pmset", "osascript", "open"
    ])
    private static let systemPrefixes = ["/System/", "/usr/libexec/", "/usr/sbin/", "/sbin/", "/Library/Apple/"]

    /// The user's tasks right now, newest first.
    static func current(excluding: Set<Int32> = [], now: Date = Date()) -> [TaskCandidate] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        // -x adds processes with no terminal, such as commands an app runs.
        process.arguments = ["-x", "-o", "pid=,ppid=,etime=,comm="]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return []
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard let output = String(data: data, encoding: .utf8) else { return [] }
        return candidates(psOutput: output, now: now, excluding: excluding)
    }

    /// Parses `ps -o pid=,ppid=,etime=,comm=`.
    static func candidates(psOutput: String, now: Date, excluding: Set<Int32> = [], limit: Int = 8) -> [TaskCandidate] {
        struct Row {
            let pid: Int32
            let parent: Int32
            let elapsed: TimeInterval
            let comm: String
        }
        var rows: [Int32: Row] = [:]
        for line in psOutput.split(separator: "\n") {
            let fields = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
            guard fields.count == 4,
                  let pid = Int32(fields[0]),
                  let parent = Int32(fields[1]),
                  let elapsed = seconds(etime: String(fields[2]))
            else { continue }
            let comm = fields[3].trimmingCharacters(in: .whitespaces)
            guard !comm.isEmpty else { continue }
            rows[pid] = Row(pid: pid, parent: parent, elapsed: elapsed, comm: comm)
        }

        let found = rows.values.compactMap { row -> TaskCandidate? in
            guard !excluding.contains(row.pid),
                  let parent = rows[row.parent],
                  shells.contains(displayName(comm: parent.comm)),
                  !row.comm.contains(".app/"),
                  !systemPrefixes.contains(where: { row.comm.hasPrefix($0) })
            else { return nil }
            let name = displayName(comm: row.comm)
            guard !name.isEmpty, !ignored.contains(name) else { return nil }
            return TaskCandidate(pid: row.pid, name: name, started: now.addingTimeInterval(-row.elapsed))
        }
        let newestFirst = found.sorted { ($0.started, $0.pid) > ($1.started, $1.pid) }
        return Array(newestFirst.prefix(limit))
    }

    /// "/opt/homebrew/bin/ffmpeg" → "ffmpeg", "-zsh" → "zsh". Process titles
    /// such as "npm run build" stay as they are.
    static func displayName(comm: String) -> String {
        var name = comm.hasPrefix("/") ? (comm as NSString).lastPathComponent : comm
        if name.hasPrefix("-") { name.removeFirst() }
        return name
    }

    /// ps elapsed time, "[[dd-]hh:]mm:ss", in seconds.
    static func seconds(etime: String) -> TimeInterval? {
        var days = 0
        var clock = Substring(etime)
        if let dash = clock.firstIndex(of: "-") {
            guard let value = Int(clock[..<dash]) else { return nil }
            days = value
            clock = clock[clock.index(after: dash)...]
        }
        let parts = clock.split(separator: ":", omittingEmptySubsequences: false).map { Int($0) }
        guard (2...3).contains(parts.count), parts.allSatisfy({ $0 != nil }) else { return nil }
        let numbers = parts.compactMap { $0 }
        let (hours, minutes, secs) = numbers.count == 3
            ? (numbers[0], numbers[1], numbers[2])
            : (0, numbers[0], numbers[1])
        return TimeInterval(((days * 24 + hours) * 60 + minutes) * 60 + secs)
    }
}
