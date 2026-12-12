# Agent Monitor agent conventions

Shared rules for every AI: read /Users/stephenkimball/AI-RULES.md and /Users/stephenkimball/FOLDER-MAP.md first.

- SwiftUI views hosted in an AppKit `NSPanel` (Sources/App.swift), built with the Command Line Tools only (no Xcode project, no dependencies). macOS 13+.
- Never push. Never print or add secrets. Never read or edit .env files, keys, or credentials. If a permission is denied, stop and report it; don't work around it.
- Keep Simple view, the frosted-glass borderless look, and the existing features unless the task says otherwise. Stay within the task's scope.

- The Windows port is a separate C# project in `windows/`. A change to a parser, warning rule or usage rule in `Sources/` must be made in `windows/Core/` too, with a check in `windows/SelfTest/Program.cs`.

## Verify (exact commands; don't finish red, report each command and result)
- `cd ~/Developer/agent-monitor && bash build.sh && build-output/AgentMonitor.app/Contents/MacOS/AgentMonitor --selftest`
- Install and restart the app: `bash install.sh --login`
- If `windows/` changed: `bash windows/build.sh` (self-test, then the Windows exe)

## Anti-slop
- Search Sources/ for an existing view, helper, or type before creating a new file; extend it instead of adding a parallel version.
- Prefer editing an existing file over adding one. When you replace an implementation, delete the old one in the same change. Never leave v2, final, backup, or " 2"/copy files.
- Keep files small and focused; split when a file does more than one job. One source of truth for theme tokens (Theme.swift) and shared views.
- Type models and state explicitly; no force-unwraps or `Any` where a real type fits.
- For non-trivial work, plan first, keep the diff minimal, finish with a cleanup pass (dead code, unused imports), and review the diff.
- Don't commit build artifacts (build-output/, shots/) or secrets.

## SwiftUI layout (path-scoped copy in .claude/rules/swiftui-layout.md)
- Compact default size; the panel grows in height up to the screen but stays one column wide (`Theme.panelMaxWidth`, no side-by-side cards or column layouts). Simple view has a fixed width (`Theme.simpleWidth`); only its height changes. Use `.defaultSize` / `.windowResizability(.contentMinSize)` plus a content `.frame(minWidth:minHeight:)`. Never pair `.contentSize` with a tight max frame on the root view. (In this app the panel is an NSPanel: set `minSize`/`contentMinSize` and keep `maxSize` large.)
- Use flexible HStack/VStack/Grid and `.frame(minWidth:idealWidth:maxWidth:minHeight:idealHeight:maxHeight:)` on inner views. Cap readable measure on text columns, not on the window.
- In the panel, no `ViewThatFits` swaps to a wider layout; it is always one column.
- Use `NavigationSplitView` only if the expanded window becomes list-plus-detail, with `navigationSplitViewColumnWidth(min:ideal:max:)`. At compact size prefer one column.
- Use system text styles (.body, .headline, .caption) and SF Pro. macOS body is 13 pt; never below 10 pt. macOS has no Dynamic Type, so keep layouts wrapping and flexible.

## Codebase map
- Before non-trivial work, read `docs/map/CONTEXT.md` (data flow, where to go, easy mix-ups); for UI changes also `docs/map/design-rules.md`.
- Update the matching `docs/map/parts/*.md` in the same change, then run `bash docs/map/check.sh`.
- The web version is in `web/` (start at `web/CONTEXT.md`). It reuses `windows/Core`, so a `Core` change can affect it.
