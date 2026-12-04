import AppKit
import SwiftUI

// Account and quota cards.

struct AgyUsageCard: View {
    let account: Account
    let signIn: () -> Void

    var body: some View {
        Card {
            HStack {
                Text("Plan usage (agy usage)").foregroundColor(Theme.muted)
                Spacer()
                if let updated = account.updated {
                    Text("\(account.warning == nil ? "Updated" : "Stale, from") \(Fmt.time(updated))")
                        .foregroundColor(account.warning == nil ? Theme.muted : Theme.warning)
                }
            }
            if let warning = account.warning { WarningRow(message: warning) }
            if account.signedIn == false {
                Text("Not signed in").foregroundColor(Theme.warning)
                LinkButton("Sign in", action: signIn)
            } else if let usage = account.usage {
                values(usage).opacity(account.warning == nil ? 1 : 0.6)
            } else if account.warning == nil {
                Text("Loading…").foregroundColor(Theme.muted)
            } else {
                // The failure may be a sign-in problem the app did not recognise.
                Text("No usage data").foregroundColor(Theme.muted)
                LinkButton("Sign in", action: signIn)
            }
            if account.waiting { WaitingText(provider: .antigravity) }
        }
    }

    private func values(_ u: QuotaUsage) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(u.limits.enumerated()), id: \.offset) { i, limit in
                if let group = limit.group, i == 0 || u.limits[i - 1].group != group {
                    Text(group).fontWeight(.semibold).padding(.top, 2)
                }
                limitRow(limit)
            }
        }
    }

    private func limitRow(_ limit: UsageLimit) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Row(limit.name, limit.percentText)
            UsageBar(used: limit.usedFraction)
            if let reset = limit.reset {
                Text("Resets \(Fmt.reset(reset))").foregroundColor(Theme.muted).font(.system(size: 10))
            }
        }
    }
}

/// Claude has no usage command, so there are no figures, only a link.
struct ClaudeAccountCard: View {
    let account: Account
    let signIn: () -> Void

    var body: some View {
        Card {
            Row("Plan status", account.detail)
            if let warning = account.warning { WarningRow(message: warning) }
            if account.signedIn != false { UsageLink() }
            if account.signedIn != true { LinkButton("Sign in", action: signIn) }
            if account.waiting { WaitingText(provider: .claude) }
        }
    }
}

struct LinkButton: View {
    let label: String
    let action: () -> Void

    init(_ label: String, action: @escaping () -> Void) {
        self.label = label
        self.action = action
    }

    var body: some View {
        Button(action: action) { Text(label).foregroundColor(Theme.accent).underline() }
            .buttonStyle(.plain)
    }
}

struct UsageLink: View {
    var body: some View {
        LinkButton("Usage: open in browser") {
            if !NSWorkspace.shared.open(Links.claudeUsage) {
                ErrorLog.shared.log("claude-usage", "could not open the default browser")
            }
        }
        .help(Links.claudeUsage.absoluteString)
    }
}

struct WaitingText: View {
    let provider: Provider

    var body: some View {
        Text(provider == .claude
             ? "Finish signing in in your browser…"
             : "Finish signing in in your browser… If this does not change, sign in from the Antigravity app or agy.")
            .foregroundColor(Theme.muted).fixedSize(horizontal: false, vertical: true)
    }
}
