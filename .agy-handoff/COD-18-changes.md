# COD-18 Changes Handoff

## What Changed & Files Edited

- **`Sources/Theme.swift`** (edited):
  - Added `Theme.wideSplitWidth: CGFloat = 1400` as the single layout breakpoint for switching between tabs and the wide multi-column split.
  - Preserved `Theme.simpleMin` (`250×80`), `Theme.panelMin` (`320×260`), and `Theme.settingsMin` (`360×320`).
- **`Sources/Parsers.swift`** (edited):
  - Extended `AgyRun`, `AgyLog`, `ClaudeRun`, and `Transcript` with default-valued metadata fields (`projectKey`, `projectName`, `lastActivity`, `lastProgress`, `pendingToolUse`, `currentAction`, `repeatingAction`, `installTool`, `installAt`).
  - Added pure project identity helpers `Parse.projectFromPath(_:)` and `Parse.projectFromClaudeFolder(_:home:)` so paths (`cwd`, `workspace`, `file://` URIs) and `~/.claude/projects` encoded folder names normalize to matching grouping keys and short display names without exposing home paths.
  - Added pure command classification (`Parse.classifyCommand(_:)`) and in-memory 64-bit FNV-1a loop hashing (`Parse.fnv1a64(_:)`, `Parse.detectRepeatingAction(in:)`) to detect dependency installs and repeated steps/commands without storing raw prompt text, command arguments, emails, or secrets.
  - Extended `Parse.transcript` to extract `cwd`, tool-use action labels, `pendingToolUse`, `installTool`/`installAt`, `lastProgress` (ignoring `progress` heartbeat lines), and repeating tool loops while continuing to discard all prompt and reply text.
  - Extended `Parse.agyLog` to extract `lastActivity`/`lastProgress` (ignoring heartbeat/keepalive lines), optional workspace/cwd paths, dependency install commands, and repeating retry/tool/error steps in the current PID run.
  - Added `Fmt.shortMinutes(_:)` for compact warning durations (e.g. `6m`, `1h 12m`).
- **`Sources/Projects.swift`** (added):
  - Added pure `ProjectMonitor.analyze(agy:claude:now:showAntigravity:showClaude:)` plus explicit models (`ProjectSummary`, `ProjectTask`, `ProjectWarning`, `ProjectsSnapshot`, `WarningKind`, `WarningSeverity`).
  - Groups active and recent work across agents into projects, produces short plain-English task lines (consistent with `RecentActivity` style), and computes stuck, looping, same-repo concurrent work, and duplicate dependency install warnings.
- **`Sources/Store.swift`** (edited):
  - Extended `readClaude(_:)` from keeping only 3 global transcripts to collecting up to 2 newest `.jsonl` sessions per project folder under `~/.claude/projects`, capped at 10 newest files overall so multi-project work and concurrent same-repo sessions are visible without reading large file sets.
  - Populates `projectKey` and `projectName` from the `~/.claude/projects` folder name when `cwd` is absent in the transcript tail, without logging folder names in `ErrorLog`.
- **`Sources/Views.swift`** (edited):
  - Added `.projects = "Projects"` to `MonitorTab` (order: **Antigravity, Claude Code, Projects** to stay consistent with the existing left-to-right agent order across `Views.swift`, `SettingsView.swift`, and `App.swift`).
  - Added `ProjectsView` (detailed tab & wide column) and `SimpleProjectsCard` (Simple view), reusing the existing `WarningRow` extended with an optional `color: Color = Theme.warning` parameter for `Theme.warning` / `Theme.danger`.
  - Surfaced agent-relevant warnings on `AgyView`, `ClaudeView`, and `SimpleAgentCard` as well as in Projects.
  - Replaced `tabBar` + single-tab view with a three-column independently scrolling split at panel width `>= 1400 pt` (via `GeometryReader`), automatically returning to tabs below `1400 pt`, respecting `settings.showAntigravity` / `settings.showClaude` while always keeping Projects visible.
  - Applied the same `>= 1400 pt` independently scrolling column layout to Simple view when wide, while keeping `OverflowKey` / `actions.fitHeight` intact below `1400 pt`.
  - Removed the Antigravity-only daemon status `Card` from `AgyView` and added one shared `DaemonStatusBar` pinned to the bottom of `RootView` across tabbed, wide split, and Simple layouts (email-masked and truncated to one line with full masked tooltip).
  - Kept `ClaudeView`'s "Recent sessions" card capped to 5 entries (now including short project names when available) while `Store` keeps up to 10 for Projects grouping.
- **`Sources/SelfTest.swift`** (edited):
  - Kept all existing self-tests intact and added `projectTests` covering layout tokens, project path/folder matching, command/install classification & secret stripping, transcript/agyLog parsing (cwd, pending tool, heartbeats, loop detection), stuck thresholds (5m warning, 15m danger, 30m cutoff, newer-run clearing), looping warnings, same-repo concurrent jobs (Claude + Antigravity and 2 Claude sessions), duplicate dependency installs (concurrent and within 5m), and hidden-agent filtering.

## How Projects Are Derived

- **Claude Code (`~/.claude/projects/<folder>/*.jsonl` and `/tmp/claude-*.json`)**:
  - Prefers the `cwd` field in JSONL lines (when present in the 256 KB tail) via `Parse.projectFromPath`, taking the last path component as the short display name (e.g. `agent-monitor`) and normalizing separators (`/` and `.` -> `-`, lowercased) as `projectKey`.
  - When `cwd` is absent from the tail, falls back to `Parse.projectFromClaudeFolder` on the parent directory name under `~/.claude/projects`, stripping the encoded home directory prefix and common container prefixes (`Documents-`, `Projects-`, `Code-`, etc.) to produce a short display name and the exact same normalized `projectKey` format.
  - `/tmp/claude-*.json` also checks an optional `cwd` field if no transcript is present.
- **Antigravity (`/tmp/agy.log` and `/tmp/agy*.json`)**:
  - Checks optional `cwd` / `workspace` / `working_directory` / `project` fields in `/tmp/agy*.json` and `workspace=` / `workspace_uri=` / `cwd=` / `working_directory=` / `project_root=` patterns in `/tmp/agy.log`.
  - When no workspace/project path is present in those files, Antigravity still appears in Projects under `"Antigravity (project unknown)"` with its current task line, and never triggers false same-repo warnings.
- **Privacy**:
  - Full paths and `~/.claude/projects` folder names are never logged to `ErrorLog`.
  - Prompt text, assistant text, and raw shell arguments are never stored in models or displayed; `Parse.maskEmails` remains applied to daemon log lines and run notes.

## Stuck Threshold & Duplicate-Repo / Duplicate-Install Warnings

- **Stuck — no progress (`ProjectMonitor.stuckThreshold = 5 minutes / 300s`)**:
  - Triggers when an active agent has no meaningful progress for `>= 5 minutes` (`.warning` via `Theme.warning`), escalating to `.danger` (`Theme.danger`) at `>= 15 minutes` (`stuckDangerThreshold`).
  - Meaning of "no progress":
    - While marked `running == true`, checks `now - lastProgress >= 5m` (heartbeat/keepalive lines in `agy.log` and `progress` lines in Claude transcripts do not advance `lastProgress`).
    - Also catches hung jobs whose files stopped updating (after the 60s/90s `running` heuristic lapses): an Antigravity log without `"Language server shutting down"` (and no newer completed `/tmp/agy*.json` run) or a Claude transcript with an unanswered `pendingToolUse`, between `5 minutes` and `30 minutes` (`unendedStuckCutoff`), so genuinely hung tasks are flagged while abandoned runs from hours ago expire cleanly.
- **Stuck — repeating / looping action (`4 of last 5` recorded steps)**:
  - Computes an in-memory FNV-1a 64-bit hash of each normalized tool call (Claude `tool_use`) or step/command/retry line (Antigravity `agy.log`).
  - If the latest action hash appears `>= 4` times in the last 5 actions while the agent is active, emits a `.warning` (`"<Agent> looping: <safe action label>"`). Idle/completed sessions do not emit loop warnings.
- **Same-repo concurrent work (`WarningKind.duplicateRepo`, `Theme.warning`)**:
  - When `>= 2` active jobs share the same non-nil `projectKey` (e.g. Antigravity + Claude, or 2 Claude sessions in the same repo), warns `"Antigravity & Claude both running in <repo>"` or `"2 Claude sessions running in <repo>"`.
- **Duplicate dependency install (`WarningKind.duplicateInstall`, `Theme.danger`)**:
  - Recognizes common package managers (`npm`, `pnpm`, `yarn`, `bun`, `pip`/`pip3`/`python -m pip`, `uv`, `poetry`, `bundle`, `cargo`, `brew`, `pod`, `go`, `composer`, `swift package resolve/update`).
  - Triggers when `>= 2` distinct jobs in the same repo (`projectKey`) are installing dependencies simultaneously, or one is actively installing while another installed dependencies in that repo within the last **5 minutes** (`duplicateInstallWindow`).
  - Shows `"Duplicate <tool> install in <repo>"` (or `"Duplicate dependency install in <repo>"` if different tools). When all active jobs in that repo are already explained by the duplicate-install warning, the generic same-repo warning is omitted to keep the list concise.

## 1400 pt Split & Bottom Daemon Bar

- **1400 pt split (`Theme.wideSplitWidth = 1400`)**:
  - `RootView` wraps its layout in a `GeometryReader` and checks `panelGeo.size.width >= Theme.wideSplitWidth`.
  - **Detailed view (`width >= 1400`)**: replaces `tabBar` + single-tab `ScrollView` with an `HStack` over `visibleTabs` (`Antigravity`, `Claude Code`, `Projects` — hiding disabled agents while always keeping `Projects`). Each column has its own header and its own independent `ScrollView`, separated by subtle 1 pt dividers.
  - **Detailed view (`width < 1400`)**: returns to `tabBar` (with the new `Projects` tab) and the single-tab view.
  - **Simple view (`width >= 1400`)**: switches to the same independently scrolling columns (`SimpleAgentCard` columns + `SimpleProjectsCard` column) without emitting `OverflowKey` so wide user-chosen heights are respected.
  - **Simple view (`width < 1400`)**: keeps `SideBySide(columnWidth: 250)` with `SimpleAgentCard`s plus `SimpleProjectsCard(compact: true)` and preserves `OverflowKey` / `actions.fitHeight`.
  - **Column order choice**: used **Antigravity, Claude Code, Projects** (instead of Claude, Antigravity, Projects) to match the existing established left-to-right agent order in `MonitorTab`, `SettingsView`, and `App.swift`.
  - **Minimum sizes**: `Theme.simpleMin` (`250×80`), `Theme.panelMin` (`320×260`), and `App.swift`'s `panel.minSize` / `clamp` logic are unchanged.
- **Shared bottom daemon bar (`DaemonStatusBar`)**:
  - Moved out of `AgyView` into the bottom of `RootView`, visible in tabbed detailed view, wide split, and Simple view.
  - Displays a status dot, `Daemon: <daemonState>`, an optional 1-line email-masked daemon log snippet (truncated with tail ellipsis), and `Log <time>` when panel width `>= 380 pt` (always included in the hover tooltip when narrower).

## Verification Results

1. **Exact AGENTS.md command (sandboxed)**:
   ```
   bash build.sh && build-output/AgentMonitor.app/Contents/MacOS/AgentMonitor --selftest
   ```
   - **Result**: Exit code `1` inside the sandbox because `swiftc` attempts to write its default Clang module cache to `/var/folders/.../C/clang/ModuleCache/...` (`Operation not permitted` in standard sandbox mode). Did not bypass sandbox or permissions.
2. **Same build script & `--selftest` using writable `/tmp` module cache inside the sandbox**:
   ```
   CLANG_MODULE_CACHE_PATH=/tmp/am-clang-cache SWIFT_MODULE_CACHE_PATH=/tmp/am-swift-cache bash build.sh && build-output/AgentMonitor.app/Contents/MacOS/AgentMonitor --selftest
   ```
   - **Result**: Exit code `0`. Built `build-output/AgentMonitor.app` with zero compiler warnings, and all **80/80** self-tests printed `PASS` (including all existing tests and 20 new COD-18 tests).
3. **Standalone self-test binary**:
   ```
   build-output/AgentMonitor.app/Contents/MacOS/AgentMonitor --selftest
   ```
   - **Result**: Exit code `0`, all **80/80** tests `PASS`.
4. `bash install.sh` was **not** run, and the running app was **not** restarted, per instructions.

## Notes for Claude's Double-Check

- **Exact `bash build.sh` outside sandbox**: Please re-run `bash build.sh && build-output/AgentMonitor.app/Contents/MacOS/AgentMonitor --selftest` in a normal shell (where `/var/folders/.../C/clang/ModuleCache` is writable) to confirm green without needing `CLANG_MODULE_CACHE_PATH`.
- **Visual / live resize verification**: Since this run had no interactive GUI verification, please visually check:
  1. Resizing across the `1400 pt` boundary in both detailed and Simple views (confirming smooth swap between tabs and 3 independently scrolling columns, and that `OverflowKey` height fitting still behaves well when returning below `1400 pt` in Simple view).
  2. Narrow width (`250 pt` in Simple view, `320 pt` in detailed view) with `DaemonStatusBar` and the 3-tab bar (`Antigravity` / `Claude Code` / `Projects`) to verify labels don't clip awkwardly.
- **Column order**: Kept **Antigravity, Claude Code, Projects** to match the repo's existing order; easy 1-line reorder in `MonitorTab` (`Sources/Views.swift`) if Claude-first is preferred instead.
- **Real `agy.log` format**: Workspace/cwd and step-loop patterns in `Parse.agyLog` were written conservatively from general glog conventions and existing `Parsers.swift` patterns; worth checking against a real local `/tmp/agy.log` sample if exact workspace or tool-call log prefixes differ.
- **Claude folder decoding heuristic**: `Parse.projectFromClaudeFolder` strips `-Users-<user>` and one common container folder (`Documents-`, `Code-`, etc.) as a fallback when `cwd` isn't in the last 256 KB of a `.jsonl` transcript; hyphenated nested subdirectories (e.g. `~/Work/client-a/web-app` without `cwd` in the tail) will display as `client-a-web-app` while still grouping consistently by `projectKey`.


## Bottom-bar / Simple resize fix (pending Claude review)

### What Was Wrong
1. **Bottom `DaemonStatusBar` lacked explicit full-width leading alignment**: Its outer `VStack`, top divider `Rectangle`, and inner `HStack` had no `.frame(maxWidth: .infinity, alignment: .leading)`, and the daemon state and `Log <time>` labels used `.fixedSize()`, which could cause alignment shifts or narrow-width overflow as the window resized and as `showLogUpdated` toggled at `380 pt`.
2. **Compact Simple mode rearranged early via `SideBySide(columnWidth: 250)`**: `simpleCompactBody` kept `SideBySide(columnWidth: 250)` (`ViewThatFits`), which flipped the stacked cards (including the bottom `SimpleProjectsCard`) into a horizontal row well before `1400 pt`. That suddenly collapsed content height, firing `OverflowKey` -> `actions.fitHeight` mid-resize.
3. **Outer `GeometryReader` rigid frame in `RootView` + live-resize height fighting in `App.swift`**:
   - Wrapping all of `RootView` in `GeometryReader` with `.frame(width: panelGeo.size.width, height: panelGeo.size.height)` re-evaluated the entire view tree (including `TimelineView` and `ProjectMonitor.analyze`) on every pixel of resize and applied a rigid explicit size instead of flexible `maxWidth`/`maxHeight: .infinity`.
   - `AppDelegate.fitSimpleHeight(by:)` called `panel.setFrame(...)` even while `panel.inLiveResize` was `true` or after the panel crossed `>= 1400 pt` into the wide 3-column split, fighting the user's drag resize.

### What Changed & Files Edited
- **`Sources/Theme.swift`**:
  - Added `Theme.daemonLogUpdatedMinWidth: CGFloat = 380` alongside `Theme.wideSplitWidth = 1400`, keeping `Theme.simpleMin` (`250×80`), `Theme.panelMin` (`320×260`), and `Theme.settingsMin` (`360×320`) untouched.
- **`Sources/Views.swift`**:
  - Removed the outer `GeometryReader` and `.frame(width: panelGeo.size.width, height: panelGeo.size.height)` from `RootView`. Replaced them with a passive `.background(GeometryReader { ... })` + `PanelWidthKey` preference feeding `PanelLayoutState: ObservableObject` (`@StateObject`, avoiding `@State` whose macro plugin Command Line Tools do not ship, matching `LastError` in `SettingsView.swift`). `RootView` now initializes width flags from `initialWidth` and only updates when crossing `380 pt` or `1400 pt` (ignoring transient `<= 0` widths).
  - Replaced `SideBySide(columnWidth: 250)` in `simpleCompactBody` with a stable full-width `VStack(spacing: 6)` below `1400 pt`, preserving `OverflowKey` / `actions.fitHeight` (with a `viewport.size.height > 0` guard) and switching cleanly to the three independently scrolling columns (`simpleWideBody`) at `>= 1400 pt`.
  - Updated `DaemonStatusBar` with explicit `.frame(maxWidth: .infinity, alignment: .leading)` on its outer `VStack` and inner `HStack`, a full-width top divider, left-anchored daemon state (`layoutPriority(2)`, single-line tail truncation instead of `.fixedSize()`), optional `"· <masked log>"` (`layoutPriority(0)`) that expands/truncates on the right, `Spacer(minLength: 4)`, and trailing `Log <time>` (`layoutPriority(1)`) when `width >= 380` so the left side never shifts during resize.
  - Added explicit `.frame(maxWidth: .infinity)` / `.frame(maxWidth: .infinity, maxHeight: .infinity)` frames on `header`, `tabBar`, `columnHeader`, `TimelineView`, `detailBody`, `detailWideBody`, `simpleWideBody`, and `simpleCompactBody`.
- **`Sources/App.swift`**:
  - Passed `initialWidth: p.frame.width` into `RootView` so saved frames `>= 380 pt` or `>= 1400 pt` render with the right layout immediately.
  - Updated `fitSimpleHeight` / `applySimpleHeightFit` to store `latestSimpleOverflow`, skip auto-fitting (and clear stale overflow) whenever `!panelIsSimple` or `panel.frame.width >= Theme.wideSplitWidth`, and defer fitting while `panel.inLiveResize` is `true` until `NSWindow.didEndLiveResizeNotification` fires.
- **`Sources/SelfTest.swift`**:
  - Preserved all existing tests and added `Theme.daemonLogUpdatedMinWidth == 380` plus a `panel layout width thresholds` test covering `PanelLayoutState` across `280`, `379`, `380`, `1399`, `1400`, transient `0`, and shrinking back to `320`.

### Verification Result
1. Exact command inside sandbox:
   ```
   bash build.sh && build-output/AgentMonitor.app/Contents/MacOS/AgentMonitor --selftest
   ```
   - Exited `1` because `swiftc` cannot write its default Clang module cache under `/var/folders/.../C/clang/ModuleCache/` inside the sandbox (`Operation not permitted`). Did not bypass sandbox or permissions.
2. Same build script and `--selftest` inside sandbox with `/tmp` module cache:
   ```
   CLANG_MODULE_CACHE_PATH=/tmp/am-clang-cache SWIFT_MODULE_CACHE_PATH=/tmp/am-swift-cache bash build.sh && build-output/AgentMonitor.app/Contents/MacOS/AgentMonitor --selftest
   ```
   - Exited `0`. Built `build-output/AgentMonitor.app` with zero warnings, and all **83/83** self-tests printed `PASS`.
3. `bash install.sh` was not run; no git commit or push was made.

### Uncertainties / Things to Double-Check Live
- **Live GUI drag-resize check**: Because this environment has no interactive GUI, please visually verify live dragging in both Detailed and Simple views across `380 pt`, `580 pt` (where Detailed tab's pre-existing `SideBySide(columnWidth: 280)` splits account vs run cards), and `1400 pt` (the 3-column split), plus snapping back below `1400 pt` in Simple mode to confirm `didEndLiveResizeNotification` fits compact height cleanly without any mid-drag flicker.
- **Detailed tab `SideBySide(columnWidth: 280)`**: Left `detailBody`'s pre-COD-18 `SideBySide(columnWidth: 280)` intact on the Antigravity and Claude tabs (which places the plan/account card on the left beside the run cards at `>= ~582 pt` while below `1400 pt`). If Stephen also meant that Detailed-tab plan card moving left at `~582 pt` was undesired, replacing `SideBySide(columnWidth: 280)` in `detailBody` with `VStack(spacing: 6)` is a 2-line follow-up.
- **Unsandboxed `bash build.sh`**: Please re-run `bash build.sh && build-output/AgentMonitor.app/Contents/MacOS/AgentMonitor --selftest` outside the sandbox to confirm green without `CLANG_MODULE_CACHE_PATH`.
