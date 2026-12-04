import Foundation

/// The only two commands this app can ever run.
enum StatusCommand {
    case agyDaemon, claudeAuth

    var tool: String { self == .agyDaemon ? "agy" : "claude" }
    var arguments: [String] { self == .agyDaemon ? ["remote-control", "status"] : ["auth", "status"] }

    enum Outcome { case output(Data), notFound, timedOut, failed }

    private final class Buffer {
        private let lock = NSLock()
        private var data = Data()
        func append(_ d: Data) {
            lock.lock(); defer { lock.unlock() }
            if data.count < 65_536 { data.append(d) }
        }
        var value: Data { lock.lock(); defer { lock.unlock() }; return data }
    }

    /// Blocking, up to about 6 s. Call from a background queue only.
    func run() -> Outcome {
        var env = ProcessInfo.processInfo.environment
        var dirs: [String] = [NSHomeDirectory() + "/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"]
        dirs += (env["PATH"] ?? "/usr/bin:/bin").split(separator: ":").map { String($0) }
        env["PATH"] = dirs.joined(separator: ":")
        guard let exe = dirs.map({ $0 + "/" + tool })
            .first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else { return .notFound }

        let process = Process(), pipe = Pipe(), buffer = Buffer()
        let done = DispatchSemaphore(value: 0), eof = DispatchSemaphore(value: 0)
        process.executableURL = URL(fileURLWithPath: exe)
        process.arguments = arguments
        process.environment = env
        process.currentDirectoryURL = URL(fileURLWithPath: "/")
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { _ in done.signal() }
        let reader = pipe.fileHandleForReading
        reader.readabilityHandler = { h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil; eof.signal() } else { buffer.append(d) }
        }
        defer { reader.readabilityHandler = nil }
        do { try process.run() } catch { return .failed }
        if done.wait(timeout: .now() + 5) == .timedOut {
            process.terminate()     // only our own status query, never the tool's daemon or sessions
            if done.wait(timeout: .now() + 1) == .timedOut { kill(process.processIdentifier, SIGKILL) }
            return .timedOut
        }
        _ = eof.wait(timeout: .now() + 0.5)
        return .output(buffer.value)
    }
}

struct FileInfo: Equatable {
    var path: String, modified: Date, size: Int
}

/// Read-only file access. Symlinks and special files are skipped.
enum Files {
    static func info(_ path: String) -> FileInfo? {
        guard let a = try? FileManager.default.attributesOfItem(atPath: path),
              a[.type] as? FileAttributeType == .typeRegular,
              let m = a[.modificationDate] as? Date, let s = a[.size] as? NSNumber else { return nil }
        return FileInfo(path: path, modified: m, size: s.intValue)
    }

    /// Newest first.
    static func list(_ dir: String, where match: (String) -> Bool) -> [FileInfo] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
        return names.filter(match).compactMap { info(dir + "/" + $0) }.sorted { $0.modified > $1.modified }
    }

    static func tail(_ f: FileInfo, bytes: Int) -> (data: Data, truncated: Bool)? {
        guard let h = FileHandle(forReadingAtPath: f.path) else { return nil }
        defer { try? h.close() }
        do {
            let size = Int(try h.seekToEnd())
            let start = max(0, size - bytes)
            try h.seek(toOffset: UInt64(start))
            return (try h.read(upToCount: bytes) ?? Data(), start > 0)
        } catch { return nil }
    }

    static func tailText(_ f: FileInfo, bytes: Int) -> (text: String, truncated: Bool)? {
        tail(f, bytes: bytes).map { (String(decoding: $0.data, as: UTF8.self), $0.truncated) }
    }

    /// Whole file, or nil if it is too big to be a result file.
    static func whole(_ f: FileInfo) -> Data? {
        f.size <= 4_000_000 ? tail(f, bytes: 4_000_000)?.data : nil
    }
}

/// Skips re-parsing files whose size and modification time have not changed.
final class ParseCache<T> {
    private var items: [String: (info: FileInfo, value: T?)] = [:]

    func get(_ f: FileInfo, parse: (FileInfo) -> T?) -> T? {
        if let hit = items[f.path], hit.info == f { return hit.value }
        let v = parse(f)
        items[f.path] = (f, v)
        return v
    }

    func keep(only files: [FileInfo]) {
        let paths = Set(files.map(\.path))
        items = items.filter { paths.contains($0.key) }
    }
}

struct AgyFiles: Equatable {
    var run: AgyRun?
    var log = AgyLog()
    var logModified: Date?
    var daemonLine: String?
    var running = false
    var runningFor: Double?
}

struct ClaudeFiles: Equatable {
    var runs: [ClaudeRun] = []          // newest first, at most 5
    var todayCost: Double?
    var transcripts: [Transcript] = []  // newest first, at most 3
    var running = false

    var totalCost: Double? { Self.sum(runs) }
    var totalTokens: Tokens? {
        let t = runs.compactMap(\.tokens)
        return t.isEmpty ? nil : t.reduce(Tokens(), +)
    }
    static func sum(_ runs: [ClaudeRun]) -> Double? {
        let c = runs.compactMap(\.cost)
        return c.isEmpty ? nil : c.reduce(0, +)
    }
}

struct CommandInfo: Equatable {
    var daemonState = "Checking…"
    var auth: AuthStatus?
    var authText = "Checking…"
}

final class Store: ObservableObject {
    @Published private(set) var agy = AgyFiles()
    @Published private(set) var claude = ClaudeFiles()
    @Published private(set) var commands = CommandInfo()
    var onChange: (() -> Void)?

    private let fileQueue = DispatchQueue(label: "agentmonitor.files", qos: .utility)
    private let commandQueue = DispatchQueue(label: "agentmonitor.commands", qos: .utility)
    private var timers: [DispatchSourceTimer] = []

    // Used on fileQueue only.
    private let agyRuns = ParseCache<AgyRun>()
    private let agyLogs = ParseCache<AgyLog>()
    private let claudeRuns = ParseCache<ClaudeRun>()
    private let transcripts = ParseCache<Transcript>()

    // MARK: Status

    var agyStatus: RunStatus {
        if agy.running { return .running }
        let line = (agy.daemonLine ?? "").lowercased()
        let signedOut = ["not signed in", "not logged in", "not authenticated", "unauthenticated"]
        if signedOut.contains(where: { line.contains($0) }) { return .notSignedIn }
        // An old /tmp result must not leave the tab in Error all day.
        if let run = agy.run, run.isError, Date().timeIntervalSince(run.modified) < 120 {
            return .error
        }
        if agy.run != nil || agy.logModified != nil { return .idle }
        return .unknown
    }

    var claudeStatus: RunStatus {
        if claude.running { return .running }
        if commands.auth?.loggedIn == false { return .notSignedIn }
        if let run = claude.runs.first { return run.isError ? .error : .idle }
        return commands.auth?.loggedIn == true || !claude.transcripts.isEmpty ? .idle : .unknown
    }

    var overall: RunStatus {
        let both: [RunStatus] = [agyStatus, claudeStatus]
        let priority: [RunStatus] = [.error, .notSignedIn, .running, .idle]
        return priority.first { both.contains($0) } ?? .unknown
    }

    // MARK: Refresh

    func start() {
        schedule(fileQueue, every: 5) { [weak self] in self?.refreshFiles() }
        schedule(commandQueue, every: 30) { [weak self] in self?.refreshCommands() }
    }

    private func schedule(_ queue: DispatchQueue, every seconds: Int, _ work: @escaping () -> Void) {
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: .seconds(seconds), leeway: .milliseconds(500))
        t.setEventHandler(handler: work)
        t.resume()
        timers.append(t)
    }

    private func refreshFiles() {
        let now = Date()
        let a = readAgy(now), c = readClaude(now)
        DispatchQueue.main.async {
            if a != self.agy { self.agy = a }
            if c != self.claude { self.claude = c }
            self.onChange?()
        }
    }

    private func readAgy(_ now: Date) -> AgyFiles {
        var out = AgyFiles()
        let results = Files.list("/tmp") { $0.hasPrefix("agy") && $0.hasSuffix(".json") }
        agyRuns.keep(only: results)
        for f in results where out.run == nil {
            out.run = agyRuns.get(f) { Files.whole($0).flatMap { Parse.agyRun($0, modified: f.modified) } }
        }
        if let f = Files.info("/tmp/agy.log") {
            out.logModified = f.modified
            out.log = agyLogs.get(f) { f in
                Files.tailText(f, bytes: 200_000).map { Parse.agyLog($0.text, truncated: $0.truncated, now: now) }
            } ?? AgyLog()
            out.running = now.timeIntervalSince(f.modified) <= 60 && !out.log.ended
            if out.running { out.runningFor = out.log.runStart.map { max(0, now.timeIntervalSince($0)) } }
        }
        if let f = Files.info(NSHomeDirectory() + "/Library/Logs/antigravity-cli-daemon.log") {
            out.daemonLine = Files.tailText(f, bytes: 8_192).flatMap { Parse.lastLine($0.text) }
        }
        return out
    }

    private func readClaude(_ now: Date) -> ClaudeFiles {
        var out = ClaudeFiles()
        // "claude-stdout*.json" is already covered by "claude-*.json".
        let results = Files.list("/tmp") { $0.hasPrefix("claude-") && $0.hasSuffix(".json") }
        claudeRuns.keep(only: results)
        let all = results.compactMap { f in
            claudeRuns.get(f) { Files.whole($0).flatMap { Parse.claudeRun($0, modified: f.modified) } }
        }
        out.runs = Array(all.prefix(5))
        out.todayCost = ClaudeFiles.sum(all.filter { Calendar.current.isDateInToday($0.modified) })

        let root = NSHomeDirectory() + "/.claude/projects"
        let dirs = (try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []
        let newest = Array(dirs.flatMap { d in Files.list(root + "/" + d) { $0.hasSuffix(".jsonl") } }
            .sorted { $0.modified > $1.modified }.prefix(3))
        transcripts.keep(only: newest)
        out.transcripts = newest.compactMap { f in
            transcripts.get(f) { f in
                guard let t = Files.tailText(f, bytes: 262_144) else { return nil }
                var parsed = Parse.transcript(t.text, truncated: t.truncated)
                parsed.id = String((f.path as NSString).lastPathComponent.prefix(8))
                parsed.modified = f.modified
                return parsed
            }
        }
        out.running = newest.first.map { now.timeIntervalSince($0.modified) <= 90 } ?? false
        return out
    }

    private func refreshCommands() {
        var info = CommandInfo()
        switch StatusCommand.agyDaemon.run() {
        case .output(let d): info.daemonState = Parse.daemonState(String(decoding: d, as: UTF8.self)) ?? notAvailable
        case .notFound: info.daemonState = "agy not found"
        case .timedOut: info.daemonState = "Timed out"
        case .failed: info.daemonState = notAvailable
        }
        switch StatusCommand.claudeAuth.run() {
        case .output(let d):
            info.auth = Parse.auth(d)
            info.authText = info.auth?.text ?? notAvailable
        case .notFound: info.authText = "claude not found"
        case .timedOut: info.authText = "Timed out"
        case .failed: info.authText = notAvailable
        }
        DispatchQueue.main.async {
            if info != self.commands { self.commands = info }
            self.onChange?()
        }
    }
}
