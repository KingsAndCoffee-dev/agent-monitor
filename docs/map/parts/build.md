# Build, self-test and install

Files: `build.sh`, `install.sh`, `Icon/make-icon.swift`, `Sources/SelfTest.swift`, `.claude/hooks/stop-check.sh`

## Commands
- `bash build.sh` builds in `$TMPDIR/agent-monitor-build`, not iCloud, because iCloud re-adds Finder metadata that codesign rejects. It compiles `Sources/*.swift` with `swiftc` for macOS 13, writes `Info.plist` (`local.agentmonitor`), draws the icon with `Icon/make-icon.swift` and `iconutil`, signs ad hoc, and copies the result to `build-output/AgentMonitor.app`.
- `build-output/AgentMonitor.app/Contents/MacOS/AgentMonitor --selftest` prints PASS or FAIL per check and exits 0 or 1. It is the only test suite.
- `bash install.sh` rebuilds and copies the app to `~/Applications`; `--login` also adds the LaunchAgent; `--uninstall` removes both. A running copy is not stopped: quit it from the menu-bar icon.
- `build.sh` also copies `streamdeck/` into the app's `Resources/StreamDeck` (the pack Settings saves); `windows/Core` embeds the same folder.
- Claude Code's Stop hook (`.claude/hooks/stop-check.sh`) runs the build and self-test and blocks finishing when either fails.

## Careful
- Command Line Tools only: no Xcode project, no dependencies.
- Never commit `build-output/` or `shots/`. Never push.
