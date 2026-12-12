# Agent Monitor

A small macOS (13+) menu-bar app and floating panel that shows what the Antigravity and Claude Code command-line tools are doing, and your Antigravity plan and Grok usage. It only reads, except that, when you ask, **Sign out** runs Claude Code's own sign-out command, and Antigravity's **Sign in** opens `agy` in Terminal.

## Install

    bash install.sh              # build, copy to ~/Applications, launch
    bash install.sh --login      # same, and start at login
    bash install.sh --uninstall  # remove the app and the login item

Build only: `bash build.sh`. Run the self-test: `build-output/AgentMonitor.app/Contents/MacOS/AgentMonitor --selftest`.

## Windows

A Windows 10/11 version lives in `windows/` (C#, .NET 8). Same tabs, Simple view, usage and warnings; it sits in the notification area instead of the menu bar.

    bash windows/build.sh        # self-test, then build-output/windows/AgentMonitor.exe

Copy `AgentMonitor.exe` to the PC and run it; no .NET install is needed. It has not yet been run on Windows. Details: `docs/map/parts/windows.md`.

## Use

- Click the menu-bar icon to show or hide the panel. Right-click it to quit.
- The gear opens Settings. The pin keeps the panel on top. Drag the header to move it.
- Drag an edge or corner to resize the panel. It grows as tall as the screen but stays one column wide (at most 560 pt). In Simple view the width is fixed (280 pt) and only the height changes.
- The button left of the gear switches between detailed and Simple view (see below).
- Icon color: red = error, yellow = not signed in, green = running, gray = idle or unknown. It follows the local tool status of the visible tabs.

The app always has a Dock icon. It shows a progress ring while agents are working and bounces once when a job fails. Clicking the Dock icon shows the panel.

### Simple view

Off by default. It stacks a Grok usage card and the visible agents, each with its status. Antigravity adds one usage bar and that limit's reset time: a used-up limit if there is one, else the fullest 5h limit, else the fullest limit. Claude adds its sign-in status and a **Usage: open in browser** link. A signed-in agent says so; one known to be signed out shows a **Sign in** link instead, and a triangle marks a warning (hover for the text). Each agent also has one line for its latest activity and how long ago it was (hover for the whole line). The panel's height fits the content. Turning it off restores the detailed size. The choice is remembered, and the menu-bar tooltip lists each agent's status.

## Settings

| Setting | Effect (applied immediately) |
| --- | --- |
| Refresh every 5 / 10 / 30 / 60 s | Local files are read at this interval, the two status commands at most every 30 s, and `agy usage --json` at most every 2 minutes (more often only while a sign-in is pending). |
| Show Antigravity / Claude tab | At least one stays visible. With the Antigravity tab hidden, `agy usage` is not run on the schedule, only when you open Settings. |
| Show Grok tab | Hides the Grok tab and the Grok card in Simple view. While hidden, the Grok files are read only when you open Settings. |
| Launch at login | Writes or removes `~/Library/LaunchAgents/local.agentmonitor.plist`, with the same content as `install.sh --login`. It starts the copy in `~/Applications`, so install that first. |
| Always on top (pinned) | The same state as the push pin. |
| Simple view | The same state as the header button. |
| Reset window size | Restores the default panel size. |
| Save Stream Deck pack… | Asks for a folder and saves `AgentMonitor Stream Deck` there: a layout guide (`GUIDE.md`) for the Stream Deck XL with Claude, Antigravity, Grok and Azure rows, plus launch and focus scripts for Mac and Windows. It only saves files you pick a place for; the app runs none of them. The source is `streamdeck/`. |
| Accounts | Status for Claude and Antigravity; Sign in when signed out; Sign out for Claude when signed in. Grok has no sign-in: its row shows which file the usage came from, when it was updated, whether it is stale, and any read error. |
| Error log | Open it, see the last line, or clear it. |

## Sign in and out

**Sign in** (in Settings, a tab, or Simple view) is shown only when an account is known to be signed out. A signed-in account shows **Signed in** instead, and no button is offered while the status is unknown. Claude is signed in when `claude auth status` reports `loggedIn`; Antigravity when `agy usage --json` returns `SUCCESS` with quota groups. The app has no sign-in window of its own, no web view, no saved passwords, and no website cookie store.

- **Claude:** other apps may not offer Claude sign-in, so **Copy sign-in command** copies `claude auth login` for you to run in a terminal. The app then checks `claude auth status` every 5 s for up to 5 minutes.
- **Antigravity:** `agy` has no sign-in subcommand or sign-in webpage; it signs in on its first interactive run. The app opens Terminal running `agy` (`~/.local/bin/agy` first) through a small script, `agent-monitor-signin/agy-sign-in.command` in your temporary folder. Finish signing in there; the app checks `agy usage --json` every 5 s for up to 5 minutes. The Terminal window is yours to close. If `agy` is not installed, the app shows a warning.
- **Sign out:** for Claude, after you confirm, the app runs `claude auth logout`, which signs Claude Code out on this Mac. There is no Antigravity sign-out here; use the Antigravity app.

## Plan usage

- **Antigravity:** from `agy usage --json`: each model group's weekly and 5h limits, percent remaining, and reset time. A reset time of 1970-01-01 is treated as none. Only the figures under `command.data.groups` are used. If a read fails, the tab shows a warning and keeps the last good values, marked stale.
- **Claude:** the CLI has no usage or quota command, and nothing on the Mac records plan limits, so the app shows no limits. It shows **tokens today** across every Claude Code session (terminal, desktop app, headless and sandboxed, subagents included), counted from the transcripts in `~/.claude/projects`, the plan status from `claude auth status`, and a **Usage: open in browser** link to `https://claude.ai/settings/usage`.

- **Grok:** its own tab (a card on top in Simple view), with no sign-in: plan, weekly percent used, reset time, credits left, and a **Usage & Billing** link to `https://grok.com/dashboard`. It reads two local files at the refresh interval:
  - `~/Library/Application Support/AgentMonitor/grok-usage.json`, which the app does not write, with `fetchedAt`, `plan`, `percentUsed`, `sharedWithOtherApps`, `resetAt`, `creditsLeftUsd`, and `bots` (`name`, `sharePercent`). `fetchedAt` and `percentUsed` are required. It is marked stale after 12 hours.
  - Only when **Read Grok Bot cache (unofficial)** is on in Settings (off by default): the `*.weekly-usage.cache` blob in `~/Library/Application Support/Grok Bot/sand-client-persistence`. Its format may change without notice; if it is missing, expired, or unreadable it is ignored.

  The newer reading wins. The cache has no bot shares or sharing note, so those still come from a file under 12 hours old. A failed read keeps the last good values, marked stale.

The parsers are in `Sources/Usage.swift`; file reads, sign-in, and the addresses are in `Sources/Accounts.swift`.

**What is not verified**

- The `agy usage --json` parser has been tested only on sample output. A signed-out `agy` has not been observed: it is recognised by phrases such as "not signed in" or "authentication required", and anything else is shown as a read failure.
- Neither sign-in (Claude by its command, Antigravity in Terminal) has been run end to end.

### Left over from earlier versions

Earlier versions signed in inside the app. This version does not read or delete what they stored: any Keychain items named **Agent Monitor (host)** (delete them in Keychain Access) and website data kept by the app under `~/Library/WebKit`.

## Error log

`~/Library/Logs/AgentMonitor/errors.log`, one `time [source] message` line per error with the local UTC offset. It covers failed sign-ins and sign-outs, usage read and parse failures, file read errors, and status command failures. It holds no command output. The same error is written at most once per 10 minutes, with a repeat count when it is next written. At about 1 MB it is moved to `errors.log.1`, replacing the previous one.

## What the values mean

- **Error** means the newest saved result failed. It stays until a newer result appears or a run is active.
- **Running** is a guess from file activity: the last 60 s for Antigravity, 90 s for Claude Code.
- A saved run's start time is the file's save time minus the run's duration.
- **Cost today** counts only saved headless results: `/tmp/claude-*.json`, and result files in `/tmp/claude/`, `/tmp/claude-<uid>/` and the temporary folder, where sandboxed jobs may write.
- **Tokens today** counts every reply logged today in any Claude Code transcript. Each transcript is read once, then only what is added.
- **Recent tokens** count only the last 256 KB of a session file. Repeated identical usage entries are counted once, so this is an estimate.
- In the usage bars, the filled part is always the amount used.

## Privacy

- It reads and runs nothing of Claude Code, Antigravity or Grok until you allow that tool. It asks on first open (no box is ticked for you), and Settings lets you change it. The terms are in [`site/privacy.html`](site/privacy.html).
- The app itself does not load claude.ai or Google pages and makes no network requests of its own. It only runs the documented command-line tools and asks macOS to open addresses in your default browser.
- The only commands it runs are `agy remote-control status`, `agy usage --json`, `claude auth status`, and, when you ask, `claude auth logout` and `agy` in a Terminal window. Those tools make their own network requests.
- It stores no passwords. It does not read browser cookies, browser password stores, Keychain items, or sign-in tokens.
- Nothing else leaves the Mac. The app has no server, analytics, or update check of its own.
- Usage values are kept in memory only. Command output is never saved or logged.
- It keeps no prompts or Claude replies, and hides email addresses. The Antigravity tab and Simple view show one short line of the last error, never a reply; without a saved Antigravity result or log, Simple view shows the last daemon log line.

## Web version

`bash web/run.sh` starts a read-only server on your own computer and prints the address to open. It needs the .NET SDK; the web download on the releases page does not. Details: `web/CONTEXT.md`.
