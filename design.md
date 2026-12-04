# Crema Clip theme design knowledge base

**Date:** 3 December 2026, America/New_York  
**For:** Crema Clip (Stephen Kimball / Kings & Coffee), a local Tauri + Next.js desktop clip app for streamers, plus a small Antigravity monitor window with carbon-fiber accents  
**Requested by:** Cody (coding agent), with a Gemini verification pass requested by Stephen. A Gemini pass ran on 3 December 2026 using `gemini-3.5-flash-lite` after `gemini-3.1-pro-preview` returned a free-tier quota error; the review found no must-fix errors. Two nits (OBS version currency; Gruvbox license wording) were applied. The review file is `crema-clip-theme-design.gemini-review.md`.  
**Method:** Official docs and primary project licenses first; contrast ratios computed with the WCAG 2.2 formula, not estimated. Trend and taste calls are labeled as such. Nothing here is invented as a fact.

This brief is written so the palettes, textures, and motion recipes can be implemented offline. Bundled npm packages are fine. CDN or network calls are flagged so they can be avoided in a no-network Tauri build.

## How to use this

- Ship **original** Crema themes (section 6). Use popular palettes in section 3 only as licensed inspiration or as optional, clearly attributed community packs.
- Do not name a theme after a game, a wallet brand, or a wrap product.
- Pair colors as documented. Status fills use `accent-contrast` (dark ink on Night Roast and the other dark themes; light ink on Morning Cream), not body text, on success, warning, and danger.
- Honor `prefers-reduced-motion` and `prefers-color-scheme`. Offer a setting to follow the OS or to lock light or dark.

## Recommendations for Crema Clip

1. Put appearance in **Settings → Appearance**, and also expose a compact control in the title bar or a command palette. Follow the pattern used by VS Code, Discord, Linear, Raycast, and OBS: live preview, Light / Dark / System, and optional theme packs.
2. Implement tokens in three layers (primitive → semantic → component) as CSS custom properties, mapped into Tailwind / shadcn utilities. Persist the user's choice in `localStorage` for a no-flash first paint, and also in the Tauri store plugin so Rust can read it at startup. Drive the native title bar with `Window.setTheme()`.
3. Default the main app to **Night Roast** (dark) and **Morning Cream** (light). Default the Antigravity monitor window to **Antigravity Carbon**. Let the monitor follow the app theme or stay pinned to Carbon.
4. Use original CSS/SVG textures. Do not ship game-skin art, 3M product names, or WalletConnect / exchange marks.
5. For Web3-looking motion, copy the *visual language* (glow borders, iridescence, cinematic modals), not a live wallet stack. Bundle animation libraries from npm. Prefer CSS and Motion (`motion/react`, MIT) for most effects; use a small canvas for confetti or a starfield. Keep looping effects off when the window is hidden.

---

## 1. Theme selection UX

### 1.1 Picker patterns that work

Real apps converge on a small set of patterns:

- **Command-palette picker with live preview.** VS Code opens Color Theme from File → Preferences → Theme → Color Theme, or `Ctrl+K Ctrl+T` (`⌘K ⌘T` on macOS). Arrow keys preview; Enter applies. The choice is stored in user settings as `workbench.colorTheme`, globally unless overridden in workspace settings. VS Code can also follow the OS via `window.autoDetectColorScheme`, with separate preferred light, dark, and high-contrast themes ([VS Code Themes](https://code.visualstudio.com/docs/configure/themes)).
- **Settings page with named bases plus a customizer.** Discord puts this at User Settings → Appearance. Desktop bases are Light, Ash, Dark, Onyx, and Sync with computer. Nitro users get additional color themes and a custom theme sidebar: dark or light base, a color field or hex input, up to five gradient colors, gradient direction, color intensity, Apply, and a Preview Theme path for non-subscribers ([Discord support, updated 27 June 2026](https://support.discord.com/hc/en-us/articles/207260127-How-to-Change-Discord-Color-Themes-and-Customize-Appearance-Settings)).
- **Theme studio with realtime preview and shareable presets.** Raycast's Theme Studio lets users pick included themes or edit background (solid or gradient), primary, and support colors with a color picker or pasted hex. Settings live under Settings → General → Appearance. Users can set separate Light and Dark themes and export a theme as a URL or JSON ([Raycast Manual: Themes](https://manual.raycast.com/themes)).
- **Presets, system preference, and custom tokens.** Linear documents this under Preferences → Interface and theme: presets, system preference, and custom themes, including the ability to prefer several light or dark modes. Custom themes are also collected on the community site linear.style ([Linear: Preferences](https://linear.app/docs/account-preferences)).
- **Theme plus variant, in an Appearance pane.** OBS Studio 30.2 moved theme selection to a new Appearance settings tab. Themes are a base plus switchable variants (composable `.obt` / `.ovt` files). The older Themes Guide still describes a Theme drop-down under General and lists bundled looks such as Yami (default), Grey, Light, Acri, Rachni, and legacy Dark. 30.2 (12 July 2024) is when the Appearance tab and composable themes landed; later OBS versions may move or rename that pane, so confirm the Settings location on the version you are targeting ([OBS 30.2 release notes, 12 July 2024](https://obsproject.com/blog/obs-studio-30-2-release-notes); [OBS Themes Guide](https://obsproject.com/kb/themes-guide)).

**Recommendation for Crema (opinion, based on the above):** a two-level picker. First, appearance mode: System, Light, Dark. Second, a row of theme-pack cards (swatch + tiny window chrome preview) that update the running UI immediately. An optional accent swatch row (six to eight presets plus a hex input) overrides `--accent` and `--accent-contrast` only after a contrast check. Keep density / font-size nearby, as Discord and OBS do, because streamers often sit far from a small utility window.

### 1.2 Light, dark, and system

- CSS: `prefers-color-scheme: light | dark` reports the OS or user-agent preference ([MDN](https://developer.mozilla.org/en-US/docs/Web/CSS/Reference/At-rules/@media/prefers-color-scheme)).
- Also set `color-scheme: light dark` on `:root` so native form controls, scrollbars, and the canvas follow the used scheme. Chrome's dark-mode guidance says to set this on the root element, not only `body` ([MDN `color-scheme`](https://developer.mozilla.org/en-US/docs/Web/CSS/Reference/Properties/color-scheme); [Chrome dark mode guide](https://developer.chrome.com/docs/modern-web-guidance/guides/visual-design/dark-mode)).
- Apple’s Human Interface Guidelines for Dark Mode and Color tell apps to support both appearances and to use semantic / adaptive colors so the UI follows the system-wide setting. The HIG pages themselves blocked automated fetches in this pass; use the official pages when implementing ([HIG Dark Mode](https://developer.apple.com/design/human-interface-guidelines/dark-mode), [HIG Color](https://developer.apple.com/design/human-interface-guidelines/color)).
- Windows / Fluent apps can omit `RequestedTheme` to follow the user, must be tested in both modes, and must respect High Contrast, which overrides the requested theme. Accent defaults to `SystemAccentColor` and can be overridden, with a generated light/dark accent ramp ([Theming in Windows apps](https://learn.microsoft.com/en-us/windows/apps/develop/ui/theming)).
- Material 3 maps a source color into roles (primary, secondary, tertiary, error, surface, outline) with “on” pairings that are built to meet contrast. Dynamic color can come from wallpaper or in-app content; ship a static fallback scheme ([Material 3 color roles](https://m3.material.io/styles/color/roles)).

Spotify’s desktop app was requested as an example. This pass did not find an official desktop light/dark appearance setting; community threads describe a dark-only app. Do not treat that as a picker pattern to copy.

Arc was also requested. This pass did not retrieve a durable first-party settings page. Secondary writeups describe per-Space color, gradient, and grain. Use Raycast and Discord as the sourced custom-color references instead.

### 1.3 Accent pickers and live previews

Sourced patterns worth copying:

- Hex field + color area + hue slider (Discord custom themes).
- Separate light-theme and dark-theme accents (Raycast, VS Code preferred themes, Linear).
- Live preview before commit (VS Code arrow-key preview, Discord Preview Theme sidebar, Raycast Theme Studio).
- System accent as an option (Fluent `SystemAccentColor`), plus a brand default.

Validate each accent against the current background and against `accent-contrast` before applying (see §2.5). If a user-picked accent fails 4.5:1 for the button label, either reject it or auto-pick black or white ink.

### 1.4 Where settings should live

| Place | Why |
| --- | --- |
| Settings → Appearance | Discoverable; matches Discord, OBS 30.2+, Raycast, Windows Settings |
| Title-bar or status-bar toggle | Fast mode switch without leaving a clip review |
| Command palette | Matches VS Code; useful for keyboard-first streamers |
| Per-window override | Let the Antigravity monitor pin Carbon while the main window follows System |

Persist three keys: `appearance` (`system` \| `light` \| `dark`), `theme` (pack id), `accent` (optional hex or `default`).

---

## 2. Implementation

### 2.1 Token layers

The Design Tokens Community Group Format Module 2025.10 (final CG report, 28 October 2025) defines a JSON file format for exchanging tokens (`$value`, `$type`). It is a Community Group report, not a W3C standard, but it is the stable interchange format to target if you ever sync tokens with a design tool ([DTCG Format 2025.10](https://www.designtokens.org/tr/2025.10/format/)).

The three-layer split below is industry practice (Material “reference / system / component”, Fluent alias tokens, shadcn semantic pairs), not a DTCG requirement:

1. **Primitive (reference):** raw ramps, `--color-espresso-900`, `--space-2`, `--radius-md`. No component meaning.
2. **Semantic (system):** `--bg`, `--surface`, `--text`, `--accent`, `--danger`. These change per theme and per light/dark.
3. **Component:** `--button-primary-bg: var(--accent)`, `--toast-border`. Components never hard-code primitives.

shadcn/ui recommends CSS variables and semantic pairs (`background` / `foreground`, `primary` / `primary-foreground`, `destructive`, `sidebar-*`, and so on). Dark mode overrides the same tokens under `.dark`. Set `tailwind.cssVariables: true` (the default). In Next.js, wrap the tree with `next-themes` using `attribute="class"` so the `.dark` class lands on `<html>` ([shadcn theming](https://ui.shadcn.com/docs/theming); [shadcn dark mode / Next](https://ui.shadcn.com/docs/dark-mode/next); [shadcn Tailwind v4](https://ui.shadcn.com/docs/tailwind-v4)).

Radix Colors is a useful scale model even if you do not adopt the package: steps 1–2 backgrounds, 3–5 component fills, 6–8 borders, 9–10 solid accents, 11–12 text. Radix documents text contrast with APCA targets (Lc 60 / Lc 90 for steps 11 / 12 on a same-scale step 2 background), not WCAG 2 ratios. If WCAG 2 AA is the bar, still measure WCAG ratios yourself; Radix notes that some high-chroma scales (for example yellow, orange, cyan) are harder to make WCAG-compliant ([Radix: Understanding the scale](https://www.radix-ui.com/colors/docs/palette-composition/understanding-the-scale)).

### 2.2 Concise token schema

```css
/* primitives — not consumed by components directly */
:root {
  --cream-50: #fff8f0;
  --espresso-950: #16110e;
  --caramel-500: #d18a45;
  --radius-md: 10px;
}

/* semantic — swapped per theme */
:root, [data-theme="morning-cream"] {
  color-scheme: light;
  --bg: #f6f0e7;
  --surface: #fffbf6;
  --surface-2: #ede3d4;
  --border: #9c8872;
  --text: #2a211b;
  --text-muted: #5c4e43;
  --accent: #8a4a1e;
  --accent-contrast: #fff8f0;
  --success: #1f6f3e;
  --warning: #8a5a00;
  --danger: #b12c28;
  --radius: var(--radius-md);
  --shadow: 0 8px 24px color-mix(in srgb, var(--text) 12%, transparent);
}

.dark, [data-theme="night-roast"] {
  color-scheme: dark;
  --bg: #16110e;
  --surface: #221a16;
  --surface-2: #2e241f;
  --border: #715d51;
  --text: #f4e8da;
  --text-muted: #c4b09e;
  --accent: #d18a45;
  --accent-contrast: #16110e;
  --success: #7fcb7a;
  --warning: #e2b04a;
  --danger: #e56b5c;
}

/* component aliases */
:root {
  --btn-primary-bg: var(--accent);
  --btn-primary-fg: var(--accent-contrast);
  --input-border: var(--border);
  --focus-ring: color-mix(in srgb, var(--accent) 70%, white);
}
```

Tailwind v4 mapping, following shadcn’s `@theme inline` pattern:

```css
@custom-variant dark (&:is(.dark *));

@theme inline {
  --color-background: var(--bg);
  --color-foreground: var(--text);
  --color-card: var(--surface);
  --color-border: var(--border);
  --color-primary: var(--accent);
  --color-primary-foreground: var(--accent-contrast);
  --color-muted-foreground: var(--text-muted);
  --color-destructive: var(--danger);
  --radius-md: var(--radius);
}
```

Optional DTCG-shaped export (for design tools, not required at runtime):

```json
{
  "crema.color.bg": { "$type": "color", "$value": "#16110e" },
  "crema.color.text": { "$type": "color", "$value": "#f4e8da" }
}
```

### 2.3 next-themes versus a custom Tauri setup

**next-themes** (`https://github.com/pacocoursey/next-themes`) is the usual choice with Next.js + shadcn. It:

- Injects a blocking inline script that reads `localStorage` (default key `theme`) and sets the `<html>` attribute before paint, which is how it avoids a flash of the wrong theme. The README states this covers forced themes, system theme, multiple themes, and incognito, and that no extra `noflash.js` is required. A flash can still appear in `next dev`.
- Defaults to `defaultTheme="system"` and `enableSystem=true`, resolving `prefers-color-scheme`.
- Can set `document.documentElement.style.colorScheme` when `enableColorScheme` is true.
- Requires `suppressHydrationWarning` on `<html>` because the script mutates the DOM before hydration. `useTheme()` values are `undefined` until mount; delay theme-dependent UI until then.
- Supports a `themes` list (more than light/dark) and `attribute="class"` or `data-*`.

shadcn’s Next.js recipe:

```tsx
// app/layout.tsx
<html lang="en" suppressHydrationWarning>
  <body>
    <ThemeProvider
      attribute="class"
      defaultTheme="system"
      enableSystem
      disableTransitionOnChange
      themes={["light", "dark", "night-roast", "morning-cream", "antigravity-carbon"]}
    >
      {children}
    </ThemeProvider>
  </body>
</html>
```

**Tauri-specific additions** next-themes does not do for you:

- Native chrome: `getCurrentWindow().setTheme("light" | "dark")`, or `setTheme(null)` to follow the system. `theme()` reads the effective theme; `onThemeChanged` listens. On Linux and macOS the theme is app-wide, not per window. iOS/Android are unsupported. `setTheme` needs `core:window:allow-set-theme` (not in `core:window:default`). There is also `setTheme` on `@tauri-apps/api/app` (`core:app:allow-set-app-theme`). Types are `"light" | "dark"` only — your named packs still map down to one of those two for the title bar ([Tauri window API](https://v2.tauri.app/reference/javascript/api/namespacewindow/), [Tauri app API](https://v2.tauri.app/reference/javascript/api/namespaceapp/)).
- Persistence Rust can read: the [Store plugin](https://v2.tauri.app/plugin/store/) (`npm run tauri add store`, `@tauri-apps/plugin-store`). `localStorage` is enough for the webview paint, but it is asynchronous from Rust’s point of view and easy to miss at process start. Writing the same preference into `theme.json` (or `settings.json`) lets `setup()` set a webview background or window theme before HTML loads. The store API is async (`load`, `set`, `get`, `save`); `autoSave` can debounce writes.
- OS changes: keep both `matchMedia("(prefers-color-scheme: dark)")` and `onThemeChanged`. When `appearance === "system"`, re-apply the resolved pack and `setTheme(null)`.
- Window effects: Tauri documents platform materials (`mica`, `acrylic`, `blur`, and on macOS 26+ `liquidGlassRegular` / `liquidGlassClear`). Official notes: Acrylic has bad performance when resizing or dragging on Windows 10 v1903+ and Windows 11 build 22000; Blur has bad performance when resizing or dragging on Windows 11 build 22621. Prefer a CSS texture on the Antigravity window rather than Acrylic on a frequently moved monitor.

A compact sync helper (bundle `@tauri-apps/api` and the store plugin locally; no CDN):

```ts
import { getCurrentWindow } from "@tauri-apps/api/window";
import { load } from "@tauri-apps/plugin-store";

type Appearance = "system" | "light" | "dark";

export async function persistAndSyncNative(appearance: Appearance) {
  const store = await load("settings.json", { autoSave: true });
  await store.set("appearance", appearance);
  const win = getCurrentWindow();
  await win.setTheme(appearance === "system" ? null : appearance);
}
```

For the first paint, still rely on next-themes’ inline script (or an equivalent blocking snippet in the HTML shell) that reads `localStorage`. Do not wait for the Tauri store; it is async and would flash.

### 2.4 Avoiding the flash

1. Put a blocking script in the document head (next-themes already does this) that reads `localStorage` and sets `class` / `data-theme` / `style.colorScheme` before first paint.
2. Set `<meta name="color-scheme" content="light dark">` and `color-scheme` on `:root` ([Chrome dark mode guide](https://developer.chrome.com/docs/modern-web-guidance/guides/visual-design/dark-mode)).
3. Give the window or webview a background close to `--bg` so a dark app does not flash white while Chromium or WebKit starts. If you later read the store from Rust, set that color in `setup()`.
4. Use `disableTransitionOnChange` so the first application does not animate through the wrong theme.

### 2.5 WCAG contrast, and a note on APCA

WCAG 2.2 (W3C Recommendation, 12 December 2024) is the compliance bar to use now ([WCAG 2.2](https://www.w3.org/TR/WCAG22/)):

- **1.4.3 Contrast (Minimum), Level AA:** normal text and images of text ≥ **4.5:1**; large text (18 pt regular or 14 pt bold, and the equivalent for images of text) ≥ **3:1**. Inactive, decorative, invisible, or incidental text, and logo text, are exempt ([Understanding 1.4.3](https://www.w3.org/WAI/WCAG22/Understanding/contrast-minimum)).
- **1.4.11 Non-text Contrast, Level AA:** visual information needed to identify a UI component or state, and parts of graphics needed to understand content, ≥ **3:1** against adjacent colors. Inactive components are exempt ([Understanding 1.4.11](https://www.w3.org/WAI/WCAG22/Understanding/non-text-contrast)).
- **1.4.6 Contrast (Enhanced), Level AAA:** 7:1 normal text, 4.5:1 large text. Nice to have, not the target here.
- Ratios are thresholds **without rounding** (4.499:1 fails 4.5:1; 2.999:1 fails 3:1).
- Formula: `(L1 + 0.05) / (L2 + 0.05)`, where L1 is the relative luminance of the lighter color. Relative luminance uses the sRGB transfer: `C/12.92` if `C ≤ 0.04045`, else `((C + 0.055) / 1.055) ^ 2.4`, then `0.2126 R + 0.7152 G + 0.0722 B`.

**APCA** (Accessible Perceptual Contrast Algorithm) is a candidate method associated with future WCAG 3 work and a separate APCA Readability Criterion. It is **not** a WCAG 2.2 requirement. It reports an Lc (lightness contrast) value, not a 4.5:1 ratio. The APCA-RC Bronze simple targets often cited are Lc 75 minimum / Lc 90 preferred for body text. APCA authors argue WCAG 2 can overstate contrast for dark-on-near-black pairs. Use APCA as a design check, especially for dark themes; ship against WCAG 2.2 AA ([APCA in a Nutshell](https://git.apcacontrast.com/documentation/APCA_in_a_Nutshell.html)).

All shortlist palettes in §6 were computed with a Python script implementing the WCAG formula (appendix). Key pairing rules:

- Body and muted text meet 4.5:1 on `bg`, `surface`, and `surface-2`.
- Button labels use `accent-contrast` on `accent` (4.5:1).
- `border` was raised until it met 3:1 on `bg`, so it can identify controls. A softer decorative divider may exist as a separate token; do not rely on a sub-3:1 line as the only cue for a control.
- Success, warning, and danger meet 4.5:1 as *text* on `bg`, and `accent-contrast` meets 4.5:1 *on those fills*. Light body text on a green or red fill often fails; do not use it.

```ts
function relativeLuminance(hex: string) {
  const n = hex.replace("#", "");
  const rgb = [0, 2, 4].map((i) => parseInt(n.slice(i, i + 2), 16) / 255);
  const lin = rgb.map((c) => (c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4));
  return 0.2126 * lin[0] + 0.7152 * lin[1] + 0.0722 * lin[2];
}
function contrastRatio(a: string, b: string) {
  const [l1, l2] = [relativeLuminance(a), relativeLuminance(b)];
  return (Math.max(l1, l2) + 0.05) / (Math.min(l1, l2) + 0.05);
}
```

---

## 3. Popular free palettes, colors, and finishes

### 3.1 Community palettes you may use (verify licenses)

These palettes are widely used in editors and terminals. They are free to use under the licenses below **if you retain the copyright and permission notice when you redistribute the palette or a substantial port**. They are not “public domain,” and a license on the colors does not automatically grant a right to present your app as an official port, or to use a project’s logo. Crema’s built-in themes in §6 are original and do not copy these hex ramps.

| Palette | License (verified this pass) | Attribution / name-use | Official colors (subset) |
| --- | --- | --- | --- |
| **Catppuccin** (Latte, Frappé, Macchiato, Mocha) | MIT, Copyright (c) 2021 Catppuccin, [palette LICENSE](https://github.com/catppuccin/palette/blob/main/LICENSE). The website is separately MIT, Copyright (c) 2026 Catppuccin ([licensing page](https://catppuccin.com/licensing/)). | Keep the MIT notice if you ship the palette. This pass did not find a formal trademark policy on the official site; still do not imply an official Catppuccin product. Point users at [catppuccin.com/palette](https://catppuccin.com/palette/). | Mocha: Base `#1e1e2e`, Mantle `#181825`, Crust `#11111b`, Text `#cdd6f4`, Subtext 0 `#a6adc8`, Surface 0 `#313244`, Blue `#89b4fa`, Green `#a6e3a1`, Yellow `#f9e2af`, Red `#f38ba8`, Mauve `#cba6f7`. |
| **Nord** | MIT (MIT License (MIT)), Copyright (c) 2016-present Sven Greb, [license](https://github.com/nordtheme/nord/blob/develop/license). | Retain the notice. The author has discussed attribution (credit + link) when bundling in IDEs; that is courtesy plus the MIT notice, not a separate paid license. | `nord0–15`: `#2e3440` `#3b4252` `#434c5e` `#4c566a` `#d8dee9` `#e5e9f0` `#eceff4` `#8fbcbb` `#88c0d0` `#81a1c1` `#5e81ac` `#bf616a` `#d08770` `#ebcb8b` `#a3be8c` `#b48ead` ([nord.css](https://github.com/nordtheme/nord/blob/develop/src/nord.css), [docs](https://www.nordtheme.com/docs/colors-and-palettes)). |
| **Dracula** | MIT (The MIT License (MIT)), Copyright (c) 2023 Dracula Theme, [LICENSE](https://github.com/dracula/dracula-theme/blob/master/LICENSE). | Retain the notice. Official ports go through [draculatheme.com/contribute](https://draculatheme.com/contribute) and the [spec](https://spec.draculatheme.com/). This pass did not retrieve a formal trademark policy; do not name a Crema built-in “Dracula” unless it is a clearly attributed optional pack. | Background `#282A36`, Foreground `#F8F8F2`, Selection `#44475A`, Comment `#6272A4`, Red `#FF5555`, Orange `#FFB86C`, Yellow `#F1FA8C`, Green `#50FA7B`, Cyan `#8BE9FD`, Purple `#BD93F9`, Pink `#FF79C6`. |
| **Tokyo Night** (Night, Storm, Light) | MIT (The MIT License (MIT)), Copyright (c) 2018-present Enkia, [LICENSE.txt](https://github.com/tokyo-night/tokyo-night-vscode-theme/blob/master/LICENSE.txt). | Retain the notice. The README states many UI elements are *intentionally low contrast*; do not drop the editor colors into a dense desktop UI without checking WCAG. | Official theme JSON: Night `editor.background` `#1a1b26`, `editor.foreground` `#a9b1d6`, sidebar `#16161e`; Storm background `#24283b`, sidebar `#1f2335`; Light background `#e6e7ed`, foreground `#343b59`, sidebar `#d6d8df`. |
| **Gruvbox** | Upstream README states **MIT/X11** and links to the MIT License article. There is **no LICENSE file** in [morhetz/gruvbox](https://github.com/morhetz/gruvbox/). Colors used here come from [morhetz/gruvbox-contrib `color.table`](https://github.com/morhetz/gruvbox-contrib/blob/master/color.table). Community forks sometimes add a LICENSE.md. | If you ship a Gruvbox pack, include the upstream README’s MIT/X11 statement and prefer also shipping a copy of the MIT text. A LICENSE.md from a community fork is not a substitute for the missing upstream file unless you are actually shipping that fork; flag the gap if you need a tighter legal opinion. | Dark0 `#282828`, dark0 hard `#1d2021`, dark1 `#3c3836`, light0 `#fbf1c7`, light1 `#ebdbb2`, bright red `#fb4934`, bright green `#b8bb26`, bright yellow `#fabd2f`, bright orange `#fe8019`, gray `#928374`. |
| **Solarized** | MIT-style permission text (no “MIT License” heading, same terms), Copyright (c) 2011 Ethan Schoonover, [LICENSE](https://github.com/altercation/solarized/blob/master/LICENSE) and [ethanschoonover.com/solarized](https://ethanschoonover.com/solarized/). | Retain the notice. Official guidance: dark body text is `base03` / `base0` (`#002b36` / `#839496`), not `base00`. | `base03` `#002b36`, `base02` `#073642`, `base01` `#586e75`, `base00` `#657b83`, `base0` `#839496`, `base1` `#93a1a1`, `base2` `#eee8d5`, `base3` `#fdf6e3`, yellow `#b58900`, orange `#cb4b16`, red `#dc322f`, magenta `#d33682`, violet `#6c71c4`, blue `#268bd2`, cyan `#2aa198`, green `#859900`. |
| **Rosé Pine** (main, Moon, Dawn) | MIT, Copyright (c) mvllow, [LICENSE](https://github.com/rose-pine/palette/blob/main/LICENSE) (also published as `@rose-pine/palette`). | Retain the notice. Do not present a built-in as an official Rosé Pine product unless it is an attributed pack. | Main: Base `#191724`, Surface `#1f1d2e`, Overlay `#26233a`, Muted `#6e6a86`, Subtle `#908caa`, Text `#e0def4`, Love `#eb6f92`, Gold `#f6c177`, Rose `#ebbcba`, Pine `#31748f`, Foam `#9ccfd8`, Iris `#c4a7e7`. Dawn (light): Base `#faf4ed`, Text `#575279`. |

**MIT / MIT-X11, in short:** use, copy, modify, merge, publish, distribute, sublicense, and sell, provided the copyright notice and permission notice are included in all copies or substantial portions. No warranty.

### 3.2 Colors, textures, and finishes (trends, labeled)

Opinion / trend, grounded where a primary source exists:

- **Matte dark surfaces** remain the default for creative and streaming tools (OBS Yami / Grey / Acri, Discord Dark / Onyx, VS Code Dark Modern). Low-sheen fills keep attention on the video.
- **Warm “cream on coffee” and cool “ice on carbon”** are both current in social and desktop UI. Warm tones fit Kings & Coffee; cool carbon fits a small utility HUD.
- **Glass / frosted / acrylic / mica / “liquid glass.”** OS-level materials are documented: Windows Fluent acrylic and mica; Apple vibrancy and materials; Tauri window effects including `mica`, `acrylic`, `blur`, and macOS 26+ `liquidGlassRegular` / `liquidGlassClear`. On the web, `backdrop-filter` is the CSS equivalent ([web.dev backdrop-filter](https://web.dev/articles/backdrop-filter)). Use sparingly in Tauri (see §4).
- **Neon / cyberpunk** (dark canvas, lime / magenta / cyan glow, grid). Common in game and “Web3” marketing UIs. Treat as a *style*, not a brand. High-chroma neon often fails WCAG unless ink contrast is checked.
- **Aurora and mesh gradients.** Soft overlapping color fields on a dark navy, often with grain. Fine as a restrained background; keep body text on a solid or scrim, not on a raw gradient.
- **Carbon fiber, brushed metal, pearl, anodized, candy-over-chrome, patina.** These are generic material finishes. Official Counter-Strike workshop docs describe real-world finishing techniques reproduced as *styles* (solid color, spray-paint, hydrographic, anodized / candy over chrome, anodized multicolor or airbrush, patina, custom paint, gunsmith) and wear from factory-new to battle-scarred ([CS:GO / CS2 Workshop Finishes](https://www.counter-strike.net/workshop/workshopfinishes)). Other popular shooters sell cosmetic skins with similar generic looks (metallic, holographic / iridescent, matte, animated). **Describe the finish; do not copy game art, pattern tiles, or trademarked skin names, and do not put a game title in a Crema theme name.**

---

## 4. Original texture recipes, performance, and legal flags

The CSS and SVG below are original recipes for Crema to author and ship. They do not copy a vendor wrap or a game texture.

### 4.1 Carbon fiber weave (CSS + optional SVG)

```css
.tex-carbon {
  background-color: #0e1013;
  background-image:
    repeating-linear-gradient(45deg, rgba(255,255,255,.04) 0 1px, transparent 1px 3px),
    repeating-linear-gradient(-45deg, rgba(0,0,0,.35) 0 2px, transparent 2px 4px),
    repeating-linear-gradient(0deg, #14181d 0 2px, #0e1013 2px 4px),
    repeating-linear-gradient(90deg, #161b21 0 2px, #0c0e11 2px 4px);
  background-size: 8px 8px, 8px 8px, 4px 4px, 4px 4px;
}
```

For a sharper twill, an inline SVG tile (tileable, no external file):

```html
<svg xmlns="http://www.w3.org/2000/svg" width="8" height="8" viewBox="0 0 8 8">
  <rect width="8" height="8" fill="#0e1013"/>
  <path d="M0 0h4v4H0zm4 4h4v4H4z" fill="#1a2026"/>
  <path d="M0 0l4 4M8 0L4 4 8 8M0 8l4-4" stroke="#2a3138" stroke-width=".4"/>
  <path d="M0 0l4 4M8 0L4 4 8 8M0 8l4-4" stroke="#000" stroke-width=".2" opacity=".5"/>
</svg>
```

Use as `background-image: url("data:image/svg+xml,...")` and keep the tile at 8–16 px. This is cheap: static repeating images, no filters.

### 4.2 Brushed metal

```css
.tex-brushed {
  background-color: #242628;
  background-image:
    repeating-linear-gradient(
      90deg,
      rgba(255,255,255,.07) 0 1px,
      rgba(255,255,255,0) 1px 2px,
      rgba(0,0,0,.08) 3px 4px,
      transparent 4px 7px
    ),
    linear-gradient(180deg, #3a3d41, #1a1c1e 40%, #2a2d31 70%, #161718);
}
```

A finer grain can be added with the noise SVG in §4.4 at very low opacity. Avoid photographing a real product wrap.

### 4.3 Frosted glass

```css
.tex-frost {
  background: color-mix(in srgb, var(--surface) 72%, transparent);
  border: 1px solid color-mix(in srgb, var(--border) 80%, white);
  backdrop-filter: blur(16px) saturate(1.2);
  -webkit-backdrop-filter: blur(16px) saturate(1.2);
}
@supports not ((backdrop-filter: blur(1px)) or (-webkit-backdrop-filter: blur(1px))) {
  .tex-frost { background: color-mix(in srgb, var(--surface) 94%, black); }
}
```

### 4.4 Subtle noise / grain (inline SVG `feTurbulence`)

```html
<svg xmlns="http://www.w3.org/2000/svg" width="128" height="128">
  <filter id="n">
    <feTurbulence type="fractalNoise" baseFrequency="0.85" numOctaves="2" stitchTiles="stitch"/>
    <feColorMatrix values="0 0 0 0 0.5  0 0 0 0 0.5  0 0 0 0 0.5  0 0 0 0.35 0"/>
  </filter>
  <rect width="100%" height="100%" filter="url(#n)"/>
</svg>
```

Paint it once as a `data:` URL or a bundled PNG, then `background-repeat` at 128px and `opacity: .06–.12`, `pointer-events: none`. Do not animate `baseFrequency` on a large surface.

### 4.5 Neon glow

```css
.tex-neon {
  color: var(--accent-contrast);
  background: var(--accent);
  box-shadow:
    0 0 0 1px color-mix(in srgb, var(--accent) 80%, white),
    0 0 16px color-mix(in srgb, var(--accent) 55%, transparent),
    0 0 32px color-mix(in srgb, var(--accent) 35%, transparent);
}
.tex-neon-text {
  color: var(--accent);
  text-shadow: 0 0 8px color-mix(in srgb, var(--accent) 70%, transparent);
}
```

Keep glow on small controls, not on full-window text. Check contrast of the *fill and ink*, not of the bloom.

### 4.6 Gradient mesh (CSS only)

```css
.tex-mesh {
  background-color: var(--bg);
  background-image:
    radial-gradient(at 15% 20%, color-mix(in srgb, #4ee1c8 28%, transparent), transparent 45%),
    radial-gradient(at 80% 10%, color-mix(in srgb, #7aa2f7 22%, transparent), transparent 40%),
    radial-gradient(at 70% 80%, color-mix(in srgb, #c4a7e7 18%, transparent), transparent 42%),
    radial-gradient(at 10% 85%, color-mix(in srgb, #3dd6c6 12%, transparent), transparent 38%);
}
```

Put a solid scrim or `surface` behind type. Optionally layer the noise tile at 6% opacity.

### 4.7 Performance notes (Tauri WebView2 / WebKit)

- `backdrop-filter` works by capturing the pixels behind an element, filtering them, and compositing the result. That means extra intermediate buffers and GPU bandwidth. Cost grows with area, blur radius, and nesting ([web.dev backdrop-filter](https://web.dev/articles/backdrop-filter); [WebKit, “Introducing Backdrop Filters”](https://webkit.org/blog/3632/introducing-backdrop-filters/)).
- Microsoft’s [WebView2 performance guide](https://learn.microsoft.com/en-us/microsoft-edge/webview2/concepts/performance) does not single out `backdrop-filter`, but it does tell you to enable hardware acceleration, streamline web content, and profile with Edge DevTools. Test glass on a low-end Windows machine, not only on a gaming PC.
- Tauri’s own window-effect notes (Acrylic / Blur jank while dragging, cited in §2.3) are a strong signal to avoid OS acrylic on a small, often-moved monitor window.
- **Practical budget:** one modest blur on a compact panel (the Antigravity window, a modal, a toolbar) is usually acceptable. Do not frost the entire main window, do not nest blurs, do not animate blur radius during drag. Prefer pre-rendered grain and carbon tiles over live filters.
- Pause decorative loops when `document.hidden` is true (Page Visibility API).

### 4.8 Legal and licensing flags (do not copy)

- **Game art and names.** Do not reproduce skin artwork, character art, or official pattern tiles. Do not name themes “Valorant,” “CS2,” “Counter-Strike,” “Fortnite,” “Apex,” or after a specific skin line. Those marks belong to their publishers. Generic words such as “anodized,” “patina,” or “iridescent” are fine.
- **Carbon fiber product names.** “Carbon fiber” as a generic material description is fine. Do not use **3M**, **DI-NOC**, or other wrap *product* names in theme or marketing copy unless you have a license. 3M and DI-NOC are commonly treated as 3M trademarks; confirm in a trademark search before any commercial use of those product names. Do not scan or ship a commercial vinyl pattern.
- **Community palette names and logos.** MIT covers the color data and theme software when redistributed with the notice. It does not make the project logo yours. Prefer original Crema names for built-ins; offer attributed optional packs if you want Nord or Mocha.
- **Fonts.** Inter, Geist, and JetBrains Mono are widely used under the **SIL Open Font License 1.1**. OFL allows bundling, embedding, and selling fonts *with* software, not selling the fonts alone. Include the copyright notice and OFL text with the font files. Do not use a Reserved Font Name on a *modified* font without written permission ([OFL 1.1 official text](https://openfontlicense.org/open-font-license-official-text/)). Proprietary streaming or game fonts (and many Adobe fonts) need their own licenses — do not embed them just because they appear in a screenshot.
- **Web3 / wallet brands.** Do not use WalletConnect, MetaMask, Rainbow, Coinbase, or similar logos or wordmarks to decorate an offline modal. The look in §5 is a generic “connect / confirm” pattern, not those products. WalletConnect’s protocol also needs a network and is out of scope for a no-network app.

---
## 5. Web3-stylized interactions for a fully offline desktop app

Crema Clip has no business talking to a chain, a wallet, or a CDN. This section is about the *visual and motion language* popular in Web3 and “crypto-native” product UIs — glow borders, iridescent cards, cinematic connect modals, magnetic cursors, confetti on success — implemented so every byte is bundled in the Tauri app.

**Opinion:** use these as optional “flourish” on confirmations, the Antigravity monitor, and first-run moments. Keep the clipping timeline itself calm. Streamers stare at this UI for hours; a looping beam around every panel will fatigue and will fight video.

### 5.1 Shared rules

**Offline / no CDN.** Install libraries with npm and import them. Do not load `cdn.jsdelivr.net`, `unpkg.com`, `cdnjs`, Google Fonts, or WalletConnect / RainbowKit / wagmi / ethers providers. Those either need a network or pull one in at runtime. If a README shows a `<script src="https://cdn…">` tag (canvas-confetti’s docs do), ignore it and use the npm package.

**Libraries, licenses (verified this pass):**

| Library | License | Notes for Crema |
| --- | --- | --- |
| [Motion](https://www.npmjs.com/package/motion) (`motion`, import `motion/react`; formerly Framer Motion) | MIT, Copyright (c) 2024 Motion B.V. ([LICENSE.md](https://github.com/motiondivision/motion/blob/main/LICENSE.md)) | Preferred for React/Next. Bundle `motion`. **Motion+** (Cursor, Ticker, premium examples) is a paid add-on, not MIT — do not use it unless you buy a licence. |
| [GSAP](https://gsap.com/pricing/) | Webflow “Standard ‘No Charge’ GSAP License,” effective 30 April 2025, last modified 30 May 2025 ([official terms](https://gsap.com/community/standard-license/)) | Free for commercial use on websites, web apps, and digital interfaces, including former Club plugins. **Not MIT.** IP stays with Webflow. Prohibited: visual no-code animation builders that compete with Webflow. A Tauri clip app is a permitted use. Do not strip proprietary notices. Webflow may amend terms; pinned, bundled versions remain under the terms that applied when you licensed that version. |
| [Sonner](https://github.com/emilkowalski/sonner) | MIT | Toast library already common with shadcn. Bundle it. |
| [canvas-confetti](https://github.com/catdad/canvas-confetti) | **ISC** (Copyright (c) 2020 Kiril Vatev), not MIT | Permissive; keep the copyright and permission notice. Install from npm; do not use the jsDelivr snippet. |
| [tsParticles](https://github.com/tsparticles/tsparticles) (`@tsparticles/slim`) | MIT | Optional. Heavier than a 40-line canvas starfield. Only if you want a particle editor later. |
| [three.js](https://github.com/mrdoob/three.js/) | MIT | Capable, but heavy for this app. Skip unless you later want a real 3D monitor toy. |

**`prefers-reduced-motion`.** Official guidance: the `reduce` value means the user wants non-essential movement minimized, not necessarily that every animation is illegal. Vestibular triggers include scaling and panning large objects. Keep essential opacity/color changes; remove or replace spatial motion, loops, parallax, tilt, particles, and confetti ([MDN `prefers-reduced-motion`](https://developer.mozilla.org/en-US/docs/Web/CSS/Reference/At-rules/@media/prefers-reduced-motion); [MDN: Using media queries for accessibility](https://developer.mozilla.org/en-US/docs/Web/CSS/Guides/Media_queries/Using_for_accessibility); [W3C technique C39](https://www.w3.org/WAI/WCAG22/Techniques/css/C39) for WCAG 2.3.3 Animation from Interactions; [Chrome motion guidance](https://developer.chrome.com/docs/modern-web-guidance/guides/ui-behaviors/motion)).

Chrome’s guidance: when the reduced-motion strategy is “no animation,” default to static and enable motion only inside `@media (prefers-reduced-motion: no-preference)`. When the strategy is “gentler parameters,” override duration or distance inside `:reduce`. Do not globally set `animation-duration: 0.01ms`. Do not disable color/opacity hover fades.

In JavaScript:

```ts
const reduceMotion = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
```

Also listen for `change` on that MediaQueryList, and pause canvas loops when `document.hidden` is true.

**Performance (opinion, consistent with §4.7):** cap decorative effects to a few nodes; prefer `transform` and `opacity`; do not animate `backdrop-filter` or large `filter: blur` on the main window; use `will-change` only on an element that is actually animating, then remove it.

### 5.2 Animated gradient or glow borders

**Recipe (CSS first, no library).** Register an angle so it can interpolate, then paint a `conic-gradient` in the border box under a solid `padding-box` fill. MDN documents `conic-gradient()` and `@property`; web.dev documents a conic-gradient border (including a mouse-driven angle) ([MDN `conic-gradient()`](https://developer.mozilla.org/en-US/docs/Web/CSS/Reference/Values/gradient/conic-gradient); [MDN `@property`](https://developer.mozilla.org/en-US/docs/Web/CSS/Reference/At-rules/@property); [web.dev conic-gradient border](https://web.dev/articles/conic-gradient-border)).

```css
@property --angle {
  syntax: "<angle>";
  inherits: false;
  initial-value: 0deg;
}

.glow-border {
  border: 2px solid transparent;
  border-radius: 16px;
  background:
    linear-gradient(var(--surface), var(--surface)) padding-box,
    conic-gradient(from var(--angle), var(--accent), #7aa2f7, #4ee1c8, var(--accent)) border-box;
}

@media (prefers-reduced-motion: no-preference) {
  .glow-border { animation: spin-angle 6s linear infinite; }
}
@keyframes spin-angle { to { --angle: 360deg; } }
```

A soft glow is a blurred, inset pseudo-element using the same gradient. That is a `filter: blur` pass — use it on a card or primary button, not on every row. `@property` is supported in current Chromium (WebView2) and current Safari (WKWebView); if you must support an older engine, fall back to a static gradient border (animating an unregistered custom property will snap instead of spinning).

**Motion / GSAP:** unnecessary for a linear 360° loop. Use them only if the border should start on hover and spring to rest.

**License:** CSS is yours. No extra library.

**Cost:** Low for a few elements (one animated custom property). Medium if every card also has a large blurred glow.

**Reduced motion:** static gradient border, no spin, no pulsing glow.

**Network:** none.

### 5.3 Holographic or iridescent shimmer

**Recipe (CSS + pointer, no library).** Layer a moving angular or linear highlight and a faint spectral ramp. Drive a highlight position with pointer coordinates on hover; otherwise slowly translate a `background-position` or a `::after` gradient.

```css
.holo {
  position: relative;
  isolation: isolate;
  background: var(--surface);
  overflow: hidden;
}
.holo::after {
  content: "";
  position: absolute;
  inset: -40%;
  background: conic-gradient(from 180deg at var(--hx, 50%) var(--hy, 50%),
    transparent 0 40%,
    color-mix(in srgb, #7aa2f7 35%, transparent) 48%,
    color-mix(in srgb, #4ee1c8 30%, transparent) 52%,
    color-mix(in srgb, #ff4d8d 25%, transparent) 56%,
    transparent 64% 100%);
  mix-blend-mode: soft-light;
  opacity: 0.7;
  pointer-events: none;
}
@media (prefers-reduced-motion: no-preference) {
  .holo:hover::after { transform: translate(var(--dx, 0), var(--dy, 0)); }
}
```

```ts
function onMove(e: React.PointerEvent<HTMLElement>) {
  if (window.matchMedia("(prefers-reduced-motion: reduce)").matches) return;
  const r = e.currentTarget.getBoundingClientRect();
  e.currentTarget.style.setProperty("--hx", `${((e.clientX - r.left) / r.width) * 100}%`);
  e.currentTarget.style.setProperty("--hy", `${((e.clientY - r.top) / r.height) * 100}%`);
}
```

This is a *generic iridescent highlight*, not a game “holographic” skin and not a licensed foil pattern.

**License:** CSS/TS is yours.

**Cost:** Low per card. `mix-blend-mode` plus large pseudo-elements can be medium if you apply it to a virtualized list.

**Reduced motion:** show a static, low-contrast spectral edge or none; do not track the pointer.

**Network:** none.

### 5.4 3D tilt and parallax cards

**Recipe (CSS `perspective` + pointer, optional Motion).**

```css
.tilt-scene { perspective: 800px; }
.tilt {
  transform-style: preserve-3d;
  transition: transform 160ms ease-out;
}
.tilt > .layer-2 { transform: translateZ(16px); }
.tilt > .layer-3 { transform: translateZ(28px); }
```

```ts
function tilt(e: React.PointerEvent<HTMLElement>) {
  if (window.matchMedia("(prefers-reduced-motion: reduce)").matches) return;
  const r = e.currentTarget.getBoundingClientRect();
  const x = (e.clientY - r.top) / r.height - 0.5;
  const y = (e.clientX - r.left) / r.width - 0.5;
  e.currentTarget.style.transform = `rotateX(${-x * 8}deg) rotateY(${y * 10}deg)`;
}
function flatten(e: React.PointerEvent<HTMLElement>) {
  e.currentTarget.style.transform = "rotateX(0) rotateY(0)";
}
```

Cap tilt at about 8–10 degrees. Larger angles feel gimmicky and are worse vestibular triggers. Parallax is `translateZ` on inner layers, not a second scroll engine.

Motion can spring the transform back on pointer leave (`motion.div` + `useSpring` / `useMotionValue`). GSAP can do the same with `gsap.to`. Neither is required.

**License:** CSS is yours; Motion MIT; GSAP standard no-charge (see §5.1).

**Cost:** Low for a handful of cards (transform-only). Do not tilt every clip in a scrolling grid; apply on hover for the hovered card only.

**Reduced motion:** no tilt, no parallax; a simple border or scale-less hover color is enough. MDN specifically calls out scaling and panning as vestibular triggers — keep any leftover hover effect to color/opacity.

**Network:** none.

### 5.5 “Connect” modal and transition (wallet-connect *style* only)

This is a **generic confirmation modal**: dimmed backdrop, card that springs up, stacked “continue with…” rows, a primary glowing CTA, and a short success handoff. It must **not** load WalletConnect, wallet extensions, QR relay servers, or brand assets. Do not use those names or logos (§4.8).

**Recipe (Motion, bundled):**

```tsx
import { AnimatePresence, motion } from "motion/react";

const reduce = window.matchMedia("(prefers-reduced-motion: reduce)").matches;

<AnimatePresence>
  {open && (
    <motion.div
      className="fixed inset-0 grid place-items-center bg-black/50"
      initial={{ opacity: 0 }}
      animate={{ opacity: 1 }}
      exit={{ opacity: 0 }}
      transition={{ duration: reduce ? 0 : 0.16 }}
      onClick={onClose}
    >
      <motion.div
        role="dialog"
        aria-modal="true"
        initial={reduce ? false : { opacity: 0, y: 16, scale: 0.98 }}
        animate={{ opacity: 1, y: 0, scale: 1 }}
        exit={reduce ? { opacity: 0 } : { opacity: 0, y: 8, scale: 0.98 }}
        transition={reduce ? { duration: 0.12 } : { type: "spring", stiffness: 420, damping: 32 }}
        onClick={(e) => e.stopPropagation()}
      >
        {/* rows + primary button */}
      </motion.div>
    </motion.div>
  )}
</AnimatePresence>
```

Focus trap, `Escape` to close, and return focus to the opener are required; animation is not a substitute for dialog accessibility. Stagger list rows with `staggerChildren` only when reduced motion is off. A CSS-only version uses `@keyframes` on `.dialog[data-open]` and a backdrop `opacity` transition.

**License:** Motion MIT, or plain CSS (yours).

**Cost:** Low. One overlay and one spring.

**Reduced motion:** fade only, no scale or travel. Duration ~100–150 ms.

**Network:** none, as long as you do not import wallet SDKs. Flag: RainbowKit, wagmi, viem, ethers, `@walletconnect/*` all expect a network and are out of scope.

### 5.6 Glowing button states

**Recipe (CSS).** Rest, hover, focus-visible, active, disabled, and a rare “ready” pulse for a primary CTA (for example Export).

```css
.btn-glow {
  background: var(--accent);
  color: var(--accent-contrast);
  box-shadow: 0 0 0 1px color-mix(in srgb, var(--accent) 70%, white);
  transition: background-color 120ms ease, box-shadow 120ms ease, transform 120ms ease;
}
.btn-glow:hover {
  box-shadow:
    0 0 0 1px color-mix(in srgb, var(--accent) 70%, white),
    0 0 20px color-mix(in srgb, var(--accent) 45%, transparent);
}
.btn-glow:focus-visible {
  outline: 3px solid var(--focus-ring);
  outline-offset: 3px;
}
.btn-glow:active { transform: translateY(1px); }
@media (prefers-reduced-motion: no-preference) {
  .btn-glow[data-ready="true"] { animation: cta-breathe 2.4s ease-in-out infinite; }
}
@keyframes cta-breathe {
  50% { box-shadow: 0 0 0 1px color-mix(in srgb, var(--accent) 70%, white),
                    0 0 28px color-mix(in srgb, var(--accent) 55%, transparent); }
}
```

Do not pulse more than one button at a time. Contrast is measured on the solid fill, not on the glow.

**License:** CSS is yours.

**Cost:** Low. A looping shadow is cheaper than a looping blur filter, but still turn it off when the window is hidden.

**Reduced motion:** no pulse, no translate on active if the user prefers reduced motion (color change is enough). Keep a visible `:focus-visible` ring.

**Network:** none.

### 5.7 Particle and starfield backgrounds

**Recipe (preferred: small canvas, no library).** A few dozen static or slowly drifting dots is enough for the Antigravity monitor. Do not put a starfield behind the clip timeline.

```ts
function startStarfield(canvas: HTMLCanvasElement, reduce: boolean) {
  const ctx = canvas.getContext("2d")!;
  const stars = Array.from({ length: reduce ? 24 : 80 }, () => ({
    x: Math.random(), y: Math.random(), z: Math.random(),
  }));
  let raf = 0;
  const draw = (t: number) => {
    const { width: w, height: h } = canvas;
    ctx.fillStyle = getComputedStyle(document.documentElement).getPropertyValue("--bg") || "#0e1013";
    ctx.fillRect(0, 0, w, h);
    for (const s of stars) {
      if (!reduce) s.y = (s.y + 0.00015 * (0.3 + s.z)) % 1;
      const x = s.x * w, y = s.y * h, r = 0.4 + s.z * 1.2;
      ctx.fillStyle = `rgba(232,237,242,${0.25 + s.z * 0.6})`;
      ctx.beginPath(); ctx.arc(x, y, r, 0, Math.PI * 2); ctx.fill();
    }
    if (!reduce && !document.hidden) raf = requestAnimationFrame(draw);
  };
  draw(0);
  return () => cancelAnimationFrame(raf);
}
```

Resize the canvas to `devicePixelRatio` once, not every frame. Alternative: `@tsparticles/slim` (MIT) with a low `particles.number` and `pauseOnBlur`. Do not use a live WebGL fluid sim on a always-on monitor widget.

**License:** your canvas code; or tsParticles MIT; three.js MIT if you later go 3D (usually not worth the weight here).

**Cost:** Small canvas at 80 dots is low. tsParticles default presets can be medium to high. Full-window WebGL is high — avoid on the main editor.

**Reduced motion:** draw a static star texture (or fewer static dots). No drift, no twinkle loops.

**Network:** none if bundled. Flag any tsParticles or three.js example that pulls a CDN or a remote preset JSON.

### 5.8 Cursor-follow spotlight

**Recipe (CSS radial-gradient + pointer).**

```css
.spot-root { position: relative; }
.spot-root::before {
  content: "";
  pointer-events: none;
  position: absolute;
  inset: 0;
  background: radial-gradient(
    240px circle at var(--spot-x, -200px) var(--spot-y, -200px),
    color-mix(in srgb, var(--accent) 18%, transparent),
    transparent 60%
  );
}
```

```ts
function moveSpot(e: React.PointerEvent<HTMLElement>) {
  const r = e.currentTarget.getBoundingClientRect();
  e.currentTarget.style.setProperty("--spot-x", `${e.clientX - r.left}px`);
  e.currentTarget.style.setProperty("--spot-y", `${e.clientY - r.top}px`);
}
```

Limit it to a hero, a modal, or the monitor window. A rAF-throttled update is enough; you do not need GSAP. Combine with the carbon texture at low intensity, not with a second live blur.

**License:** yours.

**Cost:** Low–medium. A huge radial gradient over a complex page can trigger large invalidations; keep the spotlight layer on a reasonably small surface.

**Reduced motion:** disable tracking; no moving light. A static vignette is optional.

**Network:** none. (Motion+ “Cursor” is a paid premium API — do not use it unless licensed. This CSS recipe replaces it.)

### 5.9 Magnetic buttons

**Recipe (pointer + transform, optional spring).** Move the button a few pixels toward the cursor when the pointer is inside a padded hit area, then spring back.

```ts
function magnet(e: React.PointerEvent<HTMLElement>, reduce: boolean) {
  if (reduce) return;
  const r = e.currentTarget.getBoundingClientRect();
  const dx = e.clientX - (r.left + r.width / 2);
  const dy = e.clientY - (r.top + r.height / 2);
  e.currentTarget.style.transform = `translate(${dx * 0.25}px, ${dy * 0.25}px)`;
}
```

Clamp translation to ~8–12 px so the control does not dodge the click. Hit-testing must stay on the untransformed box (wrap the magnet in a static padded parent). Motion’s `useSpring` gives a smoother return; CSS `transition: transform 150ms` is enough.

**License:** yours, or Motion MIT.

**Cost:** Low, if limited to primary CTAs. Do not magnetize every icon in a toolbar.

**Reduced motion:** no attraction; normal hover color only.

**Network:** none.

### 5.10 Skeleton and shimmer loaders

**Recipe (CSS).** Skeletons are expected in editors while a clip thumbnail or waveform decodes. They are local UX, not a network requirement.

```css
.skeleton {
  background: var(--surface-2);
  border-radius: 8px;
  position: relative;
  overflow: hidden;
}
@media (prefers-reduced-motion: no-preference) {
  .skeleton::after {
    content: "";
    position: absolute;
    inset: 0;
    background: linear-gradient(90deg, transparent, color-mix(in srgb, var(--text) 12%, transparent), transparent);
    transform: translateX(-100%);
    animation: shimmer 1.4s ease-in-out infinite;
  }
}
@keyframes shimmer { to { transform: translateX(100%); } }
```

Use real dimensions so the layout does not jump. `aria-busy="true"` on the region, and do not animate if the content will appear in under ~200 ms.

**License:** CSS is yours. shadcn’s Skeleton is a thin wrapper you already own once copied into the repo.

**Cost:** Low. Avoid shimmering dozens of large rectangles under a blur.

**Reduced motion:** static muted blocks, no traveling highlight (Chrome/MDN: replace spatial motion with a still state or a slow opacity pulse if you must show “still loading”).

**Network:** none.

### 5.11 Toasts and confetti

**Toasts — Sonner (MIT), bundled.** shadcn documents Sonner as its toast option. Mount `<Toaster />` once, call `toast.success("Clip exported")`. Respect reduced motion via Sonner’s animation settings or a CSS override that replaces slide/scale with a fade. Keep toasts short, and do not auto-confetti on every toast.

**Confetti — canvas-confetti (ISC), bundled, used rarely** (first export of the day, not every cut):

```ts
import confetti from "canvas-confetti";

export function celebrate(reduce: boolean) {
  if (reduce) return; // toast only
  confetti({
    particleCount: 80,
    spread: 60,
    origin: { y: 0.7 },
    disableForReducedMotion: true,
  });
}
```

The library’s `disableForReducedMotion` option should be left on. Cap `particleCount`. Do not load `https://cdn.jsdelivr.net/npm/canvas-confetti@…`.

**License:** Sonner MIT; canvas-confetti ISC (retain notice). A CSS toast is also fine if you want zero deps.

**Cost:** Toasts are low. Confetti is a short canvas burst — low if infrequent, medium if spammed.

**Reduced motion:** toast fades in; no confetti, no shake.

**Network:** none if installed from npm. **Flag the CDN install path in the canvas-confetti README.**

### 5.12 Smooth micro-interactions

Use one system (Motion, or CSS transitions) so timings feel related.

| Interaction | Recipe | Reduced motion |
| --- | --- | --- |
| Button / row hover | 120–160 ms color and shadow; no bounce | Color only |
| Icon press | 1 px `translateY` or 0.98 scale, 80–100 ms | No scale |
| List item enter | Motion `staggerChildren` 40–60 ms, fade + 6–8 px | Fade only, no stagger travel |
| Panel expand | Height grid-template or Motion `layout`; ease-out 200 ms | Instant open, maybe fade |
| Crossfade view | `AnimatePresence` opacity 150 ms | Instant swap or 100 ms fade |
| Success check | Draw the check with an SVG stroke-dashoffset once | Show the finished check, no draw |

**License:** CSS yours; Motion MIT; GSAP allowed for more complex sequences (timelines, SplitText) under the standard no-charge license.

**Cost:** Low if you stick to transform/opacity and avoid layout animation on large trees. Motion `layout` can be medium — use it on small lists.

**Network:** none. Do not pull Lottie from a URL; if you ever use Lottie, bundle the JSON and `lottie-react` (check its license at add time) and still provide a static fallback.

### 5.13 Suggested pairing with Crema themes

- **Antigravity Carbon / Late Signal:** glow borders, spotlight, static or slow starfield, neon button glow.
- **Studio Frost / Aurora Desk:** frosted modal, mesh background, soft iridescence.
- **Night Roast / Morning Cream / Brushed Nickel / Broadcast Cut:** mostly micro-interactions and skeletons; little or no looping chrome, so the editor stays out of the way of the video.

---

## 6. Shortlist: original Crema Clip theme concepts

These palettes were designed for Crema. They are not copies of the community palettes in §3. Contrast ratios were computed with the WCAG 2.2 formula in a Python script (appendix). Ratios are shown to two decimal places; pass/fail used the unrounded value. All listed pairs pass their thresholds.

Pairing reminder: use `accent-contrast` (not body `text`) as ink on `accent`, `success`, `warning`, and `danger` fills.

### 6.1 Night Roast — default dark for the main app

**Vibe:** Matte espresso and cream. Fits Kings & Coffee without pastiche. Calm editor chrome.

**Texture:** Matte (no weave). Optional 6% grain.

| Token | Hex |
| --- | --- |
| bg | `#16110E` |
| surface | `#221A16` |
| surface-2 | `#2E241F` |
| border | `#715D51` |
| text | `#F4E8DA` |
| text-muted | `#C4B09E` |
| accent | `#D18A45` |
| accent-contrast | `#16110E` |
| success | `#7FCB7A` |
| warning | `#E2B04A` |
| danger | `#E56B5C` |

**Contrast:** text/bg 15.53:1; text/surface 14.18:1; text/surface-2 12.53:1; muted/bg 8.97:1; muted/surface 8.19:1; muted/surface-2 7.24:1; accent-contrast/accent 6.63:1; accent/bg 6.63:1 (UI 3:1); border/bg 3.02:1; success/bg 9.57:1; warning/bg 9.41:1; danger/bg 5.88:1; accent-contrast on success 9.57:1, warning 9.41:1, danger 5.88:1.

### 6.2 Morning Cream — default light

**Vibe:** Warm paper and coffee-ink. The light partner to Night Roast.

**Texture:** Matte paper; optional faint grain.

| Token | Hex |
| --- | --- |
| bg | `#F6F0E7` |
| surface | `#FFFBF6` |
| surface-2 | `#EDE3D4` |
| border | `#9C8872` |
| text | `#2A211B` |
| text-muted | `#5C4E43` |
| accent | `#8A4A1E` |
| accent-contrast | `#FFF8F0` |
| success | `#1F6F3E` |
| warning | `#8A5A00` |
| danger | `#B12C28` |

**Contrast:** text/bg 13.92:1; text/surface 15.30:1; text/surface-2 12.42:1; muted/bg 7.06:1; muted/surface 7.76:1; muted/surface-2 6.30:1; accent-contrast/accent 6.48:1; accent/bg 6.02:1; border/bg 3.00:1 (unrounded ≥ 3); success/bg 5.45:1; warning/bg 5.23:1; danger/bg 5.69:1; accent-contrast on success 5.86:1, warning 5.63:1, danger 6.12:1.

### 6.3 Antigravity Carbon — monitor window default

**Vibe:** Cool HUD. Built for the small Antigravity monitor, with carbon-fiber accents and a teal signal color. Not a game skin.

**Texture:** Carbon fiber weave (§4.1). Optional cursor spotlight (§5.8). Avoid window Acrylic while the panel is dragged.

| Token | Hex |
| --- | --- |
| bg | `#0E1013` |
| surface | `#171B20` |
| surface-2 | `#21272E` |
| border | `#57616B` |
| text | `#E8EDF2` |
| text-muted | `#A8B2BC` |
| accent | `#3DD6C6` |
| accent-contrast | `#0E1013` |
| success | `#6FCB8A` |
| warning | `#E0B44A` |
| danger | `#E0616A` |

**Contrast:** text/bg 16.17:1; text/surface 14.68:1; text/surface-2 12.79:1; muted/bg 8.85:1; muted/surface 8.04:1; muted/surface-2 7.00:1; accent-contrast/accent 10.55:1; accent/bg 10.55:1; border/bg 3.02:1; success/bg 9.60:1; warning/bg 9.80:1; danger/bg 5.52:1; accent-contrast on success 9.60:1, warning 9.80:1, danger 5.52:1.

### 6.4 Studio Frost

**Vibe:** Cool studio glass. Overlays and popovers can use the frost recipe; the page background stays opaque.

**Texture:** Frosted glass on panels (§4.3), solid `bg` behind.

| Token | Hex |
| --- | --- |
| bg | `#12151C` |
| surface | `#1B2130` |
| surface-2 | `#262E40` |
| border | `#57637A` |
| text | `#EEF2F7` |
| text-muted | `#B0BAC8` |
| accent | `#7AA2F7` |
| accent-contrast | `#0C1018` |
| success | `#6FCB9A` |
| warning | `#E0B86A` |
| danger | `#F07178` |

**Contrast:** text/bg 16.25:1; text/surface 14.29:1; text/surface-2 12.07:1; muted/bg 9.31:1; muted/surface 8.19:1; muted/surface-2 6.92:1; accent-contrast/accent 7.56:1; accent/bg 7.25:1; border/bg 3.02:1; success/bg 9.29:1; warning/bg 9.77:1; danger/bg 6.38:1; accent-contrast on success 9.69:1, warning 10.19:1, danger 6.65:1.

### 6.5 Brushed Nickel

**Vibe:** Industrial metal, copper accent. Good for a “hardware” look without neon.

**Texture:** Brushed metal (§4.2).

| Token | Hex |
| --- | --- |
| bg | `#1A1C1E` |
| surface | `#242628` |
| surface-2 | `#2F3235` |
| border | `#63686D` |
| text | `#F0F1F3` |
| text-muted | `#B0B4B9` |
| accent | `#D4A056` |
| accent-contrast | `#1A1C1E` |
| success | `#7BC47F` |
| warning | `#D4A056` |
| danger | `#D96A62` |

**Contrast:** text/bg 15.12:1; text/surface 13.44:1; text/surface-2 11.41:1; muted/bg 8.20:1; muted/surface 7.29:1; muted/surface-2 6.19:1; accent-contrast/accent 7.29:1; accent/bg 7.29:1; border/bg 3.04:1; success/bg 8.17:1; warning/bg 7.29:1; danger/bg 5.04:1; accent-contrast on success 8.17:1, warning 7.29:1, danger 5.04:1.

### 6.6 Aurora Desk

**Vibe:** Deep navy with a quiet northern-lights wash. Keep type on solid surfaces, not on the raw mesh.

**Texture:** Gradient mesh (§4.6) plus optional grain.

| Token | Hex |
| --- | --- |
| bg | `#0D1117` |
| surface | `#151B24` |
| surface-2 | `#1C2533` |
| border | `#516277` |
| text | `#E6EDF5` |
| text-muted | `#A8B6C6` |
| accent | `#4EE1C8` |
| accent-contrast | `#0D1117` |
| success | `#6ED99A` |
| warning | `#E2B34A` |
| danger | `#F07178` |

**Contrast:** text/bg 16.04:1; text/surface 14.66:1; text/surface-2 13.07:1; muted/bg 9.17:1; muted/surface 8.38:1; muted/surface-2 7.47:1; accent-contrast/accent 11.65:1; accent/bg 11.65:1; border/bg 3.03:1; success/bg 10.86:1; warning/bg 9.72:1; danger/bg 6.61:1; accent-contrast on success 10.86:1, warning 9.72:1, danger 6.61:1.

### 6.7 Late Signal

**Vibe:** Neon-signal dark, magenta accent. Web3-adjacent chrome without a project brand. Use glow borders and buttons sparingly.

**Texture:** Neon glow on CTAs (§4.5, §5.6); matte elsewhere.

| Token | Hex |
| --- | --- |
| bg | `#0A0B10` |
| surface | `#13151E` |
| surface-2 | `#1C2030` |
| border | `#565D74` |
| text | `#F2F4FF` |
| text-muted | `#B4B9D0` |
| accent | `#FF4D8D` |
| accent-contrast | `#0A0B10` |
| success | `#3DDB9A` |
| warning | `#F0C14D` |
| danger | `#FF5A6A` |

**Contrast:** text/bg 17.94:1; text/surface 16.61:1; text/surface-2 14.75:1; muted/bg 10.10:1; muted/surface 9.35:1; muted/surface-2 8.31:1; accent-contrast/accent 6.27:1; accent/bg 6.27:1; border/bg 3.01:1; success/bg 11.04:1; warning/bg 11.65:1; danger/bg 6.48:1; accent-contrast on success 11.04:1, warning 11.65:1, danger 6.48:1.

### 6.8 Broadcast Cut

**Vibe:** High-contrast “on air” editor. Matte black, broadcast-orange accent, no decoration fighting the preview.

**Texture:** Matte, optional grain. Micro-interactions only.

| Token | Hex |
| --- | --- |
| bg | `#0B0B0B` |
| surface | `#171717` |
| surface-2 | `#242424` |
| border | `#5E5E5E` |
| text | `#FAFAFA` |
| text-muted | `#B8B8B8` |
| accent | `#FF5A36` |
| accent-contrast | `#0B0B0B` |
| success | `#3DDC84` |
| warning | `#FFC14D` |
| danger | `#FF5555` |

**Contrast:** text/bg 18.86:1; text/surface 17.18:1; text/surface-2 14.87:1; muted/bg 9.92:1; muted/surface 9.04:1; muted/surface-2 7.83:1; accent-contrast/accent 6.34:1; accent/bg 6.34:1; border/bg 3.04:1; success/bg 11.03:1; warning/bg 12.17:1; danger/bg 6.26:1; accent-contrast on success 11.03:1, warning 12.17:1, danger 6.26:1.

---

## Sources

Sources actually opened or fetched for this brief (50). Secondary or blocked pages are noted in the body where they mattered.

1. [MDN: `color-scheme`](https://developer.mozilla.org/en-US/docs/Web/CSS/Reference/Properties/color-scheme)
2. [MDN: `prefers-color-scheme`](https://developer.mozilla.org/en-US/docs/Web/CSS/Reference/At-rules/@media/prefers-color-scheme)
3. [MDN: Using CSS custom properties](https://developer.mozilla.org/en-US/docs/Web/CSS/Guides/Cascading_variables/Using_custom_properties)
4. [web.dev: Theming](https://web.dev/learn/design/theming)
5. [Chrome: Dark mode guidance](https://developer.chrome.com/docs/modern-web-guidance/guides/visual-design/dark-mode)
6. [WCAG 2.2](https://www.w3.org/TR/WCAG22/)
7. [Understanding SC 1.4.3 Contrast (Minimum)](https://www.w3.org/WAI/WCAG22/Understanding/contrast-minimum)
8. [Understanding SC 1.4.11 Non-text Contrast](https://www.w3.org/WAI/WCAG22/Understanding/non-text-contrast)
9. [APCA in a Nutshell](https://git.apcacontrast.com/documentation/APCA_in_a_Nutshell.html)
10. [pacocoursey/next-themes](https://github.com/pacocoursey/next-themes)
11. [shadcn/ui theming](https://ui.shadcn.com/docs/theming)
12. [shadcn/ui dark mode — Next.js](https://ui.shadcn.com/docs/dark-mode/next)
13. [shadcn/ui Tailwind v4](https://ui.shadcn.com/docs/tailwind-v4)
14. [Tauri v2 window API](https://v2.tauri.app/reference/javascript/api/namespacewindow/)
15. [Tauri v2 app API (`setTheme`)](https://v2.tauri.app/reference/javascript/api/namespaceapp/)
16. [Tauri store plugin](https://v2.tauri.app/plugin/store/)
17. [Material 3 color roles](https://m3.material.io/styles/color/roles)
18. [Theming in Windows apps (Fluent)](https://learn.microsoft.com/en-us/windows/apps/develop/ui/theming)
19. [Apple HIG: Dark Mode](https://developer.apple.com/design/human-interface-guidelines/dark-mode)
20. [Apple HIG: Color](https://developer.apple.com/design/human-interface-guidelines/color)
21. [Radix Colors: Understanding the scale](https://www.radix-ui.com/colors/docs/palette-composition/understanding-the-scale)
22. [DTCG Design Tokens Format Module 2025.10](https://www.designtokens.org/tr/2025.10/format/)
23. [VS Code: Themes](https://code.visualstudio.com/docs/configure/themes)
24. [Discord: Appearance and color themes](https://support.discord.com/hc/en-us/articles/207260127-How-to-Change-Discord-Color-Themes-and-Customize-Appearance-Settings)
25. [OBS Studio Themes Guide](https://obsproject.com/kb/themes-guide)
26. [OBS Studio 30.2 release notes](https://obsproject.com/blog/obs-studio-30-2-release-notes)
27. [Linear: Preferences](https://linear.app/docs/account-preferences)
28. [Raycast Manual: Themes](https://manual.raycast.com/themes)
29. [web.dev: `backdrop-filter`](https://web.dev/articles/backdrop-filter)
30. [WebKit: Introducing Backdrop Filters](https://webkit.org/blog/3632/introducing-backdrop-filters/)
31. [Microsoft: WebView2 performance](https://learn.microsoft.com/en-us/microsoft-edge/webview2/concepts/performance)
32. [Catppuccin palette](https://catppuccin.com/palette/) and [LICENSE](https://github.com/catppuccin/palette/blob/main/LICENSE)
33. [Nord license](https://github.com/nordtheme/nord/blob/develop/license), [nord.css](https://github.com/nordtheme/nord/blob/develop/src/nord.css), [colors and palettes](https://www.nordtheme.com/docs/colors-and-palettes)
34. [Dracula theme LICENSE](https://github.com/dracula/dracula-theme/blob/master/LICENSE) and [spec](https://spec.draculatheme.com/)
35. [Tokyo Night LICENSE.txt](https://github.com/tokyo-night/tokyo-night-vscode-theme/blob/master/LICENSE.txt) and official theme JSON in that repo
36. [Solarized](https://ethanschoonover.com/solarized/) and [LICENSE](https://github.com/altercation/solarized/blob/master/LICENSE)
37. [Rosé Pine palette LICENSE](https://github.com/rose-pine/palette/blob/main/LICENSE) and official palette package values
38. [morhetz/gruvbox README (MIT/X11 claim)](https://github.com/morhetz/gruvbox/) and [gruvbox-contrib color.table](https://github.com/morhetz/gruvbox-contrib/blob/master/color.table)
39. [SIL Open Font License 1.1](https://openfontlicense.org/open-font-license-official-text/)
40. [Counter-Strike Workshop Finishes](https://www.counter-strike.net/workshop/workshopfinishes)
41. [MDN: `conic-gradient()`](https://developer.mozilla.org/en-US/docs/Web/CSS/Reference/Values/gradient/conic-gradient)
42. [MDN: `@property`](https://developer.mozilla.org/en-US/docs/Web/CSS/Reference/At-rules/@property)
43. [web.dev: conic-gradient border](https://web.dev/articles/conic-gradient-border)
44. [MDN: `prefers-reduced-motion`](https://developer.mozilla.org/en-US/docs/Web/CSS/Reference/At-rules/@media/prefers-reduced-motion)
45. [MDN: Using media queries for accessibility](https://developer.mozilla.org/en-US/docs/Web/CSS/Guides/Media_queries/Using_for_accessibility)
46. [W3C technique C39 (`prefers-reduced-motion`)](https://www.w3.org/WAI/WCAG22/Techniques/css/C39)
47. [Chrome: Motion guidance](https://developer.chrome.com/docs/modern-web-guidance/guides/ui-behaviors/motion)
48. [Motion (`motion`) MIT license and npm](https://www.npmjs.com/package/motion)
49. [GSAP Standard “No Charge” License](https://gsap.com/community/standard-license/)
50. [Sonner](https://github.com/emilkowalski/sonner) (MIT), [canvas-confetti](https://github.com/catdad/canvas-confetti) (ISC), [tsParticles](https://github.com/tsparticles/tsparticles) (MIT), and [three.js](https://github.com/mrdoob/three.js/) (MIT)

Apple HIG pages (19–20) blocked automated fetch in this pass; they are cited as the official locations. Material 3 dynamic color and Android dynamic-color docs were consulted in search but not counted separately from source 17. Catppuccin’s website licensing page was used alongside source 32.

---

## Appendix: Contrast script

```python
# WCAG 2.2 contrast: https://www.w3.org/TR/WCAG22/#dfn-contrast-ratio
def rel_lum(hex_color: str) -> float:
    h = hex_color.lstrip("#")
    rgb = [int(h[i:i+2], 16) / 255 for i in (0, 2, 4)]
    def lin(c: float) -> float:
        return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4
    r, g, b = (lin(c) for c in rgb)
    return 0.2126 * r + 0.7152 * g + 0.0722 * b

def contrast(a: str, b: str) -> float:
    l1, l2 = rel_lum(a), rel_lum(b)
    return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
```

Thresholds are tested on the raw float (no rounding). The eight shortlist palettes all pass the pairs listed in §6.
