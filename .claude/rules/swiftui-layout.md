---
paths:
  - "Sources/**/*.swift"
---
# SwiftUI layout rules (Agent Monitor)
- Compact default size, but the window can grow and maximize: `.defaultSize` / `.windowResizability(.contentMinSize)` plus a content `.frame(minWidth:minHeight:)`. Never pair `.contentSize` with a tight max frame on the root view. The panel here is an `NSPanel`: set `minSize`/`contentMinSize`, keep `maxSize` large.
- Flexible HStack/VStack/Grid with `.frame(minWidth:idealWidth:maxWidth:minHeight:idealHeight:maxHeight:)` on inner views. Cap readable measure on text columns, not on the window.
- `ViewThatFits` swaps a wide layout for a compact stacked one (larger child first; `in: .horizontal` when only width matters).
- `NavigationSplitView` only for a list-plus-detail expanded layout, with `navigationSplitViewColumnWidth(min:ideal:max:)`; single column at compact size.
- System text styles (.body, .headline, .caption) and SF Pro; macOS body 13 pt, never below 10 pt; no Dynamic Type on macOS, so keep layouts wrapping.
