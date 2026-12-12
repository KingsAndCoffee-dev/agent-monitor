import Foundation

/// A tiny local log of account usage, so an AI can read it instead of spending usage asking.
/// A line is added only when a figure changes; the file keeps the newest 200 lines.
struct UsageLog {
    static let shared = UsageLog(directory: URL(fileURLWithPath: NSHomeDirectory() + "/Library/Logs/AgentMonitor"))
    private static let keep = 200
    let file: URL

    init(directory: URL) { file = directory.appendingPathComponent("usage.log") }

    func record(_ provider: String, _ limits: [UsageLimit], at time: Date) {
        let iso = ISO8601DateFormatter()
        var lines = ((try? String(contentsOf: file, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
        var changed = false
        for limit in limits {
            let key = [provider, limit.group, limit.name].compactMap { $0 }.joined(separator: " | ")
            var value = "\(Int((limit.usedFraction * 100).rounded()))% used"
            if let reset = limit.reset { value += ", resets " + iso.string(from: reset) }
            if lines.last(where: { $0.contains("\t\(key)\t") })?.hasSuffix("\t" + value) == true { continue }
            lines.append("\(iso.string(from: time))\t\(key)\t\(value)")
            changed = true
        }
        guard changed else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data((lines.suffix(Self.keep).joined(separator: "\n") + "\n").utf8).write(to: file, options: .atomic)
    }
}
