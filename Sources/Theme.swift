import AppKit
import SwiftUI

enum Theme {
    static let bg = Color(hex: 0x0E1013)
    static let surface = Color(hex: 0x171B20)
    static let surface2 = Color(hex: 0x21272E)
    static let border = Color(hex: 0x57616B)
    static let text = Color(hex: 0xE8EDF2)
    static let muted = Color(hex: 0xA8B2BC)
    static let accent = Color(hex: 0x3DD6C6)
    static let success = Color(hex: 0x6FCB8A)
    static let warning = Color(hex: 0xE0B44A)
    static let danger = Color(hex: 0xE0616A)

    static func color(_ s: RunStatus) -> Color {
        switch s {
        case .running: return success
        case .idle, .unknown: return muted
        case .notSignedIn: return warning
        case .error: return danger
        }
    }

    /// One 8 pt twill tile, drawn once at 2x.
    static let weave: CGImage? = {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let c = CGContext(data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 0,
                                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        c.scaleBy(x: 2, y: 2)
        func fill(_ hex: UInt32, _ x: Double, _ y: Double, _ w: Double, _ h: Double) {
            c.setFillColor(NSColor(Color(hex: hex)).cgColor)
            c.fill(CGRect(x: x, y: y, width: w, height: h))
        }
        fill(0x0E1013, 0, 0, 8, 8)
        for (x, y) in [(4.0, 0.0), (0.0, 4.0)] { fill(0x14181D, x, y, 4, 2) }
        for (x, y) in [(0.0, 0.0), (4.0, 4.0)] {
            fill(0x1A2026, x, y, 4, 4)
            fill(0x161B21, x, y, 2, 4)
        }
        c.setStrokeColor(NSColor(Color(hex: 0x2A3138)).cgColor)
        c.setLineWidth(0.4)
        for p in [[(0, 0), (4, 4)], [(8, 0), (4, 4), (8, 8)], [(0, 8), (4, 4)]] {
            c.addLines(between: p.map { CGPoint(x: $0.0, y: $0.1) })
            c.strokePath()
        }
        return c.makeImage()
    }()
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: 1)
    }
}

struct Carbon: View {
    var body: some View {
        // Solid fill first so the view has a finite size. A lone tiled Image
        // can report an unbounded size and recurse inside NSHostingView.
        Theme.bg.overlay(
            Canvas { ctx, size in
                guard let tile = Theme.weave else { return }
                let w = min(max(size.width, 0), 4096)
                let h = min(max(size.height, 0), 4096)
                guard w.isFinite, h.isFinite, w > 0, h > 0 else { return }
                let img = Image(decorative: tile, scale: 2)
                let tw: CGFloat = 8, th: CGFloat = 8
                var y: CGFloat = 0
                while y < h {
                    var x: CGFloat = 0
                    while x < w {
                        ctx.draw(img, in: CGRect(x: x, y: y, width: tw, height: th))
                        x += tw
                    }
                    y += th
                }
            }
            .allowsHitTesting(false)
        )
    }
}

/// Solid card for readable text, inside a thin carbon frame.
struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 4) { content }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 5).fill(Theme.surface))
            .padding(2)
            .background(Carbon().clipShape(RoundedRectangle(cornerRadius: 7)))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Theme.border.opacity(0.7), lineWidth: 1))
    }
}
