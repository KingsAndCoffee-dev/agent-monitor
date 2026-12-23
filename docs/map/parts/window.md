# Window, views, settings and error log

Files: `Sources/App.swift`, `Sources/Windows.swift`, `Sources/Views.swift`, `Sources/Theme.swift`, `Sources/Settings.swift`, `Sources/SettingsView.swift`, `Sources/ErrorLog.swift`. Read `../design-rules.md` before changing any of them.

## Startup
`Main` runs `SelfTest.run()` and exits when given `--selftest`. If another copy is already running, it asks that copy to show its panel and exits. Otherwise it starts `AppDelegate` with a permanent Dock icon. Start and the first show wait one run-loop turn, because doing them inside `applicationDidFinishLaunching` re-entered SwiftUI layout.

## Panel
- `MonitorPanel` (an `NSPanel`) hosts `RootView`. Its frame is saved as `AgentMonitorPanel`; `detailedPanelSize` is restored when Simple view turns off. Size limits per mode come from `applySizeLimits(to:simple:)`; Simple view is fixed at `Theme.simpleWidth`. In Simple view `fitSimpleHeight` records the height the content wants, and `applySimpleHeightFit` eases the panel there after `fitDelay` / `fitDelayAfterDrag` (`resizePanel(to:eased:)`).
- `RootView` tabs: `MonitorTab` (Antigravity, Claude Code, Grok, Projects). Projects is always shown; the others follow their Show … tab settings (at least one agent stays visible). One tab at a time, one column of cards; the panel's width is capped at `Theme.panelMaxWidth`.
- Detailed views: `AgyView`, `ClaudeView` (tokens today, Recent sessions capped at 5), `ProjectsView` (plus optional `TodoCard` when Project Toolkit to-do lists exist), `UsageBar`. Simple view: `SimpleAgentCard`, `SimpleProjectsCard`, `GrokUsageCard`.
- Shared views: `DaemonStatusBar`, `WarningRow`, `Row`, `Pill`, `Card`, `DragArea`.
- Left-click the menu-bar icon to show or hide; right-click for Quit.

## Settings
- `AppSettings` publishes the interval, tab visibility (Antigravity, Claude, Grok), pinned, Simple view and launch at login; `AppDelegate.observeSettings()` applies each change at once.
- `LaunchAgent` writes the same plist as `install.sh --login`; keep the two matching.
- `Windows` tracks the Settings window and builds the main menu.
- **Stream Deck pack.** `Sources/StreamDeckPack.swift` copies the bundled pack (`streamdeck/`, put into the app by `build.sh`) into a folder the user picks. The Settings button opens a folder panel; nothing in the pack is run. The Windows copy is `windows/Core/StreamDeckPack.cs`; both hold the same file list, and both self-tests check it. Edit the pack only in `streamdeck/`.

## Error log
`ErrorLog.shared` writes `time [source] message` to `~/Library/Logs/AgentMonitor/errors.log`. The same error is written at most once per 10 min, with a repeat count. No command output, no folder paths. `LastError` shows the last line in Settings.
