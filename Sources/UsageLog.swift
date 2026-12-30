import Foundation

/// A tiny local log of account usage, so an AI can read it instead of spending usage asking.
/// A line is added only when a figure changes; the file keeps the newest 200 lines.
struct UsageLog {
    static let shared = UsageLog(directory: URL(fileURLWithPath: NSHomeDirectory() + "/Library/Logs/AgentMonitor"))
    private static let keep = 200
    let directory: URL
    let file: URL

    init(directory: URL) {
        self.directory = directory
        self.file = directory.appendingPathComponent("usage.log")
    }

    func eventsFile(for time: Date) -> URL {
        let fmt = DateFormatter()
        fmt.calendar = Calendar(identifier: .gregorian)
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = TimeZone(secondsFromGMT: 0)
        fmt.dateFormat = "yyyy-MM-dd"
        return directory.appendingPathComponent("events-\(fmt.string(from: time)).jsonl")
    }

    func record(_ provider: String, _ limits: [UsageLimit], at time: Date) {
        let iso = ISO8601DateFormatter()
        var lines = ((try? String(contentsOf: file, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
        var changed = false
        var jsonlLines: [String] = []
        for limit in limits {
            let key = [provider, limit.group, limit.name].compactMap { $0 }.joined(separator: " | ")
            let usedPct = Int((limit.usedFraction * 100).rounded())
            var value = "\(usedPct)% used"
            let resetStr = limit.reset.map { iso.string(from: $0) }
            if let r = resetStr { value += ", resets " + r }
            if lines.last(where: { $0.contains("\t\(key)\t") })?.hasSuffix("\t" + value) == true { continue }
            lines.append("\(iso.string(from: time))\t\(key)\t\(value)")
            var obj: [String: Any] = [
                "ts": iso.string(from: time),
                "kind": "usage",
                "provider": provider,
                "name": limit.name,
                "used_pct": usedPct,
            ]
            if let g = limit.group { obj["group"] = g }
            if let r = resetStr { obj["reset"] = r }
            if let data = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]),
               let line = String(data: data, encoding: .utf8) {
                jsonlLines.append(line)
            }
            changed = true
        }
        guard changed else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? Data((lines.suffix(Self.keep).joined(separator: "\n") + "\n").utf8).write(to: file, options: .atomic)
        appendJSONL(jsonlLines, at: time)
    }

    func recordEvent(kind: String, provider: String, detail: String, repo: String? = nil, at time: Date = Date()) {
        let iso = ISO8601DateFormatter()
        var obj: [String: Any] = [
            "ts": iso.string(from: time),
            "kind": kind,
            "provider": provider,
            "detail": detail,
        ]
        if let repo = repo, !repo.isEmpty { obj["repo"] = repo }
        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]),
              let line = String(data: data, encoding: .utf8) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        appendJSONL([line], at: time)
    }

    private func appendJSONL(_ lines: [String], at time: Date) {
        guard !lines.isEmpty else { return }
        let target = eventsFile(for: time)
        let payload = Data((lines.joined(separator: "\n") + "\n").utf8)
        if FileManager.default.fileExists(atPath: target.path),
           let handle = try? FileHandle(forWritingTo: target) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: payload)
        } else {
            try? payload.write(to: target, options: .atomic)
        }
    }
}
