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
            if !Consent.allows(.antigravity) {
                Text("Permission not given. Allow it in Settings.").foregroundColor(Theme.muted)
            } else if account.signedIn == false {
                Text("Not signed in").foregroundColor(Theme.warning)
                LinkButton("Sign in", action: signIn)
            } else {
                if account.signedIn == true { Text("Signed in").foregroundColor(Theme.success) }
                if let usage = account.usage {
                    values(usage).opacity(account.warning == nil ? 1 : 0.6)
                } else {
                    Text(account.warning == nil ? "Checking…" : "No usage data").foregroundColor(Theme.muted)
                }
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
                Text("Resets \(Fmt.reset(reset))").foregroundColor(Theme.muted).font(.caption)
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
            if account.signedIn == false { LinkButton("Copy sign-in command", action: signIn) }
            if account.waiting { WaitingText(provider: .claude) }
        }
    }
}

/// Grok is not a monitored agent: no sign-in, status, or toggle, only usage.
extension GrokUsageState {
    /// The Grok tab dot and the Settings row: green fresh, amber stale or failing, gray no data.
    func statusColor(now: Date) -> Color {
        if warning != nil || isStale(now: now) { return Theme.warning }
        return reading == nil ? Theme.muted : Theme.success
    }
}

struct GrokUsageCard: View {
    let state: GrokUsageState
    let now: Date
    var compact = false     // Simple view

    var body: some View {
        Card {
            Text("Grok usage")
                .font(compact ? .callout.weight(.medium) : .subheadline)
                .foregroundColor(compact ? Theme.text : Theme.muted)
            if let warning = state.warning { WarningRow(message: warning) }
            if let reading = state.reading {
                values(reading).opacity(state.isStale(now: now) ? 0.6 : 1)
                age(reading)
            } else {
                Text(state.warning == nil ? "No usage data yet" : "No usage data")
                    .foregroundColor(Theme.muted)
            }
            UsageLink(label: "Usage & Billing", url: Links.grokUsage, source: "grok-usage")
        }
    }

    private func values(_ reading: GrokReading) -> some View {
        let weekly = reading.weekly
        return VStack(alignment: .leading, spacing: 4) {
            Row("Plan", reading.plan ?? notAvailable)
            Row(weekly.name, weekly.percentText)
            UsageBar(used: weekly.usedFraction)
            Text(weekly.reset.map { "Resets \(Fmt.reset($0))" } ?? "Reset time not available")
                .foregroundColor(Theme.muted).font(.caption)
            Row("Credits left", reading.creditsUsd.map { Fmt.dollars($0) } ?? notAvailable)
            if !compact {
                let top = reading.bots.sorted { $0.sharePercent > $1.sharePercent }.prefix(3)
                ForEach(Array(top.enumerated()), id: \.offset) { _, bot in
                    Text("\(bot.name) \(Int(bot.sharePercent.rounded()))%")
                        .font(.caption).lineLimit(1).help(bot.name)
                }
            }
            if reading.sharedWithOtherApps {
                Text("Limit shared with other apps on this plan")
                    .foregroundColor(Theme.muted).font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func age(_ reading: GrokReading) -> some View {
        let stale = state.isStale(now: now)
        let ago = Fmt.ago(reading.updated, now: now)
        return Text(stale ? "Stale, from \(Fmt.time(reading.updated)) (\(ago))" : "Updated \(ago)")
            .foregroundColor(stale ? Theme.warning : Theme.muted).font(.caption)
            .fixedSize(horizontal: false, vertical: true)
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
    var label = "Usage: open in browser"
    var url = Links.claudeUsage
    var source = "claude-usage"     // for the error log

    var body: some View {
        LinkButton(label) {
            if !NSWorkspace.shared.open(url) {
                ErrorLog.shared.log(source, "could not open the default browser")
            }
        }
        .help(url.absoluteString)
    }
}

struct WaitingText: View {
    let provider: Provider

    var body: some View {
        Text(provider == .claude
             ? "Copied. Run claude auth login in a terminal; this updates by itself."
             : "Finish signing in in the Terminal window running agy… This updates by itself.")
            .foregroundColor(Theme.muted).fixedSize(horizontal: false, vertical: true)
    }
}
