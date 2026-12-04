import Foundation

// Pure project grouping, current-task summaries, and stuck / duplicate-work warnings.
// No file, process, or UI access here.

enum WarningSeverity: Equatable {
    case warning
    case danger
}

enum WarningKind: Equatable {
    case stuckNoProgress
    case stuckLooping
    case duplicateRepo
    case duplicateInstall
}

struct ProjectWarning: Equatable, Identifiable {
    let id: String
    let kind: WarningKind
    let severity: WarningSeverity
    let message: String
    let projectKey: String?
    let agents: [Provider]
}

struct ProjectTask: Equatable, Identifiable {
    let id: String
    let agent: Provider
    let sessionID: String?
    let isRunning: Bool
    let isStuck: Bool
    let taskLine: String
    let lastActivity: Date?
    let installTool: String?
}

struct ProjectSummary: Equatable, Identifiable {
    let id: String
    let projectKey: String?
    let name: String
    let isInProgress: Bool
    let tasks: [ProjectTask]
    let warnings: [ProjectWarning]
    let lastActivity: Date?
}

struct ProjectsSnapshot: Equatable {
    let projects: [ProjectSummary]
    let warnings: [ProjectWarning]

    var inProgress: [ProjectSummary] { projects.filter(\.isInProgress) }

    func warnings(for agent: Provider) -> [ProjectWarning] {
        warnings.filter { $0.agents.contains(agent) }
    }
}

enum ProjectMonitor {
    /// No log/transcript progress for 5 minutes while running (or unended / waiting on a tool) -> stuck warning.
    static let stuckThreshold: TimeInterval = 5 * 60
    /// Escalate a stuck warning from warning to danger after 15 minutes with no progress.
    static let stuckDangerThreshold: TimeInterval = 15 * 60
    /// Unended logs or pending tool calls stop flagging as stuck after 30 minutes so abandoned runs expire.
    static let unendedStuckCutoff: TimeInterval = 30 * 60
    /// Matches Store.readClaude's 90-second active transcript window.
    static let claudeActiveWindow: TimeInterval = 90
    /// Two installs in the same repo within 5 minutes (with at least one running) count as duplicate install work.
    static let duplicateInstallWindow: TimeInterval = 5 * 60
    /// Idle projects newer than 24 hours remain listed in detailed Projects view.
    static let recentProjectWindow: TimeInterval = 24 * 60 * 60

    private struct Job {
        let id: String
        let agent: Provider
        let sessionID: String?
        let projectKey: String?
        let projectName: String?
        let isRunning: Bool
        let isStuckNoProgress: Bool
        let stuckDuration: TimeInterval
        let repeatingAction: String?
        let taskLine: String
        let lastActivity: Date?
        let installTool: String?
        let installAt: Date?

        var isActive: Bool { isRunning || isStuckNoProgress }
    }

    static func analyze(
        agy: AgyFiles,
        claude: ClaudeFiles,
        now: Date,
        showAntigravity: Bool = true,
        showClaude: Bool = true
    ) -> ProjectsSnapshot {
        var jobs: [Job] = []
        if showAntigravity, let job = agyJob(agy, now: now) { jobs.append(job) }
        if showClaude { jobs.append(contentsOf: claudeJobs(claude, now: now)) }

        var warnings: [ProjectWarning] = []
        for job in jobs {
            let scope = job.projectKey != nil ? " in \(job.projectName ?? "project")" : ""
            if job.isStuckNoProgress {
                let severity: WarningSeverity = job.stuckDuration >= stuckDangerThreshold ? .danger : .warning
                let age = Fmt.shortMinutes(job.stuckDuration)
                warnings.append(ProjectWarning(
                    id: "stuck-\(job.id)",
                    kind: .stuckNoProgress,
                    severity: severity,
                    message: "\(job.agent.title) stuck (\(age) no progress)\(scope)",
                    projectKey: job.projectKey,
                    agents: [job.agent]))
            }
            if let action = job.repeatingAction {
                warnings.append(ProjectWarning(
                    id: "loop-\(job.id)",
                    kind: .stuckLooping,
                    severity: .warning,
                    message: "\(job.agent.title) looping: \(action)\(scope)",
                    projectKey: job.projectKey,
                    agents: [job.agent]))
            }
        }

        // Group jobs with a known project key together; keep unknown-project jobs per agent.
        var grouped: [String: (key: String?, name: String, jobs: [Job])] = [:]
        var groupOrder: [String] = []
        for job in jobs {
            let groupID = job.projectKey ?? "unknown-\(job.agent.rawValue)"
            let fallbackName = job.projectKey == nil ? "\(job.agent.title) (project unknown)" : "Project"
            let displayName = job.projectName ?? fallbackName
            if var existing = grouped[groupID] {
                if existing.name == fallbackName, let better = job.projectName {
                    existing.name = better
                }
                existing.jobs.append(job)
                grouped[groupID] = existing
            } else {
                grouped[groupID] = (job.projectKey, displayName, [job])
                groupOrder.append(groupID)
            }
        }

        // Detect same-repo concurrent jobs and duplicate dependency installs.
        for groupID in groupOrder {
            guard let group = grouped[groupID], let projectKey = group.key else { continue }
            let projectName = group.name
            let active = group.jobs.filter(\.isActive)
            let installing = group.jobs.filter { job in
                guard job.installTool != nil else { return false }
                if job.isActive { return true }
                guard let at = job.installAt ?? job.lastActivity else { return false }
                return now.timeIntervalSince(at) <= duplicateInstallWindow
            }

            var hasDuplicateInstall = false
            if installing.count >= 2 && installing.contains(where: \.isActive) {
                hasDuplicateInstall = true
                let tools = Set(installing.compactMap(\.installTool))
                let msg: String
                if tools.count == 1, let onlyTool = tools.first {
                    msg = "Duplicate \(onlyTool) install in \(projectName)"
                } else {
                    msg = "Duplicate dependency install in \(projectName)"
                }
                let agents = orderedAgents(from: installing)
                warnings.append(ProjectWarning(
                    id: "dup-install-\(projectKey)",
                    kind: .duplicateInstall,
                    severity: .danger,
                    message: msg,
                    projectKey: projectKey,
                    agents: agents))
            }

            // Skip repeating a generic same-repo warning if duplicate-install already explains all active jobs.
            if active.count >= 2 && !(hasDuplicateInstall && active.count == installing.filter(\.isActive).count) {
                let agents = orderedAgents(from: active)
                let msg: String
                if agents.contains(.antigravity) && agents.contains(.claude) {
                    msg = "Antigravity & Claude both running in \(projectName)"
                } else if agents == [.claude] {
                    msg = "\(active.count) Claude sessions running in \(projectName)"
                } else {
                    msg = "\(active.count) jobs running in \(projectName)"
                }
                warnings.append(ProjectWarning(
                    id: "dup-repo-\(projectKey)",
                    kind: .duplicateRepo,
                    severity: .warning,
                    message: msg,
                    projectKey: projectKey,
                    agents: agents))
            }
        }

        let sortedWarnings = warnings.sorted { a, b in
            if a.severity != b.severity { return a.severity == .danger }
            return warningRank(a.kind) < warningRank(b.kind)
        }

        var summaries: [ProjectSummary] = []
        for groupID in groupOrder {
            guard let group = grouped[groupID] else { continue }
            let projectWarnings = sortedWarnings.filter { w in
                if let key = group.key { return w.projectKey == key }
                return w.projectKey == nil && group.jobs.contains { w.agents.contains($0.agent) }
            }
            let visibleJobs = selectVisibleJobs(group.jobs)
            let tasks = visibleJobs.map { j in
                ProjectTask(
                    id: j.id,
                    agent: j.agent,
                    sessionID: j.sessionID,
                    isRunning: j.isRunning,
                    isStuck: j.isStuckNoProgress || j.repeatingAction != nil,
                    taskLine: j.taskLine,
                    lastActivity: j.lastActivity,
                    installTool: j.installTool)
            }
            let isInProgress = group.jobs.contains(where: \.isActive)
            let newestActivity = group.jobs.compactMap(\.lastActivity).max()
            summaries.append(ProjectSummary(
                id: groupID,
                projectKey: group.key,
                name: group.name,
                isInProgress: isInProgress,
                tasks: tasks,
                warnings: projectWarnings,
                lastActivity: newestActivity))
        }

        summaries.sort { a, b in
            if a.isInProgress != b.isInProgress { return a.isInProgress }
            if a.warnings.isEmpty != b.warnings.isEmpty { return !a.warnings.isEmpty }
            return (a.lastActivity ?? .distantPast) > (b.lastActivity ?? .distantPast)
        }

        // Keep all active/warning projects plus recent ones (or up to 3 fallback idle projects).
        let activeOrRecent = summaries.filter { s in
            s.isInProgress || !s.warnings.isEmpty
                || (s.lastActivity.map { now.timeIntervalSince($0) <= recentProjectWindow } ?? false)
        }
        let displayed = activeOrRecent.isEmpty ? Array(summaries.prefix(3)) : activeOrRecent
        return ProjectsSnapshot(projects: displayed, warnings: sortedWarnings)
    }

    // MARK: Agent job extraction

    private static func agyJob(_ a: AgyFiles, now: Date) -> Job? {
        guard a.running || a.run != nil || a.logModified != nil else { return nil }
        let logDate = a.log.lastActivity ?? a.logModified
        let progressDate = a.log.lastProgress ?? logDate
        let runNewerThanLog: Bool = {
            guard let runDate = a.run?.modified else { return false }
            guard let lm = a.logModified ?? logDate else { return true }
            return runDate > lm
        }()

        let projectKey: String?
        let projectName: String?
        if a.running || !runNewerThanLog {
            // A result saved before this run began belongs to an earlier one, maybe in another repo.
            let sameRun = a.run.flatMap { run in a.log.runStart.map { run.modified >= $0 } } ?? false
            projectKey = a.log.projectKey ?? (sameRun ? a.run?.projectKey : nil)
            projectName = a.log.projectName ?? (sameRun ? a.run?.projectName : nil)
        } else {
            projectKey = a.run?.projectKey ?? a.log.projectKey
            projectName = a.run?.projectName ?? a.log.projectName
        }

        var isStuckNoProgress = false
        var stuckDuration: TimeInterval = 0
        if let p = progressDate {
            let gap = now.timeIntervalSince(p)
            if a.running && gap >= stuckThreshold {
                isStuckNoProgress = true
                stuckDuration = gap
            } else if !a.log.ended && !runNewerThanLog && gap >= stuckThreshold && gap <= unendedStuckCutoff {
                isStuckNoProgress = true
                stuckDuration = gap
            }
        }

        let isActive = a.running || isStuckNoProgress
        let repeating = isActive ? a.log.repeatingAction : nil
        let lastActivity = isActive ? logDate : (a.run?.modified ?? a.logModified)
        let installAt = a.log.installAt ?? logDate
        let hasRecentInstall = a.log.installTool != nil
            && ((isActive && a.log.installing)
                || (installAt.map { now.timeIntervalSince($0) <= duplicateInstallWindow } ?? false))

        let taskLine: String
        if isStuckNoProgress {
            if let action = a.log.currentAction {
                taskLine = "\(action) · no progress \(Fmt.shortMinutes(stuckDuration))"
            } else {
                taskLine = "No progress for \(Fmt.shortMinutes(stuckDuration))"
            }
        } else if a.running {
            if let action = a.log.currentAction {
                taskLine = "Running · \(action)"
            } else if let model = a.log.model {
                taskLine = "Current run · \(model)"
            } else {
                taskLine = "Current run"
            }
        } else {
            taskLine = RecentActivity.line(agy: a, now: now) ?? "Idle"
        }

        return Job(
            id: "agy-\(a.run?.id ?? "current")",
            agent: .antigravity,
            sessionID: a.run?.id,
            projectKey: projectKey,
            projectName: projectName,
            isRunning: a.running,
            isStuckNoProgress: isStuckNoProgress,
            stuckDuration: stuckDuration,
            repeatingAction: repeating,
            taskLine: taskLine,
            lastActivity: lastActivity,
            installTool: hasRecentInstall ? a.log.installTool : nil,
            installAt: hasRecentInstall ? installAt : nil)
    }

    private static func claudeJobs(_ c: ClaudeFiles, now: Date) -> [Job] {
        var jobs: [Job] = []
        for (idx, s) in c.transcripts.enumerated() {
            let activityDate = s.lastActivity ?? s.modified
            let progressDate = s.lastProgress ?? s.lastActivity ?? s.modified
            let mtimeAge = now.timeIntervalSince(s.modified)
            let isRunning = (idx == 0 && c.running) || (mtimeAge >= -5 && mtimeAge <= claudeActiveWindow)

            var isStuckNoProgress = false
            var stuckDuration: TimeInterval = 0
            let progressGap = now.timeIntervalSince(progressDate)
            if isRunning && !s.turnEnded && progressGap >= stuckThreshold {
                isStuckNoProgress = true
                stuckDuration = progressGap
            } else if s.pendingToolUse && progressGap >= stuckThreshold && progressGap <= unendedStuckCutoff {
                isStuckNoProgress = true
                stuckDuration = progressGap
            }

            let isActive = isRunning || isStuckNoProgress
            let repeating = isActive ? s.repeatingAction : nil
            let installAt = s.installAt ?? activityDate
            let hasRecentInstall = s.installTool != nil
                && ((isActive && s.installing) || now.timeIntervalSince(installAt) <= duplicateInstallWindow)

            let taskLine: String
            if isStuckNoProgress {
                if let action = s.currentAction {
                    taskLine = "\(action) · no progress \(Fmt.shortMinutes(stuckDuration))"
                } else {
                    taskLine = "No progress for \(Fmt.shortMinutes(stuckDuration))"
                }
            } else if isRunning {
                if let action = s.currentAction {
                    taskLine = "Running · \(action)"
                } else if let model = s.model {
                    taskLine = "Current session · \(model)"
                } else {
                    taskLine = "Current session"
                }
            } else {
                let parts = [Fmt.ago(activityDate, now: now), "Idle", s.model].compactMap { $0 }
                taskLine = parts.joined(separator: " · ")
            }

            let sid = s.id.isEmpty ? "s\(idx)" : s.id
            jobs.append(Job(
                id: "claude-\(idx)-\(sid)",
                agent: .claude,
                sessionID: s.id.isEmpty ? nil : s.id,
                projectKey: s.projectKey,
                projectName: s.projectName,
                isRunning: isRunning,
                isStuckNoProgress: isStuckNoProgress,
                stuckDuration: stuckDuration,
                repeatingAction: repeating,
                taskLine: taskLine,
                lastActivity: activityDate,
                installTool: hasRecentInstall ? s.installTool : nil,
                installAt: hasRecentInstall ? installAt : nil))
        }

        if jobs.isEmpty, let run = c.runs.first {
            let line = RecentActivity.line(claude: c, now: now) ?? "Idle"
            jobs.append(Job(
                id: "claude-run-\(run.id ?? "last")",
                agent: .claude,
                sessionID: run.id,
                projectKey: run.projectKey,
                projectName: run.projectName,
                isRunning: c.running,
                isStuckNoProgress: false,
                stuckDuration: 0,
                repeatingAction: nil,
                taskLine: line,
                lastActivity: run.modified,
                installTool: nil,
                installAt: nil))
        }
        return jobs
    }

    /// Keep all active/stuck jobs in a project plus at most one newest idle job per agent.
    private static func selectVisibleJobs(_ jobs: [Job]) -> [Job] {
        var active = jobs.filter(\.isActive)
        active.sort { ($0.lastActivity ?? .distantPast) > ($1.lastActivity ?? .distantPast) }
        var seenIdleAgents: Set<Provider> = []
        let activeAgents = Set(active.map(\.agent))
        var idle: [Job] = []
        for job in jobs.filter({ !$0.isActive }).sorted(by: { ($0.lastActivity ?? .distantPast) > ($1.lastActivity ?? .distantPast) }) {
            if activeAgents.contains(job.agent) || seenIdleAgents.contains(job.agent) { continue }
            seenIdleAgents.insert(job.agent)
            idle.append(job)
        }
        return active + idle
    }

    private static func orderedAgents(from jobs: [Job]) -> [Provider] {
        var out: [Provider] = []
        if jobs.contains(where: { $0.agent == .antigravity }) { out.append(.antigravity) }
        if jobs.contains(where: { $0.agent == .claude }) { out.append(.claude) }
        return out
    }

    private static func warningRank(_ kind: WarningKind) -> Int {
        switch kind {
        case .duplicateInstall: return 0
        case .duplicateRepo: return 1
        case .stuckNoProgress: return 2
        case .stuckLooping: return 3
        }
    }
}
