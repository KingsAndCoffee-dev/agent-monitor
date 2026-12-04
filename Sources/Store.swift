import Foundation

/// The only two commands this app can ever run.
enum StatusCommand {
    case agyDaemon, claudeAuth

    var tool: String { self == .agyDaemon ? "agy" : "claude" }
    var arguments: [String] { self == .agyDaemon ? ["remote-control", "status"] : ["auth", "status"] }

    enum Outcome { case output(Data, exit: Int32), notFound, timedOut, failed }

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
        return .output(buffer.value, exit: process.terminationStatus)
    }
}

struct FileInfo: Equatable {
    var path: String, modified: Date, size: Int
}

/// Read-only file access. Symlinks and special files are skipped.
enum Files {
    /// A missing file is normal; anything else is logged. Only the file name is
    /// recorded, because folder names under ~/.claude spell out project paths.
    private static func report(_ error: Error, _ what: String, _ path: String) {
        let e = error as NSError
        if e.domain == NSCocoaErrorDomain
            && (e.code == NSFileNoSuchFileError || e.code == NSFileReadNoSuchFileError) { return }
        ErrorLog.shared.log("files", "\(what) \((path as NSString).lastPathComponent) (\(e.domain) \(e.code))")
    }

    static func info(_ path: String) -> FileInfo? {
        let a: [FileAttributeKey: Any]
        do { a = try FileManager.default.attributesOfItem(atPath: path) } catch {
            report(error, "cannot inspect", path)
            return nil
        }
        guard a[.type] as? FileAttributeType == .typeRegular,
              let m = a[.modificationDate] as? Date, let s = a[.size] as? NSNumber else { return nil }
        return FileInfo(path: path, modified: m, size: s.intValue)
    }

    static func names(_ dir: String) -> [String] {
        do { return try FileManager.default.contentsOfDirectory(atPath: dir) } catch {
            // Plain files sitting among the folders are not an error.
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: dir, isDirectory: &isDir), isDir.boolValue {
                report(error, "cannot list", dir)
            }
            return []
        }
    }

    /// Newest first.
    static func list(_ dir: String, where match: (String) -> Bool) -> [FileInfo] {
        names(dir).filter(match).compactMap { info(dir + "/" + $0) }.sorted { $0.modified > $1.modified }
    }

    static func tail(_ f: FileInfo, bytes: Int) -> (data: Data, truncated: Bool)? {
        let h: FileHandle
        do { h = try FileHandle(forReadingFrom: URL(fileURLWithPath: f.path)) } catch {
            report(error, "cannot open", f.path)
            return nil
        }
        defer { try? h.close() }
        do {
            let size = Int(try h.seekToEnd())
            let start = max(0, size - bytes)
            try h.seek(toOffset: UInt64(start))
            return (try h.read(upToCount: bytes) ?? Data(), start > 0)
        } catch {
            report(error, "cannot read", f.path)
            return nil
        }
    }

    /// Logs a result file that is not JSON at all. A very new one may still be
    /// being written, so it is left alone.
    static func checkJSON(_ data: Data, _ f: FileInfo) {
        guard Date().timeIntervalSince(f.modified) > 60,
              (try? JSONSerialization.jsonObject(with: data)) == nil else { return }
        ErrorLog.shared.log("parse", "invalid JSON in \((f.path as NSString).lastPathComponent)")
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
    private let settings: AppSettings

    init(settings: AppSettings) {
        self.settings = settings
    }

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
        // A hidden tab does not colour the icon.
        var both: [RunStatus] = []
        if settings.showAntigravity { both.append(agyStatus) }
        if settings.showClaude { both.append(claudeStatus) }
        let priority: [RunStatus] = [.error, .notSignedIn, .running, .idle]
        return priority.first { both.contains($0) } ?? .unknown
    }

    // MARK: Refresh

    /// Also used to apply a new interval. The status commands run at most every 30 s.
    func start(every seconds: Int) {
        timers.forEach { $0.cancel() }
        timers = []
        schedule(fileQueue, every: seconds) { [weak self] in self?.refreshFiles() }
        schedule(commandQueue, every: max(seconds, 30)) { [weak self] in self?.refreshCommands() }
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
            out.run = agyRuns.get(f) { f in
                Files.whole(f).flatMap { data in
                    Files.checkJSON(data, f)
                    return Parse.agyRun(data, modified: f.modified)
                }
            }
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
            claudeRuns.get(f) { f in
                Files.whole(f).flatMap { data in
                    Files.checkJSON(data, f)
                    return Parse.claudeRun(data, modified: f.modified)
                }
            }
        }
        out.runs = Array(all.prefix(5))
        out.todayCost = ClaudeFiles.sum(all.filter { Calendar.current.isDateInToday($0.modified) })

        let root = NSHomeDirectory() + "/.claude/projects"
        let dirs = Files.names(root)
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
        // Command output is never logged, only what went wrong.
        func report(_ command: String, _ problem: String) {
            ErrorLog.shared.log("status", "`\(command)` \(problem)")
        }
        let agyName = "agy remote-control status", claudeName = "claude auth status"
        switch StatusCommand.agyDaemon.run() {
        case .output(let d, let code):
            let state = Parse.daemonState(String(decoding: d, as: UTF8.self))
            info.daemonState = state ?? notAvailable
            if state == nil { report(agyName, "gave no daemon state (exit \(code))") }
        case .notFound: info.daemonState = "agy not found"; report(agyName, "failed: agy not found")
        case .timedOut: info.daemonState = "Timed out"; report(agyName, "timed out")
        case .failed: info.daemonState = notAvailable; report(agyName, "could not be started")
        }
        switch StatusCommand.claudeAuth.run() {
        case .output(let d, let code):
            // Signed out exits non-zero but still prints readable JSON.
            info.auth = Parse.auth(d)
            info.authText = info.auth?.text ?? notAvailable
            if info.auth?.loggedIn == nil { report(claudeName, "output could not be parsed (exit \(code))") }
        case .notFound: info.authText = "claude not found"; report(claudeName, "failed: claude not found")
        case .timedOut: info.authText = "Timed out"; report(claudeName, "timed out")
        case .failed: info.authText = notAvailable; report(claudeName, "could not be started")
        }
        DispatchQueue.main.async {
            if info != self.commands { self.commands = info }
            self.onChange?()
        }
    }
}
