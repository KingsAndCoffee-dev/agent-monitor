# Agent Monitor

A small macOS (13+) menu-bar app and floating panel that shows what the Antigravity and Claude Code command-line tools are doing and, after you sign in, your plan usage. It only reads; it never changes anything in either tool or account.

## Install

    bash install.sh              # build, copy to ~/Applications, launch
    bash install.sh --login      # same, and start at login
    bash install.sh --uninstall  # remove the app and the login item

Build only: `bash build.sh`. Run the self-test: `build-output/AgentMonitor.app/Contents/MacOS/AgentMonitor --selftest`.

## Use

- Click the menu-bar icon to show or hide the panel. Right-click it to quit.
- The gear opens Settings. The pin keeps the panel on top. Drag the header to move it.
- The button left of the gear switches between detailed and Simple view (see below).
- Icon color: red = error, yellow = not signed in, green = running, gray = idle or unknown. It follows the local tool status of the visible tabs.

While a Settings or sign-in window is open the app also shows a Dock icon, so that typing and paste work.

### Simple view

Off by default. It stacks the visible agents, each with its status, one usage bar, and that limit's reset time. The bar is a used-up limit if there is one, else the fullest session or 5h limit, else the fullest limit. An agent that is not signed in shows a **Sign in** link, and a triangle marks a source warning (hover for the text). The panel's height fits the content. Turning it off restores the detailed size. The choice is remembered, and the menu-bar tooltip lists each agent's status.

## Settings

| Setting | Effect (applied immediately) |
| --- | --- |
| Refresh every 5 / 10 / 30 / 60 s | Local files are read at this interval, the two status commands at most every 30 s, and web usage pages at most every 2 minutes. |
| Show Antigravity / Claude tab | At least one stays visible. A hidden tab's web page is not read. |
| Launch at login | Writes or removes `~/Library/LaunchAgents/local.agentmonitor.plist`, with the same content as `install.sh --login`. It starts the copy in `~/Applications`, so install that first. |
| Always on top (pinned) | The same state as the push pin. |
| Simple view | The same state as the header button. |
| Reset window size | Restores the default panel size. |
| Accounts | Status, Sign in and Sign out for Claude and Antigravity. |
| Error log | Open it, see the last line, or clear it. |

## Plan usage (sign-in)

**Sign in** opens the provider's own page in a window inside the app. The window shows the host you are typing into. **Sign out** deletes that provider's cookies and other website data from the app. Once signed in, the app loads the usage page in an invisible web view, reads its visible text, and keeps only the fields below. If a read fails, the tab shows a warning and keeps the last good values, marked stale.

| | Claude | Antigravity |
| --- | --- | --- |
| Sign-in page | `https://claude.ai/login` | `https://accounts.google.com/ServiceLogin`, continuing to `https://antigravity.google.com/` |
| Usage page | `https://claude.ai/settings/usage` | `https://antigravity.google.com/`, then `https://one.google.com/ai` |
| Fields | Plan, current session and weekly % used with reset times, extra-usage amounts | Plan, Gemini and Claude/GPT weekly and 5h limits with reset times, model, money spent, AI credits |
| Change URLs in | `Sources/ClaudeScraper.swift` | `Sources/AntigravityScraper.swift` |

The text parsers are in `Sources/WebParsers.swift`.

**What is not verified**

- **Antigravity usage pages are unverified.** Neither address is confirmed to show quota. Antigravity's documentation puts quota in the app's Settings page and in the CLI's `/usage` panel. `antigravity.google.com` is the Remote Control web app, which may need a connected machine and further clicks to reach that page. Expect a "no quota data found" warning unless one of these pages shows it directly. The parser follows the documented labels and has been tested only on sample text.
- **The Claude usage page has not been tested against a real signed-in account.** The address is the known one, but the parser has been tested only on sample text, so a wording or layout change can produce a warning.
- Sign-in in an embedded web view has not been tested. Google or Claude may refuse it. Passkeys may not work there, and an emailed Claude sign-in link opens in your normal browser, not in the app.

On macOS 14 and later each provider has its own web data store. On macOS 13 both use the app's default store, and sign out removes data by domain.

### Saved passwords

The sign-in windows and their popups have their own password save and fill, because an embedded web view does not get Safari's iCloud Keychain AutoFill. Passwords saved in Safari or the Passwords app are not read.

- After you submit a password on `claude.ai`, `accounts.google.com` or `google.com`, the app asks **Save password for <host>?** Nothing is saved unless you choose **Save**.
- When a sign-in page has a saved login, **Fill saved login** appears at the top right of the window. Nothing is filled until you click it. On Google's two-step page, click it once for the email and again for the password.
- Items are Keychain internet passwords named **Agent Monitor (host)**. Delete them in Keychain Access. Sign out does not remove them.
- The app is signed ad hoc, so after a rebuild macOS may ask you to allow it to read a saved password.
- Claude's sign-in is normally an emailed link or Google, so there may be no Claude password to save.

Credentials are never written to the error log, preferences, files, or standard output.

### Google One Tap

The sign-in windows block Google's automatic "Sign in with Google" prompt: its frames are blocked and `google.accounts.id.prompt` is made to do nothing. The GSI library and the official button are not blocked, so **Continue with Google** should still work. This has not been tested with a real sign-in. The rules are in `Sources/OneTapBlock.swift`.

## Error log

`~/Library/Logs/AgentMonitor/errors.log`, one `time [source] message` line per error with the local UTC offset. It covers failed sign-ins, usage read and parse failures, file read errors, and status command failures. It holds no page content. The same error is written at most once per 10 minutes, with a repeat count when it is next written. At about 1 MB it is moved to `errors.log.1`, replacing the previous one.

## What the values mean

- **Error** means the newest saved result failed. It stays until a newer result appears or a run is active.
- **Running** is a guess from file activity: the last 60 s for Antigravity, 90 s for Claude Code.
- A saved run's start time is the file's save time minus the run's duration.
- **Cost today** counts only saved results in `/tmp/claude-*.json`.
- **Recent tokens** count only the last 256 KB of a session file. Repeated identical usage entries are counted once, so this is an estimate.
- In the usage bars, the filled part is always the amount used.

## Privacy

- The app makes network requests only through its embedded web views, to claude.ai and Google/Antigravity pages, for sign-in and signed-in usage. Those pages load their own resources as they would in a browser. Nothing is loaded for a provider until you sign in to it.
- Nothing else leaves the Mac. The app has no server, analytics, or update check of its own.
- It stores a password only when you choose Save, and only in the macOS Keychain. Sign-in windows never log credentials. Sessions stay in the WKWebView website data store, and the app does not read cookie values or tokens. Outside the Keychain it saves only a yes/no "signed in" flag per provider.
- Usage values are kept in memory only. Page text and HTML are never saved or logged.
- It keeps no prompts or Claude replies, and hides email addresses. The Antigravity tab shows one short line of the last error or response.
- The only commands it runs are `agy remote-control status` and `claude auth status`. Those tools may make their own network requests.
