import Foundation

/// Small rotating error log. Callers pass short reasons only: never page content,
/// credentials, cookies, or tokens.
final class ErrorLog {
    static let shared = ErrorLog(directory: URL(fileURLWithPath: NSHomeDirectory() + "/Library/Logs/AgentMonitor"))
    static let didChange = Notification.Name("local.agentmonitor.errorlog")

    let file: URL
    private let old: URL
    private let maxBytes: Int
    private let repeatWindow: TimeInterval
    private let queue = DispatchQueue(label: "agentmonitor.errorlog", qos: .utility)
    private var seen: [String: (written: Date, skipped: Int)] = [:]   // queue only

    private let stamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ssxxx"   // ISO-8601 with the local offset
        return f
    }()

    init(directory: URL, maxBytes: Int = 1_000_000, repeatWindow: TimeInterval = 600) {
        file = directory.appendingPathComponent("errors.log")
        old = directory.appendingPathComponent("errors.log.1")
        self.maxBytes = maxBytes
        self.repeatWindow = repeatWindow
    }

    func log(_ source: String, _ message: String, now: Date = Date()) {
        queue.async {
            let text = Parse.oneLine(message, max: 200)
            let key = source + "\u{0}" + text
            var suffix = ""
            if let hit = self.seen[key] {
                if now.timeIntervalSince(hit.written) < self.repeatWindow {
                    self.seen[key] = (hit.written, hit.skipped + 1)
                    return
                }
                if hit.skipped > 0 { suffix = " (repeated \(hit.skipped) more times)" }
            }
            self.seen[key] = (now, 0)
            self.append("\(self.stamp.string(from: now)) [\(source)] \(text)\(suffix)\n")
        }
    }

    /// The newest entry, ignoring the header.
    func lastLine() -> String? {
        queue.sync {
            guard let h = try? FileHandle(forReadingFrom: file) else { return nil }
            defer { try? h.close() }
            guard let size = try? h.seekToEnd() else { return nil }
            try? h.seek(toOffset: size > 4096 ? size - 4096 : 0)
            guard let data = try? h.readToEnd() else { return nil }
            return String(decoding: data, as: UTF8.self)
                .split(separator: "\n").last { !$0.hasPrefix("#") }.map(String.init)
        }
    }

    /// Creates the file with a header line if it is absent, so it can be opened.
    func ensureExists() {
        queue.sync { createIfAbsent() }
    }

    func clear() {
        queue.sync {
            try? FileManager.default.removeItem(at: file)
            try? FileManager.default.removeItem(at: old)
            seen = [:]
            createIfAbsent()
        }
        notify()
    }

    /// Waits for queued writes (used by the self-test).
    func flush() { queue.sync {} }

    private func createIfAbsent() {
        let fm = FileManager.default
        try? fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard !fm.fileExists(atPath: file.path) else { return }
        fm.createFile(atPath: file.path, contents: Data("# Agent Monitor error log\n".utf8))
    }

    private func append(_ line: String) {
        let fm = FileManager.default
        createIfAbsent()
        let size = (try? fm.attributesOfItem(atPath: file.path))?[.size] as? NSNumber
        if (size?.intValue ?? 0) + line.utf8.count > maxBytes {
            try? fm.removeItem(at: old)
            try? fm.moveItem(at: file, to: old)
            createIfAbsent()
        }
        // A log that cannot be written has nowhere to report that, so give up quietly.
        guard let h = try? FileHandle(forWritingTo: file) else { return }
        defer { try? h.close() }
        _ = try? h.seekToEnd()
        try? h.write(contentsOf: Data(line.utf8))
        notify()
    }

    private func notify() {
        DispatchQueue.main.async { NotificationCenter.default.post(name: Self.didChange, object: nil) }
    }
}
