# Accounts, usage and sign-in

Files: `Sources/Accounts.swift`, `Sources/Usage.swift`, `Sources/AccountViews.swift`

## What it does
Keeps sign-in state for Claude and Antigravity, reads Antigravity and Grok usage, and runs sign-in and sign-out when the user asks.

## How it runs
- **Timer:** `Accounts.schedule(every:)` (same interval as `Store`) calls `refreshIfDue()`. That reads the two Grok files on `agentmonitor.grok` while the Grok tab is shown, and runs `agy usage --json` on `agentmonitor.usage` at most every 120 s, only while the Antigravity tab is shown (Settings passes `evenIfHidden`).
- **Claude state** follows `store.$commands` (`claude auth status`). **Antigravity state** comes from `AgyUsage.parse`, and is written back to `store.agySignedIn` so an old daemon log line can't say "Not signed in" over a good read.
- **Sign in:** `signIn(_:)` starts a poll every 5 s for up to 5 min.
  - Claude: only copies `claude auth login` (`Accounts.claudeSignInCommand`) for the user to run, because other apps may not offer Claude sign-in. Polls `claude auth status`.
  - Antigravity: writes `agy-sign-in.command` (`agySignInScript`) to the temporary folder and opens it in Terminal. Polls `agy usage --json`.
  - No sign-in after 5 min: a warning and one error-log line.
- **Sign out (Claude only):** `signOutClaude()` → `Store.logout` → `claude auth logout`, then a fresh status.

## Key pieces
- `Provider`, `Links`, `GrokFiles`, `Account` (`signedIn: Bool?`, nil means unknown; `usage`, `updated`, `warning`, `waiting`).
- `UsageLimit`, `QuotaUsage.headline` (a used-up limit, else the fullest 5h, else the fullest), `UsageResult`.
- `GrokReading`, `GrokUsageState.choose` (the newer reading wins; bot shares only from a file under 12 h old), `GrokUsage.parseFile`, `parseCache`.
- The Grok Bot cache is read only when `AppSettings.readGrokBotCache` is on (off by default; unofficial source).
- Grok has its own **Grok** tab, hidden with **Show Grok tab** (`AppSettings.showGrok`; can be off even when it is the last usage tab). Hidden means no Grok reads, except when Settings opens. Simple view stacks the Grok card on top while it is shown.
- Settings › Accounts has a Grok row with no sign-in: `GrokUsageState.sourceText` (usage file / Grok Bot cache / no data, plus "stale"), the last update, any read warning, and where the data comes from. `statusColor(now:)` colours both that row and the tab dot.
- Views: `AgyUsageCard`, `ClaudeAccountCard`, `GrokUsageCard`, `LinkButton`, `UsageLink`, `WaitingText`.

## Careful
- Sign-in and sign-out change Claude Code for the whole Mac.
- Failure reasons are fixed short strings, never command output. A failed read keeps the last values, marked stale.
- Claude has no usage command and no local record of its plan limits, so the app shows tokens (see `reading.md`) and a usage link, not limits. Neither sign-in has been run end to end.
