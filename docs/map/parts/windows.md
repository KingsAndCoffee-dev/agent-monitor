# Windows version

Files: `windows/Core/` (shared logic), `windows/App/` (WPF window and tray), `windows/SelfTest/`, `windows/build.sh`

## What it is
A C# (.NET 8) port of the Mac app, in its own folder. Same job and same look: a read-only tray app with one floating column and the tabs Antigravity, Claude Code, Grok, Projects, plus Simple view. The Swift code in `Sources/` is untouched and does not build on Windows; **when a parser or rule changes there, change the matching file in `windows/Core/` and add a check to `windows/SelfTest/Program.cs`.**

## Layout
| Folder | Holds | Mac counterpart |
| --- | --- | --- |
| `windows/Core/` | models, parsers, projects and warnings, usage and Grok, token ledger, file reading, command runner, settings, error log, `Monitor` (timers → one `Snapshot`) | `Parsers.swift`, `Projects.swift`, `Activity.swift`, `Usage.swift`, `Store.swift`, `TokenLedger.swift`, `Accounts.swift`, `Settings.swift`, `ErrorLog.swift` |
| `windows/App/` | `MainWindow` (panel, tabs, Simple view fit), `Views` (what each tab shows), `Ui` and `Theme`, `Tray`, `SettingsWindow`, `Program` (one instance, sign-in, failure alert) | `App.swift`, `Views.swift`, `Theme.swift`, `SettingsView.swift`, `Indicators.swift` |
| `windows/Core/StreamDeckPack.cs` | the Stream Deck pack saved from Settings (`streamdeck/` embedded in the assembly) | `Sources/StreamDeckPack.swift` |
| `windows/SelfTest/` | a console program with about 150 checks, run on any OS | `Sources/SelfTest.swift` |

`Core` has no Windows-only code, so the self-test runs on a Mac. Only `App` needs Windows to run.

## Where Windows differs
- **Paths** (`Paths.cs`, one place): result files and `agy.log` in `%TEMP%`; sandboxed results in `%TEMP%\claude`; transcripts in `%USERPROFILE%\.claude\projects`; settings and `grok-usage.json` in `%APPDATA%\AgentMonitor`; Grok Bot cache in `%APPDATA%\Grok Bot\sand-client-persistence`; error log in `%LOCALAPPDATA%\AgentMonitor`.
- **Not found on Windows, so empty:** the Antigravity daemon log (no known path). The daemon line in the footer still comes from `agy remote-control status`. The Grok Bot cache path is a guess from the Mac one.
- **Commands:** `agy` and `claude` are looked up as `.exe`, `.cmd` or `.bat` in `~\.local\bin`, `%APPDATA%\npm` and `PATH`. A `.cmd` runs through `cmd.exe /c` with the same fixed arguments.
- **Window:** borderless, acrylic backdrop on Windows 11 (plain dark tint on Windows 10). Max width 560, Simple view fixed at 280 with the eased height fit. Hiding the window keeps the tray icon.
- **Icons:** the tray cup shows steam while a job runs, tints only for Error and Not signed in, and follows the light or dark taskbar. The taskbar button shows a busy bar while running, a full bar while "done" shows, and flashes on a failed job (with one tray balloon). There is no pulse, so Reduce Motion ("Animation effects" off) only changes the Simple view fit.
- **Sign-in:** Claude runs `claude auth login`; Antigravity opens a command prompt running `agy`. Both watch for 5 minutes. Launch at login is the per-user Run key.

## Build
`bash windows/build.sh` runs the self-test, then publishes one self-contained `build-output/windows/AgentMonitor.exe` (about 65 MB, no .NET needed on the PC). It cross-compiles from a Mac. Just the self-test: `dotnet run --project windows/SelfTest`.

## Careful
- The App project has been compiled but **never run on Windows**. Looks, the acrylic backdrop, the tray icon and the sign-in flows are unchecked.
- Same privacy rules as the Mac app: no prompt or reply text kept, emails masked, file names only in the error log, no network requests of its own.
- Keep `Core` free of WPF and Windows APIs so the self-test stays portable.
