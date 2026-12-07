# Projects and warnings: ProjectMonitor

Files: `Sources/Projects.swift` (views in `Sources/Views.swift`). Background: `.agy-handoff/COD-18-changes.md`.

## What it does
Groups the Antigravity job and up to 10 Claude sessions into projects and works out warnings. Pure: no I/O. Called by the views and on every `App.updateIcon()`.

## How it runs
1. `ProjectMonitor.analyze(agy:claude:now:showAntigravity:showClaude:)` builds one job per session; hidden agents are skipped.
2. Per job: **stuck** when running or unfinished with no progress for 5 min (danger at 15 min, dropped after 30 min); **looping** when `repeatingAction` is set.
3. Jobs group by `projectKey`. Without one they go under "`<Agent>` (project unknown)" and never raise same-repo warnings.
4. Per project: **duplicate install** (2 or more installs within 5 min, one still active; danger) and **same repo** (2 or more active jobs; warning), skipped when the install warning already covers every active job.
5. Warnings sort danger first and show in `ProjectsView`, `SimpleProjectsCard`, and the agent views through `WarningRow`.

## Key pieces
`ProjectsSnapshot` (`projects`, `warnings`, `inProgress`, `warnings(for:)`), `ProjectSummary`, `ProjectTask`, `ProjectWarning`, `WarningKind`, `WarningSeverity`. Thresholds are static lets at the top of `ProjectMonitor`.

## Careful
- A stuck job counts as active, so it keeps the Dock ring going.
- Warning text uses labels only: no commands, prompts or emails.
- Thresholds are covered by `projectTests` in `Sources/SelfTest.swift`; change both together.
