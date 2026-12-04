import Foundation

/// The one-line "latest activity" of each agent in Simple view. Pure: it only
/// words what the detailed tabs already show.
enum RecentActivity {
    static let none = "No recent activity"

    static func line(agy a: AgyFiles, now: Date) -> String? {
        func at(_ date: Date?, _ text: String) -> String {
            date.map { "\(Fmt.ago($0, now: now)) · \(text)" } ?? text
        }
        // The saved run is an older one while a run is active, so it is left out.
        if a.running { return at(a.logModified, "Current run") }
        if let run = a.run {
            var text = run.isError ? "Error" : (run.status ?? "Last run")
            if let note = run.note, !note.isEmpty { text += " — " + Parse.maskEmails(note) }
            return at(run.modified, text)
        }
        if let date = a.logModified { return at(date, "Last run") }
        // The daemon log line is kept without a time of its own.
        return a.daemonLine.map { "Daemon log — " + Parse.maskEmails($0) }
    }

    static func line(claude c: ClaudeFiles, now: Date) -> String? {
        func join(_ date: Date, _ what: String, _ model: String?) -> String {
            [Fmt.ago(date, now: now), what, model].compactMap { $0 }.joined(separator: " · ")
        }
        if c.useSession, let s = c.transcripts.first {
            return join(s.lastActivity ?? s.modified, c.running ? "Current session" : "Last session", s.model)
        }
        guard let run = c.runs.first else { return nil }
        return join(run.modified, run.isError ? "Error" : run.status,
                    run.models.isEmpty ? nil : run.models.joined(separator: ", "))
    }
}
