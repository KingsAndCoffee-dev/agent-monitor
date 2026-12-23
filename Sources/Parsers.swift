import Foundation

// Models and pure parsers. No file, process, or UI access here.

enum RunStatus: String {
    case running = "Running", idle = "Idle", error = "Error"
    case notSignedIn = "Not signed in", unknown = "Unknown"
}

struct Tokens: Equatable {
    var input = 0, output = 0, cacheRead = 0, cacheWrite = 0
    var total: Int { input + output + cacheRead + cacheWrite }

    static func + (a: Tokens, b: Tokens) -> Tokens {
        Tokens(input: a.input &+ b.input, output: a.output &+ b.output,
               cacheRead: a.cacheRead &+ b.cacheRead, cacheWrite: a.cacheWrite &+ b.cacheWrite)
    }
}

struct AgyRun: Equatable {
    var id: String?
    var status: String?
    var finishedReason: String?
    var duration: Double?
    var turns: Int?
    var totalTokens: Int?
    var note: String?
    var isError: Bool
    var modified: Date
    var projectKey: String? = nil
    var projectName: String? = nil
    var started: Date? { duration.map { modified.addingTimeInterval(-$0) } }
}

struct AgyLog: Equatable {
    var runStart: Date?
    var lastActivity: Date?
    var lastProgress: Date?
    var ended = false
    var model: String?
    var projectKey: String?
    var projectName: String?
    var currentAction: String?
    var repeatingAction: String?
    var installTool: String?
    var installAt: Date?
    var installing = false      // the install is still the latest step
}

struct ClaudeRun: Equatable {
    var id: String?
    var cost: Double?
    var duration: Double?
    var turns: Int?
    var status: String
    var isError: Bool
    var tokens: Tokens?
    var models: [String]
    var denials: Int
    var modified: Date
    var projectKey: String? = nil
    var projectName: String? = nil
    var started: Date? { duration.map { modified.addingTimeInterval(-$0) } }
}

struct Transcript: Equatable {
    var id = ""
    var modified = Date.distantPast
    var started: Date?      // nil when only the tail of the file was read
    var lastActivity: Date?
    var lastProgress: Date?
    var model: String?
    var tokens: Tokens?         // the tail that was read
    var todayTokens: Tokens?    // the whole session today, from TokenLedger
    var projectKey: String?
    var projectName: String?
    var pendingToolUse = false
    var currentAction: String?
    var repeatingAction: String?
    var installTool: String?
    var installAt: Date?
    var installing = false      // no tool result yet for the install
    var turnEnded = false       // the reply finished; nothing is owed
}

/// Only these three fields are ever decoded from `claude auth status`.
struct AuthStatus: Decodable, Equatable {
    var loggedIn: Bool?
    var authMethod: String?
    var subscriptionType: String?

    var text: String {
        guard let loggedIn else { return notAvailable }
        guard loggedIn else { return "Not signed in" }
        var s = "Signed in"
        if let plan = subscriptionType, !plan.isEmpty { s += " - " + Parse.oneLine(plan, max: 20) }
        if let method = authMethod, !method.isEmpty { s += " (" + Parse.oneLine(method, max: 24) + ")" }
        return s
    }
}

enum TodoStatus: String, Equatable {
    case claimed, open, done
}

struct TodoItem: Equatable, Identifiable {
    let id: String
    let section: String
    let status: TodoStatus
    let title: String
    let owner: String?
}

struct TodoList: Equatable, Identifiable {
    let id: String
    let name: String
    let projectKey: String?
    let modified: Date
    let items: [TodoItem]
    let doneCount: Int

    var claimedCount: Int { items.filter { $0.status == .claimed }.count }
    var openCount: Int { items.filter { $0.status == .open }.count }
}

struct TodoFiles: Equatable {
    var lists: [TodoList] = []

    var claimedCount: Int { lists.reduce(0) { $0 + $1.claimedCount } }
    var openCount: Int { lists.reduce(0) { $0 + $1.openCount } }
    var activeCount: Int { claimedCount + openCount }
    var isEmpty: Bool { lists.isEmpty }
}

let notAvailable = "Not available"

enum Parse {
    // MARK: Text helpers

    private static let emailRE = try! NSRegularExpression(
        pattern: "[^\\s<>\"'(),;:=]+(?:@|%40)[^\\s<>\"'(),;:]+", options: [.caseInsensitive])
    private static let glogRE = try! NSRegularExpression(
        pattern: "^[IWEF](\\d{2})(\\d{2}) (\\d{2}):(\\d{2}):(\\d{2})\\.\\d+\\s+(\\d+)\\s")
    private static let modelRE = try! NSRegularExpression(pattern: "gemini-[\\w.-]+", options: [.caseInsensitive])
    private static let workspacePathRE = try! NSRegularExpression(
        pattern: #"(?:workspace_uri|workspace|cwd|working_directory|project_root)\s*[=:]\s*"?(file://[^\s",}]+|/[^\s",}]+)"?"#,
        options: [.caseInsensitive])
    private static let digitsRE = try! NSRegularExpression(pattern: #"\b(?:0x[0-9a-f]+|\d+)\b"#, options: [.caseInsensitive])
    private static let commonParentPrefixes = [
        "Documents-", "Projects-", "Code-", "Developer-", "Desktop-",
        "Repos-", "Workspace-", "Work-", "src-", "dev-", "git-",
        "private-tmp-", "tmp-"
    ]

    /// Normalizes a filesystem path or file:// URI into a grouping key and short display name.
    static func projectFromPath(_ raw: String) -> (key: String, name: String)? {
        var clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.hasPrefix("file://") {
            clean = String(clean.dropFirst("file://".count))
            clean = clean.removingPercentEncoding ?? clean
        }
        while clean.count > 1 && clean.hasSuffix("/") { clean.removeLast() }
        guard !clean.isEmpty, clean != "/" else { return nil }
        let last = (clean as NSString).lastPathComponent
        guard !last.isEmpty, last != "/" else { return nil }
        let key = claudeEncoded(clean).lowercased()
        return (key, oneLine(last, max: 40))
    }

    /// Claude Code names project folders by turning every other character into "-".
    private static func claudeEncoded(_ s: String) -> String {
        String(s.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" })
    }

    /// Derives a grouping key and short display name from a ~/.claude/projects folder name
    /// without storing or exposing the user's home directory path.
    static func projectFromClaudeFolder(_ folder: String, home: String = NSHomeDirectory()) -> (key: String, name: String)? {
        let trimmed = folder.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != ".", trimmed != ".." else { return nil }
        let key = claudeEncoded(trimmed).lowercased()

        var rest = trimmed
        let encodedHome = claudeEncoded(home)
        var matchedHome = false
        if !encodedHome.isEmpty && rest.hasPrefix(encodedHome) {
            rest = String(rest.dropFirst(encodedHome.count))
            matchedHome = true
        } else if rest.hasPrefix("-Users-") {
            let afterUsers = rest.dropFirst("-Users-".count)
            if let nextDash = afterUsers.firstIndex(of: "-") {
                rest = String(afterUsers[nextDash...])
                matchedHome = true
            } else {
                rest = ""
                matchedHome = true
            }
        }
        while rest.hasPrefix("-") { rest.removeFirst() }
        for prefix in commonParentPrefixes {
            if rest.count > prefix.count && rest.lowercased().hasPrefix(prefix.lowercased()) {
                rest = String(rest.dropFirst(prefix.count))
                break
            }
        }
        if rest.isEmpty {
            rest = matchedHome ? "Home" : trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        }
        guard !rest.isEmpty else { return nil }
        return (key, oneLine(rest, max: 40))
    }

    /// FNV-1a 64-bit hash used only in memory to detect repeated actions without keeping raw text.
    static func fnv1a64(_ s: String) -> UInt64 {
        var h: UInt64 = 14_695_981_039_346_656_037
        for b in s.utf8 {
            h ^= UInt64(b)
            h = h &* 1_099_511_628_211
        }
        return h
    }

    /// Classifies a shell command into a safe short label, optional dependency-install tool name,
    /// and a normalized hash for loop detection. Never returns raw arguments or secrets.
    static func classifyCommand(_ raw: String) -> (label: String, installTool: String?, signature: UInt64) {
        let collapsed = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let sig = fnv1a64(collapsed.lowercased())
        let segments = raw.components(separatedBy: CharacterSet(charactersIn: ";&|\n\r"))
        var bestLabel: String?
        var bestInstall: String?

        for seg in segments {
            let rawTokens = seg.split(whereSeparator: \.isWhitespace).map(String.init)
            let tokens = stripCommandWrappers(rawTokens)
            guard let first = tokens.first else { continue }
            let exe = ((first as NSString).lastPathComponent).lowercased()
            let args = Array(tokens.dropFirst()).map { $0.lowercased() }
            let firstArg = args.first { !$0.hasPrefix("-") }
            let nonFlagArgs = args.filter { !$0.hasPrefix("-") }

            if let install = matchDependencyInstall(exe: exe, args: args, nonFlagArgs: nonFlagArgs) {
                bestInstall = install.tool
                bestLabel = install.label
                break
            }
            if bestLabel == nil {
                bestLabel = safeCommandLabel(exe: exe, firstArg: firstArg)
            }
        }
        return (bestLabel ?? "Running command", bestInstall, sig)
    }

    private static func stripCommandWrappers(_ tokens: [String]) -> [String] {
        var i = 0
        while i < tokens.count {
            let t = tokens[i]
            let lower = t.lowercased()
            if lower == "sudo" || lower == "env" || lower == "time" || lower == "command" || lower == "nohup" {
                i += 1
                continue
            }
            // Skip inline KEY=VALUE assignments so env vars are never treated as commands.
            if t.contains("="), !t.hasPrefix("-"), !t.hasPrefix("/") {
                i += 1
                continue
            }
            break
        }
        return Array(tokens[i...])
    }

    private static func matchDependencyInstall(
        exe: String, args: [String], nonFlagArgs: [String]
    ) -> (tool: String, label: String)? {
        let sub = nonFlagArgs.first
        let sub2 = nonFlagArgs.count > 1 ? nonFlagArgs[1] : nil
        switch exe {
        case "npm":
            if let sub, ["install", "i", "ci", "add", "update"].contains(sub) {
                return ("npm", "Installing npm packages")
            }
        case "pnpm":
            if let sub, ["install", "i", "add", "update"].contains(sub) {
                return ("pnpm", "Installing pnpm packages")
            }
        case "yarn":
            let bare = sub == nil && !args.contains { ["-v", "--version", "-h", "--help"].contains($0) }
            if bare || ["install", "add", "upgrade"].contains(sub ?? "") {
                return ("yarn", "Installing yarn packages")
            }
        case "bun":
            if let sub, ["install", "i", "add"].contains(sub) {
                return ("bun", "Installing bun packages")
            }
        case "pip", "pip3":
            if sub == "install" { return ("pip", "Installing pip packages") }
        case "python", "python3":
            if let mIdx = args.firstIndex(of: "-m"), mIdx + 2 < args.count,
               args[mIdx + 1] == "pip", args[mIdx + 2] == "install" {
                return ("pip", "Installing pip packages")
            }
        case "uv":
            if sub == "sync" || sub == "add" || (sub == "pip" && sub2 == "install") {
                return ("uv", "Installing uv packages")
            }
        case "poetry":
            if let sub, ["install", "add", "update"].contains(sub) {
                return ("poetry", "Installing poetry packages")
            }
        case "bundle":
            if let sub, ["install", "update"].contains(sub) {
                return ("bundle", "Installing Ruby gems")
            }
        case "cargo":
            if let sub, ["fetch", "install", "update"].contains(sub) {
                return ("cargo", "Installing Cargo crates")
            }
        case "brew":
            if let sub, ["install", "upgrade", "bundle"].contains(sub) {
                return ("brew", "Installing Homebrew packages")
            }
        case "pod":
            if let sub, ["install", "update"].contains(sub) {
                return ("pod", "Installing CocoaPods")
            }
        case "go":
            if (sub == "mod" && (sub2 == "download" || sub2 == "tidy")) || sub == "get" || sub == "install" {
                return ("go", "Installing Go modules")
            }
        case "composer":
            if let sub, ["install", "require", "update"].contains(sub) {
                return ("composer", "Installing Composer packages")
            }
        case "swift":
            if sub == "package", let sub2, ["resolve", "update"].contains(sub2) {
                return ("swift", "Resolving Swift packages")
            }
        default:
            break
        }
        return nil
    }

    private static func safeCommandLabel(exe: String, firstArg: String?) -> String? {
        guard !exe.isEmpty, exe != "cd", exe != "echo", exe != "true", exe != "export" else { return nil }
        let safeToken: (String) -> Bool = { s in
            !s.isEmpty && s.count <= 20 && s.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        }
        switch exe {
        case "pytest", "jest", "vitest", "rspec", "phpunit":
            return "Running tests"
        case "swiftc", "xcodebuild", "make", "cmake":
            return "Building project"
        case "git":
            if let sub = firstArg, safeToken(sub) { return "Running git \(sub)" }
            return "Running git"
        case "npm", "pnpm", "yarn", "bun", "cargo", "swift", "go":
            if let sub = firstArg, ["test", "build", "lint", "check", "run", "dev"].contains(sub) {
                return "Running \(exe) \(sub)"
            }
            return "Running \(exe)"
        default:
            return safeToken(exe) ? "Running \(exe)" : "Running command"
        }
    }

    /// Returns the label if the latest action repeats >= 4 times in the last 5 recorded actions.
    static func detectRepeatingAction(in recent: [(hash: UInt64, label: String)]) -> String? {
        guard recent.count >= 4, let last = recent.last else { return nil }
        let window = recent.suffix(5)
        let matches = window.filter { $0.hash == last.hash }.count
        return matches >= 4 ? last.label : nil
    }

    static func maskEmails(_ s: String) -> String {
        emailRE.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "[email hidden]")
    }

    /// Mask first, then clip, so a clipped address cannot slip past the mask.
    static func oneLine(_ s: String, max: Int = 120) -> String {
        let flat = maskEmails(String(s.prefix(4000))).split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return flat.count > max ? String(flat.prefix(max - 1)) + "…" : flat
    }

    static func shortID(_ s: String?) -> String? {
        guard let s, !s.isEmpty else { return nil }
        return oneLine(String(s.prefix(8)))
    }

    private static func lines(_ text: String, dropFirst: Bool) -> [Substring] {
        let all = text.split(separator: "\n", omittingEmptySubsequences: true)
        return dropFirst ? Array(all.dropFirst()) : all
    }

    private static func int(_ v: Any?) -> Int? { (v as? NSNumber)?.intValue }
    private static func double(_ v: Any?) -> Double? {
        guard let d = (v as? NSNumber)?.doubleValue, d.isFinite else { return nil }
        return d
    }
    private static func string(_ v: Any?) -> String? {
        guard let s = v as? String, !s.isEmpty else { return nil }
        return s
    }

    private static func object(_ data: Data) -> [String: Any]? {
        let json = try? JSONSerialization.jsonObject(with: data)
        if let dict = json as? [String: Any] { return dict }
        // Verbose headless output is an array whose last "result" item has the totals.
        return (json as? [[String: Any]])?.last { $0["type"] as? String == "result" }
    }

    // MARK: Antigravity

    static func agyRun(_ data: Data, modified: Date) -> AgyRun? {
        guard let o = object(data), o["conversation_id"] != nil || o["status"] != nil else { return nil }
        let status = string(o["status"])
        let upper = (status ?? "").uppercased()
        let error = string(o["error"])
        let usage = o["usage"] as? [String: Any]
        let rawProject = string(o["cwd"]) ?? string(o["workspace"]) ?? string(o["working_directory"]) ?? string(o["project"])
        let project = rawProject.flatMap { projectFromPath($0) }
        return AgyRun(
            id: shortID(string(o["conversation_id"])),
            status: status.map { oneLine($0, max: 24) },
            finishedReason: string(o["finished_reason"]).map { oneLine($0, max: 40) },
            duration: double(o["duration_seconds"]),
            turns: int(o["num_turns"]),
            totalTokens: int(usage?["total_tokens"]),
            note: error.map { oneLine($0) },     // errors only: the reply is never kept
            isError: error != nil || upper.contains("ERROR") || upper.contains("FAIL"),
            modified: modified,
            projectKey: project?.key,
            projectName: project?.name)
    }

    /// The number after the timestamp is the process id, so a change marks a new run.
    static func agyLog(_ text: String, truncated: Bool, now: Date = Date()) -> AgyLog {
        var log = AgyLog()
        var pid: String?
        var recentSteps: [(hash: UInt64, label: String)] = []

        for sub in lines(text, dropFirst: truncated) {
            let line = String(sub)
            let range = NSRange(line.startIndex..., in: line)
            var lineDate: Date?
            if let m = glogRE.firstMatch(in: line, range: range) {
                let g = (1...6).map { i in Range(m.range(at: i), in: line).map { String(line[$0]) } ?? "" }
                lineDate = glogDate(g, now: now)
                if g[5] != pid {
                    let knownStart = pid != nil || !truncated
                    log = AgyLog(runStart: knownStart ? lineDate : nil,
                                 lastActivity: lineDate,
                                 lastProgress: lineDate)
                    pid = g[5]
                    recentSteps = []
                } else if let d = lineDate {
                    log.lastActivity = d
                }
            }
            if line.contains("Language server shutting down") {
                log.ended = true
                continue
            }
            if line.contains("LLM Monitor") { continue }

            // Prefer a bare gemini-* mention.
            if let m = modelRE.firstMatch(in: line, range: range),
               let r = Range(m.range, in: line) {
                log.model = String(line[r]).trimmingCharacters(in: CharacterSet(charactersIn: ".-_"))
            }
            if let m = workspacePathRE.firstMatch(in: line, range: range),
               let r = Range(m.range(at: 1), in: line),
               let proj = projectFromPath(String(line[r])) {
                log.projectKey = proj.key
                log.projectName = proj.name
            }

            if log.ended { continue }
            let body = glogMessageBody(line)
            let lowerBody = body.lowercased()
            let isHeartbeat = lowerBody.contains("heartbeat") || lowerBody.contains("keepalive")
                || lowerBody.contains("healthcheck")
                || lowerBody.range(of: #"\bping\b"#, options: .regularExpression) != nil

            if !isHeartbeat {
                if let d = lineDate { log.lastProgress = d }
                if let step = classifyAgyLogStep(body: body, lowerBody: lowerBody) {
                    log.currentAction = step.label
                    log.installing = step.installTool != nil
                    if let tool = step.installTool {
                        log.installTool = tool
                        log.installAt = lineDate ?? log.lastActivity
                    }
                    recentSteps.append((step.signature, step.label))
                    if recentSteps.count > 12 { recentSteps.removeFirst(recentSteps.count - 12) }
                }
            }
        }
        log.repeatingAction = detectRepeatingAction(in: recentSteps)
        return log
    }

    private static func glogMessageBody(_ line: String) -> String {
        if let idx = line.firstIndex(of: "]") {
            return String(line[line.index(after: idx)...]).trimmingCharacters(in: .whitespaces)
        }
        return line.trimmingCharacters(in: .whitespaces)
    }

    private static func classifyAgyLogStep(
        body: String, lowerBody: String
    ) -> (label: String, installTool: String?, signature: UInt64)? {
        // Check for an embedded shell/package-manager command first.
        let installKeywords = [
            "npm install", "npm ci", "npm i ", "pnpm install", "pnpm add", "yarn install", "yarn add",
            "bun install", "pip install", "pip3 install", "uv sync", "uv pip install", "poetry install",
            "bundle install", "cargo fetch", "cargo install", "brew install", "pod install",
            "go mod download", "composer install", "swift package resolve"
        ]
        for kw in installKeywords where lowerBody.contains(kw) {
            if let range = lowerBody.range(of: kw) {
                let offset = lowerBody.distance(from: lowerBody.startIndex, to: range.lowerBound)
                let startIdx = body.index(body.startIndex, offsetBy: offset)
                let tail = String(body[startIdx...])
                let classified = classifyCommand(tail)
                if classified.installTool != nil { return classified }
            }
        }
        // Track repeating tool calls, commands, or retry/error loops without keeping raw log text.
        let stepMarkers = ["running command", "run_command", "tool_call", "tool call", "executing",
                           "retrying", "retry ", "failed:", "error:"]
        guard stepMarkers.contains(where: { lowerBody.contains($0) }) else { return nil }
        let normalized = digitsRE.stringByReplacingMatches(
            in: lowerBody, range: NSRange(lowerBody.startIndex..., in: lowerBody), withTemplate: "#")
        let label: String
        if lowerBody.contains("retry") {
            label = "Retrying step"
        } else if lowerBody.contains("error:") || lowerBody.contains("failed:") {
            label = "Repeating error"
        } else if lowerBody.contains("command") || lowerBody.contains("executing") {
            label = "Running command"
        } else {
            label = "Running tool"
        }
        return (label, nil, fnv1a64(normalized))
    }

    /// glog lines have no year: assume this year, or last year if that would be in the future.
    private static func glogDate(_ g: [String], now: Date) -> Date? {
        let cal = Calendar.current
        var c = DateComponents()
        c.year = cal.component(.year, from: now)
        c.month = Int(g[0]); c.day = Int(g[1])
        c.hour = Int(g[2]); c.minute = Int(g[3]); c.second = Int(g[4])
        guard let d = cal.date(from: c) else { return nil }
        return d > now.addingTimeInterval(86400) ? cal.date(byAdding: .year, value: -1, to: d) : d
    }

    static func lastLine(_ text: String) -> String? {
        lines(text, dropFirst: false).last.map { oneLine(String($0)) }
    }

    /// `agy remote-control status` can print several "Daemon state" lines
    /// (for example "not running" then "active"). Use the last one.
    static func daemonState(_ output: String) -> String? {
        var found: String?
        for line in lines(output, dropFirst: false) {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard t.lowercased().hasPrefix("daemon state"),
                  let sep = t.firstIndex(where: { $0 == "=" || $0 == ":" }) else { continue }
            let value = oneLine(String(t[t.index(after: sep)...]), max: 40)
            if !value.isEmpty { found = value }
        }
        return found
    }

    // MARK: Claude

    /// The "result" text is never read into the model.
    static func claudeRun(_ data: Data, modified: Date) -> ClaudeRun? {
        guard let o = object(data),
              o["session_id"] != nil || o["total_cost_usd"] != nil else { return nil }
        let isError = (o["is_error"] as? Bool) ?? false
            || (string(o["subtype"])?.hasPrefix("error") ?? false)
        let stop = string(o["stop_reason"]).map { oneLine($0, max: 16) }
        var tokens: Tokens?
        if let u = o["usage"] as? [String: Any] {
            tokens = Tokens(input: int(u["input_tokens"]) ?? 0, output: int(u["output_tokens"]) ?? 0,
                            cacheRead: int(u["cache_read_input_tokens"]) ?? 0,
                            cacheWrite: int(u["cache_creation_input_tokens"]) ?? 0)
        }
        let models = (o["modelUsage"] as? [String: Any])?.keys.sorted().map { oneLine($0, max: 40) } ?? []
        let project = string(o["cwd"]).flatMap { projectFromPath($0) }
        return ClaudeRun(
            id: shortID(string(o["session_id"])),
            cost: double(o["total_cost_usd"]),
            duration: double(o["duration_ms"]).map { $0 / 1000 },
            turns: int(o["num_turns"]),
            status: isError ? "Error" : (stop ?? (o["is_error"] == nil ? "Unknown" : "OK")),
            isError: isError,
            tokens: tokens,
            models: models,
            denials: (o["permission_denials"] as? [Any])?.count ?? 0,
            modified: modified,
            projectKey: project?.key,
            projectName: project?.name)
    }

    /// Any tool input, so that only identical calls hash alike. Never stored.
    private enum JSONValue: Decodable {
        case string(String), number(Double), bool(Bool), array([JSONValue]), object([String: JSONValue]), null

        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if c.decodeNil() { self = .null }
            else if let v = try? c.decode(Bool.self) { self = .bool(v) }
            else if let v = try? c.decode(Double.self) { self = .number(v) }
            else if let v = try? c.decode(String.self) { self = .string(v) }
            else if let v = try? c.decode([JSONValue].self) { self = .array(v) }
            else { self = .object(try c.decode([String: JSONValue].self)) }
        }

        /// Stable text form: object keys are sorted.
        var canonical: String {
            switch self {
            case .string(let v): return "s\(v.utf8.count):\(v)"
            case .number(let v): return "n\(v)"
            case .bool(let v): return "b\(v)"
            case .array(let v): return "[" + v.map(\.canonical).joined(separator: ",") + "]"
            case .object(let v):
                return "{" + v.keys.sorted().map { $0 + "=" + (v[$0]?.canonical ?? "") }.joined(separator: ",") + "}"
            case .null: return "z"
            }
        }
    }

    /// Metadata-only shape: prompt/reply text has no field here, so it is never kept.
    /// Tool inputs are inspected only in memory to classify safe action labels and loop hashes.
    private struct TranscriptLine: Decodable {
        struct Usage: Decodable, Equatable {
            var input_tokens: Int?
            var output_tokens: Int?
            var cache_read_input_tokens: Int?
            var cache_creation_input_tokens: Int?
        }
        struct ContentBlock: Decodable {
            var type: String?
            var name: String?
            var input: JSONValue?
        }
        enum ContentField: Decodable {
            case blocks([ContentBlock])
            case other
            init(from decoder: Decoder) throws {
                if let c = try? decoder.singleValueContainer(),
                   let blocks = try? c.decode([ContentBlock].self) {
                    self = .blocks(blocks)
                } else {
                    self = .other
                }
            }
        }
        struct Message: Decodable {
            var model: String?
            var usage: Usage?
            var stop_reason: String?
            var content: ContentField?
        }
        var timestamp: String?
        var type: String?
        var cwd: String?
        var message: Message?
    }

    private static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    static func transcript(_ text: String, truncated: Bool) -> Transcript {
        var t = Transcript()
        var lastUsage: TranscriptLine.Usage?
        var recentActions: [(hash: UInt64, label: String)] = []
        let decoder = JSONDecoder()

        for line in lines(text, dropFirst: truncated) {
            guard let l = try? decoder.decode(TranscriptLine.self, from: Data(line.utf8)) else { continue }
            let lineDate = l.timestamp.flatMap { iso.date(from: $0) }
            if let d = lineDate {
                if t.started == nil && !truncated { t.started = d }
                t.lastActivity = d
            }
            if let cwd = l.cwd, let proj = projectFromPath(cwd) {
                t.projectKey = proj.key
                t.projectName = proj.name
            }

            if l.type == "user" {
                t.pendingToolUse = false
                t.installing = false
                t.turnEnded = false
                if let d = lineDate { t.lastProgress = d }
                continue
            }
            guard l.type == "assistant", let m = l.message else { continue }
            if let d = lineDate { t.lastProgress = d }
            if let model = m.model, !model.hasPrefix("<") { t.model = oneLine(model, max: 40) }
            // One reply can span several lines that repeat the same usage; count it once.
            if let u = m.usage, u != lastUsage {
                lastUsage = u
                let add = Tokens(
                    input: u.input_tokens ?? 0, output: u.output_tokens ?? 0,
                    cacheRead: u.cache_read_input_tokens ?? 0, cacheWrite: u.cache_creation_input_tokens ?? 0)
                let sum: Tokens = t.tokens ?? Tokens()
                t.tokens = sum + add
            }

            var sawToolUse = false
            if case .blocks(let blocks) = m.content {
                for b in blocks where b.type == "tool_use" {
                    sawToolUse = true
                    let action = classifyToolUse(name: b.name ?? "", input: b.input)
                    t.currentAction = action.label
                    if let tool = action.installTool {
                        t.installTool = tool
                        t.installAt = lineDate ?? t.lastActivity
                        t.installing = true
                    }
                    recentActions.append((action.signature, action.label))
                    if recentActions.count > 12 { recentActions.removeFirst(recentActions.count - 12) }
                }
            }
            if sawToolUse {
                t.pendingToolUse = true
            } else if m.stop_reason == "end_turn" {
                t.pendingToolUse = false
                t.currentAction = nil
            }
            t.turnEnded = !sawToolUse && m.stop_reason == "end_turn"
        }
        t.repeatingAction = detectRepeatingAction(in: recentActions)
        return t
    }

    private static func classifyToolUse(
        name: String, input: JSONValue?
    ) -> (label: String, installTool: String?, signature: UInt64) {
        let lower = name.lowercased()
        if lower == "bash", case .object(let fields)? = input,
           case .string(let cmd)? = fields["command"], !cmd.isEmpty {
            return classifyCommand(cmd)
        }
        let sig = fnv1a64(lower + ":" + (input?.canonical ?? ""))
        let label: String
        switch lower {
        case "read": label = "Reading files"
        case "edit", "multiedit", "notebookedit": label = "Editing files"
        case "write": label = "Writing files"
        case "grep", "glob": label = "Searching codebase"
        case "websearch", "webfetch": label = "Checking docs"
        case "agent", "task": label = "Running subagent"
        case "bash": label = "Running command"
        default: label = name.isEmpty ? "Working" : "Using \(oneLine(name, max: 24))"
        }
        return (label, nil, sig)
    }

    // MARK: Token use today

    /// Only what counting tokens needs: when, which reply, and its usage. No text.
    private struct UsageLine: Decodable {
        struct Message: Decodable {
            var id: String?
            var usage: TranscriptLine.Usage?
        }
        var timestamp: String?
        var type: String?
        var message: Message?
    }

    /// Replies with usage in whole transcript lines. One reply spans several lines with
    /// the same id, so callers keep the last per id. A reply without an id uses its time.
    static func replyUsage(_ text: String) -> [(id: String, date: Date, tokens: Tokens)] {
        let decoder = JSONDecoder()
        var out: [(id: String, date: Date, tokens: Tokens)] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: true)
        where line.contains("\"usage\"") && line.contains("\"assistant\"") {
            guard let l = try? decoder.decode(UsageLine.self, from: Data(line.utf8)),
                  l.type == "assistant", let u = l.message?.usage,
                  let stamp = l.timestamp, let date = iso.date(from: stamp) else { continue }
            let tokens = Tokens(input: u.input_tokens ?? 0, output: u.output_tokens ?? 0,
                                cacheRead: u.cache_read_input_tokens ?? 0,
                                cacheWrite: u.cache_creation_input_tokens ?? 0)
            out.append((l.message?.id ?? stamp, date, tokens))
        }
        return out
    }

    /// True when the start of a file looks like a `claude -p --output-format json` result.
    static func looksLikeClaudeResult(_ head: Data) -> Bool {
        let compact = String(decoding: head, as: UTF8.self).filter { !$0.isWhitespace }
        return compact.hasPrefix("{") && compact.contains("\"type\":\"result\"")
    }

    static func auth(_ data: Data) -> AuthStatus? { try? JSONDecoder().decode(AuthStatus.self, from: data) }

    /// Normalises a workspace/cwd path for local file checks (never shown or logged).
    static func cleanLocalPath(_ raw: String) -> String? {
        var clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.hasPrefix("file://") {
            clean = String(clean.dropFirst("file://".count))
            clean = clean.removingPercentEncoding ?? clean
        }
        while clean.count > 1 && clean.hasSuffix("/") { clean.removeLast() }
        guard !clean.isEmpty, clean != "/" else { return nil }
        return clean
    }

    /// Last workspace path mentioned in an agy log tail, for optional local Project Toolkit checks only.
    static func lastWorkspacePath(inAgyLog text: String, truncated: Bool) -> String? {
        var found: String?
        for sub in lines(text, dropFirst: truncated) {
            let line = String(sub)
            if let m = workspacePathRE.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
               let r = Range(m.range(at: 1), in: line),
               let clean = cleanLocalPath(String(line[r])) {
                found = clean
            }
        }
        return found
    }

    /// Last cwd mentioned in a Claude transcript tail, for optional local Project Toolkit checks only.
    static func lastCwdPath(inTranscript text: String, truncated: Bool) -> String? {
        struct CwdLine: Decodable { var cwd: String? }
        let decoder = JSONDecoder()
        var found: String?
        for line in lines(text, dropFirst: truncated) where line.contains("\"cwd\"") {
            if let l = try? decoder.decode(CwdLine.self, from: Data(line.utf8)),
               let cwd = l.cwd, let clean = cleanLocalPath(cwd) {
                found = clean
            }
        }
        return found
    }

    /// Parses a Markdown AI-TODO / TODO file used with Project Toolkit.
    /// Keeps open (`- [ ]`) and claimed (`- [~]`) items (capped at 50), counts done (`- [x]`),
    /// and masks any email addresses.
    static func todoList(
        _ text: String,
        id: String,
        name: String,
        projectKey: String? = nil,
        modified: Date = Date()
    ) -> TodoList {
        var section = ""
        var items: [TodoItem] = []
        var doneCount = 0

        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("## ") && !trimmed.hasPrefix("###") {
                section = oneLine(maskEmails(String(trimmed.dropFirst(3))), max: 40)
                continue
            }
            guard trimmed.count >= 6 else { continue }
            let chars = Array(trimmed)
            guard (chars[0] == "-" || chars[0] == "*"),
                  chars[1] == " ", chars[2] == "[", chars[4] == "]", chars[5] == " " else { continue }
            let status: TodoStatus
            switch chars[3] {
            case " ": status = .open
            case "~": status = .claimed
            case "x", "X": status = .done
            default: continue
            }
            if status == .done {
                doneCount += 1
                continue
            }
            guard items.count < 50 else { continue }
            let body = String(chars[6...]).trimmingCharacters(in: .whitespaces)
            guard !body.isEmpty else { continue }

            var rawTitle = body
            var owner: String?
            if status == .claimed, body.hasSuffix(")"), let openIdx = body.range(of: " (", options: .backwards) {
                let inside = String(body[openIdx.upperBound..<body.index(before: body.endIndex)])
                    .trimmingCharacters(in: .whitespaces)
                if !inside.isEmpty && inside.count <= 40 {
                    owner = oneLine(maskEmails(inside), max: 40)
                    rawTitle = String(body[..<openIdx.lowerBound]).trimmingCharacters(in: .whitespaces)
                }
            }
            let title = oneLine(maskEmails(rawTitle), max: 120)
            guard !title.isEmpty else { continue }
            items.append(TodoItem(id: "\(id)-\(items.count)", section: section, status: status, title: title, owner: owner))
        }
        return TodoList(id: id, name: oneLine(name, max: 40), projectKey: projectKey, modified: modified, items: items, doneCount: doneCount)
    }
}

enum Fmt {
    private static func formatter(_ f: String) -> DateFormatter {
        let d = DateFormatter()
        d.dateFormat = f
        return d
    }
    private static let timeOnly = formatter("HH:mm:ss")
    private static let dayTime = formatter("MMM d HH:mm")
    private static let hourMinute = formatter("HH:mm")

    /// A quota reset time, which may be days ahead.
    static func reset(_ d: Date) -> String {
        (Calendar.current.isDateInToday(d) ? hourMinute : dayTime).string(from: d)
    }

    static func time(_ d: Date?) -> String {
        guard let d else { return notAvailable }
        return (Calendar.current.isDateInToday(d) ? timeOnly : dayTime).string(from: d)
    }

    /// A short age such as "2m ago". A time slightly in the future counts as now.
    static func ago(_ d: Date, now: Date) -> String {
        let s = now.timeIntervalSince(d)
        guard s.isFinite, s >= 5, s < 1e11 else { return "just now" }
        let n = Int(s)
        if n < 60 { return "\(n)s ago" }
        if n < 3600 { return "\(n / 60)m ago" }
        return n < 86400 ? "\(n / 3600)h ago" : "\(n / 86400)d ago"
    }

    static func duration(_ s: Double?) -> String {
        guard let s, s.isFinite, s >= 0, s < 1e9 else { return notAvailable }
        if s < 60 { return String(format: "%.1fs", s) }
        let n = Int(s)
        return n < 3600 ? String(format: "%dm %02ds", n / 60, n % 60)
                        : String(format: "%dh %02dm", n / 3600, n % 3600 / 60)
    }

    /// Compact duration for warnings such as "6m" or "1h 12m".
    static func shortMinutes(_ s: Double) -> String {
        guard s.isFinite, s >= 60, s < 1e9 else { return "<1m" }
        let m = Int(s / 60)
        return m < 60 ? "\(m)m" : "\(m / 60)h \(m % 60)m"
    }

    static func count(_ n: Int?) -> String {
        guard let n else { return notAvailable }
        if n < 1000 { return String(n) }
        return n < 1_000_000 ? String(format: "%.1fK", Double(n) / 1e3) : String(format: "%.2fM", Double(n) / 1e6)
    }

    /// A money balance, always to the cent.
    static func dollars(_ d: Double) -> String { String(format: "$%.2f", d) }

    static func cost(_ c: Double?) -> String {
        guard let c, c.isFinite else { return notAvailable }
        return String(format: c >= 1 || c == 0 ? "$%.2f" : "$%.4f", c)
    }
}
