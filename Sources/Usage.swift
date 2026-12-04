import Foundation

// Account quota models and the parser for `agy usage --json`. No file, process,
// or UI access here.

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
    private static func closingBrace(_ bytes: [UInt8], from start: Int) -> Int? {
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
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
        let d = n.doubleValue
        return d >= 0 && d <= 1 ? d : nil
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
        guard let s = value as? String else { return nil }
        let f = ISO8601DateFormatter()
        var date = f.date(from: s)
        if date == nil {
            f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            date = f.date(from: s)
        }
        return date.flatMap { $0.timeIntervalSince1970 > 0 ? $0 : nil }
    }
}
