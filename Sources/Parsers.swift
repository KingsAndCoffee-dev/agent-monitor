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
    var started: Date? { duration.map { modified.addingTimeInterval(-$0) } }
}

struct AgyLog: Equatable {
    var runStart: Date?
    var ended = false
    var model: String?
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
    var started: Date? { duration.map { modified.addingTimeInterval(-$0) } }
}

struct Transcript: Equatable {
    var id = ""
    var modified = Date.distantPast
    var started: Date?      // nil when only the tail of the file was read
    var lastActivity: Date?
    var model: String?
    var tokens: Tokens?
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

let notAvailable = "Not available"

enum Parse {
    // MARK: Text helpers

    private static let emailRE = try! NSRegularExpression(
        pattern: "[^\\s<>\"'(),;:=]+(?:@|%40)[^\\s<>\"'(),;:]+", options: [.caseInsensitive])
    private static let glogRE = try! NSRegularExpression(
        pattern: "^[IWEF](\\d{2})(\\d{2}) (\\d{2}):(\\d{2}):(\\d{2})\\.\\d+\\s+(\\d+)\\s")
    private static let modelRE = try! NSRegularExpression(pattern: "gemini-[\\w.-]+", options: [.caseInsensitive])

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
        return AgyRun(
            id: shortID(string(o["conversation_id"])),
            status: status.map { oneLine($0, max: 24) },
            finishedReason: string(o["finished_reason"]).map { oneLine($0, max: 40) },
            duration: double(o["duration_seconds"]),
            turns: int(o["num_turns"]),
            totalTokens: int(usage?["total_tokens"]),
            note: (error ?? string(o["response"])).map { oneLine($0) },
            isError: error != nil || upper.contains("ERROR") || upper.contains("FAIL"),
            modified: modified)
    }

    /// The number after the timestamp is the process id, so a change marks a new run.
    static func agyLog(_ text: String, truncated: Bool, now: Date = Date()) -> AgyLog {
        var log = AgyLog()
        var pid: String?
        for sub in lines(text, dropFirst: truncated) {
            let line = String(sub)
            let range = NSRange(line.startIndex..., in: line)
            if let m = glogRE.firstMatch(in: line, range: range) {
                let g = (1...6).map { i in Range(m.range(at: i), in: line).map { String(line[$0]) } ?? "" }
                if g[5] != pid {
                    let knownStart = pid != nil || !truncated
                    log = AgyLog(runStart: knownStart ? glogDate(g, now: now) : nil)
                    pid = g[5]
                }
            }
            if line.contains("Language server shutting down") { log.ended = true }
            // Skip "LLM Monitor ... (model: gemini-...)" lines; those are safety
            // monitors, not the agent model. Prefer a bare gemini-* mention.
            if !line.contains("LLM Monitor"), let m = modelRE.firstMatch(in: line, range: range),
               let r = Range(m.range, in: line) {
                log.model = String(line[r]).trimmingCharacters(in: CharacterSet(charactersIn: ".-_"))
            }
        }
        return log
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
            modified: modified)
    }

    /// Metadata-only shape: message content has no field here, so it is never kept.
    private struct TranscriptLine: Decodable {
        struct Usage: Decodable, Equatable {
            var input_tokens: Int?
            var output_tokens: Int?
            var cache_read_input_tokens: Int?
            var cache_creation_input_tokens: Int?
        }
        struct Message: Decodable { var model: String?; var usage: Usage? }
        var timestamp: String?
        var type: String?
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
        let decoder = JSONDecoder()
        for line in lines(text, dropFirst: truncated) {
            guard let l = try? decoder.decode(TranscriptLine.self, from: Data(line.utf8)) else { continue }
            if let d = l.timestamp.flatMap({ iso.date(from: $0) }) {
                if t.started == nil && !truncated { t.started = d }
                t.lastActivity = d
            }
            guard l.type == "assistant", let m = l.message else { continue }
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
        }
        return t
    }

    static func auth(_ data: Data) -> AuthStatus? { try? JSONDecoder().decode(AuthStatus.self, from: data) }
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

    static func count(_ n: Int?) -> String {
        guard let n else { return notAvailable }
        if n < 1000 { return String(n) }
        return n < 1_000_000 ? String(format: "%.1fK", Double(n) / 1e3) : String(format: "%.2fM", Double(n) / 1e6)
    }

    static func cost(_ c: Double?) -> String {
        guard let c, c.isFinite else { return notAvailable }
        return String(format: c >= 1 || c == 0 ? "$%.2f" : "$%.4f", c)
    }
}
