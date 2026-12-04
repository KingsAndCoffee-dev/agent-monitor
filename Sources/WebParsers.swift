import Foundation

// Pure parsers for the visible text of the signed-in usage pages. Only the
// fields below are ever taken from a page. No web, file, or UI access here.

struct UsageLimit: Equatable {
    var group: String?          // Antigravity model group
    var name: String
    var percent: Double
    var isRemaining: Bool       // false: percent used
    var reset: String?

    var percentText: String {
        let n = percent == percent.rounded() ? String(Int(percent)) : String(format: "%.1f", percent)
        return "\(n)% \(isRemaining ? "remaining" : "used")"
    }
    var usedFraction: Double { min(max((isRemaining ? 100 - percent : percent) / 100, 0), 1) }
}

struct WebUsage: Equatable {
    var plan: String?
    var limits: [UsageLimit] = []
    var spend: String?          // extra usage or money spent
    var credits: String?        // AI credit balance
    var model: String?

    /// The one limit Simple view shows: a used-up one if there is any, else the
    /// fullest short window (session or 5h), else the fullest of all.
    var headline: UsageLimit? {
        func fullest(_ list: [UsageLimit]) -> UsageLimit? { list.max { $0.usedFraction < $1.usedFraction } }
        return fullest(limits.filter { $0.usedFraction >= 1 })
            ?? fullest(limits.filter { $0.name == "Current session" || $0.name == "5h limit" })
            ?? fullest(limits)
    }
}

enum WebParse: Equatable {
    case usage(WebUsage)
    case notSignedIn
    case failed(String)         // a fixed short reason, never page content
}

enum WebParsers {
    // MARK: Helpers

    private static func lines(_ text: String) -> [String] {
        String(text.prefix(60_000))
            .replacingOccurrences(of: "\u{00a0}", with: " ")
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// Capture groups of the first case-insensitive match ("" for an absent group).
    private static func match(_ pattern: String, _ s: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return (0..<m.numberOfRanges).map { i in Range(m.range(at: i), in: s).map { String(s[$0]) } ?? "" }
    }

    private static func percent(_ s: String) -> Double? {
        guard let d = Double(s), d >= 0, d <= 100 else { return nil }
        return d
    }

    /// Only date and time words are accepted, so arbitrary page text cannot get through.
    private static let resetRE = "\\b(?:resets|refreshes)\\b:?\\s*("
        + "(?:(?:in|on|at|every|next|today|tomorrow|and|a\\.?m\\.?|p\\.?m\\.?"
        + "|(?:mon|tue|wed|thu|fri|sat|sun)(?:day|sday|nesday|rsday|urday)?"
        + "|(?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]{0,6}"
        + "|d|days?|h|hr|hrs|hours?|m|min|mins|minutes?|s|sec|secs|seconds?"
        + "|UTC|GMT|[0-9]{1,4}(?:st|nd|rd|th|d|h|m|s)?)(?![a-z])[\\s,:/+\\-]*)+)"

    private static func reset(_ s: String) -> String? {
        guard let g = match(resetRE, s) else { return nil }
        let value = g[1].trimmingCharacters(in: CharacterSet(charactersIn: " ,:/+-"))
        return value.isEmpty ? nil : String(value.prefix(40))
    }

    private static let money = "([$€£]\\s?[0-9][0-9,]*(?:\\.[0-9]{1,2})?)"

    private static func isChallenge(_ lower: String) -> Bool {
        ["verify you are human", "verifying you are human", "just a moment", "checking your browser"]
            .contains { lower.contains($0) }
    }

    // MARK: Claude (claude.ai/settings/usage)

    static func claude(_ text: String) -> WebParse {
        let all = lines(text)
        var usage = WebUsage()
        var label: String?              // row the next percentage belongs to
        var pendingReset: String?
        var inExtra = false
        var inWeekly = false
        var lastWasPercent = false
        var spent: String?, limit: String?, extraPercent: Double?

        for (i, line) in all.enumerated() {
            let lower = line.lowercased()
            if usage.plan == nil,
               let g = match("^(?:claude )?(free|pro|max(?: \\(?(?:5|20)x\\)?)?|team|enterprise)(?: plan)?$", line),
               // A bare word is only a plan name next to the usage heading.
               lower.hasSuffix("plan") || lower.hasPrefix("max")
                || (i > 0 && match("^(plan usage limits|your plan|current plan)$", all[i - 1]) != nil) {
                usage.plan = g[1].prefix(1).uppercased() + g[1].dropFirst()
            }
            if match("^(extra usage|usage credits)$", line) != nil {
                inExtra = true; inWeekly = false; label = nil; pendingReset = nil; lastWasPercent = false
                continue
            }
            if match("^weekly limits?$", line) != nil {
                inWeekly = true; inExtra = false; label = nil; pendingReset = nil; lastWasPercent = false
                continue
            }
            if match("^current session$", line) != nil {
                label = "Current session"; inExtra = false; inWeekly = false
                pendingReset = nil; lastWasPercent = false
                continue
            }
            if !inExtra, let g = match("^(all models|(?:claude )?(?:opus|sonnet|haiku|fable)(?: [0-9.]+)?(?: only)?)$", line) {
                label = "Weekly, " + g[1].prefix(1).lowercased() + g[1].dropFirst()
                pendingReset = nil; lastWasPercent = false
                continue
            }
            if inExtra {
                if let g = match(money + "\\s*(?:spent|used)", line) { spent = g[1] }
                if let g = match(money + "\\s*(?:monthly )?(?:spend )?limit", line) { limit = g[1] }
                if let g = match("^" + money + "$", line), i + 1 < all.count,
                   match("spend(?:ing)? limit", all[i + 1]) != nil { limit = g[1] }
            }
            if let g = match("([0-9]{1,3}(?:\\.[0-9]+)?)\\s*%\\s*used", line), let p = percent(g[1]) {
                if inExtra {
                    extraPercent = p
                } else if let name = label ?? (inWeekly ? "Weekly limit" : nil) {
                    usage.limits.append(UsageLimit(name: name, percent: p, isRemaining: false,
                                                   reset: reset(line) ?? pendingReset))
                    lastWasPercent = true
                }
                label = nil; pendingReset = nil
                continue
            }
            if let r = reset(line) {
                // The reset line can sit above or below its percentage.
                if label != nil {
                    pendingReset = r
                } else if lastWasPercent, !inExtra, let last = usage.limits.indices.last,
                          usage.limits[last].reset == nil {
                    usage.limits[last].reset = r
                } else {
                    pendingReset = r
                }
            }
            lastWasPercent = false
        }

        var parts: [String] = []
        if let spent { parts.append(spent + " spent") }
        if let limit { parts.append("limit " + limit) }
        if let extraPercent {
            parts.append(UsageLimit(name: "", percent: extraPercent, isRemaining: false).percentText)
        }
        if !parts.isEmpty { usage.spend = parts.joined(separator: ", ") }

        if !usage.limits.isEmpty { return .usage(usage) }
        let lower = text.prefix(20_000).lowercased()
        if isChallenge(lower) { return .failed("blocked by a browser verification check") }
        if ["continue with google", "continue with email", "log in to claude", "sign in to claude"]
            .contains(where: { lower.contains($0) }) { return .notSignedIn }
        return .failed("no usage limits found on the page")
    }

    // MARK: Antigravity (Models & Usage wording)

    static func antigravity(_ text: String) -> WebParse {
        let all = lines(text)
        var usage = WebUsage()
        var group: String?
        var open: (name: String, age: Int, reset: String?)?
        var lastRow: (index: Int, age: Int)?

        let window = "^(weekly limit|5h limit|5-hour limit|five[ -]hour limit)(?: remaining)?\\b(.*)$"

        for (i, line) in all.enumerated() {
            if let g = match("^(gemini(?: models)?|claude (?:and|&) gpt(?: models)?)$", line) {
                group = g[1].lowercased().hasPrefix("gemini") ? "Gemini models" : "Claude and GPT models"
                open = nil; lastRow = nil
                continue
            }
            if usage.plan == nil {
                if let g = match("^(?:(?:your |current )?plan\\s*:\\s*)?(google ai (?:pro|ultra|plus)(?: \\(?[0-9]+x\\)?)?)(?: plan)?$", line) {
                    usage.plan = g[1]
                } else if let g = match("^(?:(?:your|current) )?plan\\s*:\\s*(free|pro|ultra|plus|individual|team|enterprise)$", line) {
                    usage.plan = g[1]
                } else if i > 0, match("^(?:your|current) plan$|^plan$", all[i - 1]) != nil,
                          let g = match("^(free|pro|ultra|plus|individual|team|enterprise)$", line) {
                    usage.plan = g[1]
                }
            }
            if usage.model == nil,
               let g = match("^(?:current |selected )?model\\s*:\\s*((?:gemini|claude|gpt)[a-z0-9 .\\-()]{0,40})$", line) {
                usage.model = g[1]
            }
            if let g = match("\\bAI credits\\s*:\\s*([0-9][0-9,]*)", line)
                ?? match("^([0-9][0-9,]*) AI credits (?:remaining|available|left)$", line) {
                usage.credits = g[1]
            }
            if let g = match(money + "\\s*spent", line) { usage.spend = g[1] + " spent" }

            var rest = line
            if let g = match(window, line) {
                let name = g[1].lowercased().hasPrefix("weekly") ? "Weekly limit" : "5h limit"
                open = (name, 0, nil)
                lastRow = nil
                rest = g[2]
            }
            if var row = open {
                if let r = reset(rest) { row.reset = r }
                if let g = match("([0-9]{1,3}(?:\\.[0-9]+)?)\\s*%\\s*(used|remaining|left)?", rest),
                   let p = percent(g[1]) {
                    usage.limits.append(UsageLimit(group: group, name: row.name, percent: p,
                                                   isRemaining: g[2].lowercased() != "used", reset: row.reset))
                    lastRow = (usage.limits.count - 1, 0)
                    open = nil
                } else {
                    row.age += 1
                    open = row.age > 4 ? nil : row    // a percentage far below belongs to something else
                }
            } else if var last = lastRow {
                // A reset time, or a "NN% remaining" summary, can follow the bar.
                if let r = reset(rest), usage.limits[last.index].reset == nil { usage.limits[last.index].reset = r }
                last.age += 1
                lastRow = last.age > 3 ? nil : last
            }
        }

        if !usage.limits.isEmpty || usage.credits != nil { return .usage(usage) }
        let lower = text.prefix(20_000).lowercased()
        if isChallenge(lower) { return .failed("blocked by a browser verification check") }
        if lower.contains("sign in") && ["email or phone", "use your google account", "choose an account",
                                         "to continue to"].contains(where: { lower.contains($0) }) {
            return .notSignedIn
        }
        return .failed("no quota data found on the page")
    }
}
