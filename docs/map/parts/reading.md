# Reading: Store and Parse

Files: `Sources/Store.swift`, `Sources/Parsers.swift`, `Sources/TokenLedger.swift`, `Sources/RecentActivity.swift`

## What it does
`Store` owns everything read from disk and from the two status commands, and the only list of commands the app may run (`Command`). `Parse` turns raw text into typed models with no file or process access.

## How it runs
1. `AppDelegate.observeSettings()` passes the refresh interval (5 / 10 / 30 / 60 s) to `Store.start(every:)`. It fires once at launch with the saved value.
2. File timer on queue `agentmonitor.files`, every interval: `readAgy`, `readClaude`, and optional `readTodos` for Project Toolkit lists (paths in `../inputs.md`). `ParseCache` skips files whose path, date and size are unchanged.
3. Command timer on `agentmonitor.commands`, every `max(interval, 30)` s: `agy remote-control status` and `claude auth status`.
4. `TokenLedger.update` reads every transcript changed today (and its subagents) from where it stopped last time, at most 8 MB per file per refresh, whole lines only. It keeps today's tokens per reply id, resets at midnight, and starts a file over if it shrank. Results go to `ClaudeFiles.todayTokens`, `todaySessions` and each listed `Transcript.todayTokens`.
5. New values are published on the main queue only when they changed, then `store.onChange` runs the icon and failure checks (`indicators.md`).

## Key pieces
- `Command.run()`: blocking, 5 s timeout (20 s for usage and sign-out), output capped at 64 KB, kills only its own child. Looks in `~/.local/bin`, `/opt/homebrew/bin`, `/usr/local/bin`, then `PATH`.
- `Files`: read-only, skips links and special files; errors log the file name only.
- Models: `AgyRun`, `AgyLog`, `ClaudeRun`, `Transcript`, `AuthStatus`, `Tokens`, `RunStatus`, `TodoItem`, `TodoList`, `TodoFiles`.
- Status: `agyStatus`, `claudeStatus`, `overall` (Error, then Not signed in, then Running, then Idle; hidden tabs don't count). An Antigravity error older than 120 s no longer shows as Error.
- Project identity: `Parse.projectFromPath`, `Parse.projectFromClaudeFolder`.
- Loops and installs: `Parse.classifyCommand`, `fnv1a64`, `detectRepeatingAction` keep hashes and labels, never the command text.
- Privacy helpers: `maskEmails`, `oneLine` (120 chars), `shortID`. Formatting: `Fmt`.
- `Store.claudeResultFiles()`: headless results from `/tmp` and the folders sandboxed jobs can write to; `Parse.looksLikeClaudeResult` checks the first 256 bytes.
- `Parse.replyUsage`: reply id, time and tokens only; no text is decoded.
- `RecentActivity.line` gives Simple view its one-line latest activity.

## Careful
- Prompt and reply text is thrown away on purpose. Don't add fields that keep it.
- Headless runs also leave transcripts, so their tokens are already in "Tokens today". Don't add result-file tokens to it.
- Every parser change needs a `check(...)` in `Sources/SelfTest.swift`.
- `Store`'s 90 s Claude running window must equal `ProjectMonitor.claudeActiveWindow`.
