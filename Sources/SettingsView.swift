import AppKit
import SwiftUI

/// The newest error line. An object rather than @State, whose macro plugin the
/// Command Line Tools do not ship.
final class LastError: ObservableObject {
    @Published private(set) var line: String?
    func read() { line = ErrorLog.shared.lastLine() }
}

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var accounts: Accounts
    let resetSize: () -> Void
    let signOutClaude: () -> Void
    @StateObject private var lastError = LastError()
    @StateObject private var deckExport = StreamDeckExport()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                heading("General")
                Card { general }
                heading("Permissions")
                Card {
                    Text("A tool is read only while its switch is on.").foregroundColor(Theme.muted)
                    ForEach(Consent.Source.allCases, id: \.self) { s in
                        toggle("Read \(s.title)", Binding(get: { settings.allows(s) }, set: { settings.allow(s, $0) }))
                    }
                    Button("Privacy and terms") { NSWorkspace.shared.open(Consent.privacy) }
                }
                heading("Accounts")
                ForEach(Provider.allCases, id: \.self) { p in Card { account(p) } }
                Card { grokAccount }
                Text("Claude sign-in: run claude auth login in a terminal; Antigravity sign-in opens Terminal running agy. "
                     + "Grok has no sign-in here. Agent Monitor never sees your password.")
                    .foregroundColor(Theme.muted).fixedSize(horizontal: false, vertical: true)
                heading("Stream Deck")
                Card { streamDeck }
                heading("Error log")
                Card { errorLog }
            }
            .padding(10)
        }
        .frame(minWidth: Theme.settingsMin.width, maxWidth: .infinity,
               minHeight: Theme.settingsMin.height, maxHeight: .infinity)
        .background(GlassBackground().ignoresSafeArea())
        .foregroundColor(Theme.text)
        .font(.subheadline.monospacedDigit())
        .tint(Theme.accent)
        .environment(\.colorScheme, .dark)
        .preferredColorScheme(.dark)
        .onAppear { lastError.read() }
        .onReceive(NotificationCenter.default.publisher(for: ErrorLog.didChange)) { _ in lastError.read() }
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(.callout.weight(.semibold)).padding(.top, 4)
    }

    private func toggle(_ label: String, _ isOn: Binding<Bool>) -> some View {
        HStack {
            Text(label).foregroundColor(Theme.muted)
            Spacer()
            Toggle(label, isOn: isOn).labelsHidden().toggleStyle(.switch).controlSize(.mini)
        }
    }

    @ViewBuilder private var general: some View {
        HStack {
            Text("Refresh every").foregroundColor(Theme.muted)
            Spacer()
            Picker("Refresh every", selection: $settings.refreshSeconds) {
                ForEach(AppSettings.intervals, id: \.self) { Text("\($0) s").tag($0) }
            }
            .labelsHidden().pickerStyle(.segmented).fixedSize()
        }
        Text("Antigravity usage is read at most every 2 minutes; Grok usage at every refresh.")
            .foregroundColor(Theme.muted).fixedSize(horizontal: false, vertical: true)
        // The last visible tab cannot be switched off.
        toggle("Show Antigravity tab", $settings.showAntigravity)
            .disabled(settings.showAntigravity && !settings.showClaude)
        toggle("Show Claude tab", $settings.showClaude)
            .disabled(settings.showClaude && !settings.showAntigravity)
        toggle("Show Grok tab", $settings.showGrok)
        toggle("Show System tab (RAM / CPU)", $settings.showSystem)
        toggle("Confirm before quitting apps", $settings.confirmProcessActions)
        toggle("Launch at login", Binding(get: { settings.launchAtLogin },
                                          set: { settings.setLaunchAtLogin($0) }))
        if settings.launchAtLogin && !FileManager.default.isExecutableFile(atPath: LaunchAgent.installedExecutable) {
            WarningRow(message: "Login starts ~/Applications/AgentMonitor.app, which is not installed.")
        }
        toggle("Always on top (pinned)", $settings.pinned)
        toggle("Simple view", $settings.simpleView)
        Button("Reset window size", action: resetSize)
    }

    @ViewBuilder private func account(_ p: Provider) -> some View {
        let a = accounts[p]
        HStack {
            Text(p.title).font(.callout.weight(.medium))
            Spacer()
            Circle().fill(a.warning != nil ? Theme.danger : (a.signedIn == true ? Theme.success : Theme.warning))
                .frame(width: 7, height: 7)
            Text(a.detail)
        }
        if let message = a.warning { WarningRow(message: message) }
        if a.waiting { WaitingText(provider: p) }
        // When signed in, the status line above says so in place of the button.
        if a.signedIn == false {
            Button(p == .claude ? "Copy sign-in command" : "Sign in") { accounts.signIn(p) }
        } else if a.signedIn == true && p == .claude {
            Button("Sign out…", action: signOutClaude)
        }
        if p == .antigravity {
            Text("To sign out, use the Antigravity app.").foregroundColor(Theme.muted)
        }
    }

    /// Grok has nothing to sign in to: it shows where its usage comes from instead.
    @ViewBuilder private var grokAccount: some View {
        let g = accounts.grok, now = Date()
        HStack {
            Text("Grok").font(.callout.weight(.medium))
            Spacer()
            Circle().fill(g.statusColor(now: now)).frame(width: 7, height: 7)
            Text(g.sourceText(now: now))
        }
        if let message = g.warning { WarningRow(message: message) }
        if let r = g.reading {
            Text("Updated \(Fmt.ago(r.updated, now: now))").foregroundColor(Theme.muted)
        }
        toggle("Read Grok Bot cache (unofficial)", $settings.readGrokBotCache)
        Text("Read from ~/Library/Application Support/AgentMonitor/grok-usage.json. "
             + "The switch above also reads Grok Bot's weekly-usage cache, which xAI does not support.")
            .foregroundColor(Theme.muted).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
    }

    @ViewBuilder private var streamDeck: some View {
        Text("A ready-made Stream Deck XL layout for Claude, Antigravity, Grok and Azure, with scripts for Mac and Windows. "
             + "It is saved to a folder you pick; Agent Monitor does not run it.")
            .foregroundColor(Theme.muted).fixedSize(horizontal: false, vertical: true)
        Button("Save Stream Deck pack…") { deckExport.choose() }
        if let message = deckExport.message {
            if deckExport.failed { WarningRow(message: message) }
            else { Text(message).foregroundColor(Theme.muted).fixedSize(horizontal: false, vertical: true) }
        }
    }

    @ViewBuilder private var errorLog: some View {
        Text("~/Library/Logs/AgentMonitor/errors.log").foregroundColor(Theme.muted).textSelection(.enabled)
        Text(lastError.line ?? "No errors logged")
            .foregroundColor(lastError.line == nil ? Theme.muted : Theme.text)
            .lineLimit(3).textSelection(.enabled).help(lastError.line ?? "")
        HStack {
            Button("Open error log") {
                ErrorLog.shared.ensureExists()
                NSWorkspace.shared.open(ErrorLog.shared.file)
            }
            Button("Clear log") { ErrorLog.shared.clear() }
        }
    }
}
