# Design rules (Agent Monitor)

These are this app's own rules, taken from the code and the repo's `AGENTS.md` and `.claude/rules/swiftui-layout.md`. Follow them for every UI change; ask Stephen before breaking one.

## Look
- Frosted-glass, borderless panel (`WindowGlass`, `GlassBackground`, `.frosted(_:)` in `Sources/Theme.swift`). Keep it.
- Every colour and size comes from `Theme`; no one-off values in views. Status colours come from `Theme.color(_ status:)`; warnings use `Theme.warning` / `Theme.danger`.
- System text styles and SF Pro only. macOS body is 13 pt; nothing below 10 pt.
- Tabs always appear in the same order: Antigravity, Claude Code, Grok, Projects.

## Size and layout
- **One column, always.** The panel is never wider than `Theme.panelMaxWidth` (560 pt) and cards never sit side by side. It can grow as tall as the screen. It is an `NSPanel`: `minSize` from `Theme`, `maxSize` width `Theme.panelMaxWidth`, unlimited height; `clamp` applies the same cap to saved frames.
- Detailed: `Theme.panelMin` 320×260 up to 560 pt wide. **Simple view has a fixed width** (`Theme.simpleWidth`, 280 pt): only its height changes, from 80 pt up to the screen. Settings: at least `Theme.settingsMin` 360×320. `applySizeLimits(to:simple:)` in `Sources/App.swift` sets these whenever the mode changes.
- Flexible vertical stacks with min/ideal/max frames on inner views. No multi-column layouts, no `ViewThatFits` swaps to a wider arrangement.
- Simple view stays. Its height follows its content after a short pause (0.3 s, or 0.8 s after a drag) and eases into place over 0.4 s; with Reduce Motion it changes in one step. Never snap the edge on the next frame. Turning Simple view off restores the saved detailed size.

## Behaviour
- Quiet by default: only a **failed job** asks for attention (one Dock bounce). Successes and warnings never do.
- Respect Reduce Motion: the menu-bar cup does not pulse when it is on.
- Tint the menu-bar icon only for Error and Not signed in; otherwise let the menu bar choose.
- Show a **Sign in** button only when an account is known to be signed out. Unknown shows nothing.
- One line per item for activity, warnings and daemon state; full text in the tooltip.

## Privacy is part of the design
- Read only. The app makes no network requests of its own and runs only the commands in `Command` (`Sources/Store.swift`).
- Never show or log prompts, replies, command output, email addresses (masked), or folder paths (the error log names files only).
- No passwords, cookies, Keychain items or sign-in tokens.
- Vendor rules for each AI are in `providers/CONTEXT.md`; check it before adding a source or a sign-in.
- Never keep an agent's reply, not even a clipped one.
- Read or run nothing of a tool before the user allows it (`Consent`); a new source raises the consent version and updates `site/privacy.html`.

## Code shape
- Look in `Sources/` for an existing view or helper before adding one; extend it. Replace, don't add a v2.
- Small files with one job each. Typed models; no force-unwraps or `Any` where a real type fits.
