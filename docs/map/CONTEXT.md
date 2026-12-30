# Agent Monitor map

Start here. One read should tell you which file to open next.

Agent Monitor is a read-only macOS menu-bar app and floating panel.
It watches what the Antigravity (`agy`) and Claude Code command-line tools are doing
and shows plan usage for Antigravity and Grok.
Swift only, built with `swiftc` by `build.sh`;
all code is in `Sources/`.
A separate C# port for Windows lives in `windows/` (see `parts/windows.md`).

## How data moves

```
outside files + CLI commands          (inputs.md)
        │
   Store  ── reads on timers, never writes ──┐       (parts/reading.md)
        │                                     │
   Parse  ── typed runs, logs, transcripts    │
        │                                     │
   TokenLedger ── today's tokens, every session │     (parts/reading.md)
        │                                     │
   ProjectMonitor ── projects + warnings      │       (parts/projects.md)
        │                                     │
   JobActivity / FailureTracker               │       (parts/indicators.md)
        │                                     │
   menu-bar cup · Dock ring · bounce    panel views    (parts/window.md)

   Accounts ── sign-in state, agy/Grok usage           (parts/accounts.md)
```

## Where to go

| You want to change | Open |
| --- | --- |
| What files or commands are read, or how they are parsed | `parts/reading.md`, then `inputs.md` |
| Stuck / looping / same-repo / duplicate-install warnings, project grouping | `parts/projects.md` |
| Menu-bar icon, Dock ring, the failure bounce | `parts/indicators.md` |
| Sign in / out, Antigravity or Grok usage, the Grok tab | `parts/accounts.md` |
| Claude token counts (today, per session) | `parts/reading.md` (TokenLedger) |
| Panel, tabs, Simple view, Settings, error log, theme | `parts/window.md`, and `design-rules.md` first |
| macOS System/Resource monitor (RAM, swap, CPU, hogs, Quit/Restart) | `Sources/SystemViews.swift`, `Sources/MetricsCollector.swift`, `Sources/SystemStore.swift`, `Sources/ProcessActions.swift` |
| Build, self-test, install, launch at login | `parts/build.md` |
| The Stream Deck pack saved from Settings (`streamdeck/`, Swift and C# exporters) | `parts/window.md` (Settings) |
| The Windows version (C#, WPF, its own build and self-test) | `parts/windows.md` |

## Easy to mix up

- **Two kinds of status.** `RunStatus` (Running / Idle / Error / Not signed in /
- Unknown) comes from files and status commands and sets the menu-bar **tint**.
- `IconState` (idle / running / done) comes from active jobs and sets the cup's **pulse
- and the Dock ring**.
- `App.updateIcon()` uses both.
- **Two meanings of "running".** `Store` says running if `/tmp/agy.log` changed in the last 60 s
- or the newest Claude transcript in the last 90 s.
- `ProjectMonitor` counts a job as active if it is running **or** stuck (for up to
- 30 min).
- The Dock ring can stay on while the tab says Idle.
- **Usage goes both ways.** Antigravity reports percent *remaining*;
- Grok reports percent *used*.
- Bars always fill the used part (`UsageLimit.usedFraction`).
- Claude shows **tokens today** from transcripts
- not plan limits: no local source for its 5-hour or weekly limits was found.
- **Sign-in differs per tool.** For Claude the app only copies `claude auth login` for the user to
- run.
- Antigravity opens Terminal on `agy`.
- There is no Antigravity sign-out and no in-app web view.

## Gone, don't bring back

The in-app sign-in web view and its **Agent Monitor (host)** Keychain items (earlier versions);
the daemon-log snippet in the status bar (removed in `e6cfc1d`).
`build-output/` and `shots/` are build output and screenshots, not source.

## Two copies of the logic

The parsers, project warnings
token ledger and usage rules exist twice: Swift in `Sources/` and C# in `windows/Core/`.
Change one, change the other, and add the check to both self-tests.

## Keeping this map honest

Update the part you changed in the same change.
`bash docs/map/check.sh` fails if the map names a repo file that no longer exists.
