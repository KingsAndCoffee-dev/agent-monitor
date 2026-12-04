import Foundation

// Pure state behind the menu-bar cup, the Dock ring and the failure alert.
// No file, process, or UI access here.

enum IconState: String {
    case idle, running, done
}

/// Follows which jobs are active from one refresh to the next.
struct JobActivity {
    /// How long "done" shows after the last active job finishes.
    static let doneDuration: TimeInterval = 10

    private var active: Set<String> = []
    private var batch: Set<String> = []     // every job seen active since the app was last not busy
    private var doneUntil: Date?

    /// Ids of running or stuck tasks. Task ids shift as sessions reorder, so key on
    /// the session. Antigravity has one job at a time, and its session id is that of
    /// the last saved result, so the agent alone identifies it.
    static func activeIDs(in snapshot: ProjectsSnapshot) -> Set<String> {
        Set(snapshot.projects.flatMap(\.tasks).filter { $0.isRunning || $0.isStuck }.map { task in
            task.agent == .antigravity ? "agy" : "claude-" + (task.sessionID ?? task.id)
        })
    }

    /// True when this update is the one where the last active job finished.
    mutating func update(active next: Set<String>, now: Date) -> Bool {
        let wasBusy = !active.isEmpty
        active = next
        if next.isEmpty {
            if wasBusy { doneUntil = now.addingTimeInterval(Self.doneDuration) }
            return wasBusy
        }
        if !wasBusy { batch = [] }
        batch.formUnion(next)
        doneUntil = nil
        return false
    }

    func iconState(now: Date) -> IconState {
        if !active.isEmpty { return .running }
        if let doneUntil, now < doneUntil { return .done }
        return .idle
    }

    /// No agent reports progress, so this counts whole jobs: those finished out of
    /// all seen in this busy stretch. It is not progress within a job, and a single
    /// job stays at 0 until it finishes. 1 while "done" shows; nil when idle.
    func dockFraction(now: Date) -> Double? {
        switch iconState(now: now) {
        case .idle: return nil
        case .done: return 1
        case .running: return Double(batch.subtracting(active).count) / Double(batch.count)
        }
    }
}

/// A saved result of one headless job.
struct JobOutcome: Equatable {
    let id: String
    let agent: Provider
    let failed: Bool
    let finished: Date
}

/// Reports each job's change to failed once, however often the files are re-read.
struct FailureTracker {
    /// Results saved before this (usually the app's launch) are old news.
    let since: Date
    private var latest: [String: JobOutcome] = [:]

    init(since: Date) { self.since = since }

    static func outcomes(agy: AgyFiles, claude: ClaudeFiles) -> [JobOutcome] {
        func outcome(_ agent: Provider, _ id: String?, _ failed: Bool, _ finished: Date) -> JobOutcome {
            JobOutcome(id: "\(agent.rawValue)-\(id ?? String(finished.timeIntervalSince1970))",
                       agent: agent, failed: failed, finished: finished)
        }
        let agyOutcomes = agy.run.map { [outcome(.antigravity, $0.id, $0.isError, $0.modified)] } ?? []
        return agyOutcomes + claude.runs.map { outcome(.claude, $0.id, $0.isError, $0.modified) }
    }

    mutating func newFailures(in outcomes: [JobOutcome]) -> [JobOutcome] {
        var found: [JobOutcome] = []
        // Oldest first, and never going back: one session can have several result files.
        for next in outcomes.sorted(by: { $0.finished < $1.finished }) {
            let previous = latest[next.id]
            if let previous, next.finished <= previous.finished { continue }
            latest[next.id] = next
            if next.failed && previous?.failed != true && next.finished > since { found.append(next) }
        }
        return found
    }
}
