import AppKit
import SwiftUI

struct PanelActions {
    var close: () -> Void
    var openSettings: () -> Void
    /// Simple view: how many points taller (or shorter) the panel needs to be.
    var fitHeight: (CGFloat) -> Void
    var quitGroup: (AppGroup) -> Void
    var restartGroup: (AppGroup) -> Void
}

/// Content height minus visible height in Simple view.
private struct OverflowKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value += nextValue() }
}

/// Passive panel width reader so RootView does not wrap its layout in a rigid GeometryReader frame.
private struct PanelWidthKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

/// Tracks width-threshold layout flags without @State (whose macro plugin CLT does not ship).
final class PanelLayoutState: ObservableObject {
    @Published private(set) var showLogUpdated: Bool

    init(initialWidth: CGFloat = 0) {
        self.showLogUpdated = initialWidth >= Theme.daemonLogUpdatedMinWidth
    }

    func update(width: CGFloat) {
        guard width > 0 else { return }
        let showLog = width >= Theme.daemonLogUpdatedMinWidth
        if showLog != showLogUpdated { showLogUpdated = showLog }
    }
}

enum MonitorTab: String, CaseIterable {
    case antigravity = "Antigravity", claude = "Claude Code", grok = "Grok", projects = "Projects", system = "System"
}

struct RootView: View {
    @ObservedObject var store: Store
    @ObservedObject var resources: ResourceStore
    @ObservedObject var settings: AppSettings
    @ObservedObject var accounts: Accounts
    let actions: PanelActions
    @AppStorage("selectedTab") private var tab = MonitorTab.antigravity
    @StateObject private var layout: PanelLayoutState

    init(store: Store, resources: ResourceStore, settings: AppSettings, accounts: Accounts,
         actions: PanelActions, initialWidth: CGFloat = 0) {
        self.store = store
        self.resources = resources
        self.settings = settings
        self.accounts = accounts
        self.actions = actions
        _layout = StateObject(wrappedValue: PanelLayoutState(initialWidth: initialWidth))
    }

    private var visibleTabs: [MonitorTab] {
        MonitorTab.allCases.filter {
            switch $0 {
            case .antigravity: return settings.showAntigravity
            case .claude: return settings.showClaude
            case .grok: return settings.showGrok
            case .projects: return true
            case .system: return settings.showSystem
            }
        }
    }

    private var visibleAgentTabs: [MonitorTab] {
        visibleTabs.filter { $0 == .antigravity || $0 == .claude }
    }

    /// The saved choice, unless that tab is now hidden.
    private var shownTab: MonitorTab {
        visibleTabs.contains(tab) ? tab : visibleTabs.first ?? .projects
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            // Store publishes only on file changes, so ages and stuck timers tick every 5s.
            TimelineView(.periodic(from: .now, by: 5)) { context in
                let now = context.date
                let snapshot = ProjectMonitor.analyze(
                    agy: store.agy, claude: store.claude, now: now,
                    showAntigravity: settings.showAntigravity, showClaude: settings.showClaude)
                VStack(spacing: 0) {
                    if settings.simpleView {
                        simpleBody(snapshot: snapshot, now: now)
                    } else {
                        tabBar(snapshot: snapshot)
                        detailBody(snapshot: snapshot, now: now)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            DaemonStatusBar(store: store, showLogUpdated: layout.showLogUpdated)
        }
        .frame(minWidth: minSize.width, maxWidth: .infinity,
               minHeight: minSize.height, maxHeight: .infinity)
        .background(GeometryReader { geo in
            Color.clear.preference(key: PanelWidthKey.self, value: geo.size.width)
        })
        .onPreferenceChange(PanelWidthKey.self) { layout.update(width: $0) }
        .background(GlassBackground(cornerRadius: 10))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .foregroundColor(Theme.text)
        .font(.subheadline.monospacedDigit())
        .environment(\.colorScheme, .dark)
        .preferredColorScheme(.dark)
    }

    private var minSize: NSSize { settings.simpleView ? Theme.simpleMin : Theme.panelMin }

    private func dotColor(for t: MonitorTab, snapshot: ProjectsSnapshot) -> Color {
        switch t {
        case .antigravity: return Theme.color(store.agyStatus)
        case .claude: return Theme.color(store.claudeStatus)
        case .grok: return accounts.grok.statusColor(now: Date())
        case .projects:
            if snapshot.warnings.contains(where: { $0.severity == .danger }) { return Theme.danger }
            if !snapshot.warnings.isEmpty { return Theme.warning }
            return snapshot.inProgress.isEmpty ? Theme.muted : Theme.success
        case .system:
            return Theme.color(resources.snapshot.overallPressure)
        }
    }

    /// Detailed view: one tab at a time, cards in a single column.
    private func detailBody(snapshot: ProjectsSnapshot, now: Date) -> some View {
        ScrollView {
            VStack(spacing: 6) {
                switch shownTab {
                case .antigravity:
                    AgyUsageCard(account: accounts[.antigravity], signIn: { accounts.signIn(.antigravity) })
                    AgyView(store: store, warnings: snapshot.warnings(for: .antigravity))
                case .claude:
                    ClaudeAccountCard(account: accounts[.claude], signIn: { accounts.signIn(.claude) })
                    ClaudeView(store: store, warnings: snapshot.warnings(for: .claude))
                case .grok:
                    GrokUsageCard(state: accounts.grok, now: now)
                case .projects:
                    ProjectsView(snapshot: snapshot, todos: store.todos)
                case .system:
                    SystemTabView(resources: resources,
                                  onQuit: actions.quitGroup,
                                  onRestart: actions.restartGroup)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Simple view: one stack whose height follows its content via OverflowKey.
    private func simpleBody(snapshot: ProjectsSnapshot, now: Date) -> some View {
        GeometryReader { viewport in
            ScrollView {
                VStack(spacing: 6) {
                    if settings.showGrok { GrokUsageCard(state: accounts.grok, now: now, compact: true) }
                    ForEach(visibleAgentTabs, id: \.self) { t in
                        simpleAgentCard(for: t, snapshot: snapshot, now: now)
                    }
                    SimpleProjectsCard(snapshot: snapshot, todos: store.todos, compact: true)
                    if settings.showSystem {
                        SystemSummaryCard(memory: resources.snapshot.memory,
                                          cpu: resources.snapshot.cpu,
                                          compact: true)
                        if !resources.snapshot.alerts.isEmpty {
                            AlertsCard(alerts: Array(resources.snapshot.alerts.prefix(2)))
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(8)
                .background(GeometryReader { content in
                    let overflow: CGFloat = viewport.size.height > 0
                        ? (content.size.height - viewport.size.height).rounded(.up)
                        : 0
                    Color.clear.preference(key: OverflowKey.self, value: overflow)
                })
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onPreferenceChange(OverflowKey.self) { actions.fitHeight($0) }
    }

    private func simpleAgentCard(for t: MonitorTab, snapshot: ProjectsSnapshot, now: Date) -> SimpleAgentCard {
        let provider: Provider = t == .claude ? .claude : .antigravity
        let line = t == .claude
            ? RecentActivity.line(claude: store.claude, now: now)
            : RecentActivity.line(agy: store.agy, now: now)
        return SimpleAgentCard(
            title: t.rawValue,
            provider: provider,
            status: t == .claude ? store.claudeStatus : store.agyStatus,
            account: accounts[provider],
            signIn: { accounts.signIn(provider) },
            activityLine: line,
            warnings: snapshot.warnings(for: provider))
    }

    private var header: some View {
        HStack(spacing: 8) {
            Circle().fill(Theme.color(store.overall)).frame(width: 8, height: 8)
                .accessibilityLabel("Overall status: \(store.overall.rawValue)")
            Text("Percolator").font(.callout.weight(.semibold))
            Spacer()
            iconButton(settings.simpleView ? "rectangle.expand.vertical" : "rectangle.compress.vertical",
                       settings.simpleView ? "Detailed view" : "Simple view",
                       color: settings.simpleView ? Theme.accent : Theme.muted) { settings.simpleView.toggle() }
            iconButton("gearshape", "Settings", color: Theme.muted) { actions.openSettings() }
            iconButton(settings.pinned ? "pin.fill" : "pin", settings.pinned ? "Stop keeping on top" : "Keep on top",
                       color: settings.pinned ? Theme.accent : Theme.muted) { settings.pinned.toggle() }
            iconButton("xmark", "Hide panel", color: Theme.muted) { actions.close() }
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity)
        .frame(height: 30)
        .background(DragArea())
    }

    private func iconButton(_ symbol: String, _ label: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.subheadline.weight(.semibold)).foregroundColor(color)
                .frame(width: 22, height: 22).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }

    private func tabBar(snapshot: ProjectsSnapshot) -> some View {
        HStack(spacing: 4) {
            ForEach(visibleTabs, id: \.self) { t in
                Button { tab = t } label: {
                    HStack(spacing: 6) {
                        Circle().fill(dotColor(for: t, snapshot: snapshot)).frame(width: 6, height: 6)
                        Text(t.rawValue).font(.callout.weight(.medium)).lineLimit(1)
                    }
                    .foregroundColor(shownTab == t ? Theme.text : Theme.muted)
                    .frame(maxWidth: .infinity).frame(height: 26)
                    .background {
                        if shownTab == t {
                            Color.clear.frosted(RoundedRectangle(cornerRadius: 8), tint: Theme.highlight)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(shownTab == t ? .isSelected : [])
            }
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity)
    }
}

// MARK: Tabs

struct AgyView: View {
    @ObservedObject var store: Store
    var warnings: [ProjectWarning] = []

    var body: some View {
        let a = store.agy, run = a.run
        if !warnings.isEmpty {
            Card {
                ForEach(warnings) { w in
                    WarningRow(message: w.message, color: w.severity == .danger ? Theme.danger : Theme.warning)
                }
            }
        }
        Card {
            HStack {
                Pill(status: store.agyStatus)
                Spacer()
                Text(a.running ? "Current run"
                     : (run != nil || a.logModified != nil
                        ? "Idle, last run \(Fmt.time(run?.modified ?? a.logModified))"
                        : "No recent run"))
                    .foregroundColor(Theme.muted)
            }
            if a.running {
                Row("Started", Fmt.time(a.log.runStart))
                Row("Duration", Fmt.duration(a.runningFor))
            } else {
                Row("Started", Fmt.time(run?.started))
                Row("Duration", Fmt.duration(run?.duration))
                Row("ID", run?.id ?? notAvailable)
            }
            Row("Model (from log)", a.log.model ?? notAvailable)
        }
        Card {
            if a.running { Text("Last result").foregroundColor(Theme.muted) }
            Row("Result", run?.status ?? notAvailable, run?.isError == true ? Theme.danger : Theme.text)
            Row("Finished reason", run?.finishedReason ?? notAvailable)
            Row("Tokens", Fmt.count(run?.totalTokens))
            Row("Cost", notAvailable)
            if let note = run?.note {
                Text(note).foregroundColor(run?.isError == true ? Theme.danger : Theme.muted)
                    .lineLimit(1).truncationMode(.tail).help(note)
            }
        }
    }
}

struct ClaudeView: View {
    @ObservedObject var store: Store
    var warnings: [ProjectWarning] = []

    var body: some View {
        let c = store.claude, run = c.runs.first, session = c.transcripts.first
        let useSession = c.useSession
        if !warnings.isEmpty {
            Card {
                ForEach(warnings) { w in
                    WarningRow(message: w.message, color: w.severity == .danger ? Theme.danger : Theme.warning)
                }
            }
        }
        Card {
            HStack {
                Pill(status: store.claudeStatus)
                Spacer()
                Text(c.running ? "Current session" : (useSession ? "Last session" : "Last run"))
                    .foregroundColor(Theme.muted)
            }
            if useSession, let s = session {
                Row("Started", Fmt.time(s.started))
                Row("Duration", Fmt.duration(s.started.flatMap { b in s.lastActivity?.timeIntervalSince(b) }))
                Row("ID", s.id)
                Row("Model", s.model ?? notAvailable)
                Row("Tokens today", Fmt.count(s.todayTokens?.total))
            } else {
                Row("Started", Fmt.time(run?.started))
                Row("Duration", Fmt.duration(run?.duration))
                Row("ID", run?.id ?? notAvailable)
                Row("Model", modelText(run))
                Row("Tokens", Fmt.count(run?.tokens?.total))
                Row("Cost", Fmt.cost(run?.cost))
            }
        }
        Card {
            Row("Account", store.commands.authText)
            Row("Tokens today, \(c.todaySessions) sessions", Fmt.count(c.todayTokens?.total), Theme.accent)
            if let t = c.todayTokens {
                Row("In / out / cache",
                    "\(Fmt.count(t.input)) / \(Fmt.count(t.output)) / \(Fmt.count(t.cacheRead + t.cacheWrite))")
            }
            Row("Cost today (saved runs)", Fmt.cost(c.todayCost), Theme.accent)
            Row("Cost, \(c.runs.count) listed runs", Fmt.cost(c.totalCost))
            Row("Tokens, \(c.runs.count) listed runs", Fmt.count(c.totalTokens?.total))
            if let t = c.totalTokens {
                Row("In / out / cache",
                    "\(Fmt.count(t.input)) / \(Fmt.count(t.output)) / \(Fmt.count(t.cacheRead + t.cacheWrite))")
            }
        }
        Card {
            Text("Recent saved runs").foregroundColor(Theme.muted)
            if c.runs.isEmpty { Text(notAvailable).foregroundColor(Theme.muted) }
            ForEach(Array(c.runs.enumerated()), id: \.offset) { _, r in runRow(r) }
        }
        if !c.transcripts.isEmpty {
            Card {
                Text("Recent sessions (tokens today)").foregroundColor(Theme.muted)
                ForEach(Array(c.transcripts.prefix(5)), id: \.id) { s in
                    let label = [Fmt.time(s.modified), s.projectName, s.model ?? notAvailable]
                        .compactMap { $0 }.joined(separator: "  ")
                    Row(label, Fmt.count(s.todayTokens?.total))
                }
            }
        }
    }

    private func modelText(_ r: ClaudeRun?) -> String {
        guard let r, !r.models.isEmpty else { return notAvailable }
        return r.models.joined(separator: ", ")
    }

    private func runRow(_ r: ClaudeRun) -> some View {
        HStack(spacing: 6) {
            Text(Fmt.time(r.modified)).foregroundColor(Theme.muted).fixedSize()
            Text(r.status + (r.denials > 0 ? " (\(r.denials) denied)" : ""))
                .foregroundColor(r.isError ? Theme.danger : (r.status == "Unknown" ? Theme.muted : Theme.success))
                .fixedSize()
            Text(modelText(r)).foregroundColor(Theme.muted).truncationMode(.middle)
            Spacer(minLength: 2)
            Text(r.cost == nil ? "no cost" : Fmt.cost(r.cost)).fixedSize()
        }
        .lineLimit(1)
        .help(modelText(r))
    }
}

/// The bar always shows how much has been used.
struct UsageBar: View {
    let used: Double

    var body: some View {
        let color = used >= 0.9 ? Theme.danger : (used >= 0.7 ? Theme.warning : Theme.accent)
        GeometryReader { g in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 2).fill(Theme.highlight)
                RoundedRectangle(cornerRadius: 2).fill(color).frame(width: max(0, g.size.width * used))
            }
        }
        .frame(height: 3)
        .accessibilityHidden(true)
    }
}

// MARK: Projects & Daemon Bar

struct ProjectsView: View {
    let snapshot: ProjectsSnapshot
    let todos: TodoFiles

    var body: some View {
        let active = snapshot.inProgress
        let recent = snapshot.projects.filter { !$0.isInProgress }
        let shownWarningIDs = Set(active.flatMap(\.warnings).map(\.id))
        let unattachedWarnings = snapshot.warnings.filter { !shownWarningIDs.contains($0.id) }
        if !unattachedWarnings.isEmpty {
            Card {
                Text("Warnings")
                    .font(.callout.weight(.semibold))
                    .foregroundColor(unattachedWarnings.contains(where: { $0.severity == .danger })
                                     ? Theme.danger : Theme.warning)
                ForEach(unattachedWarnings) { w in
                    WarningRow(message: w.message, color: w.severity == .danger ? Theme.danger : Theme.warning)
                }
            }
        }
        if active.isEmpty {
            Card {
                HStack {
                    Text("In progress").font(.callout.weight(.medium))
                    Spacer()
                    Text("None").foregroundColor(Theme.muted)
                }
                Text("Active projects and current tasks appear here.")
                    .font(.caption).foregroundColor(Theme.muted)
            }
        } else {
            ForEach(active) { project in
                ProjectCard(project: project)
            }
        }
        if !todos.isEmpty {
            TodoCard(todos: todos)
        }
        if !recent.isEmpty {
            Card {
                Text("Recent projects").foregroundColor(Theme.muted)
                ForEach(recent) { project in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(project.name).fontWeight(.medium).lineLimit(1)
                            Spacer(minLength: 4)
                            Text(agentList(for: project))
                                .font(.caption).foregroundColor(Theme.muted).fixedSize()
                        }
                        if let task = project.tasks.first {
                            Text(task.taskLine)
                                .font(.caption).foregroundColor(Theme.muted)
                                .lineLimit(1).truncationMode(.tail).help(task.taskLine)
                        }
                    }
                    .padding(.top, 2)
                }
            }
        }
    }

    private func agentList(for project: ProjectSummary) -> String {
        var seen: [String] = []
        for t in project.tasks where !seen.contains(t.agent.title) { seen.append(t.agent.title) }
        return seen.joined(separator: ", ")
    }
}

private struct ProjectCard: View {
    let project: ProjectSummary

    private var statusColor: Color {
        if project.warnings.contains(where: { $0.severity == .danger }) { return Theme.danger }
        if !project.warnings.isEmpty || project.tasks.contains(where: \.isStuck) { return Theme.warning }
        return project.isInProgress ? Theme.success : Theme.muted
    }

    var body: some View {
        let sameAgentCounts = Dictionary(grouping: project.tasks, by: \.agent).mapValues(\.count)
        Card {
            HStack(spacing: 6) {
                Circle().fill(statusColor).frame(width: 7, height: 7)
                Text(project.name).font(.callout.weight(.semibold)).lineLimit(1).help(project.name)
                Spacer(minLength: 4)
                Text(project.warnings.isEmpty ? "In progress" : "Attention")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(statusColor)
            }
            ForEach(project.warnings) { w in
                WarningRow(message: w.message, color: w.severity == .danger ? Theme.danger : Theme.warning)
            }
            ForEach(project.tasks) { task in
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        let showSession = (sameAgentCounts[task.agent] ?? 0) > 1
                        let label = showSession
                            ? (task.sessionID.map { "\(task.agent.title) (\($0))" } ?? task.agent.title)
                            : task.agent.title
                        Text(label).fontWeight(.medium).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(task.isStuck ? "Stuck" : (task.isRunning ? "Running" : "Idle"))
                            .font(.caption)
                            .foregroundColor(task.isStuck ? Theme.warning
                                             : (task.isRunning ? Theme.success : Theme.muted))
                    }
                    Text(task.taskLine)
                        .font(.caption)
                        .foregroundColor(task.isStuck ? Theme.warning : Theme.muted)
                        .lineLimit(2).truncationMode(.tail).help(task.taskLine)
                }
                .padding(.top, 2)
            }
        }
    }
}

private struct TodoCard: View {
    let todos: TodoFiles

    private struct Entry: Identifiable {
        let id: String
        let listName: String
        let item: TodoItem
    }

    private var summaryText: String {
        if todos.activeCount == 0 { return "All clear" }
        var parts: [String] = []
        if todos.claimedCount > 0 { parts.append("\(todos.claimedCount) claimed") }
        if todos.openCount > 0 { parts.append("\(todos.openCount) open") }
        return parts.joined(separator: " · ")
    }

    private var orderedEntries: [Entry] {
        let all = todos.lists.flatMap { list in
            list.items.map { Entry(id: "\(list.id)-\($0.id)", listName: list.name, item: $0) }
        }
        return all.filter { $0.item.status == .claimed } + all.filter { $0.item.status == .open }
    }

    var body: some View {
        let entries = orderedEntries
        let shown = Array(entries.prefix(8))
        let extra = entries.count - shown.count
        let multiList = todos.lists.count > 1
        Card {
            HStack(spacing: 6) {
                Text("AI To-Do").font(.callout.weight(.semibold)).lineLimit(1)
                Spacer(minLength: 4)
                Text(summaryText)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(todos.claimedCount > 0 ? Theme.accent : Theme.muted)
                    .fixedSize()
            }
            if shown.isEmpty {
                Text("No open items in Project Toolkit to-do lists.")
                    .font(.caption).foregroundColor(Theme.muted)
            } else {
                ForEach(shown) { entry in
                    let isClaimed = entry.item.status == .claimed
                    let metaParts = [
                        multiList ? entry.listName : nil,
                        entry.item.section.isEmpty ? nil : entry.item.section,
                        entry.item.owner,
                    ].compactMap { $0 }
                    let meta = metaParts.joined(separator: " · ")
                    let tip = meta.isEmpty ? entry.item.title : "\(entry.item.title) (\(meta))"
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Circle()
                            .fill(isClaimed ? Theme.accent : Theme.muted.opacity(0.6))
                            .frame(width: 6, height: 6)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(entry.item.title)
                                .font(.caption)
                                .foregroundColor(isClaimed ? Theme.text : Theme.muted)
                                .lineLimit(1).truncationMode(.tail)
                            if !meta.isEmpty {
                                Text(meta)
                                    .font(.caption2)
                                    .foregroundColor(Theme.muted)
                                    .lineLimit(1).truncationMode(.tail)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .help(tip)
                }
                if extra > 0 {
                    Text("+\(extra) more").font(.caption).foregroundColor(Theme.muted)
                }
            }
        }
    }
}

struct SimpleProjectsCard: View {
    let snapshot: ProjectsSnapshot
    let todos: TodoFiles
    let compact: Bool

    var body: some View {
        let active = snapshot.inProgress
        let shownWarnings = compact ? Array(snapshot.warnings.prefix(3)) : snapshot.warnings
        Card {
            HStack(spacing: 6) {
                Text("Projects").font(.callout.weight(.medium)).lineLimit(1)
                Spacer(minLength: 4)
                let hasDanger = snapshot.warnings.contains(where: { $0.severity == .danger })
                let badgeColor: Color = hasDanger ? Theme.danger
                    : (!snapshot.warnings.isEmpty ? Theme.warning
                       : (active.isEmpty ? Theme.muted : Theme.success))
                Text(active.isEmpty ? "Idle" : "\(active.count) active")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(badgeColor)
                    .fixedSize()
            }
            ForEach(shownWarnings) { w in
                WarningRow(message: w.message, color: w.severity == .danger ? Theme.danger : Theme.warning)
            }
            if active.isEmpty {
                Text("No active projects").font(.caption).foregroundColor(Theme.muted)
                if let recent = snapshot.projects.first {
                    let summary = "Last: \(recent.name) — \(recent.tasks.first?.taskLine ?? "Idle")"
                    Text(summary).font(.caption).foregroundColor(Theme.muted)
                        .lineLimit(1).truncationMode(.tail).help(summary)
                }
            } else {
                ForEach(compact ? Array(active.prefix(4)) : active) { p in
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 5) {
                            let dotColor: Color = p.warnings.contains(where: { $0.severity == .danger })
                                ? Theme.danger
                                : ((!p.warnings.isEmpty || p.tasks.contains(where: \.isStuck))
                                   ? Theme.warning : Theme.success)
                            Circle().fill(dotColor).frame(width: 6, height: 6)
                            Text(p.name).fontWeight(.medium).lineLimit(1).help(p.name)
                            Spacer(minLength: 4)
                            Text(agentsLabel(p)).font(.caption).foregroundColor(Theme.muted).fixedSize()
                        }
                        if let line = p.tasks.first?.taskLine {
                            Text(line).font(.caption).foregroundColor(Theme.muted)
                                .lineLimit(1).truncationMode(.tail).help(line)
                        }
                    }
                    .padding(.top, 1)
                }
            }
            if todos.activeCount > 0 {
                let todoSummary = todos.claimedCount > 0
                    ? "To-Do: \(todos.claimedCount) claimed, \(todos.openCount) open"
                    : "To-Do: \(todos.openCount) open"
                Text(todoSummary)
                    .font(.caption)
                    .foregroundColor(todos.claimedCount > 0 ? Theme.accent : Theme.muted)
                    .lineLimit(1).truncationMode(.tail)
                    .padding(.top, 2)
            }
        }
    }

    private func agentsLabel(_ p: ProjectSummary) -> String {
        var names: [String] = []
        for t in p.tasks where !names.contains(t.agent.title) { names.append(t.agent.title) }
        return names.joined(separator: " + ")
    }
}

struct DaemonStatusBar: View {
    @ObservedObject var store: Store
    let showLogUpdated: Bool

    /// "inactive" and "not running" contain the healthy words, so rule them out first.
    static func isHealthy(_ state: String) -> Bool {
        let s = state.lowercased()
        if s.contains("inactive") || s.contains("not ") { return false }
        return s.contains("active") || s.contains("running")
    }

    private var stateColor: Color {
        let s = store.commands.daemonState.lowercased()
        if Self.isHealthy(s) {
            return Theme.success
        }
        if s.contains("checking") || s == notAvailable.lowercased() {
            return Theme.muted
        }
        return Theme.warning
    }

    var body: some View {
        let maskedLog = store.agy.daemonLine.map { Parse.maskEmails($0) }
        let updatedText = store.agy.logModified.map { Fmt.time($0) }
        let tooltip = [
            "Daemon: \(store.commands.daemonState)",
            maskedLog,
            updatedText.map { "Log updated \($0)" }
        ].compactMap { $0 }.joined(separator: " · ")

        VStack(alignment: .leading, spacing: 0) {
            Rectangle()
                .fill(Theme.highlight.opacity(0.45))
                .frame(maxWidth: .infinity)
                .frame(height: 1)
            HStack(spacing: 6) {
                Circle().fill(stateColor).frame(width: 6, height: 6).accessibilityHidden(true)
                Text("Daemon: \(store.commands.daemonState)")
                    .foregroundColor(Theme.text)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .layoutPriority(2)
                Spacer(minLength: 4)
                if showLogUpdated, let updatedText {
                    Text("Log \(updatedText)")
                        .foregroundColor(Theme.muted)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .layoutPriority(1)
                }
                Text("Made by Kings & Coffee")
                    .foregroundColor(Theme.muted)
                    .lineLimit(1)
                    .fixedSize()
                    .layoutPriority(3)
            }
            .font(.caption)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 24)
            .help(tooltip)
            .accessibilityElement(children: .combine)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: Simple view

struct SimpleAgentCard: View {
    let title: String
    let provider: Provider
    let status: RunStatus
    let account: Account
    let signIn: () -> Void
    let activityLine: String?
    var warnings: [ProjectWarning] = []

    var body: some View {
        Card {
            HStack(spacing: 6) {
                Text(title).font(.callout.weight(.medium)).lineLimit(1)
                if let warning = account.warning {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundColor(Theme.warning)
                        .help(warning).accessibilityLabel("Warning: \(warning)")
                }
                Spacer(minLength: 4)
                Pill(status: status).fixedSize()
            }
            if account.signedIn == false {
                LinkButton("Sign in", action: signIn)
            } else if provider == .claude {
                Text(account.detail).foregroundColor(Theme.muted).lineLimit(1).help(account.detail)
                UsageLink()
            } else if let limit = account.usage?.headline {
                if account.signedIn == true { Text("Signed in").foregroundColor(Theme.success) }
                VStack(alignment: .leading, spacing: 2) {
                    Row([limit.group, limit.name].compactMap { $0 }.joined(separator: ", "), limit.percentText)
                    UsageBar(used: limit.usedFraction)
                    Text(limit.reset.map { "Resets \(Fmt.reset($0))" } ?? "Reset time not available")
                        .foregroundColor(Theme.muted).font(.caption).lineLimit(1)
                }
                .opacity(account.warning == nil ? 1 : 0.6)
            } else {
                Text(!Consent.allows(.antigravity) ? "Permission not given" : account.warning == nil ? "Checking…" : "No usage data")
                    .foregroundColor(Theme.muted)
            }
            if account.waiting {
                Text(provider == .claude ? "Waiting for browser sign-in…" : "Waiting for sign-in in Terminal…")
                    .foregroundColor(Theme.muted).font(.caption)
            }
            ForEach(Array(warnings.prefix(2))) { w in
                WarningRow(message: w.message, color: w.severity == .danger ? Theme.danger : Theme.warning)
            }
            let line = activityLine ?? RecentActivity.none
            Text(line).foregroundColor(Theme.muted).font(.caption)
                .lineLimit(1).truncationMode(.tail).help(line)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct WarningRow: View {
    let message: String
    var color: Color = Theme.warning
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundColor(color)
            Text(message).foregroundColor(color).lineLimit(2).help(message)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: Pieces

/// Equal columns when each can have `columnWidth`, otherwise one stack.
struct Row: View {
    let label: String, value: String, color: Color
    init(_ label: String, _ value: String, _ color: Color = Theme.text) {
        self.label = label
        self.value = value
        self.color = color
    }
    var body: some View {
        HStack(spacing: 8) {
            Text(label).foregroundColor(Theme.muted).layoutPriority(1)
            Spacer(minLength: 4)
            Text(value).truncationMode(.tail).help(value)
                .foregroundColor(value == notAvailable ? Theme.muted : color)
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }
}

struct Pill: View {
    let status: RunStatus
    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(Theme.color(status)).frame(width: 7, height: 7)
            Text(status.rawValue).font(.callout.weight(.semibold)).foregroundColor(Theme.color(status))
        }
        .padding(.horizontal, 8).padding(.vertical, 3)
        .frosted(Capsule(), tint: Theme.color(status).opacity(0.16))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Status: \(status.rawValue)")
    }
}

struct DragArea: NSViewRepresentable {
    final class DragView: NSView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
    }
    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ view: DragView, context: Context) {}
}
