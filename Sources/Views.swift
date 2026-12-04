import AppKit
import SwiftUI

struct PanelActions {
    var close: () -> Void
    var openSettings: () -> Void
    /// Simple view: how many points taller (or shorter) the panel needs to be.
    var fitHeight: (CGFloat) -> Void
}

/// Content height minus visible height in Simple view.
private struct OverflowKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value += nextValue() }
}

enum MonitorTab: String, CaseIterable {
    case antigravity = "Antigravity", claude = "Claude Code"
}

struct RootView: View {
    @ObservedObject var store: Store
    @ObservedObject var settings: AppSettings
    @ObservedObject var accounts: WebAccounts
    let actions: PanelActions
    @AppStorage("selectedTab") private var tab = MonitorTab.antigravity

    private var visibleTabs: [MonitorTab] {
        MonitorTab.allCases.filter { $0 == .claude ? settings.showClaude : settings.showAntigravity }
    }

    /// The saved choice, unless that tab is now hidden.
    private var shownTab: MonitorTab {
        visibleTabs.contains(tab) ? tab : visibleTabs.first ?? .antigravity
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if settings.simpleView {
                simpleBody
            } else {
                tabBar
                detailBody
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(GlassBackground(cornerRadius: 10))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .foregroundColor(Theme.text)
        .font(.system(size: 11).monospacedDigit())
        .environment(\.colorScheme, .dark)
        .preferredColorScheme(.dark)
    }

    private var detailBody: some View {
        ScrollView {
            VStack(spacing: 6) {
                switch shownTab {
                case .antigravity:
                    WebUsageCard(provider: .antigravity, account: accounts[.antigravity],
                                 openSettings: actions.openSettings)
                    AgyView(store: store)
                case .claude:
                    WebUsageCard(provider: .claude, account: accounts[.claude],
                                 openSettings: actions.openSettings)
                    ClaudeView(store: store)
                }
            }
            .padding(8)
        }
    }

    /// Every visible agent, stacked.
    private var simpleBody: some View {
        GeometryReader { viewport in
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(visibleTabs, id: \.self) { t in
                        SimpleAgentCard(title: t.rawValue,
                                        status: t == .claude ? store.claudeStatus : store.agyStatus,
                                        account: accounts[t == .claude ? .claude : .antigravity],
                                        openSettings: actions.openSettings)
                    }
                }
                .padding(8)
                .background(GeometryReader { content in
                    Color.clear.preference(key: OverflowKey.self,
                                           value: (content.size.height - viewport.size.height).rounded(.up))
                })
            }
        }
        .onPreferenceChange(OverflowKey.self) { actions.fitHeight($0) }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Circle().fill(Theme.color(store.overall)).frame(width: 8, height: 8)
                .accessibilityLabel("Overall status: \(store.overall.rawValue)")
            Text("Agent Monitor").font(.system(size: 12, weight: .semibold))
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
        .frame(height: 30)
        .background(DragArea())
    }

    private func iconButton(_ symbol: String, _ label: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).foregroundColor(color)
                .frame(width: 22, height: 22).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }

    private var tabBar: some View {
        HStack(spacing: 4) {
            ForEach(visibleTabs, id: \.self) { t in
                let status = t == .antigravity ? store.agyStatus : store.claudeStatus
                Button { tab = t } label: {
                    HStack(spacing: 6) {
                        Circle().fill(Theme.color(status)).frame(width: 6, height: 6)
                        Text(t.rawValue).font(.system(size: 12, weight: .medium))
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
    }
}

// MARK: Tabs

struct AgyView: View {
    @ObservedObject var store: Store

    var body: some View {
        let a = store.agy, run = a.run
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
        Card {
            Row("Daemon state", store.commands.daemonState)
            Row("Daemon log", a.daemonLine ?? notAvailable)
            Row("Log updated", Fmt.time(a.logModified))
        }
    }
}

struct ClaudeView: View {
    @ObservedObject var store: Store

    var body: some View {
        let c = store.claude, run = c.runs.first, session = c.transcripts.first
        // Show whichever source is newer; a live session always wins.
        let useSession = session != nil && (c.running || run == nil || session!.modified > run!.modified)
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
                Row("Recent tokens", Fmt.count(s.tokens?.total))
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
                Text("Recent sessions (tail of transcript)").foregroundColor(Theme.muted)
                ForEach(c.transcripts, id: \.id) { s in
                    Row("\(Fmt.time(s.modified))  \(s.model ?? notAvailable)", Fmt.count(s.tokens?.total))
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

// MARK: Signed-in web usage

struct WebUsageCard: View {
    let provider: WebProvider
    let account: WebAccount
    let openSettings: () -> Void

    private var source: String { provider == .claude ? "claude.ai" : "Google web page" }

    var body: some View {
        Card {
            HStack {
                Text("Plan usage (\(source))").foregroundColor(Theme.muted)
                Spacer()
                if account.signedIn, let updated = account.updated {
                    Text("\(account.warning == nil ? "Updated" : "Stale, from") \(Fmt.time(updated))")
                        .foregroundColor(account.warning == nil ? Theme.muted : Theme.warning)
                }
            }
            if let warning = account.warning { WarningRow(message: warning) }
            if !account.signedIn {
                Button(action: openSettings) {
                    Text("Sign in from Settings").foregroundColor(Theme.accent).underline()
                }
                .buttonStyle(.plain)
            } else if let usage = account.usage {
                values(usage).opacity(account.warning == nil ? 1 : 0.6)
            } else if account.warning == nil {
                Text("Loading…").foregroundColor(Theme.muted)
            }
        }
    }

    @ViewBuilder private func values(_ u: WebUsage) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let plan = u.plan { Row("Plan", plan) }
            if let model = u.model { Row("Model", model) }
            ForEach(Array(u.limits.enumerated()), id: \.offset) { i, limit in
                if let group = limit.group, i == 0 || u.limits[i - 1].group != group {
                    Text(group).fontWeight(.semibold).padding(.top, 2)
                }
                limitRow(limit)
            }
            if let spend = u.spend { Row(provider == .claude ? "Extra usage" : "Cost", spend) }
            if let credits = u.credits { Row("AI credits", credits) }
        }
    }

    private func limitRow(_ limit: UsageLimit) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Row(limit.name, limit.percentText)
            UsageBar(used: limit.usedFraction)
            if let reset = limit.reset {
                Text("Resets \(reset)").foregroundColor(Theme.muted).font(.system(size: 10))
            }
        }
    }
}

/// The bar always shows how much has been used.
struct UsageBar: View {
    let used: Double

    var body: some View {
        let color = used >= 0.9 ? Theme.danger : (used >= 0.7 ? Theme.warning : Theme.accent)
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.highlight)
                Capsule().fill(color).frame(width: max(0, g.size.width * used))
            }
        }
        .frame(height: 3)
        .accessibilityHidden(true)
    }
}

// MARK: Simple view

struct SimpleAgentCard: View {
    let title: String
    let status: RunStatus
    let account: WebAccount
    let openSettings: () -> Void

    var body: some View {
        Card {
            HStack(spacing: 6) {
                Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                if let warning = account.warning {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.orange)
                        .help(warning).accessibilityLabel("Warning: \(warning)")
                }
                Spacer(minLength: 4)
                Pill(status: status).fixedSize()
            }
            if !account.signedIn {
                Button(action: openSettings) {
                    Text("Sign in").foregroundColor(Theme.accent).underline()
                }
                .buttonStyle(.plain)
            } else if let limit = account.usage?.headline {
                VStack(alignment: .leading, spacing: 2) {
                    Row([limit.group, limit.name].compactMap { $0 }.joined(separator: ", "), limit.percentText)
                    UsageBar(used: limit.usedFraction)
                    Text(limit.reset.map { "Resets \($0)" } ?? "Reset time not available")
                        .foregroundColor(Theme.muted).font(.system(size: 10)).lineLimit(1)
                }
                .opacity(account.warning == nil ? 1 : 0.6)
            } else {
                Text(account.warning == nil && account.usage == nil ? "Loading…" : "No usage data")
                    .foregroundColor(Theme.muted)
            }
        }
    }
}

struct WarningRow: View {
    let message: String
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.orange)
            Text(message).foregroundColor(Theme.warning).lineLimit(2).help(message)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: Pieces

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
            Text(status.rawValue).font(.system(size: 12, weight: .semibold)).foregroundColor(Theme.color(status))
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
