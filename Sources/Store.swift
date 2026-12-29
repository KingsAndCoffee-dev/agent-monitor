import Foundation

/// The only commands this app can ever run.
enum Command {
    case agyDaemon, agyUsage, claudeAuth, claudeLogout

    var tool: String { self == .agyDaemon || self == .agyUsage ? "agy" : "claude" }
    var arguments: [String] {
        switch self {
        case .agyDaemon: return ["remote-control", "status"]
        case .agyUsage: return ["usage", "--json"]
        case .claudeAuth: return ["auth", "status"]
        case .claudeLogout: return ["auth", "logout"]
        }
    }

    /// Seconds `run` waits. Usage and sign-out may use the network.
    private var timeout: Double { self == .agyUsage || self == .claudeLogout ? 45 : 30 }

    enum Outcome { case output(Data, errors: Data, exit: Int32), notFound, timedOut, failed }

    private final class Buffer {
        private let lock = NSLock()
        private var data = Data()
        func append(_ d: Data) {
            lock.lock(); defer { lock.unlock() }
            if data.count < 65_536 { data.append(d) }
        }
        var value: Data { lock.lock(); defer { lock.unlock() }; return data }
    }

    /// Collects one output stream until it closes.
    private final class Capture {
        let pipe = Pipe()
        let buffer = Buffer()
        let eof = DispatchSemaphore(value: 0)
        init() {
            pipe.fileHandleForReading.readabilityHandler = { [buffer, eof] h in
                let d = h.availableData
                if d.isEmpty { h.readabilityHandler = nil; eof.signal() } else { buffer.append(d) }
            }
        }
        func stop() { pipe.fileHandleForReading.readabilityHandler = nil }
    }

    var probeName: String? {
        switch self {
        case .agyDaemon: return "agy-daemon"
        case .agyUsage: return "agy-usage"
        case .claudeAuth: return "claude-auth"
        case .claudeLogout: return nil
        }
    }

    /// A process ready to start, or nil if the tool is not installed.
    func process() -> Process? {
        var env = ProcessInfo.processInfo.environment
        var dirs: [String] = [NSHomeDirectory() + "/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"]
        dirs += (env["PATH"] ?? "/usr/bin:/bin").split(separator: ":").map { String($0) }
        env["PATH"] = dirs.joined(separator: ":")
        let doctor = NSHomeDirectory() + "/bin/workflow-doctor"
        if let probe = probeName, FileManager.default.isExecutableFile(atPath: doctor) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: doctor)
            process.arguments = ["--probe", probe]
            process.environment = env
            process.currentDirectoryURL = URL(fileURLWithPath: "/")
            return process
        }
        guard let exe = dirs.map({ $0 + "/" + tool })
            .first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else { return nil }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: exe)
        process.arguments = arguments
        process.environment = env
        process.currentDirectoryURL = URL(fileURLWithPath: "/")
        return process
    }

    /// Blocking, up to `timeout` plus a moment. Call from a background queue only.
    func run() -> Outcome {
        guard let process = process() else { return .notFound }
        let out = Capture(), err = Capture()
        defer { out.stop(); err.stop() }
        let done = DispatchSemaphore(value: 0)
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = out.pipe
        process.standardError = err.pipe
        process.terminationHandler = { _ in done.signal() }
        do { try process.run() } catch { return .failed }
        if done.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()     // only our own command, never the tool's daemon or sessions
            if done.wait(timeout: .now() + 1) == .timedOut { kill(process.processIdentifier, SIGKILL) }
            return .timedOut
        }
        _ = out.eof.wait(timeout: .now() + 0.5)
        _ = err.eof.wait(timeout: .now() + 0.5)
        return .output(out.buffer.value, errors: err.buffer.value, exit: process.terminationStatus)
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

    /// Up to `bytes` from `offset` on. For reading only what a file gained since last time.
    static func read(_ f: FileInfo, from offset: UInt64, upTo bytes: Int) -> Data? {
        let h: FileHandle
        do { h = try FileHandle(forReadingFrom: URL(fileURLWithPath: f.path)) } catch {
            report(error, "cannot open", f.path)
            return nil
        }
        defer { try? h.close() }
        do {
            try h.seek(toOffset: offset)
            return try h.read(upToCount: bytes) ?? Data()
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
    var transcripts: [Transcript] = []  // newest first, at most 10 (up to 2 per project)
    var todayTokens: Tokens?            // every Claude Code session today, not just the listed ones
    var todaySessions = 0
    var running = false

    /// Show whichever source is newer; a live session always wins.
    var useSession: Bool {
        guard let session = transcripts.first else { return false }
        guard !running, let run = runs.first else { return true }
        return session.modified > run.modified
    }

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
    @Published private(set) var todos = TodoFiles()
    @Published private(set) var commands = CommandInfo()
    var onChange: (() -> Void)?
    /// From the last `agy usage --json`; set by Accounts on the main queue.
    @Published var agySignedIn: Bool?

    private let fileQueue = DispatchQueue(label: "agentmonitor.files", qos: .utility)
    private let commandQueue = DispatchQueue(label: "agentmonitor.commands", qos: .utility)
    private var timers: [DispatchSourceTimer] = []
    private let settings: AppSettings

    init(settings: AppSettings) {
        self.settings = settings
    }

    // Used on fileQueue only.
    private let agyRuns = ParseCache<AgyRun>()
    private let agyLogs = ParseCache<(log: AgyLog, dir: String?)>()
    private let claudeRuns = ParseCache<ClaudeRun>()
    private let transcripts = ParseCache<(transcript: Transcript, dir: String?)>()
    private let todoLists = ParseCache<TodoList>()
    private let tokenLedger = TokenLedger()

    // MARK: Status

    var agyStatus: RunStatus {
        if agy.running { return .running }
        let line = (agy.daemonLine ?? "").lowercased()
        let signedOut = ["not signed in", "not logged in", "not authenticated", "unauthenticated"]
        if agySignedIn != true && signedOut.contains(where: { line.contains($0) }) { return .notSignedIn }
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
        let agyRes = Consent.allows(.antigravity) ? readAgy(now) : (AgyFiles(), nil)
        let claudeRes = Consent.allows(.claude) ? readClaude(now) : (ClaudeFiles(), [])
        var projectDirs: [String] = []
        if let d = agyRes.1 { projectDirs.append(d) }
        projectDirs.append(contentsOf: claudeRes.1)
        let t = Consent.allows(.toolkit) ? readTodos(projectDirs: projectDirs) : TodoFiles()
        DispatchQueue.main.async {
            if agyRes.0 != self.agy { self.agy = agyRes.0 }
            if claudeRes.0 != self.claude { self.claude = claudeRes.0 }
            if t != self.todos { self.todos = t }
            self.onChange?()
        }
    }

    private func readAgy(_ now: Date) -> (AgyFiles, String?) {
        var out = AgyFiles()
        var projectDir: String?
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
            let parsed = agyLogs.get(f) { f in
                Files.tailText(f, bytes: 200_000).map {
                    (Parse.agyLog($0.text, truncated: $0.truncated, now: now),
                     Parse.lastWorkspacePath(inAgyLog: $0.text, truncated: $0.truncated))
                }
            }
            out.log = parsed?.log ?? AgyLog()
            projectDir = parsed?.dir
            out.running = now.timeIntervalSince(f.modified) <= 60 && !out.log.ended
            if out.running { out.runningFor = out.log.runStart.map { max(0, now.timeIntervalSince($0)) } }
        }
        if let f = Files.info(NSHomeDirectory() + "/Library/Logs/antigravity-cli-daemon.log") {
            out.daemonLine = Files.tailText(f, bytes: 8_192).flatMap { Parse.lastLine($0.text) }
        }
        return (out, projectDir)
    }

    /// Headless `claude -p --output-format json` results, newest first: `/tmp/claude-*.json`
    /// (which covers "claude-stdout*.json"), plus results saved by sandboxed jobs, which may
    /// only write in /tmp/claude, /tmp/claude-<uid> and the temporary folder. Files there
    /// count only if they start like a result.
    static func claudeResultFiles() -> [FileInfo] {
        var files = Files.list("/tmp") { $0.hasPrefix("claude-") && $0.hasSuffix(".json") }
        let sandboxed: [(dir: String, match: (String) -> Bool)] = [
            ("/tmp/claude", { $0.hasSuffix(".json") }),
            ("/tmp/claude-\(getuid())", { $0.hasSuffix(".json") }),
            ((NSTemporaryDirectory() as NSString).standardizingPath, { $0.hasPrefix("claude-") && $0.hasSuffix(".json") }),
        ]
        for s in sandboxed {
            files += Files.list(s.dir, where: s.match).filter { f in
                f.size <= 4_000_000 && (Files.read(f, from: 0, upTo: 256).map(Parse.looksLikeClaudeResult) ?? false)
            }
        }
        var seen = Set<String>()
        return files.filter { seen.insert($0.path).inserted }.sorted { $0.modified > $1.modified }
    }

    private func readClaude(_ now: Date) -> (ClaudeFiles, [String]) {
        var out = ClaudeFiles()
        var projectDirs: [String] = []
        let results = Self.claudeResultFiles()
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

        let home = NSHomeDirectory()
        let root = home + "/.claude/projects"
        let dirs = Files.names(root)
        var candidates: [(dir: String, file: FileInfo)] = []
        var todayFiles: [FileInfo] = []
        for d in dirs {
            let sessions = Files.list(root + "/" + d, where: { $0.hasSuffix(".jsonl") })
            // Keep up to 2 newest sessions per project so concurrent same-repo sessions are visible.
            for f in sessions.prefix(2) { candidates.append((d, f)) }
            for f in sessions where Calendar.current.isDate(f.modified, inSameDayAs: now) {
                todayFiles.append(f)
                // Subagents keep their own transcripts beside the session's.
                let stem = ((f.path as NSString).lastPathComponent as NSString).deletingPathExtension
                todayFiles += Files.list(root + "/" + d + "/" + stem + "/subagents", where: { $0.hasSuffix(".jsonl") })
                    .filter { Calendar.current.isDate($0.modified, inSameDayAs: now) }
            }
        }
        let today = tokenLedger.update(todayFiles, now: now)
        if !today.isEmpty {
            out.todayTokens = today.values.reduce(Tokens(), +)
            out.todaySessions = today.count
        }
        candidates.sort { $0.file.modified > $1.file.modified }
        let selected = Array(candidates.prefix(10))
        transcripts.keep(only: selected.map(\.file))
        out.transcripts = selected.compactMap { entry in
            guard let hit = transcripts.get(entry.file, parse: { f in
                guard let t = Files.tailText(f, bytes: 262_144) else { return nil }
                var parsed = Parse.transcript(t.text, truncated: t.truncated)
                parsed.id = String((f.path as NSString).lastPathComponent.prefix(8))
                parsed.modified = f.modified
                if parsed.projectKey == nil,
                   let proj = Parse.projectFromClaudeFolder(entry.dir, home: home) {
                    parsed.projectKey = proj.key
                    parsed.projectName = proj.name
                }
                let dir = Parse.lastCwdPath(inTranscript: t.text, truncated: t.truncated)
                return (parsed, dir)
            }) else { return nil }
            if let dir = hit.dir { projectDirs.append(dir) }
            var parsed = hit.transcript
            parsed.todayTokens = today[entry.file.path]
            return parsed
        }
        out.running = selected.first.map { now.timeIntervalSince($0.file.modified) <= 90 } ?? false
        return (out, projectDirs)
    }

    /// True when a project folder looks like it uses Project Toolkit (`toolkit/` folder or `gate.json`).
    static func hasProjectToolkit(at dir: String) -> Bool {
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: dir + "/toolkit", isDirectory: &isDir), isDir.boolValue {
            return true
        }
        return Files.info(dir + "/gate.json") != nil
    }

    /// Optional Project Toolkit to-do file inside a project folder: `AI-TODO.md`, or `TODO.md` when Project Toolkit is present.
    static func projectTodoFile(in dir: String) -> FileInfo? {
        if let f = Files.info(dir + "/AI-TODO.md"), f.size <= 262_144 { return f }
        if hasProjectToolkit(at: dir), let f = Files.info(dir + "/TODO.md"), f.size <= 262_144 { return f }
        return nil
    }

    /// Reads optional Project Toolkit AI to-do lists (`~/AI-TODO.md` and project-local lists).
    /// Returns empty when Project Toolkit is not in use.
    static func readTodos(
        home: String = NSHomeDirectory(),
        projectDirs: [String],
        cache: ParseCache<TodoList>? = nil
    ) -> TodoFiles {
        var lists: [TodoList] = []
        var kept: [FileInfo] = []
        var seenPaths = Set<String>()

        func load(_ f: FileInfo, id: String, name: String, projectKey: String?) {
            guard f.size <= 262_144, seenPaths.insert(f.path).inserted else { return }
            kept.append(f)
            let parse: (FileInfo) -> TodoList? = { file in
                guard let data = Files.tail(file, bytes: 262_144)?.data else { return nil }
                let text = String(decoding: data, as: UTF8.self)
                return Parse.todoList(text, id: id, name: name, projectKey: projectKey, modified: file.modified)
            }
            if let list = cache?.get(f, parse: parse) ?? parse(f) {
                lists.append(list)
            }
        }

        if let homeTodo = Files.info(home + "/AI-TODO.md") {
            load(homeTodo, id: "home", name: "AI-TODO", projectKey: nil)
        }
        var seenDirs = Set<String>([home])
        for dir in projectDirs where seenDirs.insert(dir).inserted {
            guard let f = projectTodoFile(in: dir),
                  let proj = Parse.projectFromPath(dir) else { continue }
            load(f, id: proj.key, name: proj.name, projectKey: proj.key)
        }
        cache?.keep(only: kept)
        return TodoFiles(lists: lists)
    }

    private func readTodos(projectDirs: [String]) -> TodoFiles {
        Self.readTodos(projectDirs: projectDirs, cache: todoLists)
    }

    /// Command output is never logged, only what went wrong.
    private func report(_ command: String, _ problem: String) {
        ErrorLog.shared.log("status", "`\(command)` \(problem)")
    }

    private func refreshCommands() {
        var info = CommandInfo()
        let agyName = "agy remote-control status"
        if !Consent.allows(.antigravity) { info.daemonState = "Not allowed" }
        else { switch Command.agyDaemon.run() {
        case .output(let d, _, let code):
            let state = Parse.daemonState(String(decoding: d, as: UTF8.self))
            info.daemonState = state ?? notAvailable
            if state == nil { report(agyName, "gave no daemon state (exit \(code))") }
        case .notFound: info.daemonState = "agy not found"; report(agyName, "failed: agy not found")
        case .timedOut: info.daemonState = "Timed out"; report(agyName, "timed out")
        case .failed: info.daemonState = notAvailable; report(agyName, "could not be started")
        } }
        if Consent.allows(.claude) { (info.auth, info.authText) = readAuth() }
        else { info.authText = "Permission not given" }
        DispatchQueue.main.async {
            if info != self.commands { self.commands = info }
            self.onChange?()
        }
    }

    /// commandQueue only.
    private func readAuth() -> (AuthStatus?, String) {
        let name = "claude auth status"
        switch Command.claudeAuth.run() {
        case .output(let d, _, let code):
            // Signed out exits non-zero but still prints readable JSON.
            let auth = Parse.auth(d)
            if auth?.loggedIn == nil { report(name, "output could not be parsed (exit \(code))") }
            return (auth, auth?.text ?? notAvailable)
        case .notFound: report(name, "failed: claude not found"); return (nil, "claude not found")
        case .timedOut: report(name, "timed out"); return (nil, "Timed out")
        case .failed: report(name, "could not be started"); return (nil, notAvailable)
        }
    }

    /// commandQueue only. Publishes on the main queue, then calls `done` there.
    private func publishAuth(then done: @escaping (AuthStatus?) -> Void) {
        let (auth, text) = readAuth()
        DispatchQueue.main.async {
            if auth != self.commands.auth || text != self.commands.authText {
                var info = self.commands
                info.auth = auth
                info.authText = text
                self.commands = info
                self.onChange?()
            }
            done(auth)
        }
    }

    /// An immediate `claude auth status`, used while a sign-in is pending.
    func checkAuth(then done: @escaping (AuthStatus?) -> Void) {
        commandQueue.async { self.publishAuth(then: done) }
    }

    /// Runs `claude auth logout`, then refreshes the status. `done` gets success.
    func logout(then done: @escaping (Bool) -> Void) {
        commandQueue.async {
            var ok = false
            if case .output(_, _, let code) = Command.claudeLogout.run() { ok = code == 0 }
            self.publishAuth { _ in done(ok) }
        }
    }
}
