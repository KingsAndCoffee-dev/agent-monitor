import AppKit
import SwiftUI

final class PanelState: ObservableObject {
    @Published var pinned: Bool
    var onPin: (Bool) -> Void = { _ in }
    var onClose: () -> Void = {}
    init(pinned: Bool) { self.pinned = pinned }
}

enum MonitorTab: String, CaseIterable {
    case antigravity = "Antigravity", claude = "Claude Code"
}

struct RootView: View {
    @ObservedObject var store: Store
    @ObservedObject var panel: PanelState
    @AppStorage("selectedTab") private var tab = MonitorTab.antigravity

    var body: some View {
        VStack(spacing: 0) {
            header
            tabBar
            ScrollView {
                VStack(spacing: 6) {
                    switch tab {
                    case .antigravity: AgyView(store: store)
                    case .claude: ClaudeView(store: store)
                    }
                }
                .padding(8)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Carbon())
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.border, lineWidth: 1))
        .foregroundColor(Theme.text)
        .font(.system(size: 11).monospacedDigit())
        .preferredColorScheme(.dark)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Circle().fill(Theme.color(store.overall)).frame(width: 8, height: 8)
                .accessibilityLabel("Overall status: \(store.overall.rawValue)")
            Text("Agent Monitor").font(.system(size: 12, weight: .semibold))
            Spacer()
            iconButton(panel.pinned ? "pin.fill" : "pin", panel.pinned ? "Stop keeping on top" : "Keep on top",
                       color: panel.pinned ? Theme.accent : Theme.muted) { panel.onPin(!panel.pinned) }
            iconButton("xmark", "Hide panel", color: Theme.muted) { panel.onClose() }
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(DragArea())
        .background(Carbon())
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
            ForEach(MonitorTab.allCases, id: \.self) { t in
                let status = t == .antigravity ? store.agyStatus : store.claudeStatus
                Button { tab = t } label: {
                    HStack(spacing: 6) {
                        Circle().fill(Theme.color(status)).frame(width: 6, height: 6)
                        Text(t.rawValue).font(.system(size: 12, weight: .medium))
                    }
                    .foregroundColor(tab == t ? Theme.text : Theme.muted)
                    .frame(maxWidth: .infinity).frame(height: 26)
                    .background(tab == t ? Theme.surface2 : Color.clear)
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(tab == t ? Theme.accent : Color.clear).frame(height: 2)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(tab == t ? .isSelected : [])
            }
        }
        .background(Carbon())
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.border).frame(height: 1) }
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
            Row("Plan limit", "not exposed by CLI")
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
        .background(Capsule().fill(Theme.bg))
        .overlay(Capsule().strokeBorder(Theme.color(status), lineWidth: 1))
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
