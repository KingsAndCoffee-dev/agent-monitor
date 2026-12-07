import Foundation

/// Today's Claude Code tokens per session, from every transcript under ~/.claude/projects.
/// Terminal, desktop-app, headless and sandboxed sessions all write there. Each refresh
/// reads only what a transcript gained since the last one. Use from one queue only.
final class TokenLedger {
    /// The most read from one file per refresh, so a big first read is spread out.
    static let chunk = 8_000_000

    private struct Session {
        var offset: UInt64 = 0
        var replies: [String: Tokens] = [:]     // today's, by reply id
    }

    private var sessions: [String: Session] = [:]
    private var day: Date?

    /// Today's tokens by transcript path, for those with any.
    func update(_ files: [FileInfo], now: Date) -> [String: Tokens] {
        let today = Calendar.current.startOfDay(for: now)
        if day != today {
            day = today
            for path in sessions.keys { sessions[path]?.replies = [:] }
        }
        let paths = Set(files.map(\.path))
        sessions = sessions.filter { paths.contains($0.key) }

        var out: [String: Tokens] = [:]
        for f in files {
            var s = sessions[f.path] ?? Session()
            if UInt64(f.size) < s.offset { s = Session() }     // replaced or cut short
            if UInt64(f.size) > s.offset, let data = Files.read(f, from: s.offset, upTo: Self.chunk) {
                if let last = data.lastIndex(of: UInt8(ascii: "\n")) {
                    // Whole lines only; a line still being written is read next time.
                    let lines = data[data.startIndex...last]
                    s.offset += UInt64(lines.count)
                    for r in Parse.replyUsage(String(decoding: lines, as: UTF8.self)) where r.date >= today {
                        s.replies[r.id] = r.tokens
                    }
                } else if data.count >= Self.chunk {
                    s.offset += UInt64(data.count)              // one line longer than a chunk: skip it
                }
            }
            sessions[f.path] = s
            let total = s.replies.values.reduce(Tokens(), +)
            if total.total > 0 { out[f.path] = total }
        }
        return out
    }
}
