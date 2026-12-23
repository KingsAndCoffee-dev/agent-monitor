# Inputs and outputs

Everything the app reads but does not own, and the little it writes. If one of these changes shape, the matching parser breaks quietly; add a self-test case when you adapt to it.

## Read

| Input | Comes from | Read by | Watch for |
| --- | --- | --- | --- |
| `/tmp/agy*.json` | Antigravity headless runs | `Store.readAgy` → `Parse.agyRun` | Undocumented keys (`conversation_id`, `status`, `error`, `duration_seconds`, `num_turns`, `usage`) |
| `/tmp/agy.log` (last 200 KB) | Antigravity | `Parse.agyLog` | glog lines; `llm_monitor.go` model lines must not set the model |
| `~/Library/Logs/antigravity-cli-daemon.log` (last 8 KB) | `agy` daemon | `Parse.lastLine` | Free text; emails masked |
| `/tmp/claude-*.json`, plus result files in `/tmp/claude/`, `/tmp/claude-<uid>/` and `claude-*.json` in the temporary folder (where sandboxed jobs may write) | Headless `claude -p --output-format json` runs whose output was saved there; outside `/tmp/claude-*.json` a file counts only if it starts like a result (checked: each is a `type: "result"` object with `total_cost_usd`, `usage`, `modelUsage`, `num_turns`, `permission_denials`) | `Store.readClaude` → `Parse.claudeRun` | The only source for "Cost today"; whatever saves them is outside this app |
| `~/.claude/projects/<encoded path>/*.jsonl` (last 256 KB, 2 per project, 10 total) | Claude Code sessions: terminal, desktop app, headless and sandboxed | `Parse.transcript` | Folder-name encoding drives `Parse.projectFromClaudeFolder` |
| Same transcripts changed today, plus `<session>/subagents/*.jsonl` (read from where the last read stopped) | Claude Code | `TokenLedger` → `Parse.replyUsage` | One reply spans several lines with the same `message.id`; the last one counts |
| `agy remote-control status` | `agy` | `Store.refreshCommands` | `Daemon state = …` line |
| `agy usage --json` | `agy` (uses the network) | `Accounts.readUsage` → `AgyUsage.parse` | Only `command.data.groups`; reset 1970-01-01 means none |
| `claude auth status` | Claude Code | `Store.readAuth` | Signed out exits non-zero but still prints JSON with `loggedIn` |
| `~/Library/Application Support/AgentMonitor/grok-usage.json` | Written by something else, never this app | `GrokFiles.readUsage` | `fetchedAt`, `percentUsed` required; stale after 12 h |
| `~/Library/Application Support/Grok Bot/sand-client-persistence/*.weekly-usage.cache` | Grok Bot (unofficial) | `GrokFiles.readCache` | Can change without notice; ignored if unreadable |
| `~/AI-TODO.md` and `<project>/AI-TODO.md` (or `<project>/TODO.md` when `toolkit/` or `gate.json` exists) | Project Toolkit (optional) | `Store.readTodos` → `Parse.todoList` | Completely optional; hidden when absent; emails masked |

## Written

- `~/Library/Logs/AgentMonitor/errors.log` (rotates to `errors.log.1` at about 1 MB)
- `~/Library/LaunchAgents/local.agentmonitor.plist`, only when Launch at login is on
- `$TMPDIR/agent-monitor-signin/agy-sign-in.command`, only for an Antigravity sign-in
- UserDefaults: `AgentMonitorPanel` frame, `detailedPanelSize`, `panelVisible`, settings
