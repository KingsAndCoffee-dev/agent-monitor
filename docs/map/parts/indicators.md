# Menu-bar cup, Dock ring and failure bounce

Files: `Sources/Activity.swift` (pure state), `Sources/Indicators.swift` (drawing), `Sources/App.swift` (`updateIcon`, `alertNewFailures`)

## How it runs
Triggered by `store.onChange`, by settings changes (tabs, Simple view), by Reduce Motion changes, and by one timer when "done" should end.
1. `alertNewFailures()`: `FailureTracker.newFailures(in:)` reports each job's change to failed once. If the job's agent is shown, one `requestUserAttention` (a Dock bounce).
2. `updateIcon()`: `ProjectMonitor.analyze` → `JobActivity.update(active:)`. When the last job finishes, "done" shows for 10 s and another `updateIcon()` is scheduled.
3. `DockProgress.set(fraction:)`: finished jobs out of all seen in this busy stretch. It counts whole jobs, not progress inside one. Full while done, hidden when idle.
4. `MenuBarIcon.setPulsing` while running, unless Reduce Motion is on.
5. Tooltip lists each shown agent's `RunStatus`. The image is redrawn only when the status or state changes; the tint is set only for Error and Not signed in.

## Key pieces
`IconState`, `JobActivity` (`activeIDs`, `iconState`, `dockFraction`, `doneDuration`), `JobOutcome`, `FailureTracker(since:)`, `MenuBarIcon`, `DockProgress`.

## Careful
- Results saved before launch never bounce.
- Hiding an agent resets `JobActivity` (hiding is not finishing) but not `FailureTracker`, so showing it again does not replay old failures.
