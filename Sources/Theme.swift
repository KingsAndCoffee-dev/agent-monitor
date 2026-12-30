import AppKit
import SwiftUI

enum Theme {
    static let bg = Color(hex: 0x0E1013)            // tint over the window glass
    static let glass = Color.white.opacity(0.06)    // lifts a card off that glass
    static let highlight = Color.white.opacity(0.14) // selected tab, bar track
    static let hairline = Color.white.opacity(0.10)  // subtle divider inside cards
    static let text = Color(hex: 0xE8EDF2)
    static let muted = Color(hex: 0xBAC3CC)
    static let accent = Color(hex: 0x3DD6C6)
    static let success = Color(hex: 0x6FCB8A)
    static let warning = Color(hex: 0xE0B44A)
    static let danger = Color(hex: 0xE0616A)

    // Named corner radius scale (no pill/capsule shapes)
    static let radiusSm: CGFloat = 4
    static let radiusMd: CGFloat = 8
    static let radiusLg: CGFloat = 10

    // Smallest window sizes. Height can grow to the screen; width stops at one column.
    static let panelMin = NSSize(width: 320, height: 260)
    /// Simple view has one fixed width; only its height changes.
    static let simpleWidth: CGFloat = 280
    static let simpleMin = NSSize(width: simpleWidth, height: 80)
    static let settingsMin = NSSize(width: 360, height: 320)
    /// Widest the panel can be: one column of cards, never side by side.
    static let panelMaxWidth: CGFloat = 560
    /// Minimum width to show the trailing "Log <time>" timestamp in the bottom daemon bar.
    static let daemonLogUpdatedMinWidth: CGFloat = 380

    static func color(_ s: RunStatus) -> Color {
        switch s {
        case .running: return success
        case .idle, .unknown: return muted
        case .notSignedIn: return warning
        case .error: return danger
        }
    }

    static func color(_ level: PressureLevel) -> Color {
        switch level {
        case .normal: return success
        case .elevated: return accent
        case .high: return warning
        case .critical: return danger
        }
    }

    static func color(_ kind: HogKind) -> Color {
        switch kind {
        case .runawayLeak, .memoryHog: return danger
        case .cpuHog, .backgroundHog: return warning
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: 1)
    }
}

/// Window background that blurs whatever is behind the window.
struct WindowGlass: NSViewRepresentable {
    var cornerRadius: CGFloat = 0

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active    // the panel is rarely the active window
        view.appearance = NSAppearance(named: .darkAqua)
        if cornerRadius > 0 { view.maskImage = Self.mask(cornerRadius) }
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}

    /// SwiftUI clipping does not reach behind-window blur, so it needs its own mask.
    private static func mask(_ radius: CGFloat) -> NSImage {
        let side = radius * 2 + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}

/// The blur plus a dark tint, so text stays readable over a bright desktop.
struct GlassBackground: View {
    var cornerRadius: CGFloat = 0

    var body: some View {
        WindowGlass(cornerRadius: cornerRadius)
            .overlay(Theme.bg.opacity(0.45).allowsHitTesting(false))
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
    }
}

extension View {
    /// Borderless frosted fill behind a box.
    func frosted<S: Shape>(_ shape: S, tint: Color = Theme.glass) -> some View {
        background(shape.fill(tint))
            .background(.ultraThinMaterial, in: shape)
            .environment(\.colorScheme, .dark)
    }
}

/// Borderless frosted-glass card.
struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 4) { content }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frosted(RoundedRectangle(cornerRadius: 10))
    }
}
