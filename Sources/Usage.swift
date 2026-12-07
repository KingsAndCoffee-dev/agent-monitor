import Foundation

// Account quota models and the parsers for `agy usage --json` and the local Grok
// usage files. No file, process, or UI access here.

struct UsageLimit: Equatable {
    var group: String?          // Antigravity model group
    var name: String
    var percent: Double
    var isRemaining: Bool       // false: percent used
    var reset: Date?

    var percentText: String {
        let p = (percent * 10).rounded() / 10
        let n = p == p.rounded() ? String(Int(p)) : String(format: "%.1f", p)
        return "\(n)% \(isRemaining ? "remaining" : "used")"
    }
    var usedFraction: Double { min(max((isRemaining ? 100 - percent : percent) / 100, 0), 1) }
}

struct QuotaUsage: Equatable {
    var limits: [UsageLimit] = []

    /// The one limit Simple view shows: a used-up one if there is any, else the
    /// fullest 5h limit, else the fullest of all.
    var headline: UsageLimit? {
        func fullest(_ list: [UsageLimit]) -> UsageLimit? { list.max { $0.usedFraction < $1.usedFraction } }
        return fullest(limits.filter { $0.usedFraction >= 1 })
            ?? fullest(limits.filter { $0.name == "5h limit" })
            ?? fullest(limits)
    }
}

enum UsageResult: Equatable {
    case usage(QuotaUsage)
    case notSignedIn
    case failed(String)         // a fixed short reason, never command output
}

/// Takes only `status` and `command.data.groups`, from the JSON object in the
/// output even if other text surrounds it. The wrapper's own `usage`
/// token counters describe the command, not the account, and are ignored.
enum AgyUsage {
    private static let signedOutPhrases = [
        "not signed in", "not logged in", "not authenticated", "unauthenticated",
        "authentication required", "login required", "sign-in required",
        "please sign in", "please log in", "please login", "invalid_grant",
    ]

    /// `errors` is the command's standard error. It and the wrapper's `error`
    /// field are searched only to recognise a signed-out failure, never kept.
    static func parse(_ output: Data, errors: Data = Data(), exit: Int32 = 0) -> UsageResult {
        let object = wrapper(output)
        let status = (object?["status"] as? String)?.uppercased()
        if status == "SUCCESS" {
            let data = (object?["command"] as? [String: Any])?["data"] as? [String: Any]
            let limits = limits(data?["groups"])
            return limits.isEmpty ? .failed("no quota data in the output") : .usage(QuotaUsage(limits: limits))
        }

        // Without JSON, the whole output may be a plain-text message.
        var text = String(decoding: errors, as: UTF8.self)
        if let object {
            if let error = object["error"] { text += " " + String(describing: error) }
        } else {
            text += " " + String(decoding: output, as: UTF8.self)
        }
        let lower = text.lowercased()
        if signedOutPhrases.contains(where: { lower.contains($0) }) { return .notSignedIn }

        if status != nil { return .failed("the command reported failure (exit \(exit))") }
        return .failed("output could not be parsed (exit \(exit))")
    }

    /// The whole output, or else the first `{…}` in it that is JSON with a `status`.
    private static func wrapper(_ output: Data) -> [String: Any]? {
        func object(_ data: Data) -> [String: Any]? {
            (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        }
        if let whole = object(output) { return whole }
        let bytes = [UInt8](output)
        // Capped, so output full of braces stays cheap.
        for start in bytes.indices.filter({ bytes[$0] == UInt8(ascii: "{") }).prefix(200) {
            guard let end = closingBrace(bytes, from: start),
                  let found = object(Data(bytes[start...end])), found["status"] is String else { continue }
            return found
        }
        return nil
    }

    /// Braces inside JSON strings do not count.
    static func closingBrace(_ bytes: [UInt8], from start: Int) -> Int? {
        var depth = 0, inString = false, escaped = false
        for i in start..<bytes.count {
            let c = bytes[i]
            if inString {
                if escaped { escaped = false }
                else if c == UInt8(ascii: "\\") { escaped = true }
                else if c == UInt8(ascii: "\"") { inString = false }
            } else if c == UInt8(ascii: "\"") {
                inString = true
            } else if c == UInt8(ascii: "{") {
                depth += 1
            } else if c == UInt8(ascii: "}") {
                depth -= 1
                if depth == 0 { return i }
            }
        }
        return nil
    }

    private static func limits(_ groups: Any?) -> [UsageLimit] {
        var out: [UsageLimit] = []
        for group in groups as? [[String: Any]] ?? [] {
            let groupName = (group["name"] as? String).map { Parse.oneLine($0, max: 40) }
            for bucket in group["buckets"] as? [[String: Any]] ?? [] {
                // A bucket without a usable fraction is left out, not shown as zero.
                guard let fraction = fraction(bucket["remaining_fraction"]),
                      let name = name(bucket) else { continue }
                out.append(UsageLimit(group: groupName, name: name, percent: fraction * 100,
                                      isRemaining: true, reset: resetDate(bucket["reset_time"])))
            }
        }
        return out
    }

    private static func fraction(_ value: Any?) -> Double? {
        jsonNumber(value).flatMap { $0 >= 0 && $0 <= 1 ? $0 : nil }
    }

    /// The reported names end in "Remaining", which the percentage already says.
    private static func name(_ bucket: [String: Any]) -> String? {
        switch bucket["window"] as? String {
        case "weekly": return "Weekly limit"
        case "5h": return "5h limit"
        default:
            guard let name = bucket["name"] as? String, !name.isEmpty else { return nil }
            return Parse.oneLine(name.replacingOccurrences(of: " Remaining", with: ""), max: 40)
        }
    }

    /// The Unix epoch means "no reset time".
    private static func resetDate(_ value: Any?) -> Date? {
        isoDate(value).flatMap { $0.timeIntervalSince1970 > 0 ? $0 : nil }
    }
}

/// A finite JSON number. Booleans are not numbers.
private func jsonNumber(_ value: Any?) -> Double? {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
          n.doubleValue.isFinite else { return nil }
    return n.doubleValue
}

/// ISO 8601 with or without fractional seconds, with `Z` or a numeric offset.
private func isoDate(_ value: Any?) -> Date? {
    guard let s = value as? String else { return nil }
    let f = ISO8601DateFormatter()
    if let date = f.date(from: s) { return date }
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return f.date(from: s)
}

// MARK: Grok

struct GrokBot: Equatable {
    var name: String
    var sharePercent: Double    // of Grok Bot usage
}

struct GrokReading: Equatable {
    enum Source: Equatable { case file, cache }

    var source: Source
    var plan: String?
    var percentUsed: Double
    var reset: Date?
    var creditsUsd: Double?
    var updated: Date
    var staleAfter: Date
    var bots: [GrokBot] = []
    var sharedWithOtherApps = false

    var weekly: UsageLimit {
        UsageLimit(name: "Weekly limit", percent: percentUsed, isRemaining: false, reset: reset)
    }
}

/// What reading `grok-usage.json` gave.
enum GrokFileResult: Equatable {
    case missing                // no data yet, not an error
    case reading(GrokReading)
    case failed(String)         // a fixed short reason, never file contents
}

/// Picks between the two sources and keeps the last good values.
struct GrokUsageState: Equatable {
    private(set) var reading: GrokReading?
    private(set) var warning: String?
    private var kept = false                // `reading` is left over from an earlier read
    private var lastFile: GrokReading?

    mutating func apply(_ file: GrokFileResult, cache: GrokReading?, now: Date) {
        warning = nil
        switch file {
        case .missing: lastFile = nil
        case .reading(let new): lastFile = new
        case .failed(let reason): warning = "usage file read failed: " + reason
        }
        let next = Self.choose(file: lastFile, cache: cache, fileFailed: warning != nil, now: now)
        kept = next == nil && reading != nil
        if let next { reading = next }
    }

    func isStale(now: Date) -> Bool {
        guard let reading else { return false }
        return kept || now >= reading.staleAfter || (reading.source == .file && warning != nil)
    }

    /// Where the shown values came from and whether they are stale, for Settings.
    func sourceText(now: Date) -> String {
        guard let reading else { return warning == nil ? "No usage data yet" : "No usage data" }
        let source = reading.source == .file ? "Usage file" : "Grok Bot cache"
        return isStale(now: now) ? source + ", stale" : source
    }

    /// The fresher source wins. The cache has no bots or sharing flag, so those
    /// still come from the file while it is current.
    static func choose(file: GrokReading?, cache: GrokReading?, fileFailed: Bool = false,
                       now: Date) -> GrokReading? {
        guard var cache else { return file }
        guard let file else { return cache }
        guard cache.updated > file.updated else { return file }
        if !fileFailed && now < file.staleAfter {
            cache.bots = file.bots
            cache.sharedWithOtherApps = file.sharedWithOtherApps
        }
        return cache
    }
}

/// Parsers for the two local sources of Grok usage.
enum GrokUsage {
    static let staleAge: TimeInterval = 12 * 3600
    private static let cacheSuffix = ".weekly-usage.cache"

    /// `grok-usage.json`. Nil without a `fetchedAt` and a `percentUsed`.
    static func parseFile(_ data: Data) -> GrokReading? {
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let fetched = isoDate(o["fetchedAt"]),
              let percent = jsonNumber(o["percentUsed"]), percent >= 0 else { return nil }
        let bots = (o["bots"] as? [[String: Any]] ?? []).compactMap { bot -> GrokBot? in
            guard let name = text(bot["name"]), let share = jsonNumber(bot["sharePercent"]),
                  share >= 0, share <= 100 else { return nil }
            return GrokBot(name: name, sharePercent: share)
        }
        return GrokReading(source: .file, plan: text(o["plan"]), percentUsed: percent,
                           reset: isoDate(o["resetAt"]), creditsUsd: jsonNumber(o["creditsLeftUsd"]),
                           updated: fetched, staleAfter: fetched.addingTimeInterval(staleAge),
                           bots: bots, sharedWithOtherApps: o["sharedWithOtherApps"] as? Bool ?? false)
    }

    /// Grok Bot's unofficial weekly-usage cache. Nil if expired or unusable.
    /// `modified` stands in for a missing `readAtMs`.
    static func parseCache(_ data: Data, modified: Date?, now: Date) -> GrokReading? {
        guard let root = object(data),
              let usage = find("percentUsed", in: root),
              let percent = jsonNumber(usage["percentUsed"]), percent >= 0,
              let updated = date(ms: find("readAtMs", in: root)?["readAtMs"]) ?? modified else { return nil }
        let expires = date(ms: find("expiresAtMs", in: root)?["expiresAtMs"])
        if let expires, expires <= now { return nil }
        return GrokReading(source: .cache,
                           plan: text(usage["unifiedPlanName"]) ?? text(usage["grokPlanLabel"]),
                           percentUsed: percent, reset: date(ms: usage["nextResetMs"]),
                           creditsUsd: jsonNumber(usage["prepaidBalanceCents"]).map { $0 / 100 },
                           updated: updated, staleAfter: expires ?? updated.addingTimeInterval(staleAge))
    }

    /// Whether a file in Grok Bot's cache folder is a weekly-usage blob. Its stem
    /// is the base32 of the cache key.
    static func isCacheBlob(_ filename: String) -> Bool {
        let name = filename as NSString
        guard name.pathExtension == "blob", !filename.lowercased().contains("secret"),
              let bytes = base32(name.deletingPathExtension),
              let key = String(data: bytes, encoding: .utf8) else { return false }
        return key.hasSuffix(cacheSuffix) && !key.lowercased().contains("secret")
    }

    /// RFC 4648 base32, in either case, with or without padding.
    static func base32(_ s: String) -> Data? {
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")
        var digits = Substring(s.uppercased())
        while digits.last == "=" { digits.removeLast() }
        var out = Data(), buffer = 0, bits = 0
        for c in digits {
            guard let value = alphabet.firstIndex(of: c) else { return nil }
            buffer = (buffer << 5 | value) & 0xFFF
            bits += 5
            if bits >= 8 {
                bits -= 8
                out.append(UInt8(buffer >> bits & 0xFF))
            }
        }
        return out
    }

    /// The whole blob, or else the JSON object starting at its first `{`.
    private static func object(_ data: Data) -> [String: Any]? {
        func parse(_ d: Data) -> [String: Any]? {
            (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
        }
        if let whole = parse(data) { return whole }
        let bytes = [UInt8](data)
        guard let start = bytes.firstIndex(of: UInt8(ascii: "{")),
              let end = AgyUsage.closingBrace(bytes, from: start) else { return nil }
        return parse(Data(bytes[start...end]))
    }

    /// The shallowest object holding `key`, so slightly different nesting still reads.
    private static func find(_ key: String, in root: [String: Any]) -> [String: Any]? {
        var queue = [root]
        while !queue.isEmpty {
            let next = queue.removeFirst()
            if next[key] != nil { return next }
            queue += next.keys.sorted().compactMap { next[$0] as? [String: Any] }
        }
        return nil
    }

    private static func date(ms value: Any?) -> Date? {
        jsonNumber(value).flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0 / 1000) : nil }
    }

    private static func text(_ value: Any?) -> String? {
        guard let s = value as? String, !s.isEmpty else { return nil }
        return Parse.oneLine(s, max: 40)
    }
}
