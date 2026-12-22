import Darwin
import Foundation
import SQLite3

/// Coding agents the app watches. Raw values are the names stored in the settings file.
public enum CodingAgent: String, CaseIterable, Sendable {
    case codex
    case claude
    case antigravity = "agy"
    case opencode
    case kiro = "kiro-cli"

    public var displayName: String {
        switch self {
        case .codex: return "Codex"
        case .claude: return "Claude Code"
        case .antigravity: return "Antigravity"
        case .opencode: return "OpenCode"
        case .kiro: return "Kiro"
        }
    }

    /// Lowercased path fragments of the agent's processes, desktop app and CLI alike.
    fileprivate var processMarkers: [String] {
        switch self {
        case .codex: return ["codex"]
        case .claude: return ["claude"]
        case .antigravity: return ["antigravity", "/agy"]
        case .opencode: return ["opencode"]
        case .kiro: return ["kiro"]
        }
    }
}

/// Tells which agents are running a prompt right now, in a desktop app or a CLI.
///
/// An open app is not a signal: every agent records on disk when a turn starts and ends, and only that
/// is read here. Nothing but status values, timestamps and turn markers is looked at, and nothing is kept.
public final class AgentActivityMonitor: @unchecked Sendable {
    /// A turn without any new record for this long is a prompt waiting for an answer, or a crash.
    static let staleAfter: TimeInterval = 60 * 60
    /// How long a write counts as work where the agent leaves no usable end marker.
    static let recentWrite: TimeInterval = 90
    private static let listingInterval: TimeInterval = 15

    private let home: URL
    private let startTime: @Sendable (pid_t) -> Date?
    private let lock = NSLock()
    private var listings: [String: (date: Date, files: [String])] = [:]
    private var logs: [String: TurnLog] = [:]
    private var answers: [String: (sql: String, written: [Date?], value: Double?)] = [:]

    public init(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        startTime: @escaping @Sendable (pid_t) -> Date? = ProcessInspector.startTime(of:)
    ) {
        self.home = home
        self.startTime = startTime
    }

    public func workingAgents(
        among watched: [String], processes: [RunningProcess], now: Date = Date()
    ) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        // Most of a thousand processes belong to macOS, and comparing all of their paths is the costly part.
        let candidates = processes.filter { !$0.path.hasPrefix("/System/") && !$0.path.hasPrefix("/usr/libexec/") }
            .map { (pid: $0.pid, path: $0.path.lowercased()) }
        return CodingAgent.allCases.filter { agent in
            guard watched.contains(agent.rawValue) else { return false }
            let own = candidates.filter { process in
                agent.processMarkers.contains { process.path.contains($0) }
            }
            // A record older than every process of its agent was left behind by a crash.
            guard !own.isEmpty, let oldest = own.compactMap({ startTime($0.pid) }).min() else { return false }
            let since = max(oldest.addingTimeInterval(-5), now.addingTimeInterval(-Self.staleAfter))
            switch agent {
            // Each live session keeps its own status file, named after its process.
            case .claude: return hasLiveRecord(in: ".claude/sessions", processes: processes) { $0.status == "busy" }
            case .codex: return codexIsWorking(since: since, now: now)
            case .antigravity: return antigravityIsWorking(since: since, now: now)
            case .opencode: return openCodeIsWorking(since: since)
            // The CLI also writes a marker that exists only while a turn runs.
            case .kiro: return kiroIsWorking(since: since, now: now) || hasLiveRecord(
                in: "Library/Application Support/kiro-cli/turn-markers", processes: processes
            ) { _ in true }
            }
        }.map(\.rawValue)
    }

    // MARK: - Agents

    private struct LiveRecord: Decodable {
        let pid: Int32
        let status: String?
        let startedAt: Double?
    }

    /// Looks for a matching JSON file that names a process which is still running.
    private func hasLiveRecord(
        in path: String, processes: [RunningProcess], where matches: (LiveRecord) -> Bool
    ) -> Bool {
        let folder = home.appendingPathComponent(path)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        let alive = Set(processes.map(\.pid))
        return names.contains { name in
            guard name.hasSuffix(".json"),
                  let data = try? Data(contentsOf: folder.appendingPathComponent(name)),
                  let record = try? JSONDecoder().decode(LiveRecord.self, from: data),
                  matches(record), alive.contains(record.pid),
                  let started = startTime(record.pid) else { return false }
            // A reused process number starts after the record it is mistaken for.
            let written = record.startedAt.map { Date(timeIntervalSince1970: $0 / 1000) }
                ?? modified(folder.appendingPathComponent(name).path)
            return written.map { started <= $0.addingTimeInterval(5) } ?? false
        }
    }

    private func codexIsWorking(since: Date, now: Date) -> Bool {
        hasOpenTurn(
            under: ".codex/sessions", named: ".jsonl", since: since, now: now,
            start: ["\"payload\":{\"type\":\"task_started\""],
            end: ["\"payload\":{\"type\":\"task_complete\"", "\"payload\":{\"type\":\"turn_aborted\""]
        )
    }

    private func kiroIsWorking(since: Date, now: Date) -> Bool {
        hasOpenTurn(
            under: ".kiro/sessions", named: "messages.jsonl", since: since, now: now,
            start: ["\"payload\":{\"type\":\"turn_start\""],
            end: ["\"payload\":{\"type\":\"turn_end\""]
        )
    }

    private func openCodeIsWorking(since: Date) -> Bool {
        let newest = queryNumber(
            home.appendingPathComponent(".local/share/opencode/opencode.db"),
            """
            SELECT max(max(time_busy, coalesce(time_updated, 0))) FROM session_v2
            WHERE time_busy IS NOT NULL AND (time_idle IS NULL OR time_idle < time_busy)
            """
        )
        return newest.map { $0 / 1000 >= since.timeIntervalSince1970 } ?? false
    }

    private func antigravityIsWorking(since: Date, now: Date) -> Bool {
        // The desktop app, the IDE and the CLI keep separate folders with the same layout.
        ["antigravity", "antigravity-ide", "antigravity-cli"].contains { name in
            let folder = home.appendingPathComponent(".gemini/\(name)")
            let newest = queryNumber(
                folder.appendingPathComponent("conversation_summaries.db"),
                """
                SELECT max(CAST(strftime('%s', last_modified_time) AS INTEGER)) FROM conversation_summaries
                WHERE status IN ('CASCADE_RUN_STATUS_RUNNING', 'CASCADE_RUN_STATUS_BUSY') OR not_fully_idle
                """
            )
            if let newest, newest >= since.timeIntervalSince1970 { return true }
            // The summary can lag behind, so steps being written count as well.
            let conversations = folder.appendingPathComponent("conversations").path
            let names = (try? FileManager.default.contentsOfDirectory(atPath: conversations)) ?? []
            let recent = max(since, now.addingTimeInterval(-Self.recentWrite))
            return names.contains { modified("\(conversations)/\($0)").map { $0 >= recent } ?? false }
        }
    }

    // MARK: - Turn logs

    /// The last turn marker seen in one append-only log, and how far it was read.
    private struct TurnLog {
        var offset: UInt64
        var isOpen: Bool
    }

    private func hasOpenTurn(
        under folder: String, named suffix: String, since: Date, now: Date, start: [String], end: [String]
    ) -> Bool {
        let root = home.appendingPathComponent(folder).path
        if listings[root].map({ now.timeIntervalSince($0.date) >= Self.listingInterval }) ?? true {
            let files = FileManager.default.enumerator(atPath: root)?
                .compactMap { $0 as? String }
                .filter { $0.hasSuffix(suffix) }
                .map { "\(root)/\($0)" } ?? []
            listings[root] = (now, files)
            let known = Set(files)
            logs = logs.filter { !$0.key.hasPrefix(root) || known.contains($0.key) }
        }
        var found = false
        for file in listings[root]?.files ?? [] {
            guard let date = modified(file), date >= since else { continue }
            let log = Self.updated(logs[file], path: file, start: start, end: end)
            logs[file] = log
            if log?.isOpen == true { found = true }
        }
        return found
    }

    /// Reads only what was appended since last time. The first time it searches back from the end.
    private static func updated(_ log: TurnLog?, path: String, start: [String], end: [String]) -> TurnLog? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd() else { return log }
        let floor = log.map { $0.offset <= size ? $0.offset : 0 } ?? 0
        let longest = UInt64((start + end).map(\.utf8.count).max() ?? 0)
        var upper = size
        while upper > floor {
            let lower = upper - min(upper - floor, 512 * 1024)
            // Overlaps the next chunk, so a marker on the edge is not cut in half.
            let count = Int(min(upper + longest, size) - lower)
            guard (try? handle.seek(toOffset: lower)) != nil,
                  let data = try? handle.read(upToCount: count) else { return log }
            func last(_ markers: [String]) -> Int {
                markers.compactMap { data.range(of: Data($0.utf8), options: .backwards)?.lowerBound }.max() ?? -1
            }
            let (opened, closed) = (last(start), last(end))
            if max(opened, closed) >= 0 {
                return TurnLog(offset: size - min(size, longest), isOpen: opened > closed)
            }
            upper = lower
        }
        return TurnLog(offset: size - min(size, longest), isOpen: floor > 0 && log?.isOpen == true)
    }

    // MARK: - Files

    private func modified(_ path: String) -> Date? {
        var info = stat()
        guard stat(path, &info) == 0 else { return nil }
        return Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9)
    }

    /// Runs a query that returns one number, without ever writing next to the agent's database.
    /// Asks a database again only after something was written to it.
    private func queryNumber(_ file: URL, _ sql: String) -> Double? {
        let written = [modified(file.path), modified(file.path + "-wal")]
        if let last = answers[file.path], last.sql == sql, last.written == written { return last.value }
        let value = readNumber(file, sql)
        answers[file.path] = (sql, written, value)
        return value
    }

    private func readNumber(_ file: URL, _ sql: String) -> Double? {
        guard FileManager.default.fileExists(atPath: file.path),
              let path = file.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return nil }
        // Without a write-ahead log nobody has it open, and a normal read-only open would be refused.
        let live = FileManager.default.fileExists(atPath: file.path + "-wal")
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        guard sqlite3_open_v2(
            "file:\(path)?\(live ? "mode=ro" : "immutable=1")", &database, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil
        ) == SQLITE_OK else { return nil }
        sqlite3_busy_timeout(database, 200)
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK,
              sqlite3_step(statement) == SQLITE_ROW,
              sqlite3_column_type(statement, 0) != SQLITE_NULL else { return nil }
        return sqlite3_column_double(statement, 0)
    }
}
