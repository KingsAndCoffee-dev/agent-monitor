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
    @ObservedObject var accounts: Accounts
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
        .frame(minWidth: minSize.width, maxWidth: .infinity,
               minHeight: minSize.height, maxHeight: .infinity)
        .background(GlassBackground(cornerRadius: 10))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .foregroundColor(Theme.text)
        .font(.subheadline.monospacedDigit())
        .environment(\.colorScheme, .dark)
        .preferredColorScheme(.dark)
    }

    private var minSize: NSSize { settings.simpleView ? Theme.simpleMin : Theme.panelMin }

    /// The account card beside the run cards when wide, above them when narrow.
    private var detailBody: some View {
        ScrollView {
            SideBySide(columnWidth: 280) {
                switch shownTab {
                case .antigravity:
                    AgyUsageCard(account: accounts[.antigravity], signIn: { accounts.signIn(.antigravity) })
                    VStack(spacing: 6) { AgyView(store: store) }
                case .claude:
                    ClaudeAccountCard(account: accounts[.claude], signIn: { accounts.signIn(.claude) })
                    VStack(spacing: 6) { ClaudeView(store: store) }
                }
            }
            .padding(8)
        }
    }

    /// Every visible agent, side by side when wide, else stacked.
    private var simpleBody: some View {
        GeometryReader { viewport in
            ScrollView {
                SideBySide(columnWidth: 250) {
                    ForEach(visibleTabs, id: \.self) { t in
                        let provider: Provider = t == .claude ? .claude : .antigravity
                        let agy = store.agy, claude = store.claude
                        SimpleAgentCard(title: t.rawValue, provider: provider,
                                        status: t == .claude ? store.claudeStatus : store.agyStatus,
                                        account: accounts[provider],
                                        signIn: { accounts.signIn(provider) },
                                        activity: { now in
                                            t == .claude ? RecentActivity.line(claude: claude, now: now)
                                                : RecentActivity.line(agy: agy, now: now)
                                        })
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
            Text("Agent Monitor").font(.callout.weight(.semibold))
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
            Image(systemName: symbol).font(.subheadline.weight(.semibold)).foregroundColor(color)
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
                        Text(t.rawValue).font(.callout.weight(.medium))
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
        let useSession = c.useSession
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
    let provider: Provider
    let status: RunStatus
    let account: Account
    let signIn: () -> Void
    let activity: (Date) -> String?

    var body: some View {
        Card {
            HStack(spacing: 6) {
                Text(title).font(.callout.weight(.medium)).lineLimit(1)
                if let warning = account.warning {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.orange)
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
                Text(account.warning == nil ? "Checking…" : "No usage data")
                    .foregroundColor(Theme.muted)
            }
            if account.waiting {
                Text(provider == .claude ? "Waiting for browser sign-in…" : "Waiting for sign-in in Terminal…")
                    .foregroundColor(Theme.muted).font(.caption)
            }
            // The store publishes only on file changes, so the age ticks by itself.
            TimelineView(.periodic(from: .now, by: 5)) { _ in
                let line = activity(Date()) ?? RecentActivity.none
                Text(line).foregroundColor(Theme.muted).font(.caption)
                    .lineLimit(1).truncationMode(.tail).help(line)
                    .frame(maxWidth: .infinity, alignment: .leading)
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

/// Equal columns when each can have `columnWidth`, otherwise one stack.
struct SideBySide<Content: View>: View {
    let columnWidth: CGFloat
    @ViewBuilder var content: Content

    var body: some View {
        // The fixed ideal width keeps long one-line values from deciding the layout.
        let columns = Group { content }.frame(idealWidth: columnWidth, maxWidth: .infinity)
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 6) { columns }
            VStack(spacing: 6) { columns }
        }
    }
}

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
