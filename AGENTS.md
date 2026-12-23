# Agent Monitor agent conventions

Shared rules: `~/AI-RULES.md`. Folder map: `~/FOLDER-MAP.md`.

- **Stack:** SwiftUI in AppKit `NSPanel` (`Sources/App.swift`), macOS 13+, Command Line Tools only (no Xcode project, no deps).
- **Scope:** keep Simple view, frosted-glass borderless look, and existing features unless asked. Never push or commit `build-output/` or `shots/`.
- **Windows parity:** C# port lives in `windows/`. Any parser, warning, or usage rule change in `Sources/` must match in `windows/Core/` with a check in `windows/SelfTest/Program.cs`.
- **Theme & types:** single source of truth in `Theme.swift`; explicit types (no force-unwraps or `Any`).
- **SwiftUI layout rules:** see `.claude/rules/swiftui-layout.md` (one-column `NSPanel`, `Theme.panelMaxWidth`, `Theme.simpleWidth`, SF Pro >= 10pt).

## Verify
- `cd ~/Developer/agent-monitor && bash build.sh && build-output/AgentMonitor.app/Contents/MacOS/AgentMonitor --selftest`
- Install & restart: `bash install.sh --login`
- If `windows/` changed: `bash windows/build.sh`

## Codebase map
- Read `docs/map/CONTEXT.md` (and `docs/map/design-rules.md` for UI).
- Update matching `docs/map/parts/*.md`, then run `bash docs/map/check.sh`.
- Web version (`web/CONTEXT.md`) reuses `windows/Core`.
